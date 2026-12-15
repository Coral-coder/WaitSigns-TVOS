"""Model lab, round 3: the ride-by-ride short-range model.

Reads TouringPlans' ride files directly (posted waits, with -999 = ride closed), metadata.csv (park hours and
parade, fireworks and nighttime show times), hourly weather from the lab database, and monthly or weekly
economic series from FRED. Builds a 10-minute grid per ride per park day and measures, on the newest
history no model trains on (2021-07-01 on):

  * waits 10 to 60 minutes ahead (miss in minutes vs. "it stays as it is")
  * "about to drop" calls: how often a predicted drop is real, how many real drops are called
  * "come back in N minutes": minutes saved vs. riding now
  * "breakdown likely in the next 30 minutes": hit rate and false alarms
  * spillover: what a ride going down does to the other rides in the park
  * rain onset, and parade / fireworks / show endings, on nearby waits
  * which signal groups help (weather ahead, nearby closures, shows, economy) by leaving each out

Every number goes to lab3.json.
"""
import io
import json
import os
import re
import sqlite3
import sys
import time

import numpy as np
import pandas as pd
import requests

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from parkwait_server.calendar_features import day_features  # noqa: E402
from parkwait_server.sources.touringplans import RIDES  # noqa: E402

DATA = os.environ["PARKWAIT_DATA"]
OUT = os.path.join(DATA, "lab3.json")
BASE = "https://cdn.touringplans.com/datasets/"
SPLIT = pd.Timestamp("2021-07-01")
STEP = 10  # minutes per grid slot
HORIZONS = (10, 20, 30, 45, 60)
R = {}
T0 = time.time()

# Rough ride styles, for "same kind of ride" spillover.
STYLE = {
    "7_dwarfs_train.csv": "coaster", "rock_n_rollercoaster.csv": "coaster", "slinky_dog.csv": "coaster",
    "expedition_everest.csv": "coaster", "splash_mountain.csv": "water", "pirates_of_caribbean.csv": "boat",
    "navi_river.csv": "boat", "flight_of_passage.csv": "simulator", "soarin.csv": "simulator",
    "dinosaur.csv": "dark", "spaceship_earth.csv": "dark", "toy_story_mania.csv": "dark",
    "alien_saucers.csv": "spinner", "kilimanjaro_safaris.csv": "safari",
}
PARK_CODE = {"Magic Kingdom": "MK", "EPCOT": "EP", "Hollywood Studios": "HS", "Animal Kingdom": "AK"}


def log(*a):
    print(f"[{time.time() - T0:7.0f}s]", *a, flush=True)


def save():
    with open(OUT, "w") as f:
        json.dump(R, f, indent=1, default=float)


def fetch(name):
    path = os.path.join(DATA, name)
    if not os.path.exists(path):
        r = requests.get(BASE + name, timeout=900)
        r.raise_for_status()
        open(path, "wb").write(r.content)
    return path


# ---------------------------------------------------------------- data

def load_meta():
    m = pd.read_csv(fetch("metadata.csv"), low_memory=False)
    cols = list(m.columns)
    R["metadata_columns"] = cols
    dcol = next(c for c in cols if c.lower() == "date")
    m["day"] = pd.to_datetime(m[dcol], errors="coerce", format="mixed").dt.normalize()
    m = m.dropna(subset=["day"]).drop_duplicates("day").set_index("day")
    return m


def _clock(day, v):
    if pd.isna(v) or str(v).strip() in ("", "0", "nan"):
        return pd.NaT
    s = str(v).strip()
    try:
        t = pd.to_datetime(f"{day.date()} {s}", format="mixed")
    except (ValueError, TypeError):
        return pd.NaT
    if t.hour < 5:  # after midnight belongs to the same park day
        t += pd.Timedelta(days=1)
    return t


def park_hours(meta):
    out = {}
    for park, code in PARK_CODE.items():
        oc = next((c for c in meta.columns if c.upper() == f"{code}OPEN"), None)
        cc = next((c for c in meta.columns if c.upper() == f"{code}CLOSE"), None)
        if not oc or not cc:
            log("no hours for", park)
            continue
        rows = []
        for d, o, c in zip(meta.index, meta[oc], meta[cc]):
            ot, ct = _clock(d, o), _clock(d, c)
            if pd.isna(ot) or pd.isna(ct):
                continue
            if ct <= ot:
                ct += pd.Timedelta(days=1)
            rows.append((d, ot, ct))
        out[park] = pd.DataFrame(rows, columns=["day", "open", "close"]).set_index("day")
    return out


# Show columns in metadata: <park><kind><D|N?><T?><n>, e.g. MKPRDDT1 (day parade), MKFIRET1 (fireworks),
# HSSHWNT1 (nighttime show). Lengths are typical run times, used only to place the "let-out" moment.
SHOW_RE = re.compile(r"^(MK|EP|HS|AK)(PRDD|PRDN|FIRE|SHWN|SHWD)\w*?(\d)$", re.I)
SHOW_LEN = {"PRDD": 15, "PRDN": 20, "FIRE": 18, "SHWN": 30, "SHWD": 25}  # minutes at the viewing spot


def shows(meta):
    found = [(c, m.group(1).upper(), m.group(2).upper()) for c in meta.columns if (m := SHOW_RE.match(c))]
    R["show_columns"] = [c for c, _, _ in found]
    out = []
    for col, code, kind in found:
        park = next(p for p, k in PARK_CODE.items() if k == code)
        for d, v in meta[col].items():
            t = _clock(d, v)
            if pd.isna(t):
                continue
            out.append((park, d, kind, t, t + pd.Timedelta(minutes=SHOW_LEN[kind])))
    s = pd.DataFrame(out, columns=["park", "day", "kind", "start", "end"])
    R["show_rows"] = {k: int(v) for k, v in s.groupby("kind").size().items()}
    log("shows", R["show_rows"])
    return s


def load_ride(fname):
    p = pd.read_csv(fetch(fname), low_memory=False)
    tcol = next(c for c in ("datetime", "wait_datetime") if c in p.columns)
    pcol = next((c for c in ("SPOSTMIN", "spostmin", "wait_minutes_posted") if c in p.columns), None)
    p = p[[tcol, pcol]].dropna()
    p.columns = ["t", "w"]
    p["t"] = pd.to_datetime(p["t"], errors="coerce", format="mixed")
    p = p.dropna(subset=["t"])
    p["w"] = p["w"].astype(float)
    return p


def grid(fname, hours):
    """10-minute slots inside park hours: posted wait (carried at most 30 min), closed flag."""
    ride, park = RIDES[fname]
    p = load_ride(fname)
    p["slot"] = p["t"].dt.floor(f"{STEP}min")
    g = p.groupby("slot")["w"].agg(lambda x: -999.0 if (x <= -900).mean() > 0.5 else x[x >= 0].mean())
    h = hours.get(park)
    if h is None:
        return None
    frames = []
    for d, row in h.iterrows():
        if d < pd.Timestamp("2015-01-01"):
            continue
        idx = pd.date_range(row["open"].floor(f"{STEP}min"), row["close"], freq=f"{STEP}min", inclusive="left")
        frames.append(pd.DataFrame({"t": idx, "day": d}))
    if not frames:
        return None
    G = pd.concat(frames, ignore_index=True)
    G = G.merge(g.rename("raw").reset_index().rename(columns={"slot": "t"}), on="t", how="left")
    # keep only days the ride has readings on
    seen = G.groupby("day")["raw"].transform("count")
    G = G[seen >= 6].copy()
    G["closed_raw"] = (G["raw"] <= -900).astype(float).where(G["raw"].notna())
    G["w_raw"] = G["raw"].where(G["raw"] >= 0)
    G["w"] = G.groupby("day")["w_raw"].transform(lambda s: s.ffill(limit=3))
    G["closed"] = G.groupby("day")["closed_raw"].transform(lambda s: s.ffill(limit=3)).fillna(0.0)
    G.loc[G["closed"] > 0, "w"] = np.nan
    G["ride"] = fname
    G["park"] = park
    G["style"] = STYLE.get(fname, "other")
    G["open_t"] = G["day"].map(h["open"])
    G["close_t"] = G["day"].map(h["close"])
    return G[["t", "day", "ride", "park", "style", "w", "closed", "open_t", "close_t"]]


def weather(parks_by_name):
    path = os.path.join(DATA, "parkwait.db")
    c = sqlite3.connect(path)
    pk = pd.read_sql_query("SELECT id, name FROM parks", c)
    cols = [r[1] for r in c.execute("PRAGMA table_info(weather)")]
    sel = ", ".join(x for x in ("park_id", "ts", "temp", "precip", "precip_prob", "code") if x in cols)
    w = pd.read_sql_query(f"SELECT {sel} FROM weather", c)
    out = []
    for park in parks_by_name:
        ids = pk[pk["name"].str.contains(park, case=False, na=False)]["id"]
        if ids.empty:
            continue
        x = w[w["park_id"] == ids.iloc[0]].copy()
        x["t"] = pd.to_datetime(x["ts"], unit="s", utc=True).dt.tz_convert("America/New_York").dt.tz_localize(None)
        x["park"] = park
        out.append(x.drop(columns=["park_id", "ts"]))
    W = pd.concat(out, ignore_index=True).sort_values("t").drop_duplicates(["park", "t"])
    log("weather rows", len(W), "cols", list(W.columns))
    return W


def fred():
    """Monthly or weekly series, each lagged so only numbers published before the day are used."""
    series = {"UMCSENT": 45, "UNRATE": 40, "GASREGW": 7, "PSAVERT": 60}
    out = {}
    got = {}
    for sid, lag in series.items():
        try:
            r = requests.get(f"https://fred.stlouisfed.org/graph/fredgraph.csv?id={sid}", timeout=60)
            r.raise_for_status()
            s = pd.read_csv(io.StringIO(r.text))
            s.columns = ["d", "v"]
            s["d"] = pd.to_datetime(s["d"]) + pd.Timedelta(days=lag)
            s["v"] = pd.to_numeric(s["v"], errors="coerce")
            out[sid] = s.dropna().set_index("d")["v"]
            got[sid] = f"{len(s)} rows, used {lag} days after the period starts"
        except Exception as e:  # noqa: BLE001
            got[sid] = f"failed: {e}"
    R["economy_sources"] = got
    log("fred", got)
    return out


# ---------------------------------------------------------------- features

def build():
    meta = load_meta()
    hours = park_hours(meta)
    R["hours_days"] = {k: len(v) for k, v in hours.items()}
    S = shows(meta)
    parts = []
    for f in RIDES:
        try:
            g = grid(f, hours)
        except Exception as e:  # noqa: BLE001
            log("ride failed", f, e)
            continue
        if g is not None:
            parts.append(g)
            log(f, len(g), "slots", int(g["closed"].sum()), "closed")
    G = pd.concat(parts, ignore_index=True).sort_values(["ride", "t"]).reset_index(drop=True)
    log("grid", len(G))

    G["slot"] = G["t"].dt.hour * 6 + G["t"].dt.minute // STEP
    G["dow"] = G["day"].dt.dayofweek
    G["wkend"] = (G["dow"] >= 5).astype(int)
    G["month"] = G["day"].dt.month
    G["since_open"] = (G["t"] - G["open_t"]).dt.total_seconds() / 60
    G["to_close"] = (G["close_t"] - G["t"]).dt.total_seconds() / 60
    G["train"] = (G["day"] < SPLIT).astype(int)

    # Usual wait for this ride, time slot, weekend or not, month: training days only.
    base = G[G["train"] == 1].groupby(["ride", "slot", "wkend", "month"])["w"].mean().rename("base")
    base2 = G[G["train"] == 1].groupby(["ride", "slot"])["w"].mean().rename("base2")
    G = G.join(base, on=["ride", "slot", "wkend", "month"]).join(base2, on=["ride", "slot"])
    G["base"] = G["base"].fillna(G["base2"])
    G["resid"] = G["w"] - G["base"]

    by = G.groupby(["ride", "day"])
    for k in (1, 3, 6):
        G[f"w_l{k}"] = by["w"].shift(k)
    G["slope30"] = G["w"] - G["w_l3"]
    G["day_resid"] = by["resid"].transform(lambda s: s.expanding().mean())
    G["closed_l1"] = by["closed"].shift(1)
    G["closures_today"] = by["closed"].transform(lambda s: ((s > 0) & (s.shift(1) == 0)).cumsum())
    G["mins_since_reopen"] = by["closed"].transform(
        lambda s: (s.groupby((s > 0).cumsum()).cumcount() * STEP).where((s > 0).cumsum() > 0))
    # Breakdown rate over the previous 28 park days, per ride.
    starts = ((G["closed"] > 0) & (G["closed_l1"] == 0) & (G["to_close"] > 45) & (G["since_open"] > 30))
    G["bd_start"] = starts.astype(int)
    daily = G.groupby(["ride", "day"])["bd_start"].sum().reset_index()
    daily["bd_rate28"] = daily.groupby("ride")["bd_start"].transform(
        lambda s: s.shift(1).rolling(28, min_periods=7).mean())
    G = G.merge(daily[["ride", "day", "bd_rate28"]], on=["ride", "day"], how="left")

    # Future targets.
    by = G.groupby(["ride", "day"])
    for h in HORIZONS:
        G[f"y{h}"] = by["w"].shift(-h // STEP)
        G[f"base{h}"] = by["base"].shift(-h // STEP)
    fut = sum(by["closed"].shift(-k).fillna(0) for k in (1, 2, 3))
    G["bd_next30"] = ((G["closed"] == 0) & (fut > 0) & (G["to_close"] > 75)).astype(int)

    # Park-wide right now: other rides closed, closure starts in the last 30 minutes, mean residual.
    pk = G.groupby(["park", "t"]).agg(park_closed=("closed", "sum"), park_bd=("bd_start", "sum"),
                                      park_resid=("resid", "mean"), park_n=("ride", "count")).reset_index()
    pk = pk.sort_values(["park", "t"])
    pk["park_bd30"] = pk.groupby("park")["park_bd"].transform(lambda s: s.rolling(3, min_periods=1).sum())
    G = G.merge(pk, on=["park", "t"], how="left")
    G["others_closed"] = G["park_closed"] - G["closed"]
    G["others_bd30"] = G["park_bd30"] - G.groupby(["ride", "day"])["bd_start"].transform(
        lambda s: s.rolling(3, min_periods=1).sum())
    sty = G.groupby(["park", "style", "t"])["bd_start"].sum().rename("style_bd").reset_index()
    G = G.merge(sty, on=["park", "style", "t"], how="left")
    G["same_style_bd"] = G["style_bd"] - G["bd_start"]

    # Weather now and ahead (the archive's observed hour stands in for a forecast).
    W = weather(hours.keys())
    W = W.rename(columns={"t": "wt"})
    G["wt"] = G["t"].dt.floor("h")
    for k, suf in ((0, "0"), (1, "1h"), (2, "2h")):
        x = W.copy()
        x["wt"] = x["wt"] - pd.Timedelta(hours=k)
        keep = {"temp": f"temp{suf}", "precip": f"rain{suf}"}
        if "code" in x.columns:
            keep["code"] = f"code{suf}"
        G = G.merge(x[["park", "wt"] + list(keep)].rename(columns=keep), on=["park", "wt"], how="left")
    xp = W.copy()
    xp["wt"] = xp["wt"] + pd.Timedelta(hours=1)
    G = G.merge(xp[["park", "wt", "precip"]].rename(columns={"precip": "rain_prev"}), on=["park", "wt"], how="left")
    G["rain_start1h"] = ((G["rain1h"] >= 1.0) & (G["rain0"] < 0.2)).astype(int)
    G["temp_change1h"] = G["temp1h"] - G["temp0"]
    if "code0" in G.columns:
        G["thunder0"] = (G["code0"] >= 95).astype(int)
        G["thunder1h"] = (G["code1h"] >= 95).astype(int)

    # Shows: minutes until the next start and since the last let-out in this park today.
    G["show_next"] = np.nan
    G["show_since_end"] = np.nan
    G["show_kind_end"] = ""
    if len(S):
        for park in G["park"].unique():
            m = G["park"] == park
            s = S[S["park"] == park].sort_values("start")
            if s.empty:
                continue
            tt = G.loc[m, "t"].values
            st = s["start"].values
            en = np.sort(s["end"].values)
            i = np.searchsorted(st, tt)
            nxt = np.where(i < len(st), (st[np.minimum(i, len(st) - 1)] - tt) / np.timedelta64(1, "m"), np.nan)
            j = np.searchsorted(en, tt, side="right") - 1
            since = np.where(j >= 0, (tt - en[np.maximum(j, 0)]) / np.timedelta64(1, "m"), np.nan)
            G.loc[m, "show_next"] = np.where(nxt <= 240, nxt, np.nan)
            G.loc[m, "show_since_end"] = np.where(since <= 120, since, np.nan)

    # Economy.
    E = fred()
    for sid, s in E.items():
        G[sid] = s.reindex(G["day"].drop_duplicates().sort_values(), method="ffill").reindex(G["day"]).values

    # Calendar.
    days = G["day"].drop_duplicates()
    cf = pd.DataFrame([{**{k: v for k, v in day_features(d.date()).items() if k != "holiday_name"}, "day": d}
                       for d in days])
    G = G.merge(cf, on="day", how="left")
    log("features done", len(G), "cols", len(G.columns))
    return G, S


# ---------------------------------------------------------------- models

CORE = ["w", "w_l1", "w_l3", "w_l6", "slope30", "base", "resid", "day_resid", "slot", "dow", "month",
        "since_open", "to_close", "weekday", "doy_sin", "doy_cos", "holiday", "holiday_gap", "xmas", "ride_c",
        "park_c", "style_c"]
BREAK = ["closures_today", "mins_since_reopen", "bd_rate28", "closed_l1"]
NEAR = ["others_closed", "others_bd30", "same_style_bd", "park_resid", "park_closed"]
WX_NOW = ["temp0", "rain0", "rain_prev", "code0", "thunder0"]
WX_AHEAD = ["temp1h", "rain1h", "rain2h", "temp_change1h", "rain_start1h", "code1h", "thunder1h", "code2h"]
SHOW = ["show_next", "show_since_end"]
ECON = ["UMCSENT", "UNRATE", "GASREGW", "PSAVERT"]
GROUPS = {"ride identity": ["ride_c", "park_c", "style_c"], "weather now": WX_NOW, "weather ahead": WX_AHEAD, "nearby closures": NEAR, "shows": SHOW,
          "economy": ECON, "breakdown history": BREAK}


def feats(G, drop=()):
    cols = CORE + BREAK + NEAR + WX_NOW + WX_AHEAD + SHOW + ECON
    for g in drop:
        cols = [c for c in cols if c not in GROUPS[g]]
    return [c for c in cols if c in G.columns]


def lgb_fit(X, y, obj="l1", rounds=400, cls=False):
    import lightgbm as lgb
    params = dict(objective="binary" if cls else obj, learning_rate=0.06, num_leaves=127, min_data_in_leaf=200,
                  feature_fraction=0.8, bagging_fraction=0.8, bagging_freq=1, verbose=-1, num_threads=4)
    return lgb.train(params, lgb.Dataset(X, y), num_boost_round=rounds)


def sample(df, n):
    return df.sample(n, random_state=1) if len(df) > n else df


def waits(G):
    out = {}
    tr0 = G[(G["train"] == 1) & G["w"].notna()]
    te0 = G[(G["train"] == 0) & G["w"].notna()]
    preds = {}
    for h in HORIZONS:
        y = f"y{h}"
        tr = sample(tr0[tr0[y].notna()], 1_500_000)
        te = te0[te0[y].notna()]
        F = feats(G)
        m = lgb_fit(tr[F], tr[y] - tr["w"])
        p = te["w"] + m.predict(te[F])
        p = p.clip(lower=0)
        preds[h] = pd.Series(p.values, index=te.index)
        r = {"rows_test": int(len(te)), "avg_wait": float(te[y].mean()),
             "miss_model": float((p - te[y]).abs().mean()),
             "miss_stays_same": float((te["w"] - te[y]).abs().mean()),
             "miss_usual": float((te[f"base{h}"] - te[y]).abs().mean())}
        # Leave each group out.
        if h in (30, 60):
            # Each group left out, on one smaller training sample (the full set on that sample first).
            ts = sample(tr, 600_000)
            m1 = lgb_fit(ts[F], ts[y] - ts["w"], rounds=250)
            r["leave_out"] = {"(nothing left out)": float(((te["w"] + m1.predict(te[F])).clip(lower=0) - te[y]).abs().mean())}
            for gname in GROUPS:
                F2 = feats(G, drop=(gname,))
                m2 = lgb_fit(ts[F2], ts[y] - ts["w"], rounds=250)
                p2 = (te["w"] + m2.predict(te[F2])).clip(lower=0)
                r["leave_out"][gname] = float((p2 - te[y]).abs().mean())
                log("  leave out", gname, r["leave_out"][gname])
            imp = pd.Series(m.feature_importance("gain"), index=F)
            r["top_features"] = {k: round(float(v / imp.sum()), 4) for k, v in imp.sort_values(ascending=False).head(15).items()}
        # Drop calls: predicted to fall by max(10, 25%) by then.
        now = te["w"]
        need = np.maximum(10, 0.25 * now)
        real = (now - te[y]) >= need
        called = (now - p) >= need
        r["drop"] = {"real_drops": int(real.sum()), "calls": int(called.sum()),
                     "calls_right": float((real & called).sum() / max(1, called.sum())),
                     "drops_called": float((real & called).sum() / max(1, real.sum())),
                     "base_rate": float(real.mean())}
        # Unexpectedly low by then: under the usual by max(10, 30%).
        usual = te[f"base{h}"]
        low_real = (usual - te[y]) >= np.maximum(10, 0.3 * usual)
        low_call = (usual - p) >= np.maximum(10, 0.3 * usual)
        r["unusually_low"] = {"real": int(low_real.sum()), "calls": int(low_call.sum()),
                              "calls_right": float((low_real & low_call).sum() / max(1, low_call.sum())),
                              "caught": float((low_real & low_call).sum() / max(1, low_real.sum()))}
        out[h] = r
        log("wait", h, json.dumps({k: v for k, v in r.items() if k != "top_features"}))
        R["waits"] = out
        save()
    return preds


def come_back(G, preds):
    """Pick the time in the next hour with the lowest predicted wait; compare with riding now."""
    te = G[(G["train"] == 0) & G["w"].notna()].copy()
    P = pd.DataFrame({h: preds[h] for h in HORIZONS}).reindex(te.index)
    P[0] = te["w"]
    best = P.idxmin(axis=1)
    gain = te["w"] - P.min(axis=1)
    wait_for = {h: te[f"y{h}"] for h in HORIZONS}
    res = {}
    for thr in (5, 10, 15):
        sel = (best > 0) & (gain >= thr)
        real = pd.Series(np.nan, index=te.index)
        for h in HORIZONS:
            mm = sel & (best == h)
            real[mm] = wait_for[h][mm]
        ok = sel & real.notna()
        saved = te.loc[ok, "w"] - real[ok]
        res[f"advice_when_gain_ge_{thr}"] = {
            "times_advised": int(ok.sum()), "share_of_moments": float(ok.mean()),
            "avg_minutes_saved": float(saved.mean()), "median_saved": float(saved.median()),
            "share_worse_than_now": float((saved < 0).mean()), "share_saved_10_plus": float((saved >= 10).mean())}
    # Abnormally long now (>= usual + max(15, 40%)): does waiting 20-30 minutes help?
    ab = te["resid"] >= np.maximum(15, 0.4 * te["base"])
    res["abnormal_long_now"] = {"moments": int(ab.sum()),
                                "avg_change_20min": float((te.loc[ab, "y20"] - te.loc[ab, "w"]).mean()),
                                "avg_change_30min": float((te.loc[ab, "y30"] - te.loc[ab, "w"]).mean()),
                                "share_lower_in_30": float((te.loc[ab, "y30"] < te.loc[ab, "w"]).mean())}
    R["come_back"] = res
    log("come back", json.dumps(res))
    save()


def auc(y, p):
    r = pd.Series(p).rank().values
    pos = y == 1
    n1, n0 = pos.sum(), (~pos).sum()
    return float((r[pos].sum() - n1 * (n1 + 1) / 2) / max(1, n1 * n0))


def breakdowns(G):
    d = G[(G["closed"] == 0) & G["w"].notna() & (G["to_close"] > 75) & (G["since_open"] > 30)]
    tr = sample(d[d["train"] == 1], 1_500_000)
    te = d[d["train"] == 0]
    F = feats(G)
    m = lgb_fit(tr[F], tr["bd_next30"], cls=True, rounds=300)
    p = m.predict(te[F])
    y = te["bd_next30"].values
    res = {"rows_test": int(len(te)), "base_rate": float(y.mean()), "auc": auc(y, p)}
    for top in (0.005, 0.01, 0.02, 0.05):
        thr = np.quantile(p, 1 - top)
        a = p >= thr
        res[f"flag_top_{top}"] = {"alerts": int(a.sum()), "right": float(y[a].mean()),
                                  "stops_caught": float(y[a].sum() / max(1, y.sum()))}
    for pr in (0.2, 0.3, 0.5):
        a = p >= pr
        res[f"prob_ge_{pr}"] = {"alerts": int(a.sum()), "right": float(y[a].mean()) if a.any() else None,
                                "stops_caught": float(y[a].sum() / max(1, y.sum()))}
    imp = pd.Series(m.feature_importance("gain"), index=F)
    res["top_features"] = {k: round(float(v / imp.sum()), 4) for k, v in imp.sort_values(ascending=False).head(12).items()}
    if "thunder1h" in te.columns:
        th = te["thunder1h"] == 1
        res["thunder_next_hour"] = {"moments": int(th.sum()), "stop_rate": float(te.loc[th, "bd_next30"].mean()),
                                    "stop_rate_otherwise": float(te.loc[~th, "bd_next30"].mean())}
    per_ride = te.groupby("ride")["bd_next30"].mean()
    res["stop_rate_by_ride"] = {k: round(float(v), 4) for k, v in per_ride.items()}
    R["breakdowns"] = res
    log("breakdowns", json.dumps(res))
    save()


def event_effect(G, mask_event, label, window=(10, 30, 60), by=None, same_park_only=True):
    """Change in other rides' residual from just before an event to N minutes after, compared with the same
    change at every other moment (difference in differences). mask_event marks (park, t) event moments."""
    ev = G.loc[mask_event, ["park", "t", "ride", "style"]].drop_duplicates(["park", "t", "ride"])
    D = G[G["resid"].notna()][["park", "t", "ride", "style", "resid", "day"]].copy()
    D = D.sort_values(["ride", "t"])
    g = D.groupby(["ride", "day"])["resid"]
    D["before"] = g.shift(1)
    out = {}
    for k in window:
        D[f"after{k}"] = g.shift(-k // STEP)
        D[f"chg{k}"] = D[f"after{k}"] - D["before"]
    E = D.merge(ev.rename(columns={"ride": "src", "style": "src_style"}), on=["park", "t"])
    E = E[E["ride"] != E["src"]]
    ctrl = D
    for k in window:
        c = ctrl[f"chg{k}"].dropna()
        e = E[f"chg{k}"].dropna()
        se = float(np.sqrt(e.var() / max(1, len(e)) + c.var() / max(1, len(c))))
        out[f"{k}min"] = {"events": int(len(E)), "lift_minutes": float(e.mean() - c.mean()), "plus_minus": 1.96 * se}
        if by == "style":
            same = E[E["style"] == E["src_style"]][f"chg{k}"].dropna()
            out[f"{k}min"]["same_style_lift"] = float(same.mean() - c.mean()) if len(same) else None
            out[f"{k}min"]["same_style_events"] = int(len(same))
    out["by_park_30min"] = {p: float(x["chg30"].mean() - ctrl[ctrl["park"] == p]["chg30"].mean())
                            for p, x in E.groupby("park")} if 30 in window else {}
    R[label] = out
    log(label, json.dumps(out))
    save()


def effects(G, S):
    # A ride goes down mid-day.
    event_effect(G, G["bd_start"] == 1, "spillover_when_a_ride_goes_down", by="style")
    # Rain starts in the next hour (marks the hour's first slot).
    rs = (G["rain_start1h"] == 1) & (G["t"].dt.minute == 0)
    event_effect(G, rs, "rain_starting_within_the_hour")
    # Shows letting out: slot of each end time.
    if len(S):
        for kind, s in S.groupby("kind"):
            ends = set(zip(s["park"], s["end"].dt.floor(f"{STEP}min")))
            m = pd.Series([(p, t) in ends for p, t in zip(G["park"], G["t"])], index=G.index)
            event_effect(G, m, f"show_letout_{kind}", window=(10, 20, 30, 60))
            st = set(zip(s["park"], (s["start"] - pd.Timedelta(minutes=30)).dt.floor(f"{STEP}min")))
            m2 = pd.Series([(p, t) in st for p, t in zip(G["park"], G["t"])], index=G.index)
            event_effect(G, m2, f"show_30min_before_start_{kind}", window=(10, 30))


def economy_day(G):
    """Does the economy explain the day's crowd? Ride day-average residual, with and without it."""
    d = G.groupby(["ride", "day"]).agg(r=("resid", "mean"), **{c: (c, "first") for c in
                                       ["weekday", "doy_sin", "doy_cos", "holiday", "holiday_gap", "xmas", "year"] + ECON
                                       if c in G.columns}).reset_index().dropna(subset=["r"])
    d["ride_c"] = d["ride"].astype("category").cat.codes
    covid = (d["day"] >= "2020-03-01") & (d["day"] < "2021-07-01")
    tr = d[(d["day"] < SPLIT) & ~covid]
    te = d[d["day"] >= SPLIT]
    base = [c for c in ["ride_c", "weekday", "doy_sin", "doy_cos", "holiday", "holiday_gap", "xmas", "year"] if c in d]
    res = {}
    if tr.empty or te.empty:
        R["economy_day_level"] = {"note": "not enough days"}
        return
    for name, F in (("calendar only", base), ("calendar + economy", base + [c for c in ECON if c in d])):
        m = lgb_fit(tr[F], tr["r"], rounds=300)
        res[name] = float((m.predict(te[F]) - te["r"]).abs().mean())
    res["note"] = "day-average miss vs usual, minutes; train 2015-01 to 2020-02, test 2021-07 on"
    R["economy_day_level"] = res
    log("economy", res)
    save()


def main():
    G, S = build()
    for c in ("ride", "park", "style"):
        G[f"{c}_c"] = G[c].astype("category").cat.codes
    R["grid_rows"] = int(len(G))
    R["test_from"] = str(SPLIT.date())
    R["closed_share"] = float(G["closed"].mean())
    R["breakdown_starts"] = int(G["bd_start"].sum())
    save()
    preds = waits(G)
    come_back(G, preds)
    breakdowns(G)
    effects(G, S)
    economy_day(G)
    R["seconds"] = time.time() - T0
    save()
    log("done")


if __name__ == "__main__":
    main()
