"""Gradient-boosted trees (LightGBM) on the same features as the neural network.

Uses the GPU when this LightGBM build has GPU support, otherwise the CPU. Results are estimates.
"""
import time
from datetime import datetime, timedelta

import numpy as np

from .model import Context, MIN_ROWS_PER_RIDE, NUM, _training_rows
from .util import now


def _device_params():
    import lightgbm as lgb
    probe = lgb.Dataset(np.random.rand(200, 3), label=np.random.rand(200), free_raw_data=False)
    for dev in ("cuda", "gpu"):
        try:
            lgb.train({"device_type": dev, "verbose": -1, "num_iterations": 1}, probe)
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


def train(db, max_minutes=20.0, rows=None, ctx=None):
    import lightgbm as lgb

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
    X, Y, S = _matrix(ctx, rows, ei, pi_)
    cut = S.max() - 14 * 86400
    hold = S > cut
    if hold.sum() < 500 or (~hold).sum() < 1000:
        hold = np.zeros(len(rows), bool)
    dev_params, dev_name = _device_params()
    params = {"objective": "huber", "alpha": 10.0, "learning_rate": 0.05, "num_leaves": 255,
              "min_data_in_leaf": 50, "feature_fraction": 0.9, "bagging_fraction": 0.8, "bagging_freq": 1,
              "max_bin": 255, "verbose": -1, **dev_params}
    cats = [0, 1, 2]
    dtrain = lgb.Dataset(X[~hold], Y[~hold], categorical_feature=cats, free_raw_data=False)
    valid = [lgb.Dataset(X[hold], Y[hold], categorical_feature=cats, reference=dtrain)] if hold.any() else []
    left = max(60.0, max_minutes * 60 - (time.time() - t0))
    deadline = time.time() + left
    def stop(env):
        if time.time() > deadline:
            raise lgb.callback.EarlyStopException(env.iteration, env.evaluation_result_list)

    callbacks = [stop]
    if valid:
        callbacks.append(lgb.early_stopping(50, verbose=False))
    booster = lgb.train(params, dtrain, num_boost_round=3000, valid_sets=valid, callbacks=callbacks)
    mae = None
    if hold.any():
        pred = booster.predict(X[hold], num_iteration=booster.best_iteration or None)
        mae = float(np.mean(np.abs(pred - Y[hold])))
    db.execute("INSERT INTO model_runs VALUES(?,?,?,?,?,?,?)",
               (now(), dev_name, int((~hold).sum()), int(booster.current_iteration()), mae, int(hold.sum()),
                f"{len(ents)} rides, {len(parks)} parks, trees"))
    return {"kind": "lightgbm", "booster": booster, "ents": ents, "parks": parks, "ei": ei, "pi": pi_,
            "ctx": ctx, "mae": mae, "device": dev_name}


def forecast(db, trained, days=14):
    if not trained:
        return 0
    ctx, booster = trained["ctx"], trained["booster"]
    db.execute("DELETE FROM forecasts")
    total, skipped = 0, []
    ent_park = {e["id"]: e["park_id"] for e in db.query("SELECT id, park_id FROM entities")}
    for park_id in trained["parks"]:
        ents = [e for e in trained["ents"] if ent_park.get(e) == park_id]
        today = datetime.now(ctx.tz(park_id)).date()
        for k in range(days):
            d = today + timedelta(days=k)
            win = ctx.hours.get((park_id, d.isoformat()))
            if not win:
                skipped.append(f"{ctx.parks.get(park_id, {}).get('name', park_id)} {d.isoformat()}")
                continue
            slots = list(range(win[0] - win[0] % 900, win[1], 900))
            if k == 0:
                slots = [s for s in slots if s >= now() - 900]
            if not slots or not ents:
                continue
            feats = [ctx.features(park_id, s) for s in slots]
            base = np.array([[0, trained["pi"][park_id], f[0], *f[1]] for f in feats], np.float32)
            rows = []
            for e in ents:
                m = base.copy()
                m[:, 0] = trained["ei"][e]
                pred = booster.predict(m, num_iteration=booster.best_iteration or None)
                rows.extend((e, park_id, s, float(max(0.0, v))) for s, v in zip(slots, pred))
            db.executemany("INSERT OR REPLACE INTO forecasts VALUES(?,?,?,?)", rows)
            total += len(rows)
    if skipped:
        db.note("forecast", "No published hours, so no forecast for: " + ", ".join(skipped[:40]))
    return total
