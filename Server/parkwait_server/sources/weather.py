"""Open-Meteo: hourly forecast for the next 16 days and the hourly archive for past days (free, no key)."""
from datetime import date, timedelta

from ..util import get_json, parse_iso

FORECAST = "https://api.open-meteo.com/v1/forecast"
ARCHIVE = "https://archive-api.open-meteo.com/v1/archive"


def _store(db, park_id, data, kind):
    h = data.get("hourly") or {}
    times = h.get("time") or []
    temp = h.get("temperature_2m") or []
    rain = h.get("precipitation") or []
    prob = h.get("precipitation_probability") or []
    code = h.get("weather_code") or []
    rows = []
    for i, t in enumerate(times):
        ts = parse_iso(t + "Z" if not t.endswith("Z") else t)
        if ts is None:
            continue
        rows.append((park_id, ts,
                     temp[i] if i < len(temp) else None,
                     rain[i] if i < len(rain) else None,
                     prob[i] if i < len(prob) else None,
                     code[i] if i < len(code) else None, kind))
    if kind == "forecast":
        db.executemany("INSERT OR REPLACE INTO weather VALUES(?,?,?,?,?,?,?)", rows)
    else:
        db.executemany("INSERT OR IGNORE INTO weather VALUES(?,?,?,?,?,?,?)", rows)
    return len(rows)


def refresh_forecast(db):
    n = 0
    for p in db.query("SELECT id, lat, lon FROM parks WHERE lat IS NOT NULL"):
        data = get_json(FORECAST, {
            "latitude": f"{p['lat']:.4f}", "longitude": f"{p['lon']:.4f}",
            "hourly": "temperature_2m,precipitation,precipitation_probability,weather_code",
            "forecast_days": 16, "timezone": "GMT",
        })
        n += _store(db, p["id"], data, "forecast")
    return n


def backfill(db, start: date, end: date):
    """Fills past hours for every park from the archive, a year at a time."""
    n = 0
    end = min(end, date.today() - timedelta(days=2))
    for p in db.query("SELECT id, lat, lon FROM parks WHERE lat IS NOT NULL"):
        s = start
        while s <= end:
            e = min(end, date(s.year, 12, 31))
            have = db.one("SELECT COUNT(*) AS n FROM weather WHERE park_id=? AND ts BETWEEN strftime('%s', ?) AND strftime('%s', ?)",
                          (p["id"], s.isoformat(), e.isoformat()))
            if not have or have["n"] < (e - s).days * 20:
                data = get_json(ARCHIVE, {
                    "latitude": f"{p['lat']:.4f}", "longitude": f"{p['lon']:.4f}",
                    "start_date": s.isoformat(), "end_date": e.isoformat(),
                    "hourly": "temperature_2m,precipitation,weather_code", "timezone": "GMT",
                }, timeout=120)
                n += _store(db, p["id"], data, "archive")
            s = e + timedelta(days=1)
    return n
