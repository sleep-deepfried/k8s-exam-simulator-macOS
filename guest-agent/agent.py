#!/usr/bin/env python3
"""k8s-exam guest agent — runs grading commands sent by the host over vsock.

This is the guest (Linux) side of the deterministic grading channel that
replaces the old serial-console sentinel scraping. The macOS host connects to
this listener via `VZVirtioSocketDevice.connect(toPort:)` and exchanges one
request/response per connection.

Protocol (newline-delimited JSON, one request per connection):
    host  -> guest:  {"command": "<shell>", "timeoutSeconds": 30}\\n
    guest -> host:   {"exitCode": 0, "stdout": "...", "stderr": "...",
                      "timedOut": false}\\n

Commands run through the `ubuntu` login shell (`runuser -l ubuntu -c …`) so
KUBECONFIG / PATH / aliases match the terminal the learner uses, and `kubectl`
resolves against the k3s kubeconfig.

Pure standard library (Python 3.8+ ships AF_VSOCK), so nothing to compile.
"""

import json
import socket
import subprocess
import sys

VSOCK_PORT = 5252
MAX_REQUEST_BYTES = 1 << 16          # 64 KiB request cap
MAX_OUTPUT_BYTES = 256 * 1024        # truncate each stream so replies stay small
DEFAULT_TIMEOUT = 30.0


def _truncate(text: str) -> str:
    data = text.encode("utf-8", "replace")
    if len(data) <= MAX_OUTPUT_BYTES:
        return text
    return data[:MAX_OUTPUT_BYTES].decode("utf-8", "ignore") + "\n…[truncated]"


def _send(conn: socket.socket, obj: dict) -> None:
    conn.sendall((json.dumps(obj) + "\n").encode("utf-8"))


def _read_request(conn: socket.socket) -> bytes:
    buf = b""
    while b"\n" not in buf:
        chunk = conn.recv(4096)
        if not chunk:
            break
        buf += chunk
        if len(buf) > MAX_REQUEST_BYTES:
            break
    return buf.split(b"\n", 1)[0]


def handle(conn: socket.socket) -> None:
    line = _read_request(conn)
    if not line:
        return
    try:
        req = json.loads(line.decode("utf-8"))
        command = req["command"]
        timeout = float(req.get("timeoutSeconds", DEFAULT_TIMEOUT))
    except (ValueError, KeyError, TypeError) as exc:
        _send(conn, {"exitCode": -1, "stdout": "", "stderr": f"bad request: {exc}",
                     "timedOut": False})
        return

    try:
        proc = subprocess.run(
            ["runuser", "-l", "ubuntu", "-c", command],
            capture_output=True, text=True, timeout=timeout,
        )
        _send(conn, {"exitCode": proc.returncode,
                     "stdout": _truncate(proc.stdout),
                     "stderr": _truncate(proc.stderr),
                     "timedOut": False})
    except subprocess.TimeoutExpired as exc:
        _send(conn, {"exitCode": -1,
                     "stdout": _truncate(exc.stdout or ""),
                     "stderr": _truncate((exc.stderr or "") + "\n[timed out]"),
                     "timedOut": True})
    except Exception as exc:  # noqa: BLE001 — never let one command kill the agent
        _send(conn, {"exitCode": -1, "stdout": "", "stderr": str(exc),
                     "timedOut": False})


def main() -> int:
    server = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((socket.VMADDR_CID_ANY, VSOCK_PORT))
    server.listen(8)
    print(f"k8s-exam-agent listening on vsock port {VSOCK_PORT}", flush=True)
    while True:
        try:
            conn, _ = server.accept()
        except OSError:
            continue
        try:
            handle(conn)
        except Exception as exc:  # noqa: BLE001
            print(f"agent: connection error: {exc}", file=sys.stderr, flush=True)
        finally:
            conn.close()


if __name__ == "__main__":
    raise SystemExit(main())
