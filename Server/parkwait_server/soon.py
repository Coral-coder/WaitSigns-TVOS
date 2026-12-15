"""The next hour, ride by ride: where each wait is heading, which rides are about to drop or are far off their
usual, the best time in the next hour to be in line, and how likely a ride is to stop.

Trained on the stored history (TouringPlans posted waits with their closures, plus every live reading the
server has taken since) on a 10-minute grid per ride and park day. Features are the ride's wait now and in
the hour before, its usual wait for that time, how far the whole park is off its usual, rides down nearby,
weather now and in the next two hours, the time to the next parade, fireworks or show and since the last one
ended, and the calendar. The model is the same for every ride (no ride names), so rides with little history
use what the others taught it.

Measured in tools/model_lab3.py on the newest history no model trains on; the numbers it reports are what
the status page shows. Results are estimates.
"""
import time
from datetime import datetime
from zoneinfo import ZoneInfo

import numpy as np
import pandas as pd

from .calendar_features import day_features
from .util import now

STEP = 10  # minutes per slot
HORIZONS = (10, 20, 30, 45, 60)
TEST_DAYS = 120  # newest days held out when measuring
SHOW_LEN = {"parade": 15, "fireworks": 18, "night show": 30, "show": 25}

CORE = ["w", "w_l1", "w_l3", "w_l6", "slope30", "base", "resid", "day_resid", "slot", "dow", "month",
        "since_open", "to_close", "weekday", "doy_sin", "doy_cos", "holiday", "holiday_gap", "xmas"]
BREAK = ["closures_today", "mins_since_reopen", "bd_rate28", "closed_l1"]
NEAR = ["others_closed", "others_bd30", "park_resid", "park_closed"]
WX_NOW = ["temp0", "rain0", "rain_prev", "code0", "thunder0"]
WX_AHEAD = ["temp1h", "rain1h", "rain2h", "temp_change1h", "rain_start1h", "code1h", "thunder1h", "code2h"]
SHOW = ["show_next", "show_since_end"]
FEATURES = CORE + BREAK + NEAR + WX_NOW + WX_AHEAD + SHOW  # stop risk uses all of these
# Wait models keep only what the Dec 15 backtest showed helps: weather now, shows and stop history made the
# held-out miss slightly worse when added, so they are left out of the wait models.
WAIT_FEATURES = CORE + NEAR + WX_AHEAD

ROUNDS = 400
PARAMS = dict(objective="l1", learning_rate=0.06, num_leaves=127, min_data_in_leaf=200, feature_fraction=0.8,
              bagging_fraction=0.8, bagging_freq=1, verbose=-1)


def _tzs(db):
    return {p["id"]: ZoneInfo(p["tz"] or "America/New_York") for p in db.query("SELECT id, tz FROM parks")}


def _local(ts, tz):
    return pd.to_datetime(ts, unit="s", utc=True).dt.tz_convert(tz).dt.tz_localize(None)


# ---------------------------------------------------------------- data from the database

def _hours(db, tzs):
    h = pd.DataFrame(db.query("SELECT park_id, date, open_ts, close_ts FROM hours WHERE type='OPERATING'"))
    if h.empty:
        return h
    out = []
    for pid, g in h.groupby("park_id"):
        tz = tzs.get(pid, ZoneInfo("America/New_York"))
        g = g.copy()
        g["open_t"] = _local(g["open_ts"], tz)
        g["close_t"] = _local(g["close_ts"], tz)
        g["day"] = pd.to_datetime(g["date"])
        out.append(g[["park_id", "day", "open_t", "close_t"]])
    return pd.concat(out, ignore_index=True).drop_duplicates(["park_id", "day"])


def grid(db, since=None, entities=None):
    """10-minute slots inside park hours for every ride with readings that day: posted wait (carried at most
    30 minutes), and whether the ride was down."""
    tzs = _tzs(db)
    since = since or 0
    where = "AND r.entity_id IN (%s)" % ",".join("?" * len(entities)) if entities else ""
    args = (since, *(entities or ()))
    rd = pd.DataFrame(db.query(
        "SELECT r.entity_id AS e, r.park_id AS p, (r.ts / 600) * 600 AS s, AVG(r.standby) AS w FROM readings r "
        "JOIN entities x ON x.id = r.entity_id WHERE x.type = 'ATTRACTION' AND r.standby IS NOT NULL "
        f"AND r.status = 'OPERATING' AND r.ts >= ? {where} GROUP BY r.entity_id, s", args))
    if rd.empty:
        return pd.DataFrame()
    down = pd.DataFrame(db.query(
        "SELECT r.entity_id AS e, r.park_id AS p, (r.ts / 600) * 600 AS s FROM readings r "
        f"WHERE r.status = 'DOWN' AND r.ts >= ? {where} GROUP BY r.entity_id, s", args))
    cl = pd.DataFrame(db.query(
        f"SELECT entity_id AS e, park_id AS p, start_ts, end_ts FROM ride_closures r WHERE end_ts >= ? {where}", args))
    if not cl.empty:
        rows = [(e, p, s) for e, p, a, b in cl.itertuples(index=False) for s in range(a - a % 600, b, 600)]
        down = pd.concat([down, pd.DataFrame(rows, columns=["e", "p", "s"])], ignore_index=True)
    hours = _hours(db, tzs)
    if hours.empty:
        return pd.DataFrame()
    parts = []
    for pid, g in rd.groupby("p"):
        tz = tzs.get(pid, ZoneInfo("America/New_York"))
        g = g.copy()
        g["t"] = _local(g["s"], tz)
        d = down[down["p"] == pid].copy() if not down.empty else pd.DataFrame(columns=["e", "p", "s"])
        d["t"] = _local(d["s"].astype("int64"), tz) if len(d) else pd.Series(dtype="datetime64[ns]")
        hp = hours[hours["park_id"] == pid]
        if hp.empty:
            continue
        g["day"] = g["t"].dt.normalize()
        days = g.groupby(["e", "day"]).size()
        days = days[days >= 6].reset_index()[["e", "day"]].merge(hp, on="day")
        if days.empty:
            continue
        slots = []
        for e, day, _, o, c in days.itertuples(index=False):
            idx = pd.date_range(o.floor(f"{STEP}min"), c, freq=f"{STEP}min", inclusive="left")
            slots.append(pd.DataFrame({"t": idx, "e": e, "day": day, "open_t": o, "close_t": c}))
        S = pd.concat(slots, ignore_index=True)
        S = S.merge(g[["e", "t", "w"]].rename(columns={"w": "w_raw"}), on=["e", "t"], how="left")
        S["down"] = 0.0
        if len(d):
            dd = d[["e", "t"]].drop_duplicates()
            dd["down"] = 1.0
            S = S.drop(columns="down").merge(dd, on=["e", "t"], how="left")
            S["down"] = S["down"].fillna(0.0)
        S["park"] = pid
        parts.append(S)
    if not parts:
        return pd.DataFrame()
    G = pd.concat(parts, ignore_index=True).sort_values(["e", "t"]).reset_index(drop=True)
    by = G.groupby(["e", "day"])
    G["w"] = by["w_raw"].transform(lambda s: s.ffill(limit=3))
    G["closed"] = G["down"]
    G.loc[G["closed"] > 0, "w"] = np.nan
    return G[["t", "day", "e", "park", "w", "closed", "open_t", "close_t"]]


def weather(db, since=0):
    tzs = _tzs(db)
    W = pd.DataFrame(db.query("SELECT park_id AS park, ts, temp, precip, code FROM weather WHERE ts >= ?", (since,)))
    if W.empty:
        return W
    out = []
    for pid, g in W.groupby("park"):
        g = g.copy()
        g["wt"] = _local(g["ts"], tzs.get(pid, ZoneInfo("America/New_York")))
        out.append(g)
    return pd.concat(out, ignore_index=True).drop_duplicates(["park", "wt"])


def shows(db, since=0):
    tzs = _tzs(db)
    S = pd.DataFrame(db.query("SELECT park_id AS park, start_ts, end_ts, kind FROM shows WHERE start_ts >= ?",
                              (since,)))
    if S.empty:
        return S
    S["end_ts"] = S["end_ts"].fillna(S["start_ts"] + S["kind"].map(SHOW_LEN).fillna(25) * 60)
    out = []
    for pid, g in S.groupby("park"):
        tz = tzs.get(pid, ZoneInfo("America/New_York"))
        g = g.copy()
        g["start"] = _local(g["start_ts"].astype("int64"), tz)
        g["end"] = _local(g["end_ts"].astype("int64"), tz)
        out.append(g)
    return pd.concat(out, ignore_index=True)


# ---------------------------------------------------------------- features

def usual(G):
    """Usual wait per ride, time slot, weekend or not and month (falls back to ride and slot)."""
    G = G.copy()
    G["slot"] = G["t"].dt.hour * 6 + G["t"].dt.minute // STEP
    G["wkend"] = (G["t"].dt.dayofweek >= 5).astype(int)
    G["month"] = G["t"].dt.month
    a = G.groupby(["e", "slot", "wkend", "month"])["w"].mean().rename("base").reset_index()
    b = G.groupby(["e", "slot"])["w"].mean().rename("base2").reset_index()
    return a, b


def features(G, W, S, U):
    G = G.sort_values(["e", "t"]).reset_index(drop=True)
    G["slot"] = G["t"].dt.hour * 6 + G["t"].dt.minute // STEP
    G["dow"] = G["day"].dt.dayofweek
    G["wkend"] = (G["dow"] >= 5).astype(int)
    G["month"] = G["day"].dt.month
    G["since_open"] = (G["t"] - G["open_t"]).dt.total_seconds() / 60
    G["to_close"] = (G["close_t"] - G["t"]).dt.total_seconds() / 60
    a, b = U
    G = G.merge(a, on=["e", "slot", "wkend", "month"], how="left").merge(b, on=["e", "slot"], how="left")
    G["base"] = G["base"].fillna(G["base2"])
    G["resid"] = G["w"] - G["base"]
    by = G.groupby(["e", "day"])
    for k in (1, 3, 6):
        G[f"w_l{k}"] = by["w"].shift(k)
    G["slope30"] = G["w"] - G["w_l3"]
    G["day_resid"] = by["resid"].transform(lambda s: s.expanding().mean())
    G["closed_l1"] = by["closed"].shift(1)
    G["closures_today"] = by["closed"].transform(lambda s: ((s > 0) & (s.shift(1) == 0)).cumsum())
    G["mins_since_reopen"] = by["closed"].transform(
        lambda s: (s.groupby((s > 0).cumsum()).cumcount() * STEP).where((s > 0).cumsum() > 0))
    G["bd_start"] = ((G["closed"] > 0) & (G["closed_l1"] == 0) & (G["to_close"] > 45) & (G["since_open"] > 30)).astype(int)
    daily = G.groupby(["e", "day"])["bd_start"].sum().reset_index()
    daily["bd_rate28"] = daily.groupby("e")["bd_start"].transform(lambda s: s.shift(1).rolling(28, min_periods=7).mean())
    G = G.merge(daily[["e", "day", "bd_rate28"]], on=["e", "day"], how="left")
    pk = G.groupby(["park", "t"]).agg(park_closed=("closed", "sum"), park_bd=("bd_start", "sum"),
                                      park_resid=("resid", "mean")).reset_index().sort_values(["park", "t"])
    pk["park_bd30"] = pk.groupby("park")["park_bd"].transform(lambda s: s.rolling(3, min_periods=1).sum())
    G = G.merge(pk, on=["park", "t"], how="left")
    G["others_closed"] = G["park_closed"] - G["closed"]
    G["others_bd30"] = G["park_bd30"] - G.groupby(["e", "day"])["bd_start"].transform(
        lambda s: s.rolling(3, min_periods=1).sum())

    G["wt"] = G["t"].dt.floor("h")
    if W is not None and len(W):
        for k, suf in ((0, "0"), (1, "1h"), (2, "2h")):
            x = W[["park", "wt", "temp", "precip", "code"]].copy()
            x["wt"] = x["wt"] - pd.Timedelta(hours=k)
            G = G.merge(x.rename(columns={"temp": f"temp{suf}", "precip": f"rain{suf}", "code": f"code{suf}"}),
                        on=["park", "wt"], how="left")
        xp = W[["park", "wt", "precip"]].copy()
        xp["wt"] = xp["wt"] + pd.Timedelta(hours=1)
        G = G.merge(xp.rename(columns={"precip": "rain_prev"}), on=["park", "wt"], how="left")
    for c in WX_NOW + WX_AHEAD:
        if c not in G.columns:
            G[c] = np.nan
    G["rain_start1h"] = ((G["rain1h"] >= 1.0) & (G["rain0"] < 0.2)).astype(float)
    G["temp_change1h"] = G["temp1h"] - G["temp0"]
    G["thunder0"] = (G["code0"] >= 95).astype(float)
    G["thunder1h"] = (G["code1h"] >= 95).astype(float)

    G["show_next"] = np.nan
    G["show_since_end"] = np.nan
    if S is not None and len(S):
        for park in G["park"].unique():
            m = (G["park"] == park).values
            s = S[S["park"] == park]
            if s.empty:
                continue
            tt = G.loc[m, "t"].values
            st = np.sort(s["start"].values)
            en = np.sort(s["end"].values)
            i = np.searchsorted(st, tt)
            nxt = np.where(i < len(st), (st[np.minimum(i, len(st) - 1)] - tt) / np.timedelta64(1, "m"), np.nan)
            j = np.searchsorted(en, tt, side="right") - 1
            since = np.where(j >= 0, (tt - en[np.maximum(j, 0)]) / np.timedelta64(1, "m"), np.nan)
            G.loc[m, "show_next"] = np.where(nxt <= 240, nxt, np.nan)
            G.loc[m, "show_since_end"] = np.where(since <= 120, since, np.nan)

    days = G["day"].drop_duplicates()
    cf = pd.DataFrame([{**{k: v for k, v in day_features(d.date()).items() if k not in ("holiday_name", "year")},
                        "day": d} for d in days])
    G = G.merge(cf, on="day", how="left")
    return G


def targets(G):
    by = G.groupby(["e", "day"])
    for h in HORIZONS:
        G[f"y{h}"] = by["w"].shift(-h // STEP)
        G[f"base{h}"] = by["base"].shift(-h // STEP)
    fut = sum(by["closed"].shift(-k).fillna(0) for k in (1, 2, 3))
    G["bd_next30"] = ((G["closed"] == 0) & (fut > 0) & (G["to_close"] > 75)).astype(int)
    return G


# ---------------------------------------------------------------- train and predict

def train(db, max_rows=1_500_000):
    import lightgbm as lgb
    t0 = time.time()
    G = grid(db)
    if G.empty or len(G) < 5000:
        return {"kind": "soon", "ok": False, "note": "not enough history yet"}
    U = usual(G)
    G = targets(features(G, weather(db), shows(db), U))
    G = G[G["w"].notna()]
    cut = G["day"].max() - pd.Timedelta(days=TEST_DAYS)
    tr, te = G[G["day"] <= cut], G[G["day"] > cut]
    models, report = {}, {"rows": int(len(G)), "test_rows": int(len(te)), "test_from": str(cut.date())}
    for h in HORIZONS:
        y = f"y{h}"
        a = tr[tr[y].notna()]
        if len(a) > max_rows:
            a = a.sample(max_rows, random_state=1)
        m = lgb.train(PARAMS, lgb.Dataset(a[WAIT_FEATURES], a[y] - a["w"]), num_boost_round=ROUNDS)
        b = te[te[y].notna()]
        if len(b):
            p = (b["w"] + m.predict(b[WAIT_FEATURES])).clip(lower=0)
            report[f"miss_{h}"] = round(float((p - b[y]).abs().mean()), 2)
            report[f"miss_{h}_stays_same"] = round(float((b["w"] - b[y]).abs().mean()), 2)
        # Final model on everything.
        a = G[G[y].notna()]
        if len(a) > max_rows:
            a = a.sample(max_rows, random_state=2)
        models[h] = lgb.train(PARAMS, lgb.Dataset(a[WAIT_FEATURES], a[y] - a["w"]), num_boost_round=ROUNDS)
    d = G[(G["closed"] == 0) & (G["to_close"] > 75) & (G["since_open"] > 30)]
    bd = None
    if d["bd_next30"].sum() >= 200:
        params = dict(PARAMS, objective="binary")
        a = d[d["day"] <= cut]
        a = a.sample(min(len(a), max_rows), random_state=1)
        m = lgb.train(params, lgb.Dataset(a[FEATURES], a["bd_next30"]), num_boost_round=ROUNDS)
        b = d[d["day"] > cut]
        if len(b) and b["bd_next30"].sum() > 0:
            p = m.predict(b[FEATURES])
            report["stop_base_rate"] = round(float(b["bd_next30"].mean()), 4)
            report["stop_auc"] = round(_auc(b["bd_next30"].values, p), 3)
            thr = float(np.quantile(p, 0.99))
            hit = p >= thr
            report["stop_flag_right"] = round(float(b["bd_next30"].values[hit].mean()), 3)
            report["stop_flag_caught"] = round(float(b["bd_next30"].values[hit].sum() / b["bd_next30"].sum()), 3)
            report["stop_flag_threshold"] = thr
        a = d.sample(min(len(d), max_rows), random_state=2)
        bd = lgb.train(params, lgb.Dataset(a[FEATURES], a["bd_next30"]), num_boost_round=ROUNDS)
    report["seconds"] = round(time.time() - t0)
    return {"kind": "soon", "ok": True, "models": models, "breakdown": bd, "usual": U, "report": report,
            "trained_at": now()}


def _auc(y, p):
    r = pd.Series(p).rank().values
    pos = y == 1
    n1, n0 = pos.sum(), (~pos).sum()
    return float((r[pos].sum() - n1 * (n1 + 1) / 2) / max(1, n1 * n0))


def predict(db, trained, park_id, t=None):
    """Per ride in the park, right now: wait, usual, where it heads over the next hour, best time to be in
    line, stop risk. Only rides with a reading in the last 30 minutes."""
    if not trained or not trained.get("ok"):
        return None
    t = t or now()
    tzs = _tzs(db)
    tz = tzs.get(park_id, ZoneInfo("America/New_York"))
    start = t - 2 * 86400
    ents = [r["id"] for r in db.query("SELECT id FROM entities WHERE park_id=? AND type='ATTRACTION'", (park_id,))]
    if not ents:
        return []
    G = grid(db, since=start, entities=ents)
    if G.empty:
        return []
    G = G[G["park"] == park_id]
    local = pd.Timestamp(datetime.fromtimestamp(t, tz).replace(tzinfo=None)).floor(f"{STEP}min")
    G = G[G["t"] <= local]
    if G.empty:
        return []
    today = local.normalize()
    G = G[G["day"] == today]
    if G.empty:
        return []
    F = features(G, weather(db, since=start), shows(db, since=start), trained["usual"])
    newest = F.groupby("e")["t"].transform("max")
    cur = F[(F["t"] == newest) & (F["t"] >= local - pd.Timedelta(minutes=30))].copy()
    names = {r["id"]: r for r in db.query(
        "SELECT id, name, lat, lon, land FROM entities WHERE park_id=? AND type='ATTRACTION'", (park_id,))}
    a, b = trained["usual"]
    out = []
    preds = {}
    live = cur[cur["w"].notna()]
    for h in HORIZONS:
        if len(live):
            preds[h] = np.maximum(live["w"].values + trained["models"][h].predict(live[WAIT_FEATURES]), 0)
    risk = trained["breakdown"].predict(live[FEATURES]) if trained.get("breakdown") is not None and len(live) else None
    thr = trained["report"].get("stop_flag_threshold")
    for i, (_, r) in enumerate(live.iterrows()):
        ahead = {h: round(float(preds[h][i]), 1) for h in HORIZONS}
        later = {}
        for h in HORIZONS:
            ts_ = r["t"] + pd.Timedelta(minutes=h)
            slot = ts_.hour * 6 + ts_.minute // STEP
            u = a[(a["e"] == r["e"]) & (a["slot"] == slot) & (a["wkend"] == int(ts_.dayofweek >= 5)) &
                  (a["month"] == ts_.month)]["base"]
            if u.empty:
                u = b[(b["e"] == r["e"]) & (b["slot"] == slot)]["base2"]
            later[h] = round(float(u.iloc[0]), 1) if len(u) and pd.notna(u.iloc[0]) else None
        w = float(r["w"])
        base = None if pd.isna(r["base"]) else round(float(r["base"]), 1)
        best_h = min(HORIZONS, key=lambda h: ahead[h])
        drop = w - ahead[best_h] >= max(10.0, 0.25 * w)
        e = names.get(r["e"], {})
        out.append({
            "id": r["e"], "name": e.get("name"), "lat": e.get("lat"), "lon": e.get("lon"), "land": e.get("land"),
            "minutes": w, "usual": base,
            "off_usual": None if base is None else round(w - base, 1),
            "abnormal": None if base is None else bool(abs(w - base) >= max(15.0, 0.4 * base)),
            "ahead": [{"in": h, "minutes": ahead[h], "usual": later[h]} for h in HORIZONS],
            "best_in": best_h if drop else 0,
            "best_minutes": ahead[best_h] if drop else w,
            "drop": bool(drop),
            "stop_risk": None if risk is None else round(float(risk[i]), 3),
            "stop_likely": None if risk is None or thr is None else bool(risk[i] >= thr),
            "as_of": int(pd.Timestamp(r["t"]).tz_localize(tz).timestamp()),
        })
    return sorted(out, key=lambda x: (not x["drop"], -(x["minutes"] - x["best_minutes"])))


def park_context(db, park_id, t=None):
    """Rides down right now, and shows starting or letting out within the hour (for the screen)."""
    t = t or now()
    down = db.query(
        "SELECT e.id, e.name, e.lat, e.lon FROM readings r JOIN entities e ON e.id=r.entity_id "
        "WHERE r.park_id=? AND r.source='themeparks' AND r.status='DOWN' "
        "AND r.ts=(SELECT MAX(ts) FROM readings WHERE park_id=? AND source='themeparks') AND r.ts > ?",
        (park_id, park_id, t - 1200))
    sh = db.query(
        "SELECT s.entity_id AS id, s.name, s.kind, s.start_ts, COALESCE(s.end_ts, s.start_ts + 1500) AS end_ts, "
        "e.lat, e.lon FROM shows s LEFT JOIN entities e ON e.id = s.entity_id "
        "WHERE s.park_id=? AND s.source='themeparks' AND s.start_ts < ? AND COALESCE(s.end_ts, s.start_ts + 1500) > ? "
        "ORDER BY s.start_ts", (park_id, t + 5400, t - 1800))
    return {"down": down, "shows": sh}


# Areas a show closes, only where a source says so. Each is a circle around the show's own spot (the show's
# place in ThemeParks), drawn while the show runs. Sizes are approximate, not Disney's own lines.
CLOSES = [
    {"match": ("happily ever after",), "radius_m": 90, "before_min": 0, "after_min": 0,
     "what": "Castle side paths and the area behind the castle (fireworks ash zone)",
     "source": "AllEars, Jul 21 2024"},
]


def closure_zones(db, park_id, t=None):
    """Closed areas for shows running now (or starting within 30 minutes), from CLOSES."""
    t = t or now()
    rows = db.query(
        "SELECT s.name, s.start_ts, COALESCE(s.end_ts, s.start_ts + 1500) AS end_ts, e.lat, e.lon "
        "FROM shows s JOIN entities e ON e.id = s.entity_id WHERE s.park_id=? AND s.source='themeparks' "
        "AND s.start_ts < ? AND COALESCE(s.end_ts, s.start_ts + 1500) > ? AND e.lat IS NOT NULL",
        (park_id, t + 1800, t))
    out = []
    for r in rows:
        n = (r["name"] or "").lower()
        for c in CLOSES:
            if any(m in n for m in c["match"]):
                out.append({"show": r["name"], "lat": r["lat"], "lon": r["lon"], "radius_m": c["radius_m"],
                            "from": r["start_ts"] - c["before_min"] * 60, "to": r["end_ts"] + c["after_min"] * 60,
                            "what": c["what"], "source": c["source"]})
    return out
