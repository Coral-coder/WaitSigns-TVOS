"""Learns standby waits from the combined history and forecasts the days ahead.

A small neural network (ride and park embeddings plus time, calendar, holiday, hours and weather) trained
with PyTorch on the PC's NVIDIA GPU when one is there, otherwise on the CPU. Results are estimates.
"""
import time
from datetime import date, datetime, timedelta
from math import sin, cos, pi
from zoneinfo import ZoneInfo

import numpy as np

from .calendar_features import day_features
from .util import now

NUM = 17
MIN_ROWS_PER_RIDE = 200


def _device():
    import torch
    if torch.cuda.is_available():
        return torch.device("cuda"), f"cuda ({torch.cuda.get_device_name(0)})"
    if getattr(torch.backends, "mps", None) and torch.backends.mps.is_available():
        return torch.device("mps"), "mps"
    return torch.device("cpu"), "cpu"


class Net:
    def __init__(self, n_ent, n_park):
        import torch
        import torch.nn as nn

        class M(nn.Module):
            def __init__(self):
                super().__init__()
                self.e = nn.Embedding(n_ent, 24)
                self.p = nn.Embedding(n_park, 6)
                self.wd = nn.Embedding(7, 4)
                self.mlp = nn.Sequential(
                    nn.Linear(24 + 6 + 4 + NUM, 192), nn.SiLU(),
                    nn.Linear(192, 192), nn.SiLU(),
                    nn.Linear(192, 96), nn.SiLU(),
                    nn.Linear(96, 1))

            def forward(self, ent, park, wd, x):
                h = torch.cat([self.e(ent), self.p(park), self.wd(wd), x], dim=1)
                return self.mlp(h).squeeze(1)

        self.m = M()


class Context:
    """Per-park lookups: time zone, hours by date, weather by hour."""

    def __init__(self, db):
        self.db = db
        self.parks = {p["id"]: p for p in db.query("SELECT * FROM parks")}
        self.hours = {}
        for h in db.query("SELECT park_id, date, open_ts, close_ts FROM hours WHERE type='OPERATING'"):
            self.hours[(h["park_id"], h["date"])] = (h["open_ts"], h["close_ts"])
        self.weather = {}
        for w in db.query("SELECT park_id, ts, temp, precip, precip_prob FROM weather"):
            self.weather[(w["park_id"], w["ts"])] = (w["temp"], w["precip"], w["precip_prob"])

    def tz(self, park_id):
        return ZoneInfo(self.parks.get(park_id, {}).get("tz") or "America/New_York")

    def features(self, park_id, ts, drop_weather=False):
        dt = datetime.fromtimestamp(ts, self.tz(park_id))
        d = dt.date()
        f = day_features(d)
        mins = dt.hour * 60 + dt.minute
        hrs = self.hours.get((park_id, d.isoformat()))
        if hrs:
            since_open = (ts - hrs[0]) / 3600.0
            to_close = (hrs[1] - ts) / 3600.0
            length = (hrs[1] - hrs[0]) / 3600.0
            hk = 1.0
        else:
            since_open = to_close = length = 0.0
            hk = 0.0
        w = None if drop_weather else self.weather.get((park_id, ts - ts % 3600))
        if w and w[0] is not None:
            temp, rain, prob, wk = w[0] / 35.0, min(w[1] or 0.0, 20.0) / 5.0, (w[2] or 0.0) / 100.0, 1.0
        else:
            temp = rain = prob = wk = 0.0
        x = [sin(2 * pi * mins / 1440), cos(2 * pi * mins / 1440),
             f["doy_sin"], f["doy_cos"], f["holiday"], f["holiday_gap"], f["xmas"], f["year"],
             since_open / 12.0, to_close / 12.0, length / 16.0, hk,
             temp, rain, prob, wk, 1.0 if f["weekday"] >= 5 else 0.0]
        return f["weekday"], x


def holdout(S, days=14):
    """Marks the newest 14 days that have readings, so the miss is measured on days the model never saw.
    Live readings on later days don't push the window past the history."""
    day = S // 86400
    counts = np.bincount(day - day.min())
    present = np.nonzero(counts >= 50)[0] + day.min()
    if len(present) <= days:
        return np.zeros(len(S), bool)
    hold = np.isin(day, present[-days:])
    if hold.sum() < 500 or (~hold).sum() < 1000:
        return np.zeros(len(S), bool)
    return hold


def _training_rows(db):
    return db.query(
        "SELECT r.entity_id, r.park_id, (r.ts / 900) * 900 AS s, AVG(r.standby) AS w "
        "FROM readings r JOIN entities e ON e.id = r.entity_id "
        "WHERE r.standby IS NOT NULL AND r.status = 'OPERATING' AND e.type = 'ATTRACTION' "
        "GROUP BY r.entity_id, s")


def train(db, max_minutes=20.0, rows=None, ctx=None):
    import torch

    t0 = time.time()
    rows = rows if rows is not None else _training_rows(db)
    counts = {}
    for r in rows:
        counts[r["entity_id"]] = counts.get(r["entity_id"], 0) + 1
    rows = [r for r in rows if counts[r["entity_id"]] >= MIN_ROWS_PER_RIDE]
    if len(rows) < 2000:
        db.note("model", f"Not enough history to train yet ({len(rows)} usable 15-minute readings).")
        return None
    ctx = ctx or Context(db)
    ents = sorted({r["entity_id"] for r in rows})
    parks = sorted({r["park_id"] for r in rows})
    ei = {e: i for i, e in enumerate(ents)}
    pi_ = {p: i for i, p in enumerate(parks)}
    rng = np.random.default_rng(7)
    E = np.empty(len(rows), np.int64)
    P = np.empty(len(rows), np.int64)
    W = np.empty(len(rows), np.int64)
    X = np.empty((len(rows), NUM), np.float32)
    Y = np.empty(len(rows), np.float32)
    S = np.empty(len(rows), np.int64)
    for i, r in enumerate(rows):
        wd, x = ctx.features(r["park_id"], r["s"], drop_weather=rng.random() < 0.15)
        E[i], P[i], W[i] = ei[r["entity_id"]], pi_[r["park_id"]], wd
        X[i] = x
        Y[i] = r["w"]
        S[i] = r["s"]
    # Hold out the newest 14 days of history to report how far off it is on days it hasn't seen.
    hold = holdout(S)
    dev, dev_name = _device()
    net = Net(len(ents), len(parks)).m.to(dev)
    opt = torch.optim.AdamW(net.parameters(), lr=2e-3, weight_decay=1e-4)
    loss_fn = torch.nn.HuberLoss(delta=10.0)
    tr = np.where(~hold)[0]
    t = lambda a, idx, dt=None: torch.as_tensor(a[idx], device=dev) if dt is None else torch.as_tensor(a[idx], dtype=dt, device=dev)
    epochs = 0
    batch = 8192
    for epoch in range(40):
        net.train()
        rng.shuffle(tr)
        for b in range(0, len(tr), batch):
            idx = tr[b:b + batch]
            pred = net(t(E, idx), t(P, idx), t(W, idx), t(X, idx))
            loss = loss_fn(pred, t(Y, idx))
            opt.zero_grad()
            loss.backward()
            opt.step()
        epochs = epoch + 1
        if time.time() - t0 > max_minutes * 60:
            break
    mae = None
    if hold.any():
        net.eval()
        hi = np.where(hold)[0]
        with torch.no_grad():
            pred = net(t(E, hi), t(P, hi), t(W, hi), t(X, hi)).cpu().numpy()
        mae = float(np.mean(np.abs(pred - Y[hi])))
    db.execute("INSERT INTO model_runs VALUES(?,?,?,?,?,?,?)",
               (now(), dev_name, int(len(tr)), epochs, mae, int(hold.sum()), f"{len(ents)} rides, {len(parks)} parks"))
    return {"kind": "network", "net": net, "ents": ents, "parks": parks, "ei": ei, "pi": pi_, "device": dev,
            "ctx": ctx, "mae": mae, "device_name": dev_name}


def _operating_window(db, ctx, park_id, d: date):
    h = ctx.hours.get((park_id, d.isoformat()))
    if h:
        return h
    return None


def forecast(db, trained, days=14):
    import torch

    if not trained:
        return 0
    net, ctx, dev = trained["net"], trained["ctx"], trained["device"]
    net.eval()
    db.execute("DELETE FROM forecasts")
    total = 0
    skipped = []
    for park_id in trained["parks"]:
        ents = [e for e in trained["ents"]
                if (db.one("SELECT park_id FROM entities WHERE id=?", (e,)) or {}).get("park_id") == park_id]
        today = datetime.now(ctx.tz(park_id)).date()
        for k in range(days):
            d = today + timedelta(days=k)
            win = _operating_window(db, ctx, park_id, d)
            if not win:
                skipped.append(f"{ctx.parks.get(park_id, {}).get('name', park_id)} {d.isoformat()}")
                continue
            slots = list(range(win[0] - win[0] % 900, win[1], 900))
            if k == 0:
                slots = [s for s in slots if s >= now() - 900]
            if not slots:
                continue
            feats = [ctx.features(park_id, s) for s in slots]
            rows = []
            for e in ents:
                n = len(slots)
                with torch.no_grad():
                    pred = net(torch.full((n,), trained["ei"][e], device=dev, dtype=torch.long),
                               torch.full((n,), trained["pi"][park_id], device=dev, dtype=torch.long),
                               torch.as_tensor([f[0] for f in feats], device=dev, dtype=torch.long),
                               torch.as_tensor(np.array([f[1] for f in feats], np.float32), device=dev)).cpu().numpy()
                rows.extend((e, park_id, s, float(max(0.0, v))) for s, v in zip(slots, pred))
            db.executemany("INSERT OR REPLACE INTO forecasts VALUES(?,?,?,?)", rows)
            total += len(rows)
    if skipped:
        db.note("forecast", "No published hours, so no forecast for: " + ", ".join(skipped[:40]))
    return total
