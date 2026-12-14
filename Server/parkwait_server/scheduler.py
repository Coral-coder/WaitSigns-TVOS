"""Runs the recorder: live polls every few minutes, weather hourly, hours and places daily,
history imports at start, and a nightly retrain and forecast."""
import threading
import time
import traceback
from datetime import date, datetime
from zoneinfo import ZoneInfo

from . import model
from .sources import themeparks, queuetimes, weather, touringplans
from .util import now


class Recorder:
    def __init__(self, db, cfg):
        self.db, self.cfg = db, cfg
        self.stop = threading.Event()
        self.last = {}
        self.trained = None
        self.training = threading.Lock()
        self.status = {}

    def _run(self, name, fn, *a):
        try:
            out = fn(*a)
            self.status[name] = {"ok": True, "ts": now(), "result": out if isinstance(out, (int, str, dict)) else None}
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
        self._run("touringplans_metadata", touringplans.import_metadata, self.db, self.cfg.touringplans_base)
        self._run("touringplans_rides", touringplans.import_rides, self.db, self.cfg.touringplans_base,
                  self.cfg.touringplans_files)
        first = self.db.one("SELECT MIN(ts) AS t FROM readings")
        start = date.fromtimestamp(first["t"]) if first and first["t"] else date.today()
        self._run("weather_backfill", weather.backfill, self.db, start, date.today())
        if not self.db.one("SELECT 1 AS x FROM forecasts LIMIT 1"):
            self.retrain()

    def retrain(self):
        if not self.training.acquire(blocking=False):
            return
        try:
            self.trained = self._run("train", model.train, self.db) or self.trained
            self._run("forecast", model.forecast, self.db, self.trained, self.cfg.forecast_days)
        finally:
            self.training.release()

    def loop(self):
        self.startup()
        tz = ZoneInfo("America/New_York")
        trained_on = None
        while not self.stop.is_set():
            if self._due("live", self.cfg.poll_minutes * 60):
                self._run("live", themeparks.poll_live, self.db)
                self._run("queuetimes", queuetimes.poll, self.db)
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
