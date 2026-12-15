"""Runs the recorder: live polls every few minutes, weather hourly, hours and places daily,
history imports at start, and a nightly retrain and forecast."""
import threading
import time
import traceback
from datetime import date, datetime
from zoneinfo import ZoneInfo

from . import analysis, model, model_gbm, soon
from .upnp import PortMapper
from .sources import themeparks, queuetimes, weather, touringplans
from .util import now


class Recorder:
    def __init__(self, db, cfg):
        self.db, self.cfg = db, cfg
        self.stop = threading.Event()
        self.last = {}
        self.trained = None
        self.soon = None  # the next-hour ride model (soon.py)
        self.training = threading.Lock()
        self.status = {}
        self.mapper = PortMapper(cfg.port) if cfg.upnp else None
        self._summary = None

    def _run(self, name, fn, *a):
        try:
            out = fn(*a)
            shown = out if isinstance(out, (int, str, dict)) else None
            if isinstance(out, dict) and "kind" in out:  # a trained model: show only its summary
                shown = {"kind": out["kind"], "missed_by_minutes": out.get("mae"),
                         "device": out.get("device_name") or out.get("device")}
                if out.get("report"):
                    shown["report"] = out["report"]
                if not isinstance(shown["device"], str):
                    shown["device"] = str(shown["device"])
            self.status[name] = {"ok": True, "ts": now(), "result": shown}
            return out
        except Exception as e:  # noqa: BLE001 - every failure is logged and shown on the status page
            self.status[name] = {"ok": False, "ts": now(), "error": str(e)[:300]}
            self.db.note(name, f"{e}\n{traceback.format_exc()[-1500:]}")
            return None

    def _due(self, name, every):
        t = now()
        if t - self.last.get(name, 0) >= every:
            self.last[name] = t
            return True
        return False

    def startup(self, history=True):
        self._run("parks", themeparks.sync_parks, self.db, self.cfg.destinations)
        self._run("hours", themeparks.sync_hours, self.db)
        self._run("queuetimes_link", queuetimes.link_parks, self.db)
        if history:
            threading.Thread(target=self._history, daemon=True, name="history").start()

    def _history(self):
        # Everything is kept in parkwait.db in the data folder, which updates never touch: a file that was
        # imported once is skipped on every later start, and weather years already stored aren't fetched again.
        self.status["history"] = {"ok": True, "ts": now(), "result": "running"}
        self._run("touringplans_metadata", touringplans.import_metadata, self.db, self.cfg.touringplans_base)
        self._run("touringplans_rides", touringplans.import_rides, self.db, self.cfg.touringplans_base,
                  self.cfg.touringplans_files)
        self._run("touringplans_hours", touringplans.import_park_hours, self.db, self.cfg.touringplans_base)
        self._run("touringplans_shows", touringplans.import_show_times, self.db, self.cfg.touringplans_base)
        self._run("touringplans_closures", touringplans.import_closures, self.db, self.cfg.touringplans_base,
                  self.cfg.touringplans_files)
        first = self.db.one("SELECT MIN(ts) AS t FROM readings")
        start = date.fromtimestamp(first["t"]) if first and first["t"] else date.today()
        self._run("weather_backfill", weather.backfill, self.db, start, date.today())
        self.status["history"] = {"ok": True, "ts": now(), "result": "done"}
        self.summarize()
        if not self.trained:
            # At every start (the trained model lives in memory, and today's forecast is moved from the live
            # waits with it), so an update that changes what the model learns from applies at once.
            self.retrain()

    def network(self):
        if not self.mapper:
            return {"ok": False, "port": self.cfg.port, "message": "UPnP is off in config.json"}
        return self.mapper.state

    def history_report(self):
        """What history is stored, per source, with its first and last day."""
        out = []
        for r in self.db.query("SELECT source, COUNT(*) AS n, MIN(ts) AS first, MAX(ts) AS last FROM readings GROUP BY source"):
            out.append({"what": f"waits from {r['source']}", "rows": r["n"], "first": r["first"], "last": r["last"]})
        for r in self.db.query("SELECT kind, COUNT(*) AS n, MIN(ts) AS first, MAX(ts) AS last FROM weather GROUP BY kind"):
            out.append({"what": f"weather {r['kind']} (Open-Meteo, hourly)", "rows": r["n"], "first": r["first"], "last": r["last"]})
        d = self.db.one("SELECT COUNT(*) AS n, MIN(date) AS first, MAX(date) AS last FROM day_meta")
        if d and d["n"]:
            out.append({"what": "calendar days (TouringPlans)", "rows": d["n"], "first": d["first"], "last": d["last"]})
        return out

    def summarize(self):
        """Counts what's stored, for the status page. Done in the background so the page answers at once,
        even while millions of history rows are being imported or the model is training."""
        try:
            self._summary = {
                "readings": self.db.one("SELECT COUNT(*) AS n, MIN(ts) AS first, MAX(ts) AS last FROM readings"),
                "by_source": self.db.query("SELECT source, COUNT(*) AS n FROM readings GROUP BY source"),
                "model": self.db.one("SELECT * FROM model_runs ORDER BY ts DESC LIMIT 1"),
                "model_info": analysis.model_info(self.db),
                "history": self.history_report(),
                "imports": self.db.query("SELECT * FROM imports"),
                "counted": now(),
            }
        except Exception as e:  # noqa: BLE001 - kept from the last good count
            self.db.note("summary", str(e))
        return self._summary

    def summary(self):
        return self._summary

    def _summarizer(self):
        while not self.stop.is_set():
            self.summarize()
            self.stop.wait(60)

    def _choose(self):
        """Trains the trees and, when PyTorch is installed, the network on the same rows; keeps the one
        that missed least on the newest 14 days it didn't see."""
        rows = model._training_rows(self.db)
        ctx = model.Context(self.db)
        tried = []
        trees = self._run("train_trees", model_gbm.train, self.db, 20.0, rows, ctx)
        if trees:
            tried.append(trees)
        try:
            import torch  # noqa: F401
            net = self._run("train_network", model.train, self.db, 20.0, rows, ctx)
            if net:
                tried.append(net)
        except ImportError:
            self.status["train_network"] = {"ok": True, "ts": now(), "result": "skipped: PyTorch not installed"}
        if not tried:
            return None
        measured = [t for t in tried if t["mae"] is not None]
        best = min(measured, key=lambda t: t["mae"]) if measured else tried[0]
        self.status["model_choice"] = {"ok": True, "ts": now(), "result": {
            "kept": best["kind"], "tried": {t["kind"]: t["mae"] for t in tried}}}
        return best

    def retrain(self):
        if not self.training.acquire(blocking=False):
            return
        try:
            self.trained = self._choose() or self.trained
            fc = model_gbm.forecast if (self.trained or {}).get("kind") == "lightgbm" else model.forecast
            self._run("forecast", fc, self.db, self.trained, self.cfg.forecast_days)
            if (self.trained or {}).get("kind") == "lightgbm":
                self._run("same_day", model_gbm.same_day, self.db, self.trained)
            got = self._run("train_soon", soon.train, self.db)
            if got and got.get("ok"):
                self.soon = got
        finally:
            self.training.release()
        self.summarize()

    def _write_network(self, st):
        try:
            import json
            from .config import data_dir
            (data_dir() / "network.json").write_text(json.dumps(st, indent=2), encoding="utf-8")
        except OSError:
            pass

    def loop(self):
        if self.mapper:
            # The router port runs on its own thread from the first second, retrying until it opens.
            threading.Thread(target=self.mapper.run, args=(self.stop, self._write_network),
                             daemon=True, name="upnp").start()
        threading.Thread(target=self._summarizer, daemon=True, name="summary").start()
        self.startup()
        tz = ZoneInfo("America/New_York")
        trained_on = None
        while not self.stop.is_set():
            if self._due("live", self.cfg.poll_minutes * 60):
                self._run("live", themeparks.poll_live, self.db)
                self._run("queuetimes", queuetimes.poll, self.db)
                trained = self.trained
                if (trained or {}).get("kind") == "lightgbm" and not self.training.locked():
                    self._run("same_day", model_gbm.same_day, self.db, trained)
            if self._due("weather", 3600):
                self._run("weather", weather.refresh_forecast, self.db)
            if self._due("daily", 6 * 3600) and self.last.get("daily_first"):
                self._run("parks", themeparks.sync_parks, self.db, self.cfg.destinations)
                self._run("hours", themeparks.sync_hours, self.db)
            self.last["daily_first"] = 1
            local = datetime.now(tz)
            if local.hour == self.cfg.train_hour_local and trained_on != local.date():
                trained_on = local.date()
                threading.Thread(target=self._nightly, daemon=True, name="nightly").start()
            self.stop.wait(20)

    def _nightly(self):
        self._run("weather_backfill", weather.backfill, self.db, date.fromordinal(date.today().toordinal() - 10), date.today())
        self.retrain()
