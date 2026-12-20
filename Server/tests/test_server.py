"""Offline checks with made-up rows in a temporary database (test fixtures only; nothing here ships as data)."""
import os
import tempfile
import time
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest

os.environ["PARKWAIT_DATA"] = tempfile.mkdtemp()

from parkwait_server import analysis  # noqa: E402
from parkwait_server.calendar_features import day_features  # noqa: E402
from parkwait_server.config import Config, data_dir  # noqa: E402
from parkwait_server.db import DB  # noqa: E402

TZ = ZoneInfo("America/New_York")


@pytest.fixture()
def db():
    d = DB(data_dir() / f"t{time.time_ns()}.db")
    d.execute("INSERT INTO parks VALUES('p1','Park One','Dest','America/New_York',28.4,-81.5,6)")
    d.execute("INSERT INTO parks VALUES('p2','Park Two','Dest','America/New_York',28.3,-81.6,5)")
    for i in range(3):
        d.execute("INSERT INTO entities VALUES(?,?,?,?,?,?,?)", (f"r{i}", "p1", f"Ride {i}", "ATTRACTION", 28.4 + i / 1000, -81.5, "Land A" if i < 2 else "Land B"))
    d.execute("INSERT INTO entities VALUES('q0','p2','Ride Q','ATTRACTION',28.3,-81.6,'Land Q')")
    today = datetime.now(TZ).date()
    rows, frows = [], []
    for k in range(-30, 0):
        day0 = datetime(*(today + timedelta(days=k)).timetuple()[:3], 9, tzinfo=TZ)
        for h in range(0, 12 * 4):
            ts = int(day0.timestamp()) + h * 900
            for i in range(3):
                rows.append((ts, f"r{i}", "p1", "themeparks", "OPERATING", 10 + 10 * i + h % 8, None, None, None, None))
            rows.append((ts, "q0", "p2", "themeparks", "OPERATING", 20, None, None, None, None))
    for k in range(0, 3):
        day0 = datetime(*(today + timedelta(days=k)).timetuple()[:3], 9, tzinfo=TZ)
        for h in range(0, 12 * 4):
            ts = int(day0.timestamp()) + h * 900
            for i in range(3):
                frows.append((f"r{i}", "p1", ts, 15.0 + 10 * i + (h % 8)))
            frows.append(("q0", "p2", ts, 40.0))
    d.executemany("INSERT INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)", rows)
    d.executemany("INSERT INTO forecasts VALUES(?,?,?,?)", frows)
    return d


def test_calendar():
    f = day_features(date(2026, 12, 25))
    assert f["holiday"] == 1 and f["holiday_name"]
    assert day_features(date(2026, 12, 14))["weekday"] == 0


def test_config_token():
    c = Config.load()
    assert len(c.token) > 20 and (data_dir() / "token.txt").read_text() == c.token
    assert c.port != 8999 and 50000 <= c.port <= 59999


def test_keys_and_pairing():
    from parkwait_server import keys
    t = keys.add("someone")
    assert keys.who(t) == "someone" and keys.who("nope") is None
    p = keys.pairing(t, "ab" * 32)
    assert p.startswith("pw1.") and p.split(".")[1] == t
    assert keys.revoke("someone") and keys.who(t) is None


def test_tls_fingerprint():
    from parkwait_server import tls
    fp = tls.fingerprint()
    assert len(fp) == 64 and fp == tls.fingerprint()


def test_upnp_description_parse():
    from parkwait_server.upnp import control_url
    xml = """<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device><deviceList><device>
    <deviceList><device><serviceList><service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
    <controlURL>/ctl/IPConn</controlURL></service></serviceList></device></deviceList></device></deviceList></device></root>"""
    url, st = control_url("http://192.168.1.1:5000/rootDesc.xml", xml)
    assert url == "http://192.168.1.1:5000/ctl/IPConn" and st.endswith("WANIPConnection:1")
    assert control_url("http://x/", '<root xmlns="urn:schemas-upnp-org:device-1-0"/>') is None


def test_baseline_and_days(db):
    b = analysis.baseline(db, "p1")
    assert b and b["days"] == 30
    days = analysis.days_ahead(db, 3)
    assert len(days) == 3
    assert days[0]["parks"][0]["park_id"] in ("p1", "p2")
    assert all(p["index"] is not None for p in days[0]["parks"])


def test_heatmap_flow_typical(db):
    hm = analysis.heatmap(db, "p1")
    assert hm["source"] == "forecast" or hm["points"]
    fl = analysis.flow(db, "p1", datetime.now(TZ).date() + timedelta(days=1))
    assert set(fl["lands"]) == {"Land A", "Land B"}
    tw = analysis.typical_week(db, "p1")
    assert tw and all(0 <= c["weekday"] <= 6 for c in tw)


def test_best_and_plan(db):
    d = datetime.now(TZ).date() + timedelta(days=1)
    best = analysis.ride_best_times(db, "p1", d)
    assert len(best) == 3 and len(best[0]["best"]) == 3
    plan = analysis.plan(db, "p1", d)
    assert {s["id"] for s in plan["steps"]} == {"r0", "r1", "r2"}
    assert [s["at"] for s in plan["steps"]] == sorted(s["at"] for s in plan["steps"])


def test_api(db):
    from fastapi.testclient import TestClient
    from parkwait_server.api import make_app

    from parkwait_server import keys

    class Rec:
        status = {"live": {"ok": True}}

        def network(self):
            return {"ok": False, "message": "UPnP: test"}

        def history_report(self):
            return []

        def summary(self):
            return {"readings": {"n": 7, "first": 1, "last": 2}, "history": [{"what": "waits from touringplans", "rows": 7}]}
    cfg = Config.load()
    c = TestClient(make_app(db, cfg, Rec()))
    assert c.get("/health").status_code == 200
    assert c.get("/v1/parks").status_code == 401
    tok = keys.add("tester")
    h = {"Authorization": f"Bearer {keys.pairing(tok, 'cd' * 32)}"}
    st = c.get("/v1/status", headers=h).json()
    assert st["network"]["message"] == "UPnP: test"
    assert st["readings"]["n"] == 7 and st["history"][0]["rows"] == 7 and st["by_source"] == []
    h = {"Authorization": f"Bearer {tok}"}
    r = c.get("/v1/parks", headers=h).json()
    assert r["attribution"]["text"] == "Powered by Queue-Times.com" and len(r["parks"]) == 2
    assert c.get("/v1/days?n=2", headers=h).json()["days"]
    assert c.get("/v1/parks/p1/heatmap", headers=h).status_code == 200
    assert c.get("/v1/parks/nope/heatmap", headers=h).status_code == 404
    assert c.post("/v1/parks/p1/plan", headers=h, json={}).status_code == 200
    pr = c.get("/v1/parks/p1/predictions?days=2", headers=h).json()
    assert pr["park_id"] == "p1" and len(pr["days"]) == 2 and pr["days"][0]["rides"]
    assert c.get("/v1/parks/nope/predictions", headers=h).status_code == 404
    assert "Queue-Times" in c.get("/", headers=h).text
    # MagicBand counts from a phone: stored per park and read back as the newest 15 minutes.
    r = c.post("/v1/parks/p1/bands", headers={**h, "X-ParkWait-Device": "iPhone"}, json={"bands": 42, "window_s": 60})
    assert r.status_code == 200 and r.json()["bands"] == 42
    assert c.post("/v1/parks/p1/bands", headers=h, json={"nope": 1}).status_code == 400
    assert c.post("/v1/parks/nope/bands", headers=h, json={"bands": 1}).status_code == 404
    assert c.post("/v1/parks/p1/bands", json={"bands": 1}).status_code == 401
    d = c.get("/v1/parks/p1/bands", headers=h).json()
    assert d["now"]["bands"] == 42 and d["stored"] == 1 and d["today"][0]["bands"] == 42
    # Beacon sightings tied to the phone's GPS fix; a bad fix or a broken read is skipped.
    reads = [{"b": "U1", "p": "e40a01", "r": -60 - i, "lat": 28.4180 + i * 1e-6, "lon": -81.5810, "acc": 5, "ts": 0}
             for i in range(4)] + [{"b": "U1", "r": -50, "lat": 28.5, "lon": -81.5, "acc": 80}, {"b": "U2"}]
    r = c.post("/v1/parks/p1/beacons", headers={**h, "X-ParkWait-Device": "iPhone"}, json={"reads": reads})
    assert r.status_code == 200 and r.json()["stored"] == 4 and r.json()["skipped"] == 2
    assert c.post("/v1/parks/p1/beacons", headers=h, json={"nope": 1}).status_code == 400
    assert c.post("/v1/parks/nope/beacons", headers=h, json={"reads": []}).status_code == 404
    assert c.post("/v1/parks/p1/beacons", json={"reads": []}).status_code == 401
    b = {x["id"]: x for x in c.get("/v1/parks/p1/beacons", headers=h).json()["beacons"]}
    assert set(b) == {"U1", "payload:E40A01"} and b["U1"]["reads"] == 4 and b["U1"]["spread_m"] < 1


def test_predictions_for_the_app(db):
    import json
    db.execute("INSERT INTO model_runs VALUES(?,?,?,?,?,?,?)", (1000, "lightgbm cpu", 500, 10, 6.25, 50, "trees"))
    db.execute("INSERT OR REPLACE INTO model_info VALUES('same_day', ?)", (json.dumps({"15": 0.9, "60": 0.6}),))
    p = analysis.predictions(db, "p1", 3)
    assert p["model"]["miss"] == 6.25 and p["model"]["same_day"]["60"] == 0.6
    assert len(p["days"]) == 3 and p["days"][0]["date"] == datetime.now(TZ).date().isoformat()
    today = p["days"][0]
    assert {r["id"] for r in today["rides"]} == {"r0", "r1", "r2"} and today["ride_count"] == 3
    assert "rides" not in p["days"][1]
    # The park curve is the average of its rides at each quarter-hour.
    first = today["park"][0]
    vals = [pt["minutes"] for r in today["rides"] for pt in r["points"] if pt["ts"] == first["ts"]]
    assert abs(first["minutes"] - sum(vals) / len(vals)) < 0.06
    assert analysis.predictions(db, "nope", 3)["days"] == []


def test_model_trains(db):
    torch = pytest.importorskip("torch")
    from parkwait_server import model
    trained = model.train(db, max_minutes=1)
    assert trained is not None
    assert db.one("SELECT * FROM model_runs")["rows"] > 0
    today = datetime.now(TZ).date()
    for k in range(3):
        d = today + timedelta(days=k)
        o = datetime(d.year, d.month, d.day, 9, tzinfo=TZ)
        db.execute("INSERT OR REPLACE INTO hours VALUES(?,?,?,?,?)", ("p1", d.isoformat(), int(o.timestamp()), int(o.timestamp()) + 12 * 3600, "OPERATING"))
    n = model.forecast(db, model.train(db, max_minutes=1) or trained, days=3)
    assert n > 0


def test_trees_train(db):
    pytest.importorskip("lightgbm")
    from parkwait_server import model_gbm
    trained = model_gbm.train(db, max_minutes=1)
    assert trained is not None and trained["kind"] == "lightgbm"
    today = datetime.now(TZ).date()
    for k in range(3):
        d = today + timedelta(days=k)
        o = datetime(d.year, d.month, d.day, 9, tzinfo=TZ)
        db.execute("INSERT OR REPLACE INTO hours VALUES(?,?,?,?,?)", ("p1", d.isoformat(), int(o.timestamp()), int(o.timestamp()) + 12 * 3600, "OPERATING"))
    trained["ctx"] = __import__("parkwait_server.model", fromlist=["Context"]).Context(db)
    assert model_gbm.forecast(db, trained, days=3) > 0
    import json
    info = analysis.model_info(db)
    assert info["miss"] is not None and set(info["miss_by_days"]) == {"1", "2", "7", "14"}
    assert info["same_day_miss"]["60"]["miss"] >= 0
    assert db.one("SELECT value FROM model_info WHERE key='features'")["value"] == "lags-2"
    assert trained["now_booster"] is not None

    # Same day: a reading 10 minutes ago moves the rest of today's curve for that ride, up to 6 hours out.
    t = int(datetime(today.year, today.month, today.day, 13, 7, tzinfo=TZ).timestamp())
    for back in (0, 15, 30, 60):
        db.execute("INSERT INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)",
                   (t - 600 - back * 60, "r0", "p1", "themeparks", "OPERATING", 90, None, None, None, None))
    before = {r["ts"]: r["minutes"] for r in db.query("SELECT ts, minutes FROM forecasts WHERE entity_id='r0'")}
    n = model_gbm.same_day(db, trained, t=t)
    assert n == 24  # every quarter-hour from 15 minutes to 6 hours after the newest reading
    after = {r["ts"]: r["minutes"] for r in db.query("SELECT ts, minutes FROM forecasts WHERE entity_id='r0'")}
    moved = [ts for ts in after if after[ts] != before.get(ts)]
    s0 = (t - 600) // 900 * 900
    assert min(moved) == s0 + 900 and max(moved) == s0 + 360 * 60
    assert all(v >= 0 for v in after.values())
    # Only that ride had a reading in the last half hour.
    assert model_gbm.same_day(db, trained, t=t + 3 * 3600) == 0
    assert json.loads(db.one("SELECT value FROM model_info WHERE key='same_day'")["value"]) == {}


def test_lag_features_only_see_the_nights_before():
    import numpy as np
    from parkwait_server import lagfeatures as lag
    # One ride, one park, waits equal to the day number, at 10 AM, on days 100..139.
    day = np.arange(100, 140)
    w = day.astype(float)
    z = np.zeros(len(day), np.int64)
    t = lag.LagTables(z, z, day, np.full(len(day), 10), w)
    F = t.features(np.array([0, 0]), np.array([0, 0]), np.array([130, 130]), np.array([10, 10]), np.array([1, 14]))
    col = {n: i for i, n in enumerate(lag.FEATURES)}
    assert F[0, col["o_ride1"]] == 129 and F[1, col["o_ride1"]] == 116
    assert F[0, col["o_ride7"]] == np.mean(np.arange(123, 130))
    assert F[0, col["o_rh28"]] == np.mean(np.arange(102, 130))
    assert F[0, col["dow"]] == np.mean([123, 116, 109, 102])  # same weekday, 1 to 4 weeks back
    assert F[1, col["dow"]] == np.mean([116, 109, 102])  # 2 to 5 weeks back (day 95 has no reading)
    assert np.isnan(F[0, col["ly_ride"]])
    # Nothing from the day itself or later.
    G = t.features(np.array([0]), np.array([0]), np.array([150]), np.array([10]), np.array([1]))
    assert np.isnan(G[0, col["o_ride1"]]) and G[0, col["o_ride28"]] == np.mean(np.arange(122, 140))


def test_history_park_hours(db, monkeypatch):
    from parkwait_server.sources import touringplans
    db.execute("INSERT INTO parks VALUES('mk','Magic Kingdom Park','WDW','America/New_York',28.4,-81.6,6)")
    csv_text = ("DATE,MKOPEN,MKCLOSE,EPOPEN,EPCLOSE\n"
                "11/05/2017,9:00,23:00,9:00,21:00\n"
                "12/31/2017,8:00,1:00,9:00,24:00\n"
                "bad,9:00,22:00,,\n")
    monkeypatch.setattr(touringplans, "_download", lambda url: csv_text)
    assert touringplans.import_park_hours(db, "https://example.invalid/") == "2 park days"
    h = {r["date"]: r for r in db.query("SELECT * FROM hours WHERE park_id='mk'")}
    nov = h["2017-11-05"]
    assert nov["close_ts"] - nov["open_ts"] == 14 * 3600
    assert datetime.fromtimestamp(nov["open_ts"], TZ).hour == 9
    assert h["2017-12-31"]["close_ts"] - h["2017-12-31"]["open_ts"] == 17 * 3600  # closes 1 AM next day
    assert touringplans.import_park_hours(db, "https://example.invalid/") == "already imported"


def test_wrong_keys_are_slowed():
    from fastapi.testclient import TestClient
    from parkwait_server.api import make_app

    class Rec:
        status = {}
    d = DB(data_dir() / f"w{time.time_ns()}.db")
    c = TestClient(make_app(d, Config.load(), Rec()))
    codes = [c.get("/v1/parks", headers={"Authorization": "Bearer wrong"}).status_code for _ in range(22)]
    assert codes[0] == 401 and codes[-1] == 429


def test_pairing_link_and_devices():
    from urllib.parse import parse_qs, urlparse
    from parkwait_server import clients, keys, winapp
    tok = keys.ensure("tester")
    link = winapp.pairing_link("tester", tok, "a" * 64, "73.12.34.56", "192.168.1.20", 58737)
    u = urlparse(link)
    q = {k: v[0] for k, v in parse_qs(u.query).items()}
    assert u.scheme == "parkwait" and u.netloc == "pair"
    assert q["key"] == f"pw1.{tok}.{'a' * 64}" and q["host"] == "73.12.34.56" and q["lan"] == "192.168.1.20"
    assert q["port"] == "58737"
    # A private address from a double-NAT router isn't offered as the internet address.
    assert "host=" not in winapp.pairing_link("tester", tok, "a" * 64, "10.0.0.2", "192.168.1.20", 58737)
    clients._written = 0
    clients.seen("tester", "198.51.100.4", "iPhone")
    assert any(c["person"] == "tester" and c["device"] == "iPhone" for c in clients.load())


def test_update_picks_newest_server_release():
    from parkwait_server import updater
    rel = [
        {"tag_name": "screensaver-v9.0.0", "assets": [{"name": "ParkWaitServer.exe"}]},
        {"tag_name": "server-v1.10.0", "assets": [{"name": "ParkWaitServer.exe", "size": 5}]},
        {"tag_name": "server-v1.9.3", "assets": [{"name": "ParkWaitServer.exe"}]},
        {"tag_name": "server-v2.0.0", "assets": [{"name": "other.zip"}]},
        {"tag_name": "server-v3.0.0", "draft": True, "assets": [{"name": "ParkWaitServer.exe"}]},
    ]
    v, asset = updater.newest(rel)
    assert v == "1.10.0" and asset["size"] == 5
    assert updater.vtuple("1.10.0") > updater.vtuple("1.9.3") > updater.vtuple("1.2")
    assert updater.newest([]) is None


def test_device_doing_words():
    from parkwait_server.clients import doing
    assert doing("/v1/status") == "Connection check"
    assert doing("/v1/parks/abc/heatmap") == "Heat map"
    assert doing("/v1/parks") == "Park list"
    assert doing("") == ""


def test_upnp_keeps_retrying_with_backoff():
    import threading
    from parkwait_server import upnp
    m = upnp.PortMapper(58737)
    calls, written = [], []
    stop = threading.Event()

    def fake_refresh():
        calls.append(1)
        m.fails += 1
        m.state = {"ok": False, "message": "UPnP: no answer", "fails": m.fails}
        if len(calls) >= 4:
            stop.set()
        return m.state

    m.refresh = fake_refresh
    waits = []
    stop.wait = lambda t=None: waits.append(t) or stop.is_set()
    m.run(stop, written.append)
    assert len(calls) == 4 and len(written) == 4
    assert waits[:3] == [15, 30, 60]
    assert all("next" in w for w in written)
    m.fails = 9
    assert m.wait_after() == 120
    m.state = {"ok": True}
    assert m.wait_after() == 20 * 60


def test_upnp_search_goes_out_on_this_pc():
    from parkwait_server import upnp
    ips = upnp.local_ipv4s()
    assert all(not ip.startswith("127.") for ip in ips)
    assert upnp.discover(timeout=0.5) == [] or True  # no router in the test box; must not raise


def test_qr_carries_every_home_address():
    from urllib.parse import parse_qs, urlparse
    from parkwait_server import keys, upnp, winapp
    tok = keys.ensure("tester")
    link = winapp.pairing_link("tester", tok, "a" * 64, None, ["192.168.1.20", "10.5.0.2"], 58737)
    q = parse_qs(urlparse(link).query)
    assert q["lan"] == ["192.168.1.20", "10.5.0.2"]  # older app builds read the first
    orig = upnp.local_ipv4s
    upnp.local_ipv4s = lambda: ["100.101.1.2", "172.20.0.1", "127.0.0.1", "169.254.3.3", "192.168.1.20"]
    try:
        assert upnp.home_addresses("192.168.1.20") == ["192.168.1.20", "172.20.0.1", "100.101.1.2"]
        # With no router answer, private home addresses come before VPN-style 100.64/10 ones.
        assert upnp.home_addresses(None) == ["172.20.0.1", "192.168.1.20", "100.101.1.2"]
    finally:
        upnp.local_ipv4s = orig


def test_update_now_and_every_ten_minutes(tmp_path, monkeypatch):
    from parkwait_server import updater
    assert updater.EVERY == 600
    monkeypatch.setattr(updater, "_now_path", lambda: tmp_path / "update-now.json")
    monkeypatch.setattr(updater.time, "sleep", lambda s: None)
    t = [0.0]
    monkeypatch.setattr(updater.time, "time", lambda: t.__setitem__(0, t[0] + 1) or t[0])
    assert updater._wait(5) is False
    (tmp_path / "update-now.json").write_text("{}")
    assert updater._wait(600) is True and not (tmp_path / "update-now.json").exists()


def test_status_counts_in_background(db):
    from parkwait_server.scheduler import Recorder
    cfg = Config.load()
    cfg.upnp = False
    rec = Recorder(db, cfg)
    assert rec.summary() is None
    sm = rec.summarize()
    assert sm["readings"]["n"] >= 0 and "history" in sm and rec.summary() is sm


def test_band_density(db):
    t0 = int(datetime.now(TZ).replace(hour=12, minute=0, second=0, microsecond=0).timestamp())
    # Two phones in the same quarter-hour average; a far-off phone clock takes the server's time.
    analysis.band_record(db, "p1", "a", 30, 60, ts=t0 + 60, now=t0 + 120)
    analysis.band_record(db, "p1", "b", 50, 60, ts=t0 + 120, now=t0 + 120)
    analysis.band_record(db, "p1", "c", 99999, 60, ts=t0 - 86400 * 5, now=t0 + 120)
    rows = db.query("SELECT ts, bands FROM band_counts WHERE device='c'")
    assert rows == [{"ts": t0 + 120, "bands": 5000}]
    # Yesterday at the same time: the usual.
    analysis.band_record(db, "p1", "a", 20, 60, ts=t0 - 86400 + 300, now=t0 - 86400 + 300)
    d = analysis.band_density(db, "p1", now=t0 + 300)
    assert d["today"][0]["ts"] == t0 and d["today"][0]["counts"] == 3
    assert d["now"]["counts"] == 3 and d["usual"] == {"bands": 20.0, "counts": 1}
    assert analysis.band_density(db, "p2", now=t0)["now"] is None


def _soon_history(db, days=200):
    """Made-up 10-minute readings for a park: three rides, one that stops now and then, a fireworks show
    each night, hourly weather with an afternoon storm on some days."""
    rng = __import__("random").Random(4)
    db.execute("INSERT INTO entities VALUES('f1','p1','Happily Ever After','SHOW',28.401,-81.5,'Land A')")
    end = datetime.now(TZ).date()
    rows, closures = [], []
    for k in range(-days, 1):
        d = end + timedelta(days=k)
        o = datetime(d.year, d.month, d.day, 9, tzinfo=TZ)
        db.execute("INSERT OR REPLACE INTO hours VALUES(?,?,?,?,?)", ("p1", d.isoformat(), int(o.timestamp()), int(o.timestamp()) + 12 * 3600, "OPERATING"))
        storm = rng.random() < 0.2
        for hr in range(24):
            ts = int(datetime(d.year, d.month, d.day, hr, tzinfo=TZ).timestamp())
            wet = storm and 14 <= hr <= 16
            db.execute("INSERT OR REPLACE INTO weather VALUES(?,?,?,?,?,?,?)", ("p1", ts, 30.0, 3.0 if wet else 0.0, 80 if wet else 5, 95 if wet else 1, "history"))
        fw = int(datetime(d.year, d.month, d.day, 20, tzinfo=TZ).timestamp())
        db.execute("INSERT OR REPLACE INTO shows VALUES(?,?,?,?,?,?,?)", ("f1", "p1", fw, fw + 18 * 60, "fireworks", "Happily Ever After", "touringplans"))
        stop_at = rng.randrange(12, 50) if rng.random() < 0.9 else None
        for s in range(72):
            ts = int(o.timestamp()) + s * 600
            hr = 9 + s // 6
            for i in range(3):
                w = 15 + 10 * i + 20 * (11 <= hr <= 17) + rng.randrange(0, 6)
                if storm and 14 <= hr <= 16:
                    w = max(5, w - 15)
                if i == 2 and stop_at is not None and stop_at <= s < stop_at + 4:
                    rows.append((ts, f"r{i}", "p1", "history", "DOWN", None, None, None, None, None))
                    continue
                rows.append((ts, f"r{i}", "p1", "history", "OPERATING", w, None, None, None, None))
    db.executemany("INSERT OR REPLACE INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)", rows)


def test_next_hour_model(db, monkeypatch):
    from parkwait_server import soon
    db.execute("DELETE FROM readings")
    _soon_history(db)
    monkeypatch.setattr(soon, "ROUNDS", 30)
    monkeypatch.setattr(soon, "TEST_DAYS", 30)
    t = soon.train(db)
    assert t["ok"], t
    rep = t["report"]
    for h in soon.HORIZONS:
        assert rep[f"miss_{h}"] >= 0 and f"miss_{h}_stays_same" in rep
    assert "stop_auc" in rep  # ride 2 stops on most days
    today = datetime.now(TZ).date()
    at = int(datetime(today.year, today.month, today.day, 13, 5, tzinfo=TZ).timestamp())
    rides = soon.predict(db, t, "p1", at)
    assert {r["id"] for r in rides} <= {"r0", "r1", "r2"} and rides
    r = rides[0]
    assert [a["in"] for a in r["ahead"]] == list(soon.HORIZONS)
    assert r["usual"] is not None and isinstance(r["abnormal"], bool)
    assert r["best_minutes"] <= r["minutes"] or not r["drop"]
    assert r["stop_risk"] is not None
    # Through the API the phone uses.
    from fastapi.testclient import TestClient
    from parkwait_server import keys
    from parkwait_server.api import make_app

    class Rec:
        soon = t
    c = TestClient(make_app(db, Config.load(), Rec()))
    h = {"Authorization": f"Bearer {keys.add('soon-tester')}"}
    s = c.get("/v1/parks/p1/soon", headers=h).json()
    assert s["ready"] is True and s["measured"]["miss_30"] >= 0 and "closures" in s and "down" in s
    hm = c.get("/v1/parks/p1/heatmap?ahead=30", headers=h)
    assert hm.status_code == 200 and "closures" in hm.json() and "context" in hm.json()


def test_show_kinds_and_closures(db):
    from parkwait_server import soon
    from parkwait_server.sources.themeparks import show_kind
    assert show_kind("Disney Starlight: Dream the Night Away") == "parade"
    assert show_kind("Happily Ever After") == "fireworks"
    assert show_kind("Fantasmic!") == "night show"
    assert show_kind("Mickey's Magical Friendship Faire") == "show"
    db.execute("INSERT INTO entities VALUES('f1','p1','Happily Ever After','SHOW',28.401,-81.5,'Land A')")
    t = int(time.time())
    db.execute("INSERT INTO shows VALUES(?,?,?,?,?,?,?)", ("f1", "p1", t + 600, t + 600 + 1080, "fireworks", "Happily Ever After", "themeparks"))
    z = soon.closure_zones(db, "p1", t)
    assert len(z) == 1 and z[0]["source"].startswith("AllEars") and z[0]["radius_m"] > 0
    assert soon.closure_zones(db, "p1", t + 7200) == []
    assert soon.park_context(db, "p1", t)["shows"][0]["kind"] == "fireworks"


def test_history_closures_and_shows(db, monkeypatch):
    from parkwait_server.sources import touringplans
    db.execute("INSERT INTO parks VALUES('mk','Magic Kingdom Park','WDW','America/New_York',28.4,-81.6,6)")
    meta = "DATE,MKOPEN,MKCLOSE,MKFIRET1,MKPRDDT1\n11/05/2017,9:00,23:00,21:00,15:00\n"
    monkeypatch.setattr(touringplans, "_download", lambda url: meta)
    assert touringplans.import_show_times(db, "https://example.invalid/") == "2 show times from 2 columns"
    kinds = {r["kind"] for r in db.query("SELECT kind FROM shows WHERE park_id='mk'")}
    assert kinds == {"fireworks", "parade"}
    fname = next(iter(touringplans.RIDES))
    ride_csv = ("date,datetime,SACTMIN,SPOSTMIN\n"
                "11/05/2017,2017-11-05 10:00:00,,30\n11/05/2017,2017-11-05 10:10:00,,-999\n"
                "11/05/2017,2017-11-05 10:20:00,,-999\n11/05/2017,2017-11-05 10:40:00,,25\n"
                "11/05/2017,2017-11-05 22:50:00,,-999\n11/06/2017,2017-11-06 09:00:00,,10\n")
    monkeypatch.setattr(touringplans, "_download", lambda url: ride_csv)
    park = touringplans.RIDES[fname][1]
    db.execute("INSERT OR IGNORE INTO parks VALUES('x1',?,'WDW','America/New_York',28.4,-81.6,6)", (park,))
    res = touringplans.import_closures(db, "https://example.invalid/", [fname])
    assert res[fname] == "1 closures", res  # the overnight -999 run is not a stop
    c = db.one("SELECT start_ts, end_ts FROM ride_closures")
    assert c["end_ts"] - c["start_ts"] == 30 * 60


def test_beacon_places(db):
    now = 1_800_000_000
    # A beacon heard from 40 m away (weak) and 2 m away (strong): it sits near the strong fixes.
    near = [{"b": "A", "p": "", "r": -55, "lat": 28.41800, "lon": -81.58100, "acc": 4, "ts": now} for _ in range(5)]
    far = [{"b": "A", "p": "", "r": -90, "lat": 28.41836, "lon": -81.58100, "acc": 4, "ts": now} for _ in range(20)]
    assert analysis.beacon_record(db, "p1", "a", near + far, now=now)["stored"] == 25
    a = analysis.beacon_places(db, "p1")["beacons"][0]
    assert a["id"] == "A" and abs(a["lat"] - 28.418) < 5e-5 and a["reads"] == 25 and a["best_rssi"] == -55
    # The same payload sent from two places far apart shows a wide spread, so it doesn't pin a place.
    two = [{"b": "B", "p": "EF0501", "r": -60, "lat": 28.4180, "lon": -81.5810, "acc": 4, "ts": now},
           {"b": "C", "p": "EF0501", "r": -60, "lat": 28.4200, "lon": -81.5810, "acc": 4, "ts": now},
           {"b": "C", "p": "EF0501", "r": -60, "lat": 28.4200, "lon": -81.5810, "acc": 4, "ts": now}]
    analysis.beacon_record(db, "p1", "a", two, now=now)
    p = {x["id"]: x for x in analysis.beacon_places(db, "p1", min_reads=3)["beacons"]}["payload:EF0501"]
    assert p["spread_m"] > 50
    # Old readings go after 60 days.
    analysis.beacon_record(db, "p1", "a", [], now=now + 61 * 86400)
    assert analysis.beacon_places(db, "p1")["stored"] == 0


def test_busy_correction(db):
    t0 = int(time.time())
    assert analysis.busy_correction(db)["ready"] is False
    # Made-up rides: 4 extra minutes for every 10 bands over the quietest.
    for i, b in enumerate([10, 20, 30, 40, 50, 60, 70, 80, 25, 45]):
        analysis.ride_time_record(db, "p1", "iPhone", f"r{i}", t0 - i * 600, 30 + 5 + 0.4 * b, 30, None, b, now=t0)
    analysis.ride_time_record(db, "p1", "iPhone", "nob", t0, 50, 30, None, None, now=t0)
    c = analysis.busy_correction(db, now=t0)
    # Clipping the far ends flattens the line a little.
    assert c["ready"] is True and c["rides"] == 10 and 0.3 < c["per_band"] <= 0.4
    assert c["typical_bands"] in (40, 45)


def test_busy_api(db):
    from fastapi.testclient import TestClient
    from parkwait_server.api import make_app

    from parkwait_server import keys

    class Rec:
        status = {"live": {"ok": True}}

        def network(self):
            return {"ok": False, "message": "UPnP: test"}

        def history_report(self):
            return []

        def summary(self):
            return {"readings": {"n": 0, "first": 1, "last": 2}, "history": []}
    c = TestClient(make_app(db, Config.load(), Rec()))
    h = {"Authorization": f"Bearer {keys.add('busy-tester')}"}
    r = c.post("/v1/parks/p1/ride-times", headers=h, json={"ride": "r1", "stayed": 42, "posted": 30, "bands": 55})
    assert r.status_code == 200
    assert c.post("/v1/parks/p1/ride-times", headers=h, json={"nope": 1}).status_code == 400
    assert c.post("/v1/parks/nope/ride-times", headers=h, json={"ride": "r1", "stayed": 1}).status_code == 404
    assert c.post("/v1/parks/p1/ride-times", json={"ride": "r1", "stayed": 1}).status_code == 401
    d = c.get("/v1/busy", headers=h).json()
    assert d["rides"] == 1 and d["ready"] is False and d["need"] == 8
