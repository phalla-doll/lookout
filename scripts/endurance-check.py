#!/usr/bin/env python3
"""Run optimized native hosts under disposable process/project/socket churn."""
import argparse
import json
import os
from pathlib import Path
import selectors
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time


def stop(process, group=False):
    if process.poll() is None:
        try:
            if group:
                os.killpg(process.pid, signal.SIGTERM)
            else:
                process.terminate()
        except ProcessLookupError:
            pass
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            if group:
                os.killpg(process.pid, signal.SIGKILL)
            else:
                process.kill()
            process.wait(timeout=5)
    if process.stdout:
        process.stdout.close()


def fixture(args):
    # Bound orphan lifetime if the orchestrator is unexpectedly lost.
    timer = threading.Timer(args.seconds + 120, lambda: os._exit(0))
    timer.daemon = True
    timer.start()
    with socket.socket() as tcp, socket.socket(type=socket.SOCK_DGRAM) as udp:
        if args.kind == "server":
            tcp.bind(("127.0.0.1", 0))
            tcp.listen()
            udp.bind(("127.0.0.1", 0))
        print(json.dumps({"ready": True}), flush=True)
        threading.Event().wait()


def run(args):
    root = Path(__file__).resolve().parent.parent
    output = (root / args.output).resolve()
    output.mkdir(parents=True, exist_ok=True)
    report = output / "samples.jsonl"
    for name in ("samples.jsonl", "summary.json", "cleanup.json"):
        (output / name).unlink(missing_ok=True)
    stopped = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, lambda *_: stopped.set())
    children = []
    rotations = 0
    with tempfile.TemporaryDirectory(prefix="lookout-endurance-") as temporary, (output / "tests.log").open("w") as log:
        temporary = str(Path(temporary).resolve())
        environment = dict(os.environ, LOOKOUT_ENDURANCE_SECONDS=str(args.seconds),
                           LOOKOUT_ENDURANCE_REPORT=str(report), LOOKOUT_ENDURANCE_FIXTURES=temporary)
        test = subprocess.Popen(["swift", "test", "--scratch-path", args.scratch_path,
                                 "-c", "release", "--filter", "NativeEnduranceTests"],
                                cwd=root, env=environment, stdout=log, stderr=subprocess.STDOUT,
                                start_new_session=True)
        try:
            nextRotation = 0.0
            lastProgress = 0.0
            deadline = time.monotonic() + args.seconds + 300
            while test.poll() is None and not stopped.is_set():
                now = time.monotonic()
                if now > deadline:
                    raise RuntimeError("The owned test exceeded its duration and build/cleanup allowance")
                if report.exists() and now >= nextRotation:
                    for process, directory in children:
                        stop(process)
                        shutil.rmtree(directory)
                    children.clear()
                    for index in range(2):
                        directory = Path(temporary) / f"project-{rotations}-{index}"
                        (directory / ".git").mkdir(parents=True)
                        process = subprocess.Popen([sys.executable, "-u", str(Path(__file__).resolve()),
                                                    "--fixture", "--kind", "server" if index == 0 else "worker",
                                                    "--seconds", str(args.seconds), "--token=LOOKOUT_ENDURANCE_SENTINEL"],
                                                   cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                        children.append((process, directory))
                        with selectors.DefaultSelector() as ready:
                            ready.register(process.stdout, selectors.EVENT_READ)
                            if not ready.select(timeout=5) or not process.stdout.readline():
                                raise RuntimeError("An owned fixture failed to start")
                    rotations += 1
                    nextRotation = time.monotonic() + 5
                if report.exists() and now - lastProgress >= 30:
                    records = report.read_text().splitlines()
                    if records:
                        sample = json.loads(records[-1])
                        print(json.dumps({"rotations": rotations, **sample}), flush=True)
                    lastProgress = now
                stopped.wait(0.5)
            if stopped.is_set():
                raise KeyboardInterrupt
            status = test.wait()
            records = [json.loads(line) for line in report.read_text().splitlines()] if report.exists() else []
            summary = next((record for record in reversed(records) if record["type"] == "summary"), None)
            if status or summary is None:
                raise RuntimeError(f"Endurance verification failed; inspect {output / 'tests.log'}")
            summary.update(projectRotations=rotations, fixturesCreated=rotations * 2)
            (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
            print(json.dumps(summary, indent=2), flush=True)
        finally:
            stop(test, group=True)
            for process, _ in children:
                stop(process)
            (output / "cleanup.json").write_text(json.dumps({"ownedTestExited": test.poll() is not None,
                                                            "ownedFixturesExited": all(p.poll() is not None for p, _ in children)}) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=1800)
    parser.add_argument("--output", default=".build/performance-followup/endurance")
    parser.add_argument("--scratch-path", default=".build/endurance-check",
                        help="Isolated SwiftPM build directory, so development builds can continue")
    parser.add_argument("--fixture", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--kind", choices=["server", "worker"], default="server", help=argparse.SUPPRESS)
    parser.add_argument("--token", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not 60 <= args.seconds <= 3600:
        parser.error("--seconds must be between 60 and 3600")
    if args.fixture:
        fixture(args)
    else:
        run(args)


if __name__ == "__main__":
    main()
