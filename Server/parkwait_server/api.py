"""The app talks to this over the internet on the UPnP port, over HTTPS with the server's own certificate.
Every call needs one person's key (data\\keys.json). Read-only: nothing the app sends changes stored data."""
import time
from collections import defaultdict, deque
from datetime import date, timedelta
from html import escape

from fastapi import Depends, FastAPI, HTTPException, Query, Request
from fastapi.responses import HTMLResponse

from . import __version__, analysis, clients, keys, soon
from .util import now

ATTRIBUTION = {"text": "Powered by Queue-Times.com", "url": "https://queue-times.com/"}
SOURCES = [
    {"name": "ThemeParks.wiki", "use": "live waits, hours, places"},
    {"name": "Queue-Times.com", "use": "live waits and lands", "credit": ATTRIBUTION},
    {"name": "TouringPlans", "use": "released historical wait files (personal use)"},
    {"name": "Open-Meteo", "use": "weather forecast and hourly history", "credit": {"text": "Weather data by Open-Meteo.com", "url": "https://open-meteo.com/"}},
    {"name": "holidays (Python)", "use": "US holidays"},
]


def make_app(db, cfg, recorder):
    app = FastAPI(title="ParkWait home server", version=__version__, docs_url=None, redoc_url=None, openapi_url=None)
    misses = defaultdict(deque)

    def auth(request: Request):
        ip = request.client.host if request.client else "?"
        q = misses[ip]
        t = time.time()
        while q and q[0] < t - 600:
            q.popleft()
        if len(q) >= 20:
            raise HTTPException(429, "Too many wrong keys from this address; try again in 10 minutes")
        h = request.headers.get("authorization", "")
        tok = h[7:] if h.lower().startswith("bearer ") else request.query_params.get("token", "")
        if tok.startswith("pw1."):
            tok = tok.split(".")[1]
        name = keys.who(tok)
        if not name:
            q.append(t)
            raise HTTPException(401, "Key needed")
        request.state.person = name
        clients.seen(name, ip, request.headers.get("x-parkwait-device") or request.headers.get("user-agent", ""),
                     request.url.path)

    def park_or_404(park_id):
        p = db.one("SELECT id, name, destination, tz, lat, lon FROM parks WHERE id=?", (park_id,))
        if not p:
            raise HTTPException(404, "Unknown park")
        return p

    def day(s):
        try:
            return date.fromisoformat(s) if s else date.today()
        except ValueError:
            raise HTTPException(400, "Date must be YYYY-MM-DD")

    @app.get("/health")
    def health():
        return {"ok": True, "version": __version__}

    @app.get("/v1/status", dependencies=[Depends(auth)])
    def status():
        # Counts come from the recorder's last background count, so this answers at once even while
        # history is importing or the model is training (both hold the database for a long time).
        sm = recorder.summary() or {}
        return {"version": __version__, "readings": sm.get("readings") or {"n": 0, "first": None, "last": None},
                "by_source": sm.get("by_source") or [], "model": sm.get("model"),
                "network": recorder.network(), "history": sm.get("history") or [], "counted": sm.get("counted"),
                "jobs": dict(recorder.status), "imports": sm.get("imports") or [],
                "sources": SOURCES, "attribution": ATTRIBUTION, "estimates_note": "Forecasts are estimates."}

    @app.get("/v1/parks", dependencies=[Depends(auth)])
    def parks():
        out = []
        for p in db.query("SELECT id, name, destination, tz, lat, lon FROM parks ORDER BY destination, name"):
            p["baseline"] = analysis.baseline(db, p["id"])
            out.append(p)
        return {"parks": out, "attribution": ATTRIBUTION}

    @app.get("/v1/parks/{park_id}/live", dependencies=[Depends(auth)])
    def live(park_id: str):
        park_or_404(park_id)
        rows = db.query(
            "SELECT e.id, e.name, e.type, e.land, e.lat, e.lon, r.ts, r.status, r.standby, r.single, r.return_state, r.paid_price "
            "FROM entities e JOIN readings r ON r.entity_id=e.id AND r.source='themeparks' "
            "AND r.ts=(SELECT MAX(ts) FROM readings WHERE entity_id=e.id AND source='themeparks') "
            "WHERE e.park_id=? AND r.ts > ?", (park_id, now() - 3600))
        return {"park_id": park_id, "items": rows, "attribution": ATTRIBUTION}

    @app.get("/v1/days", dependencies=[Depends(auth)])
    def days(n: int = Query(14, ge=1, le=16)):
        return {"days": analysis.days_ahead(db, n), "estimate": True}

    soon_cache = {}

    def soon_now(park_id):
        """The next-hour ride model's answer for a park, worked out at most once a minute."""
        hit = soon_cache.get(park_id)
        if hit and now() - hit[0] < 60:
            return hit[1]
        trained = getattr(recorder, "soon", None)
        rides = soon.predict(db, trained, park_id) if trained else None
        soon_cache[park_id] = (now(), rides)
        return rides

    @app.get("/v1/parks/{park_id}/heatmap", dependencies=[Depends(auth)])
    def heatmap(park_id: str, at: int | None = None, ahead: int | None = None):
        park_or_404(park_id)
        out = analysis.heatmap(db, park_id, at)
        if ahead:
            rides = soon_now(park_id) or []
            pts = []
            for r in rides:
                if r["lat"] is None or r["lon"] is None:
                    continue
                a = min(r["ahead"], key=lambda x: abs(x["in"] - ahead))
                pts.append({"id": r["id"], "name": r["name"], "lat": r["lat"], "lon": r["lon"],
                            "minutes": a["minutes"], "land": r["land"]})
            if pts:
                out["points"] = pts
                out["source"] = f"predicted {ahead} min ahead"
        out["context"] = soon.park_context(db, park_id)
        out["closures"] = soon.closure_zones(db, park_id)
        return out

    @app.get("/v1/parks/{park_id}/soon", dependencies=[Depends(auth)])
    def soon_rides(park_id: str):
        park_or_404(park_id)
        rides = soon_now(park_id)
        rep = (getattr(recorder, "soon", None) or {}).get("report")
        return {"park_id": park_id, "rides": rides or [], "ready": rides is not None,
                "measured": rep, **soon.park_context(db, park_id), "closures": soon.closure_zones(db, park_id)}

    @app.get("/v1/parks/{park_id}/flow", dependencies=[Depends(auth)])
    def flow(park_id: str, d: str | None = Query(None, alias="date")):
        park_or_404(park_id)
        return {**analysis.flow(db, park_id, day(d)), "estimate": True}

    @app.get("/v1/parks/{park_id}/typical", dependencies=[Depends(auth)])
    def typical(park_id: str):
        park_or_404(park_id)
        return {"park_id": park_id, "cells": analysis.typical_week(db, park_id), "baseline": analysis.baseline(db, park_id)}

    @app.get("/v1/parks/{park_id}/best", dependencies=[Depends(auth)])
    def best(park_id: str, d: str | None = Query(None, alias="date")):
        park_or_404(park_id)
        return {"park_id": park_id, "rides": analysis.ride_best_times(db, park_id, day(d)), "estimate": True}

    @app.get("/v1/rides/{entity_id}/forecast", dependencies=[Depends(auth)])
    def ride_forecast(entity_id: str, d: str | None = Query(None, alias="date")):
        e = db.one("SELECT id, park_id, name FROM entities WHERE id=?", (entity_id,))
        if not e:
            raise HTTPException(404, "Unknown ride")
        d0 = day(d)
        lo = int(__import__("datetime").datetime(d0.year, d0.month, d0.day).timestamp()) - 86400
        rows = db.query("SELECT ts, minutes FROM forecasts WHERE entity_id=? AND ts BETWEEN ? AND ?",
                        (entity_id, lo, lo + 3 * 86400))
        return {**e, "points": rows, "estimate": True}

    @app.get("/v1/parks/{park_id}/predictions", dependencies=[Depends(auth)])
    def predictions(park_id: str, days: int = Query(7, ge=1, le=14)):
        park_or_404(park_id)
        return {**analysis.predictions(db, park_id, days), "estimate": True}

    @app.post("/v1/parks/{park_id}/plan", dependencies=[Depends(auth)])
    async def plan(park_id: str, request: Request):
        park_or_404(park_id)
        body = await request.json() if await request.body() else {}
        ids = body.get("rides") if isinstance(body.get("rides"), list) else None
        return {**analysis.plan(db, park_id, day(body.get("date")), ids), "estimate": True}

    @app.post("/v1/parks/{park_id}/bands", dependencies=[Depends(auth)])
    async def bands_post(park_id: str, request: Request):
        park_or_404(park_id)
        try:
            body = await request.json()
            n = int(body["bands"])
        except Exception:
            raise HTTPException(400, "Send {\"bands\": number}")
        device = request.headers.get("x-parkwait-device") or getattr(request.state, "person", "?")
        return analysis.band_record(db, park_id, device, n, body.get("window_s", 60), body.get("ts"))

    @app.get("/v1/parks/{park_id}/bands", dependencies=[Depends(auth)])
    def bands_get(park_id: str):
        park_or_404(park_id)
        return analysis.band_density(db, park_id)

    @app.post("/v1/parks/{park_id}/ride-times", dependencies=[Depends(auth)])
    async def ride_times_post(park_id: str, request: Request):
        park_or_404(park_id)
        try:
            body = await request.json()
            ride, stayed = str(body["ride"]), float(body["stayed"])
        except Exception:
            raise HTTPException(400, "Send {\"ride\": id, \"stayed\": minutes}")
        device = request.headers.get("x-parkwait-device") or getattr(request.state, "person", "?")
        return analysis.ride_time_record(db, park_id, device, ride, body.get("ts"), stayed, body.get("posted"),
                                         body.get("projected"), body.get("bands"))

    @app.get("/v1/busy", dependencies=[Depends(auth)])
    def busy():
        return {**analysis.busy_correction(db), "estimate": True}

    @app.post("/v1/parks/{park_id}/beacons", dependencies=[Depends(auth)])
    async def beacons_post(park_id: str, request: Request):
        park_or_404(park_id)
        try:
            body = await request.json()
            reads = body["reads"]
            assert isinstance(reads, list)
        except Exception:
            raise HTTPException(400, "Send {\"reads\": [...]}")
        device = request.headers.get("x-parkwait-device") or getattr(request.state, "person", "?")
        return analysis.beacon_record(db, park_id, device, reads)

    @app.get("/v1/parks/{park_id}/beacons", dependencies=[Depends(auth)])
    def beacons_get(park_id: str):
        park_or_404(park_id)
        return analysis.beacon_places(db, park_id)

    @app.get("/", response_class=HTMLResponse, dependencies=[Depends(auth)])
    def page():
        s = status()
        rows = "".join(f"<tr><td>{escape(k)}</td><td>{'ok' if v.get('ok') else escape(v.get('error', ''))}</td></tr>"
                       for k, v in s["jobs"].items())
        m = s["model"] or {}
        mae = f"{m['holdout_mae']:.1f} min" if m.get("holdout_mae") is not None else "not measured yet"
        return f"""<!doctype html><meta name=viewport content="width=device-width"><title>ParkWait server</title>
<style>body{{font:15px system-ui;margin:2em;max-width:44em}}td{{padding:2px 12px 2px 0}}</style>
<h1>ParkWait server {__version__}</h1>
<p>{s['readings']['n']} readings stored. Model: {escape(str(m.get('device', 'not trained yet')))}, typical miss {mae}.</p>
<p>{escape(s['network'].get('message', ''))}</p>
<table>{rows}</table>
<p>Forecasts are estimates.</p>
<p><a href="{ATTRIBUTION['url']}">{ATTRIBUTION['text']}</a></p>"""

    return app
