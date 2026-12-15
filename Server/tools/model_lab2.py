"""Model lab, round 2: forecasts made from the newest data the server has on the night before
(lags counted back from the forecast night, how many days ahead as a feature), and a same-day model
that uses the readings so far today.

Every number is the average miss in minutes on the newest 14 days of history, which no model trains on.
"""
import json
import time
from datetime import date

import numpy as np
import pandas as pd

import model_lab as L
from model_lab import BASE, holdout, log, mae

results = {}
OUT = L.OUT.replace("lab.json", "lab2.json")


def _full(g, extra=0):
    s = g.set_index("day")["v"]
    return s.reindex(range(s.index.min(), s.index.max() + extra + 1))


def _per_group(daily, key, make):
    """make(full daily series) -> DataFrame indexed by day. Returns key + day + columns."""
    out = []
    for k, g in daily.groupby(key):
        f = make(_full(g, 40))
        f.index.name = "day"
        f = f.reset_index()
        k = k if isinstance(k, tuple) else (k,)
        for col, val in zip(key, k):
            f[col] = val
        out.append(f)
    return pd.concat(out, ignore_index=True)


def tables(df):
    """Per-day summaries the server would have on any night, plus same-weekday and last-year means."""
    df["hour"] = df["local"].dt.hour
    ride = df.groupby(["e", "day"], as_index=False)["w"].mean().rename(columns={"w": "v"})
    rh = df.groupby(["e", "hour", "day"], as_index=False)["w"].mean().rename(columns={"w": "v"})
    park = df.groupby(["p", "day"], as_index=False)["w"].mean().rename(columns={"w": "v"})

    def roll(s, ws, pre):
        return pd.DataFrame({f"{pre}{w}": s.rolling(w, min_periods=max(1, w // 5)).mean() for w in ws})

    T = {
        # Known on the forecast night (origin day o, inclusive): merged on day == o.
        "ride_o": _per_group(ride, ["e"], lambda s: roll(s, (1, 3, 7, 28), "o_ride")),
        "rh_o": _per_group(rh, ["e", "hour"], lambda s: roll(s, (1, 7, 28), "o_rh")),
        "park_o": _per_group(park, ["p"], lambda s: roll(s, (1, 7, 28), "o_park")),
    }

    # Indexed by the target day: same weekday, the 4 most recent at least 7 or 14 days back.
    def dow(s):
        a = {}
        for start, name in ((1, "dow_a"), (2, "dow_b")):
            parts = pd.concat([s.shift(7 * m) for m in range(start, start + 4)], axis=1)
            a[name] = parts.mean(axis=1)
        return pd.DataFrame(a)

    T["rh_dow"] = _per_group(rh, ["e", "hour"], dow)
    T["ride_ly"] = _per_group(ride, ["e"], lambda s: pd.DataFrame(
        {"ly_ride": s.rolling(15, min_periods=3).mean().shift(357)}))
    T["rh_ly"] = _per_group(rh, ["e", "hour"], lambda s: pd.DataFrame(
        {"ly_rh": s.rolling(15, min_periods=3).mean().shift(357)}))
    return T


def with_origin(df, T, k):
    """Features for forecasts made k days before each row's day (k: array, 1..14)."""
    d = df[["e", "p", "hour", "day"]].copy()
    d["k"] = k
    d["o"] = d["day"] - d["k"]
    d = d.merge(T["ride_o"].rename(columns={"day": "o"}), on=["e", "o"], how="left")
    d = d.merge(T["rh_o"].rename(columns={"day": "o"}), on=["e", "hour", "o"], how="left")
    d = d.merge(T["park_o"].rename(columns={"day": "o"}), on=["p", "o"], how="left")
    d = d.merge(T["rh_dow"], on=["e", "hour", "day"], how="left")
    d["dow"] = np.where(d["k"] <= 7, d["dow_a"], d["dow_b"])
    d = d.merge(T["ride_ly"], on=["e", "day"], how="left")
    d = d.merge(T["rh_ly"], on=["e", "hour", "day"], how="left")
    d["rh_ratio"] = d["o_rh28"] / d["o_ride28"]
    return d[FEAT_O].reset_index(drop=True)


FEAT_O = ["k", "o_ride1", "o_ride3", "o_ride7", "o_ride28", "o_rh1", "o_rh7", "o_rh28", "o_park1", "o_park7",
          "o_park28", "dow", "ly_ride", "ly_rh", "rh_ratio"]


def X_of(df, base, extra, ents, parks):
    X = np.empty((len(df), 3 + len(BASE) + extra.shape[1]), np.float32)
    X[:, 0] = df["e"].map(ents).values
    X[:, 1] = df["p"].map(parks).values
    X[:, 2] = df["weekday"].values
    X[:, 3:3 + len(BASE)] = base
    X[:, 3 + len(BASE):] = extra.values.astype(np.float32)
    return X


def train(X, Y, hold, params, minutes):
    import lightgbm as lgb
    dtr = lgb.Dataset(X[~hold], Y[~hold], categorical_feature=[0, 1, 2], free_raw_data=False)
    dva = lgb.Dataset(X[hold], Y[hold], categorical_feature=[0, 1, 2], reference=dtr)
    deadline = time.time() + minutes * 60

    def stop(env):
        if time.time() > deadline:
            raise lgb.callback.EarlyStopException(env.iteration, env.evaluation_result_list)

    p = {"verbose": -1, "max_bin": 255, "bagging_freq": 1, **params}
    return lgb.train(p, dtr, num_boost_round=4000, valid_sets=[dva],
                     callbacks=[stop, lgb.early_stopping(100, verbose=False)])


def nowcast(df, hold, ents, parks, base, params):
    """Wait at time t + h from the reading at t (and the hour before), the ride's usual rise between
    those two times of day, and the calendar. One random h per row for training."""
    rng = np.random.default_rng(3)
    H = np.array([15, 30, 45, 60, 90, 120, 180, 240, 300, 360])
    key = pd.Series(np.arange(len(df)), index=pd.MultiIndex.from_arrays([df["e"].values, df["s"].values]))

    def at(offset_s):
        idx = key.reindex(pd.MultiIndex.from_arrays([df["e"].values, df["s"].values - offset_s]))
        return idx.values  # NaN where missing

    y = df["w"].values.astype(np.float32)
    rh28 = df["o_rh28_k1"].values  # ride's usual for this hour, as of the night before

    def feats(h):
        i0 = at(h * 60)
        ok = ~np.isnan(i0)
        i0 = np.where(ok, i0, 0).astype(np.int64)
        same_day = df["day"].values[i0] == df["day"].values
        ok &= same_day
        cols = {"h": np.full(len(df), h, np.float32) if np.isscalar(h) else h.astype(np.float32),
                "y0": y[i0], "base_t": rh28, "base_0": rh28[i0]}
        for back in (15, 30, 60):
            ib = at(h * 60 + back * 60)
            okb = ~np.isnan(ib)
            ib = np.where(okb, ib, 0).astype(np.int64)
            cols[f"d{back}"] = np.where(okb & (df["day"].values[ib] == df["day"].values), y[i0] - y[ib], np.nan)
        cols["rise"] = cols["base_t"] - cols["base_0"]
        cols["y0_vs_base"] = cols["y0"] - cols["base_0"]
        cols["since_open0"] = df["since_open"].values[i0]
        return pd.DataFrame(cols), ok

    # Training: one random h per row (h as an array, per row offsets).
    hs = rng.choice(H, len(df))
    parts, oks = [], []
    for h in H:
        sel = hs == h
        f, ok = feats(h)
        parts.append((sel, f, ok))
    cols = list(parts[0][1].columns)
    A = np.full((len(df), len(cols)), np.nan, np.float64)
    okall = np.zeros(len(df), bool)
    for sel, f, ok in parts:
        A[sel] = f.values[sel]
        okall |= sel & ok
    F = pd.DataFrame(A, columns=cols)
    X = X_of(df, base, F, ents, parks)
    tr = okall & ~hold
    import lightgbm as lgb
    dtr = lgb.Dataset(X[tr], y[tr] - F["y0"].values[tr].astype(np.float32), categorical_feature=[0, 1, 2],
                      free_raw_data=False)
    b = lgb.train({"verbose": -1, "bagging_freq": 1, **params}, dtr, num_boost_round=1500)
    out = {}
    for h in H:
        f, ok = feats(h)
        m = ok & hold
        Xh = X_of(df[m], base[m], f[m], ents, parks)
        p = np.maximum(f["y0"].values[m] + b.predict(Xh), 0)
        out[int(h)] = {"nowcast": round(mae(p, y[m]), 2), "persistence": round(mae(f["y0"].values[m], y[m]), 2),
                       "pairs": int(m.sum())}
    return out


def main():
    t0 = time.time()
    rows, parks_df, hours, weather = L.load()
    try:
        mh = L.metadata_hours(parks_df)
    except Exception as e:  # noqa: BLE001
        log("metadata hours failed:", e)
        mh = pd.DataFrame(columns=["park_id", "date", "open_ts", "close_ts"])
    allh = pd.concat([mh, hours], ignore_index=True).drop_duplicates(["park_id", "date"], keep="last")
    df = L.build(rows, parks_df, allh, weather, use_hours=True, lags=False)
    df = df.sort_values(["e", "s"]).reset_index(drop=True)
    hold, present = holdout(df["s"].values)
    results["holdout"] = {"from": str(date.fromtimestamp(int(present[-14]) * 86400)),
                          "to": str(date.fromtimestamp(int(present[-1]) * 86400)), "rows": int(hold.sum()),
                          "avg_wait": round(float(df["w"].values[hold].mean()), 1)}
    log("holdout", results["holdout"])
    T = tables(df)
    ents = {e: i for i, e in enumerate(sorted(df["e"].unique()))}
    parks = {p: i for i, p in enumerate(sorted(df["p"].unique()))}
    base = df[BASE].values.astype(np.float32)
    Y = df["w"].values.astype(np.float32)

    tuned = {"objective": "l1", "learning_rate": 0.03, "num_leaves": 511, "min_data_in_leaf": 100,
             "feature_fraction": 0.8, "bagging_fraction": 0.8, "lambda_l2": 1.0, "cat_smooth": 10}

    rng = np.random.default_rng(11)
    k_train = rng.integers(1, 15, len(df))
    Xtr = X_of(df, base, with_origin(df, T, k_train), ents, parks)
    b = train(Xtr, Y, hold, tuned, 25)
    by_k = {}
    for k in (1, 2, 3, 7, 10, 14):
        Xk = X_of(df, base, with_origin(df, T, np.full(len(df), k)), ents, parks)
        p = np.maximum(b.predict(Xk[hold], num_iteration=b.best_iteration or None), 0)
        by_k[k] = round(mae(p, Y[hold]), 2)
        log(f"ORIGIN days_ahead={k}: miss {by_k[k]}")
    results["origin_by_days_ahead"] = by_k
    results["origin_avg_1_to_14"] = round(float(np.mean([v for v in by_k.values()])), 2)

    # Per-ride error at 1 day ahead.
    X1 = X_of(df, base, with_origin(df, T, np.ones(len(df), int)), ents, parks)
    p1 = np.maximum(b.predict(X1[hold], num_iteration=b.best_iteration or None), 0)
    per = (pd.DataFrame({"e": df["e"].values[hold], "err": np.abs(p1 - Y[hold]), "y": Y[hold]})
           .groupby("e").agg(miss=("err", "mean"), avg=("y", "mean")).round(1))
    results["per_ride_1day"] = per.reset_index().to_dict("records")
    imp = dict(zip(["ride", "park", "weekday"] + BASE + FEAT_O, b.feature_importance("gain").round(0).tolist()))
    results["importance"] = imp
    log("importance", json.dumps(imp))

    # Same-day model.
    df["o_rh28_k1"] = with_origin(df, T, np.ones(len(df), int))["o_rh28"].values
    nparams = {"objective": "l1", "learning_rate": 0.05, "num_leaves": 255, "min_data_in_leaf": 100,
               "feature_fraction": 0.9, "bagging_fraction": 0.8}
    nc = nowcast(df, hold, ents, parks, base, nparams)
    results["nowcast"] = nc
    log("NOWCAST", json.dumps(nc))
    results["minutes"] = round((time.time() - t0) / 60, 1)
    json.dump(results, open(OUT, "w"), indent=1, default=str)
    log("LAB2 DONE", results["minutes"], "min")


if __name__ == "__main__":
    main()
