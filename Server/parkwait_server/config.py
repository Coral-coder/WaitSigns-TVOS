import json
import os
import secrets
import sys
from dataclasses import dataclass, field, asdict
from pathlib import Path


def data_dir() -> Path:
    base = os.environ.get("PARKWAIT_DATA")
    if base:
        p = Path(base)
    elif os.name == "nt" and getattr(sys, "frozen", False):
        # The .exe keeps its data where the older install.ps1 setup kept it, so history carries over.
        p = Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "ParkWaitServer" / "data"
    elif os.name == "nt":
        p = Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "ParkWaitServer" / "data"
    else:
        p = Path.home() / ".parkwait-server"
    p.mkdir(parents=True, exist_ok=True)
    return p


@dataclass
class Config:
    # ThemeParks.wiki destinations to follow, matched by name.
    destinations: list = field(default_factory=lambda: ["Walt Disney World", "Disneyland Resort", "Universal Orlando"])
    # Opened on the router with UPnP so people can reach it from anywhere. Never 8999.
    port: int = 58737
    upnp: bool = True
    host: str = "0.0.0.0"
    poll_minutes: int = 5
    # TouringPlans released ride files (personal, non-commercial use). Names as TouringPlans publishes them.
    touringplans_base: str = "https://cdn.touringplans.com/datasets/"
    touringplans_files: list = field(default_factory=lambda: [
        "alien_saucers.csv", "dinosaur.csv", "expedition_everest.csv", "flight_of_passage.csv",
        "kilimanjaro_safaris.csv", "navi_river.csv", "pirates_of_caribbean.csv", "rock_n_rollercoaster.csv",
        "7_dwarfs_train.csv", "slinky_dog.csv", "soarin.csv", "spaceship_earth.csv", "splash_mountain.csv",
        "toy_story_mania.csv", "metadata.csv",
    ])
    forecast_days: int = 14
    train_hour_local: int = 3
    token: str = ""

    @staticmethod
    def load() -> "Config":
        path = data_dir() / "config.json"
        cfg = Config()
        if path.exists():
            raw = json.loads(path.read_text(encoding="utf-8"))
            for k, v in raw.items():
                if hasattr(cfg, k):
                    setattr(cfg, k, v)
        if not cfg.token:
            cfg.token = secrets.token_urlsafe(32)
        if cfg.port in (8737, 8999):  # 1.0 used 8737 for Tailscale; 8999 is never used
            cfg.port = 58737
        path.write_text(json.dumps(asdict(cfg), indent=2), encoding="utf-8")
        (data_dir() / "token.txt").write_text(cfg.token, encoding="utf-8")
        return cfg
