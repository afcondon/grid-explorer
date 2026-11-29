# Server.Env: the process environment.

import os


def envIntImpl(name, fallback):
    raw = os.environ.get(name)
    if raw is None or raw == "":
        return fallback
    try:
        return int(raw)
    except ValueError:
        raise SystemExit(f"{name}={raw!r} is not an integer")


def envStringImpl(name, fallback):
    raw = os.environ.get(name)
    if raw is None or raw == "":
        return fallback
    return raw
