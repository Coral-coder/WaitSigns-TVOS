"""Gradient-boosted trees (LightGBM): the wait model the server forecasts with.

Two models, both trained on the stored history:
- The day model forecasts each ride's wait for every quarter-hour of the next 14 days. Besides time of day,
  calendar, holidays, park hours and weather, it sees how busy the ride, the ride at that hour and its park
  have been up to the night the forecast is made (lagfeatures), and how many days ahead it is.
- The same-day model moves today's remaining forecast from the ride's newest reading: the wait at t + h
  from the wait at t, how it moved in the hour before, and how the ride usually changes between those times.

The miss reported for each is measured on the newest 14 days of history, which neither model trains on.
Uses the GPU when this LightGBM build has GPU support, otherwise the CPU. Results are estimates.
"""
import json
import time
from datetime import datetime, timedelta

import numpy as np

from . import lagfeatures as lag
from .model import Context, MIN_ROWS_PER_RIDE, NUM, _training_rows, holdout
from .util import now

DAY_PARAMS = {"objective": "l1", "learning_rate": 0.03, "num_leaves": 511, "min_data_in_leaf": 100,
              "feature_fraction": 0.8, "bagging_fraction": 0.8, "bagging_freq": 1, "lambda_l2": 1.0,
              "cat_smooth": 10, "max_bin": 255, "verbose": -1}
NOW_PARAMS = {"objective": "l1", "learning_rate": 0.05, "num_leaves": 255, "min_data_in_leaf": 100,
              "feature_fraction": 0.9, "bagging_fraction": 0.8, "bagging_freq": 1, "max_bin": 255, "verbose": -1}
NOW_FEATURES = ["h", "y0", "base_t", "base_0", "d15", "d30", "d60", "rise", "y0_vs_base", "since_open0"]
H_STEPS = np.arange(15, 361, 15)  # same-day model: 15 minutes to 6 hours ahead
H_REPORT = (15, 30, 60, 120, 180, 240, 360)
DAYS_REPORT = (1, 2, 7, 14)
SINCE_OPEN = 3 + 8  # column of since_open in the base matrix


def _device_params():
    import lightgbm as lgb
    probe = lgb.Dataset(np.random.rand(200, 3), label=np.random.rand(200), free_raw_data=False)
    for dev in ("cuda", "gpu"):
        try:
            lgb.train({"device_type": dev, "verbose": -1, "num_iterations": 1, "objective": "l1"}, probe)
            return {"device_type": dev}, f"lightgbm {dev}"
        except Exception:  # noqa: BLE001 - this build has no support for that device
            continue
    return {"device_type": "cpu"}, "lightgbm cpu"


def _matrix(ctx, rows, ei, pi_):
    X = np.empty((len(rows), 3 + NUM), np.float32)
    Y = np.empty(len(rows), np.float32)
    S = np.empty(len(rows), np.int64)
    for i, r in enumerate(rows):
        wd, x = ctx.features(r["park_id"], r["s"])
        X[i, 0], X[i, 1], X[i, 2] = ei[r["entity_id"]], pi_[r["park_id"]], wd
        X[i, 3:] = x
        Y[i] = r["w"]
        S[i] = r["s"]
    return X, Y, S


def _fit(params, X, Y, tr, va, minutes, rounds):
    import lightgbm as lgb
    cats = [0, 1, 2]
    dtrain = lgb.Dataset(X[tr], Y[tr], categorical_feature=cats, free_raw_data=False)
    valid = [lgb.Dataset(X[va], Y[va], categorical_feature=cats, reference=dtrain)] if va.any() else []
    deadline = time.time() + max(60.0, minutes * 60)

    def stop(env):
        if time.time() > deadline:
            raise lgb.callback.EarlyStopException(env.iteration, env.evaluation_result_list)

    callbacks = [stop] + ([lgb.early_stopping(100, verbose=False)] if valid else [])
    return lgb.train(params, dtrain, num_boost_round=rounds, valid_sets=valid, callbacks=callbacks)


def _fit_any_device(params, dev_params, *a):
    try:
        return _fit({**params, **dev_params}, *a), dev_params
    except Exception:  # noqa: BLE001 - this device can't run these settings: use the CPU
        cpu = {"device_type": "cpu"}
        return _fit({**params, **cpu}, *a), cpu


def _predict(b, X):
    return b.predict(X, num_iteration=b.best_iteration or None)


class _Index:
    """Finds the row of the same ride at another time."""

    def __init__(self, E, S):
        key = E.astype(np.int64) * (1 << 32) + S
        self.order = np.argsort(key, kind="stable")
        self.sorted = key[self.order]

    def row(self, E, S):
        k = E.astype(np.int64) * (1 << 32) + S
        i = np.clip(np.searchsorted(self.sorted, k), 0, len(self.sorted) - 1)
        return np.where(self.sorted[i] == k, self.order[i], -1)


def _now_features(h, y0, base_t, base_0, prev, since_open0):
    """prev: waits 15, 30 and 60 minutes before the newest reading (NaN when missing)."""
    with np.errstate(invalid="ignore"):
        cols = [h, y0, base_t, base_0, y0 - prev[0], y0 - prev[1], y0 - prev[2], base_t - base_0,
                y0 - base_0, since_open0]
    return np.stack([np.asarray(c, np.float32) for c in cols], axis=1)


def _now_rows(idx, E, S, Y, day, Xb, base_rh, h, rows):
    """Same-day rows for the target rows given: their reading h minutes earlier the same day, if known.
    Returns features, which rows have that reading, and that reading."""
    i0 = idx.row(E[rows], S[rows] - h * 60)
    good = i0 >= 0
    i0 = np.where(good, i0, 0)
    good &= day[i0] == day[rows]
    prev = []
    for back in (15, 30, 60):
        ib = idx.row(E[rows], S[rows] - (h + back) * 60)
        okb = ib >= 0
        ib = np.where(okb, ib, 0)
        okb &= day[ib] == day[rows]
        prev.append(np.where(okb, Y[ib], np.nan))
    F = _now_features(np.full(len(rows), h), Y[i0], base_rh[rows], base_rh[i0], prev, Xb[i0, SINCE_OPEN])
    return F, good, Y[i0]


def train(db, max_minutes=20.0, rows=None, ctx=None):
    t0 = time.time()
    rows = rows if rows is not None else _training_rows(db)
    counts = {}
    for r in rows:
        counts[r["entity_id"]] = counts.get(r["entity_id"], 0) + 1
    rows = [r for r in rows if counts[r["entity_id"]] >= MIN_ROWS_PER_RIDE]
    if len(rows) < 2000:
        db.note("model", f"Not enough history to train trees yet ({len(rows)} usable 15-minute readings).")
        return None
    ctx = ctx or Context(db)
    ents = sorted({r["entity_id"] for r in rows})
    parks = sorted({r["park_id"] for r in rows})
    ei = {e: i for i, e in enumerate(ents)}
    pi_ = {p: i for i, p in enumerate(parks)}
    Xb, Y, S = _matrix(ctx, rows, ei, pi_)
    del rows
    E = Xb[:, 0].astype(np.int64)
    P = Xb[:, 1].astype(np.int64)
    day, hour = lag.local_day_hour(lambda c: ctx.tz(parks[c]), P, S)
    lags = lag.LagTables(E, P, day, hour, Y)
    hold = holdout(S)
    dev_params, _ = _device_params()
    rng = np.random.default_rng(11)

    # Day model: each training row as if forecast 1 to 14 days ahead.
    X = np.hstack([Xb, lags.features(E, P, day, hour, rng.integers(1, 15, len(Y)))])
    booster, dev_params = _fit_any_device(DAY_PARAMS, dev_params, X, Y, ~hold, hold,
                                          max_minutes * 0.6 - (time.time() - t0) / 60, 4000)
    del X
    dev_name = f"lightgbm {dev_params['device_type']}"
    miss_by_days, mae = {}, None
    k1 = lags.features(E, P, day, hour, 1)
    if hold.any():
        for k in DAYS_REPORT:
            Lk = k1[hold] if k == 1 else lags.features(E[hold], P[hold], day[hold], hour[hold], k)
            pred = np.maximum(_predict(booster, np.hstack([Xb[hold], Lk])), 0)
            miss_by_days[k] = round(float(np.mean(np.abs(pred - Y[hold]))), 2)
        mae = miss_by_days[1]

    # Same-day model: each row as the target, from the reading a random 15 minutes to 6 hours earlier.
    base_rh = k1[:, lag.FEATURES.index("o_rh28")]
    idx = _Index(E, S)
    hs = rng.choice(H_STEPS, len(Y))
    NF = np.full((len(Y), len(NOW_FEATURES)), np.nan, np.float32)
    ok = np.zeros(len(Y), bool)
    target = np.zeros(len(Y), np.float32)
    for h in H_STEPS:
        rows_h = np.flatnonzero(hs == h)
        F, good, y0 = _now_rows(idx, E, S, Y, day, Xb, base_rh, int(h), rows_h)
        NF[rows_h], ok[rows_h], target[rows_h] = F, good, Y[rows_h] - y0
    now_booster, now_miss = None, {}
    if ok.sum() > 2000:
        left = max(2.0, max_minutes - (time.time() - t0) / 60)
        now_booster, _ = _fit_any_device(NOW_PARAMS, dev_params, np.hstack([Xb, NF]), target, ok & ~hold,
                                         ok & hold, left, 2000)
        del NF
        hi = np.flatnonzero(hold)
        for h in H_REPORT:
            F, good, y0 = _now_rows(idx, E, S, Y, day, Xb, base_rh, h, hi)
            if good.sum() < 50:
                continue
            r = hi[good]
            pred = np.maximum(y0[good] + _predict(now_booster, np.hstack([Xb[r], F[good]])), 0)
            now_miss[h] = {"miss": round(float(np.mean(np.abs(pred - Y[r]))), 2),
                           "unchanged": round(float(np.mean(np.abs(y0[good] - Y[r]))), 2),
                           "pairs": int(good.sum())}

    db.execute("INSERT INTO model_runs VALUES(?,?,?,?,?,?,?)",
               (now(), dev_name, int((~hold).sum()), int(booster.current_iteration()), mae, int(hold.sum()),
                f"{len(ents)} rides, {len(parks)} parks, trees, forecast made the night before"))
    info = {"features": lag.VERSION, "miss_by_days": json.dumps(miss_by_days), "same_day": "{}",
            "same_day_miss": json.dumps(now_miss)}
    db.executemany("INSERT OR REPLACE INTO model_info VALUES(?,?)", list(info.items()))
    return {"kind": "lightgbm", "booster": booster, "now_booster": now_booster, "ents": ents, "parks": parks,
            "ei": ei, "pi": pi_, "ctx": ctx, "lags": lags, "mae": mae, "device": dev_name,
            "miss_by_days": miss_by_days, "same_day_miss": now_miss}


def _park_ents(db, trained):
    ent_park = {e["id"]: e["park_id"] for e in db.query("SELECT id, park_id FROM entities")}
    return {p: [e for e in trained["ents"] if ent_park.get(e) == p] for p in trained["parks"]}


def _slot_rows(trained, park_id, slots, d, k):
    """Model rows for every trained ride of the park at each slot of day d, forecast k days ahead,
    ride by ride (all slots of the first ride, then the next)."""
    ctx, lags = trained["ctx"], trained["lags"]
    codes = np.array([trained["ei"][e] for e in trained["park_ents"][park_id]], np.int64)
    pc = trained["pi"][park_id]
    feats = [ctx.features(park_id, s) for s in slots]
    base = np.array([[0, pc, f[0], *f[1]] for f in feats], np.float32)
    tz = ctx.tz(park_id)
    hours = np.array([datetime.fromtimestamp(s, tz).hour for s in slots], np.int64)
    n, m = len(codes), len(slots)
    X = np.tile(base, (n, 1))
    E = np.repeat(codes, m)
    X[:, 0] = E
    L = lags.features(E, np.full(n * m, pc, np.int64), np.full(n * m, d.toordinal(), np.int64),
                      np.tile(hours, n), k)
    return np.hstack([X, L]), E


def forecast(db, trained, days=14):
    if not trained:
        return 0
    ctx, booster = trained["ctx"], trained["booster"]
    trained["park_ents"] = _park_ents(db, trained)
    db.execute("DELETE FROM forecasts")
    total, skipped = 0, []
    for park_id in trained["parks"]:
        ents = trained["park_ents"][park_id]
        today = datetime.now(ctx.tz(park_id)).date()
        for j in range(days):
            d = today + timedelta(days=j)
            win = ctx.hours.get((park_id, d.isoformat()))
            if not win:
                skipped.append(f"{ctx.parks.get(park_id, {}).get('name', park_id)} {d.isoformat()}")
                continue
            slots = list(range(win[0] - win[0] % 900, win[1], 900))
            if j == 0:
                slots = [s for s in slots if s >= now() - 900]
            if not slots or not ents:
                continue
            # Made from the days up to yesterday: today is 1 day ahead, tomorrow 2, and so on.
            X, E = _slot_rows(trained, park_id, slots, d, j + 1)
            pred = np.maximum(_predict(booster, X), 0)
            names = trained["ents"]
            rows = [(names[e], park_id, s, float(v)) for e, s, v in zip(E.tolist(), slots * len(ents), pred.tolist())]
            db.executemany("INSERT OR REPLACE INTO forecasts VALUES(?,?,?,?)", rows)
            total += len(rows)
    if skipped:
        db.note("forecast", "No published hours, so no forecast for: " + ", ".join(skipped[:40]))
    return total


def same_day(db, trained, t=None):
    """Moves today's remaining forecast for each ride from its newest reading (within the last 30 minutes),
    up to 6 hours ahead. Returns how many quarter-hours were updated."""
    if not trained or not trained.get("now_booster"):
        return 0
    ctx, lags, b = trained["ctx"], trained["lags"], trained["now_booster"]
    if "park_ents" not in trained:
        trained["park_ents"] = _park_ents(db, trained)
    t = t or now()
    total = 0
    for park_id in trained["parks"]:
        ents = trained["park_ents"][park_id]
        if not ents:
            continue
        tz = ctx.tz(park_id)
        today = datetime.fromtimestamp(t, tz).date()
        win = db.one("SELECT open_ts, close_ts FROM hours WHERE park_id=? AND date=? AND type='OPERATING'",
                     (park_id, today.isoformat()))
        if not win or not (win["open_ts"] <= t < win["close_ts"]):
            continue
        marks = ",".join("?" * len(ents))
        got = db.query(
            f"SELECT entity_id, (ts / 900) * 900 AS s, AVG(standby) AS w FROM readings "
            f"WHERE park_id=? AND ts>=? AND ts<=? AND standby IS NOT NULL AND status='OPERATING' "
            f"AND entity_id IN ({marks}) GROUP BY entity_id, s", (park_id, win["open_ts"], t, *ents))
        by = {}
        for r in got:
            by.setdefault(r["entity_id"], {})[r["s"]] = r["w"]
        Xs, Fs, Y0, keys = [], [], [], []
        pc = trained["pi"][park_id]
        d = today.toordinal()
        for e, series in by.items():
            s0 = max(series)
            if s0 < t - 1800:
                continue
            targets = [s0 + int(h) * 60 for h in H_STEPS if s0 + int(h) * 60 < win["close_ts"]]
            if not targets:
                continue
            y0 = float(series[s0])
            prev = [np.array([series.get(s0 - back * 60, np.nan)], np.float64) for back in (15, 30, 60)]
            code = trained["ei"][e]
            hrs = np.array([datetime.fromtimestamp(s, tz).hour for s in [s0] + targets], np.int64)
            n = len(hrs)
            rh = lags.features(np.full(n, code, np.int64), np.full(n, pc, np.int64), np.full(n, d, np.int64),
                               hrs, 1)[:, lag.FEATURES.index("o_rh28")]
            since0 = ctx.features(park_id, s0)[1][8]
            for j, s in enumerate(targets):
                wd, x = ctx.features(park_id, s)
                Xs.append([code, pc, wd, *x])
                Fs.append(_now_features(np.array([(s - s0) / 60.0]), np.array([y0]), rh[j + 1:j + 2], rh[0:1],
                                        prev, np.array([since0]))[0])
                Y0.append(y0)
                keys.append((e, s))
        if not Xs:
            continue
        X = np.hstack([np.array(Xs, np.float32), np.array(Fs, np.float32)])
        pred = np.maximum(np.array(Y0) + _predict(b, X), 0)
        db.executemany("INSERT OR REPLACE INTO forecasts VALUES(?,?,?,?)",
                       [(e, park_id, s, float(v)) for (e, s), v in zip(keys, pred.tolist())])
        total += len(keys)
    return total
