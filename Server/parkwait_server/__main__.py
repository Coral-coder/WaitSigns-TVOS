import argparse
import threading

from . import keys, tls
from .config import Config, data_dir
from .db import DB


def main():
    ap = argparse.ArgumentParser(prog="parkwait_server")
    ap.add_argument("--once", action="store_true", help="sync parks, poll once, print counts and exit")
    ap.add_argument("--train", action="store_true", help="train and forecast now, then exit")
    ap.add_argument("--add-key", metavar="NAME", help="make a new key for one person and print it")
    ap.add_argument("--revoke-key", metavar="NAME", help="stop one person's key")
    ap.add_argument("--keys", action="store_true", help="list who has a key and print each key")
    a = ap.parse_args()
    cfg = Config.load()
    keys.ensure("owner", cfg.token)
    if a.add_key or a.revoke_key or a.keys:
        fp = tls.fingerprint()
        if a.add_key:
            print(keys.pairing(keys.add(a.add_key), fp))
        if a.revoke_key:
            print("revoked" if keys.revoke(a.revoke_key) else "no key with that name")
        if a.keys:
            for name, k in keys.load().items():
                print(f"{name}: {keys.pairing(k['token'], fp)}")
        return
    db = DB(data_dir() / "parkwait.db")
    from .scheduler import Recorder
    rec = Recorder(db, cfg)
    if a.once:
        from .sources import themeparks, queuetimes, weather
        rec.startup(history=False)
        rec._run("live", themeparks.poll_live, db)
        rec._run("queuetimes", queuetimes.poll, db)
        rec._run("weather", weather.refresh_forecast, db)
        for k, v in rec.status.items():
            print(k, v)
        return
    if a.train:
        rec.retrain()
        print(rec.status)
        return
    import uvicorn
    from .api import make_app
    cert, key = tls.ensure()
    threading.Thread(target=rec.loop, daemon=True, name="recorder").start()
    from . import updater
    updater.start()
    _firewall(cfg.port)
    try:
        uvicorn.run(make_app(db, cfg, rec), host=cfg.host, port=cfg.port, log_level="warning",
                    ssl_certfile=str(cert), ssl_keyfile=str(key))
    finally:
        if rec.mapper:
            rec.mapper.remove()


def _firewall(port):
    """The installed server keeps its own firewall rule right (it runs as SYSTEM), so updates need no window."""
    import os
    import sys
    from pathlib import Path
    if os.name != "nt" or not getattr(sys, "frozen", False):
        return
    from . import firewall, updater
    exe = updater.installed_exe()
    try:
        if Path(sys.executable).resolve() != exe.resolve():
            return
    except OSError:
        return
    threading.Thread(target=firewall.ensure, args=(exe, port), daemon=True, name="firewall").start()


if __name__ == "__main__":
    main()
