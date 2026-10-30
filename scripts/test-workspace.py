#!/usr/bin/env python3
"""Disposable local activity for Lookout review. No third-party Python packages."""
import argparse
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.request import urlopen


def child(kind, label):
    # The parent owns all children. A deadline also bounds orphan lifetime if the parent is killed.
    def expire():
        os._exit(0)
    deadline = threading.Timer(1800, expire)
    deadline.daemon = True
    deadline.start()
    if kind == "worker":
        print(json.dumps({"pid": os.getpid(), "port": None}), flush=True)
        threading.Event().wait()
        return

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            body = ("<!doctype html><html lang='en'><meta charset='utf-8'>"
                    "<meta name='viewport' content='width=device-width,initial-scale=1'>"
                    "<title>Lookout test server</title><style>body{font:18px system-ui;"
                    "max-width:640px;margin:15vh auto;padding:24px;line-height:1.6;"
                    "background:#f5f5f3;color:#232323}small{color:#666}</style>"
                    "<small>LOOKOUT · LOCAL TEST ACTIVITY</small><h1>" + label + "</h1>"
                    "<p>This disposable server is working. Find its port in Lookout, open its "
                    "details, and check its project association.</p>"
                    "<p>It serves only this page and listens on loopback.</p></html>").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        print(json.dumps({"pid": os.getpid(), "port": server.server_port}), flush=True)
        server.serve_forever()


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=3)
    if process.stdout:
        process.stdout.close()


def run(args):
    processes = []
    stopped = threading.Event()
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, lambda *_: stopped.set())
    with tempfile.TemporaryDirectory(prefix="lookout-test-") as temporary:
        workspace = Path(temporary).resolve()
        records = []
        try:
            for key, project, kind, label in [
                ("a", "Lookout Test Alpha", "server", "Alpha test server"),
                ("b", "Lookout Test Beta", "server", "Beta test server"),
                ("w", "Lookout Test Alpha", "worker", "Alpha test worker"),
            ]:
                directory = workspace / project
                (directory / ".git").mkdir(parents=True, exist_ok=True)
                process = subprocess.Popen(
                    [sys.executable, "-u", str(Path(__file__).resolve()), "--child", kind,
                     "--label", label, "--token=LOOKOUT_SYNTHETIC_TEST_SECRET"],
                    cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                )
                processes.append(process)
                with selectors.DefaultSelector() as ready:
                    ready.register(process.stdout, selectors.EVENT_READ)
                    if not ready.select(timeout=5):
                        raise RuntimeError("A test process did not become ready.")
                    record = json.loads(process.stdout.readline())
                record.update(key=key, project=str(directory), kind=kind, label=label)
                records.append(record)
            if args.manifest:
                # File is explicitly requested by an integration test, and never contains arguments.
                target = Path(args.manifest)
                pending = target.with_suffix(".pending")
                pending.write_text(json.dumps(records))
                pending.replace(target)
            for record in records:
                service = "http://127.0.0.1:" + str(record["port"]) if record["port"] else "worker · no ports"
                print(record["label"] + ": " + service + " · PID " + str(record["pid"]), flush=True)

            if args.check:
                for record in records[:2]:
                    with urlopen("http://127.0.0.1:" + str(record["port"]), timeout=2) as response:
                        assert record["label"] in response.read().decode()
                stop(processes[0])
                assert processes[0].poll() is not None
                with urlopen("http://127.0.0.1:" + str(records[1]["port"]), timeout=2) as response:
                    assert response.status == 200
                assert processes[2].poll() is None
                print("Fixture check passed: two HTTP servers, worker, isolated exit, cleanup.", flush=True)
                return

            print("Search for 'Lookout Test' in Lookout. Type a/b/w + Return to stop one fixture; q to clean up all.", flush=True)
            print("All fixtures clean up automatically after " + str(args.duration) + " seconds.", flush=True)
            end = time.monotonic() + args.duration
            with selectors.DefaultSelector() as keyboard:
                try:
                    keyboard.register(sys.stdin, selectors.EVENT_READ)
                except (OSError, ValueError):
                    pass
                while not stopped.is_set() and time.monotonic() < end:
                    for event, _ in keyboard.select(timeout=0.1):
                        command = event.fileobj.readline()
                        if not command:
                            keyboard.unregister(sys.stdin)
                            continue
                        command = command.strip().lower()
                        if command == "q":
                            stopped.set()
                        for index, record in enumerate(records):
                            if command == record["key"]:
                                stop(processes[index])
                                print("Stopped " + record["label"] + ". Other fixtures are unchanged.", flush=True)
                    if not keyboard.get_map():
                        stopped.wait(0.1)
        finally:
            for process in processes:
                stop(process)
            if args.manifest:
                Path(args.manifest).unlink(missing_ok=True)
            print("Test workspace cleaned up. Existing development activity was left running.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--duration", type=int, default=1200, help="Lifetime in seconds (1–1800, default 1200)")
    parser.add_argument("--check", action="store_true", help="Check fixtures, then clean up immediately")
    parser.add_argument("--manifest", help=argparse.SUPPRESS)
    parser.add_argument("--child", choices=["server", "worker"], help=argparse.SUPPRESS)
    parser.add_argument("--label", default="Test server", help=argparse.SUPPRESS)
    parser.add_argument("--token", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not 1 <= args.duration <= 1800:
        parser.error("--duration must be between 1 and 1800 seconds")
    if args.child:
        child(args.child, args.label)
    else:
        run(args)


if __name__ == "__main__":
    main()
