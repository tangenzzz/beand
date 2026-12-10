#!/usr/bin/env python3
"""Log every Socket.IO event of a Meticulous machine as JSONL.

Unlike tool/socket_test.dart this uses a wildcard handler, so events we do
not know about yet show up too. Intended for capturing purges, but works for
anything.

    pip install "python-socketio[client]"
    python3 tool/meticulous_log.py --label purge --note "run 1, no cup"

Optional: --purge-at 10 sends POST /api/v1/action/purge 10 s after connect.
Only use it when the machine is ready (portafilter in place, cup or drip
tray under it). Without it, start the purge at the machine.

Stop with Ctrl-C (or SIGTERM); the file is flushed on every line.

Each line is a JSON object:
    {"t": <s since start>, "wall": "<ISO time>", "event": "...", "data": ...}
The first line is {"event": "_meta", ...}. NaN/Infinity become null.
"""

import argparse
import datetime as dt
import json
import math
import os
import signal
import sys
import threading
import time
import urllib.request

import socketio

DEFAULT_HOST = "meticulousbriskagavenectar-011924.local"
LOG_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "logs")


def clean(value):
    """Replace NaN/Infinity so every line is valid JSON."""
    if isinstance(value, float) and not math.isfinite(value):
        return None
    if isinstance(value, dict):
        return {k: clean(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [clean(v) for v in value]
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--label", default="capture")
    parser.add_argument("--note", default="")
    parser.add_argument("--out", help="output file (default: tool/logs/...)")
    parser.add_argument("--duration", type=float, default=0,
                        help="stop after N seconds (0 = until Ctrl-C)")
    parser.add_argument("--purge-at", type=float, default=None,
                        help="send the purge action N seconds after connect")
    args = parser.parse_args()

    if args.out:
        path = args.out
    else:
        os.makedirs(LOG_DIR, exist_ok=True)
        stamp = dt.datetime.now().strftime("%Y-%m-%d_%H%M%S")
        path = os.path.join(LOG_DIR, f"{stamp}_{args.label}.jsonl")

    out = open(path, "w", encoding="utf-8")
    lock = threading.Lock()
    start = time.monotonic()
    counts = {}

    def write(event, data):
        line = {
            "t": round(time.monotonic() - start, 4),
            "wall": dt.datetime.now().isoformat(timespec="milliseconds"),
            "event": event,
            "data": clean(data),
        }
        with lock:
            out.write(json.dumps(line, allow_nan=False) + "\n")
            out.flush()
            counts[event] = counts.get(event, 0) + 1

    write("_meta", {"host": args.host, "label": args.label,
                    "note": args.note, "purge_at": args.purge_at})

    sio = socketio.Client(reconnection=True, logger=False,
                          engineio_logger=False)

    @sio.on("*")
    def any_event(event, *data):
        write(event, data[0] if len(data) == 1 else list(data))

    @sio.event
    def connect():
        write("_connect", None)
        print(f"connected, logging to {path}", file=sys.stderr)

    @sio.event
    def disconnect(*_):
        write("_disconnect", None)
        print("disconnected", file=sys.stderr)

    stop = threading.Event()

    def on_signal(*_):
        stop.set()

    signal.signal(signal.SIGINT, on_signal)
    signal.signal(signal.SIGTERM, on_signal)

    sio.connect(f"http://{args.host}", transports=["websocket"])

    def purge_later():
        if stop.wait(args.purge_at):
            return
        url = f"http://{args.host}/api/v1/action/purge"
        try:
            req = urllib.request.Request(url, method="POST", data=b"")
            with urllib.request.urlopen(req, timeout=5) as resp:
                body = resp.read().decode(errors="replace")
                write("_purge_sent", {"status": resp.status, "body": body})
        except Exception as e:  # noqa: BLE001 - log whatever happened
            write("_purge_sent", {"error": str(e)})
        print("purge sent", file=sys.stderr)

    if args.purge_at is not None:
        threading.Thread(target=purge_later, daemon=True).start()

    stop.wait(args.duration if args.duration > 0 else None)

    sio.disconnect()
    write("_stop", {"counts": dict(counts)})
    out.close()
    summary = ", ".join(f"{k}={v}" for k, v in sorted(counts.items()))
    print(f"saved {path}\n{summary}", file=sys.stderr)


if __name__ == "__main__":
    main()
