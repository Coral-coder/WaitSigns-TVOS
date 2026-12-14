"""One key per person. Each key is a random token; a person's app sends it on every call.

Keys live in data\\keys.json. Revoking a key stops that person at once and leaves the others working.
"""
import hmac
import json
import secrets
import threading
import time

from .config import data_dir

_lock = threading.Lock()


def _path():
    return data_dir() / "keys.json"


def load():
    p = _path()
    if p.exists():
        try:
            return json.loads(p.read_text(encoding="utf-8"))
        except ValueError:
            return {}
    return {}


def _save(keys):
    tmp = _path().with_suffix(".tmp")
    tmp.write_text(json.dumps(keys, indent=2), encoding="utf-8")
    tmp.replace(_path())


def ensure(name, token=None):
    """Adds a key for this name if there isn't one, and returns its token."""
    with _lock:
        keys = load()
        if name not in keys:
            keys[name] = {"token": token or secrets.token_urlsafe(32), "created": int(time.time())}
            _save(keys)
        return keys[name]["token"]


def add(name):
    with _lock:
        keys = load()
        keys[name] = {"token": secrets.token_urlsafe(32), "created": int(time.time())}
        _save(keys)
        return keys[name]["token"]


def revoke(name):
    with _lock:
        keys = load()
        gone = keys.pop(name, None) is not None
        _save(keys)
        return gone


def who(token):
    """The name whose key this is, or None."""
    if not token:
        return None
    for name, k in load().items():
        if hmac.compare_digest(token, k.get("token", "")):
            return name
    return None


def pairing(token, fingerprint):
    """What a person types into ParkWait's Key field: the token plus the server's certificate fingerprint."""
    return f"pw1.{token}.{fingerprint}"
