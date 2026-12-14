import argparse
import threading

from .config import Config, data_dir
from .db import DB


def main():
    ap = argparse.ArgumentParser(prog="parkwait_server")
    ap.add_argument("--once", action="store_true", help="sync parks, poll once, print counts and exit")
    ap.add_argument("--train", action="store_true", help="train and forecast now, then exit")
    a = ap.parse_args()
    cfg = Config.load()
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
    threading.Thread(target=rec.loop, daemon=True, name="recorder").start()
    uvicorn.run(make_app(db, cfg, rec), host=cfg.host, port=cfg.port, log_level="warning")


if __name__ == "__main__":
    main()
