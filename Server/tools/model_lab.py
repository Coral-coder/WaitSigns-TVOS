"""Model lab: measures how far the wait model misses on the stored history, for several feature sets.

Run on a copy of parkwait.db (PARKWAIT_DATA). Prints one line per variant with the average miss
(mean absolute error, minutes) on the newest 14 days of history, which the model never sees in training,
plus the same-day miss when the reading from earlier that day is known.
"""
import json
import os
import sqlite3
import sys
import time
from datetime import date, timedelta

import numpy as np
import pandas as pd

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from parkwait_server.calendar_features import day_features  # noqa: E402

DATA = os.environ["PARKWAIT_DATA"]
OUT = os.environ.get("LAB_OUT", os.path.join(DATA, "lab.json"))
results = {}


def log(*a):
    print(*a, flush=True)


def load():
    c = sqlite3.connect(os.path.join(DATA, "parkwait.db"))
    q = lambda s, a=(): pd.read_sql_query(s, c, params=a)
    rows = q("SELECT r.entity_id AS e, r.park_id AS p, (r.ts / 900) * 900 AS s, AVG(r.standby) AS w, "
             "MIN(r.source) AS src FROM readings r JOIN entities e ON e.id = r.entity_id "
             "WHERE r.standby IS NOT NULL AND r.status = 'OPERATING' AND e.type = 'ATTRACTION' "
             "AND r.source = 'touringplans' GROUP BY r.entity_id, s")
    parks = q("SELECT id, name, tz FROM parks")
    hours = q("SELECT park_id, date, open_ts, close_ts FROM hours WHERE type='OPERATING'")
    weather = q("SELECT park_id, ts, temp, precip, precip_prob FROM weather")
    meta_cols = [r[1] for r in c.execute("PRAGMA table_info(day_meta)")]
    log("rows", len(rows), "parks", len(parks), "hours", len(hours), "weather", len(weather), "day_meta cols", meta_cols)
    return rows, parks, hours, weather


def metadata_hours(parks):
    """Historical park hours from TouringPlans' metadata.csv, when its columns carry them."""
    import requests
    url = "https://cdn.touringplans.com/datasets/metadata.csv"
    path = os.path.join(DATA, "metadata.csv")
    if not os.path.exists(path):
        r = requests.get(url, timeout=600)
        r.raise_for_status()
        open(path, "wb").write(r.content)
    m = pd.read_csv(path, low_memory=False)
    cols = list(m.columns)
    log("metadata columns:", len(cols))
    log(", ".join(cols))
    log("metadata sample:", json.dumps({k: str(v) for k, v in m.iloc[len(m) // 2].items()})[:4000])
    results["metadata_columns"] = cols
    names = {"MK": "Magic Kingdom", "EP": "EPCOT", "HS": "Hollywood Studios", "AK": "Animal Kingdom"}
    out = []
    dcol = next((x for x in cols if x.lower() == "date"), None)
    if not dcol:
        return pd.DataFrame(columns=["park_id", "date", "open_ts", "close_ts"])
    dates = pd.to_datetime(m[dcol], errors="coerce", format="mixed")
    for code, name in names.items():
        pid = parks[parks["name"].str.contains(name, case=False, na=False)]["id"]
        if pid.empty:
            continue
        pid = pid.iloc[0]
        oc = next((x for x in cols if x.upper() in (f"{code}OPEN", f"{code}OPENYEST") and "YEST" not in x.upper()), None)
        cc = next((x for x in cols if x.upper() == f"{code}CLOSE"), None)
        if not oc or not cc:
            log("no open/close columns for", code)
            continue
        for d, o, cl in zip(dates, m[oc], m[cc]):
            if pd.isna(d) or pd.isna(o) or pd.isna(cl):
                continue
            try:
                ot = pd.to_datetime(f"{d.date()} {o}", format="mixed")
                ct = pd.to_datetime(f"{d.date()} {cl}", format="mixed")
            except (ValueError, TypeError):
                continue
            if ct <= ot:
                ct += pd.Timedelta(days=1)
            ot = ot.tz_localize("America/New_York", ambiguous="NaT", nonexistent="NaT")
            ct = ct.tz_localize("America/New_York", ambiguous="NaT", nonexistent="NaT")
            if pd.isna(ot) or pd.isna(ct):
                continue
            out.append((pid, d.date().isoformat(), int(ot.timestamp()), int(ct.timestamp())))
    h = pd.DataFrame(out, columns=["park_id", "date", "open_ts", "close_ts"])
    log("historical hours from metadata:", len(h))
    return h


def build(rows, parks, hours, weather, use_hours=True, lags=True, drop_weather=False):
    df = rows.copy()
    tzs = dict(zip(parks["id"], parks["tz"].fillna("America/New_York")))
    local = pd.to_datetime(df["s"], unit="s", utc=True)
    df["local"] = local.dt.tz_convert("America/New_York")  # all history parks are in Orlando
    for pid, tz in tzs.items():
        if tz != "America/New_York" and (df["p"] == pid).any():
            raise SystemExit("lab assumes Orlando history")
    df["date"] = df["local"].dt.date
    df["day"] = (df["s"] // 86400).astype(np.int64)
    mins = df["local"].dt.hour * 60 + df["local"].dt.minute
    feats = {}
    for d in df["date"].unique():
        feats[d] = day_features(d)
    fd = pd.DataFrame.from_dict(feats, orient="index")
    for k in ("weekday", "doy_sin", "doy_cos", "holiday", "holiday_gap", "xmas", "year"):
        df[k] = df["date"].map(fd[k])
    df["tod_sin"] = np.sin(2 * np.pi * mins / 1440)
    df["tod_cos"] = np.cos(2 * np.pi * mins / 1440)
    df["weekend"] = (df["weekday"] >= 5).astype(float)
    if use_hours and len(hours):
        h = hours.copy()
        h["date"] = pd.to_datetime(h["date"]).dt.date
        df = df.merge(h.rename(columns={"park_id": "p"}), on=["p", "date"], how="left")
        df["since_open"] = (df["s"] - df["open_ts"]) / 3600.0 / 12
        df["to_close"] = (df["close_ts"] - df["s"]) / 3600.0 / 12
        df["length"] = (df["close_ts"] - df["open_ts"]) / 3600.0 / 16
        df["hk"] = df["open_ts"].notna().astype(float)
        df[["since_open", "to_close", "length"]] = df[["since_open", "to_close", "length"]].fillna(0.0)
        df = df.drop(columns=["open_ts", "close_ts"])
    else:
        df["since_open"] = df["to_close"] = df["length"] = df["hk"] = 0.0
    if not drop_weather:
        w = weather.rename(columns={"park_id": "p", "ts": "hts"})
        df["hts"] = df["s"] - df["s"] % 3600
        df = df.merge(w, on=["p", "hts"], how="left")
        df["wk"] = df["temp"].notna().astype(float)
        df["temp"] = (df["temp"] / 35.0).fillna(0.0)
        df["precip"] = (df["precip"].clip(upper=20) / 5.0).fillna(0.0)
        df["precip_prob"] = (df["precip_prob"] / 100.0).fillna(0.0)
        df = df.drop(columns=["hts"])
    else:
        df["temp"] = df["precip"] = df["precip_prob"] = df["wk"] = 0.0
    if lags:
        df = add_lags(df)
    return df


LAG = 14  # forecasts reach 14 days ahead, so every lag uses only days at least 14 before


def _rolled(daily, key, window, shift, name):
    """daily: frame with key columns + day + v. Returns key+day+name with a rolling mean over `window` days,
    shifted `shift` days so a row on day d sees only days up to d - shift."""
    out = []
    for k, g in daily.groupby(key):
        g = g.set_index("day")["v"]
        full = g.reindex(range(g.index.min(), g.index.max() + shift + 1))
        r = full.rolling(window, min_periods=max(1, window // 5)).mean().shift(shift)
        f = r.reset_index()
        f.columns = ["day", name]
        if isinstance(k, tuple):
            for col, val in zip(key, k):
                f[col] = val
        else:
            f[key[0] if isinstance(key, list) else key] = k
        out.append(f)
    return pd.concat(out, ignore_index=True)


def add_lags(df):
    df["hour"] = df["local"].dt.hour
    ride_day = df.groupby(["e", "day"], as_index=False)["w"].mean().rename(columns={"w": "v"})
    ride_hour = df.groupby(["e", "hour", "day"], as_index=False)["w"].mean().rename(columns={"w": "v"})
    park_day = df.groupby(["p", "day"], as_index=False)["w"].mean().rename(columns={"w": "v"})
    df = df.merge(_rolled(ride_day, ["e"], 28, LAG, "lag_ride28"), on=["e", "day"], how="left")
    df = df.merge(_rolled(ride_day, ["e"], 7, LAG, "lag_ride7"), on=["e", "day"], how="left")
    df = df.merge(_rolled(ride_hour, ["e", "hour"], 28, LAG, "lag_rh28"), on=["e", "hour", "day"], how="left")
    df = df.merge(_rolled(park_day, ["p"], 28, LAG, "lag_park28"), on=["p", "day"], how="left")
    # Same weeks a year earlier (days d-371 to d-357), seen from day d.
    df = df.merge(_rolled(ride_day, ["e"], 15, 357, "lag_ride_ly"), on=["e", "day"], how="left")
    df = df.merge(_rolled(park_day, ["p"], 15, 357, "lag_park_ly"), on=["p", "day"], how="left")
    df["lag_rh_ratio"] = df["lag_rh28"] / df["lag_ride28"]
    return df


BASE = ["tod_sin", "tod_cos", "doy_sin", "doy_cos", "holiday", "holiday_gap", "xmas", "year",
        "since_open", "to_close", "length", "hk", "temp", "precip", "precip_prob", "wk", "weekend"]
LAGS = ["lag_ride28", "lag_ride7", "lag_rh28", "lag_park28", "lag_ride_ly", "lag_park_ly", "lag_rh_ratio"]


def holdout(S, days=14):
    day = S // 86400
    counts = np.bincount(day - day.min())
    present = np.nonzero(counts >= 50)[0] + day.min()
    return np.isin(day, present[-days:]), present


def mats(df, cols):
    X = np.empty((len(df), 3 + len(cols)), np.float32)
    ents = {e: i for i, e in enumerate(sorted(df["e"].unique()))}
    parks = {p: i for i, p in enumerate(sorted(df["p"].unique()))}
    X[:, 0] = df["e"].map(ents).values
    X[:, 1] = df["p"].map(parks).values
    X[:, 2] = df["weekday"].values
    for i, c in enumerate(cols):
        X[:, 3 + i] = df[c].astype(float).values
    return X, df["w"].values.astype(np.float32)


def fit(df, cols, hold, params, rounds=3000, minutes=12.0, log_target=False):
    import lightgbm as lgb
    X, Y = mats(df, cols)
    yt = np.log1p(Y) if log_target else Y
    dtr = lgb.Dataset(X[~hold], yt[~hold], categorical_feature=[0, 1, 2], free_raw_data=False)
    dva = lgb.Dataset(X[hold], yt[hold], categorical_feature=[0, 1, 2], reference=dtr)
    deadline = time.time() + minutes * 60

    def stop(env):
        if time.time() > deadline:
            raise lgb.callback.EarlyStopException(env.iteration, env.evaluation_result_list)

    p = {"verbose": -1, "max_bin": 255, "bagging_freq": 1, **params}
    b = lgb.train(p, dtr, num_boost_round=rounds, valid_sets=[dva],
                  callbacks=[stop, lgb.early_stopping(100, verbose=False)])
    pred = b.predict(X[hold], num_iteration=b.best_iteration or None)
    if log_target:
        pred = np.expm1(pred)
    pred = np.maximum(pred, 0)
    return b, pred, X


def mae(a, b):
    return float(np.mean(np.abs(a - b)))


def report(name, df, hold, pred, extra=None):
    y = df["w"].values[hold]
    m = mae(pred, y)
    per = (pd.DataFrame({"e": df["e"].values[hold], "err": np.abs(pred - y), "y": y})
           .groupby("e").agg(miss=("err", "mean"), avg=("y", "mean"), n=("y", "size")).round(1))
    results[name] = {"miss": round(m, 2), "rows": int(hold.sum()), **(extra or {}),
                     "per_ride": per.reset_index().to_dict("records")}
    log(f"VARIANT {name}: miss {m:.2f} min on {hold.sum()} rows {extra or ''}")
    return m


def same_day(df, hold, pred_all, name):
    """Same-day: the forecast corrected by how far today's readings so far ran above or below it.
    Error by how far ahead, with the reading at the start time known."""
    d = pd.DataFrame({"e": df["e"].values, "s": df["s"].values, "day": df["day"].values,
                      "y": df["w"].values, "f": pred_all, "h": hold})
    d = d[d["h"]]
    key = d.set_index(["e", "s"])
    out = {}
    fits = {}
    for h in (15, 30, 60, 120, 180, 240):
        prev = key.reindex(list(zip(d["e"], d["s"] - h * 60)))
        ok = prev["y"].notna().values
        y, f = d["y"].values[ok], d["f"].values[ok]
        y0, f0 = prev["y"].values[ok], prev["f"].values[ok]
        persist = mae(y0, y)
        # Fixed blend weights; chosen on the first half of the window, measured on the second half.
        first = d["day"].values[ok] < np.median(d["day"].values[ok])
        best = None
        for a in np.linspace(0, 1, 21):
            m = mae(f[first] + a * (y0[first] - f0[first]), y[first])
            if best is None or m < best[0]:
                best = (m, a)
        a = best[1]
        corr = f + a * (y0 - f0)
        out[h] = {"persistence": round(persist, 2), "forecast_only": round(mae(f, y), 2),
                  "corrected": round(mae(corr[~first], y[~first]), 2), "weight": round(float(a), 2),
                  "pairs": int(ok.sum())}
        fits[h] = float(a)
    results[name] = out
    log(f"SAMEDAY {name}: {json.dumps(out)}")
    return fits


def main():
    t0 = time.time()
    rows, parks, hours, weather = load()
    try:
        mh = metadata_hours(parks)
    except Exception as e:  # noqa: BLE001
        log("metadata hours failed:", e)
        mh = pd.DataFrame(columns=["park_id", "date", "open_ts", "close_ts"])
    allh = pd.concat([mh, hours], ignore_index=True).drop_duplicates(["park_id", "date"], keep="last")

    huber = {"objective": "huber", "alpha": 10.0, "learning_rate": 0.05, "num_leaves": 255,
             "min_data_in_leaf": 50, "feature_fraction": 0.9, "bagging_fraction": 0.8}
    l1 = {**huber, "objective": "l1"}
    tuned = {"objective": "l1", "learning_rate": 0.03, "num_leaves": 511, "min_data_in_leaf": 100,
             "feature_fraction": 0.8, "bagging_fraction": 0.8, "lambda_l2": 1.0, "cat_smooth": 10}

    df = build(rows, parks, allh, weather, use_hours=True, lags=True)
    hold, present = holdout(df["s"].values)
    log("holdout days", date.fromtimestamp(int(present[-14]) * 86400), "to",
        date.fromtimestamp(int(present[-1]) * 86400), "rows", hold.sum(), "of", len(df))
    results["holdout"] = {"from": str(date.fromtimestamp(int(present[-14]) * 86400)),
                          "to": str(date.fromtimestamp(int(present[-1]) * 86400)), "rows": int(hold.sum())}

    # A: today's server model (no historical hours, no lags, huber).
    dfa = df.copy()
    dfa[["since_open", "to_close", "length", "hk"]] = 0.0
    _, p, _ = fit(dfa, BASE, hold, huber)
    report("A_current", df, hold, p)
    _, p, _ = fit(dfa, BASE, hold, l1)
    report("B_current_l1", df, hold, p)
    _, p, _ = fit(df, BASE, hold, l1)
    report("C_hours_l1", df, hold, p)
    _, p, _ = fit(dfa, BASE + LAGS, hold, l1)
    report("D_lags_l1", df, hold, p)
    b, p, X = fit(df, BASE + LAGS, hold, tuned, minutes=20)
    report("E_hours_lags_tuned", df, hold, p)
    pred_all = np.maximum(b.predict(X, num_iteration=b.best_iteration or None), 0)
    same_day(df, hold, pred_all, "SAMEDAY_E")
    _, p, _ = fit(df, BASE + LAGS, hold, {**tuned, "objective": "huber", "alpha": 5.0}, minutes=20, log_target=False)
    report("F_hours_lags_huber5", df, hold, p)
    _, p, _ = fit(df, BASE + LAGS, hold, {**tuned, "objective": "l2"}, minutes=20, log_target=True)
    report("G_hours_lags_log", df, hold, p)

    # Other 14-day windows, so one hard fortnight doesn't decide it.
    days = present
    windows = []
    for frac in (0.55, 0.7, 0.85):
        end = days[int(len(days) * frac)]
        windows.append(end)
    roll = {}
    for end in windows:
        sub = df[df["day"] <= end].reset_index(drop=True)
        h2, pr2 = holdout(sub["s"].values)
        suba = sub.copy()
        suba[["since_open", "to_close", "length", "hk"]] = 0.0
        _, pa, _ = fit(suba, BASE, h2, huber, minutes=8)
        _, pe, _ = fit(sub, BASE + LAGS, h2, tuned, minutes=10)
        y = sub["w"].values[h2]
        roll[str(date.fromtimestamp(int(end) * 86400))] = {"current": round(mae(pa, y), 2), "new": round(mae(pe, y), 2),
                                                          "avg_wait": round(float(y.mean()), 1)}
        log("WINDOW ending", date.fromtimestamp(int(end) * 86400), roll[str(date.fromtimestamp(int(end) * 86400))])
    results["windows"] = roll
    results["minutes"] = round((time.time() - t0) / 60, 1)
    json.dump(results, open(OUT, "w"), indent=1, default=str)
    log("LAB DONE", results["minutes"], "min")


if __name__ == "__main__":
    main()
