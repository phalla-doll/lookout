#!/usr/bin/env python3
"""Verify read-only discovery against two isolated, disposable agent-browser sessions."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--configuration", choices=["debug", "release"], default="debug")
    args = parser.parse_args()
    os.chdir(Path(__file__).resolve().parent.parent)
    executable = shutil.which("agent-browser")
    if not executable:
        raise RuntimeError("Install agent-browser 0.39.4 before running this optional check.")
    version = subprocess.run([executable, "--version"], capture_output=True, text=True, timeout=5, check=True)
    if version.stdout.strip() != "agent-browser 0.39.4":
        raise RuntimeError("This fixture supports agent-browser 0.39.4 only.")
    root = Path(tempfile.mkdtemp(prefix="lo-ab-", dir="/tmp"))
    config = root / "config.json"
    config.write_text("{}")
    sockets = root / "s"
    environment = {key: value for key, value in os.environ.items() if not key.startswith("AGENT_BROWSER_")}
    environment["AGENT_BROWSER_SOCKET_DIR"] = str(sockets)
    base = [executable, "--config", str(config), "--namespace", "lookout-fixture", "--json"]
    started = []

    def command(session, *arguments):
        result = subprocess.run(base + ["--session", session, *arguments], env=environment,
                                capture_output=True, text=True, timeout=25)
        try:
            value = json.loads(result.stdout)
        except (ValueError, TypeError):
            raise RuntimeError("The disposable browser command did not return JSON.") from None
        if result.returncode or not value.get("success"):
            raise RuntimeError("A disposable browser command failed; raw tool diagnostics were withheld.")
        return value["data"]

    def metadata():
        directory = sockets / "namespaces/lookout-fixture/run"
        return {path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                for path in directory.iterdir() if path.is_file()}

    try:
        for name in ["lookout-alpha", "lookout-beta"]:
            started.append(name)
            command(name, "--headed", "false", "--idle-timeout", "120s", "open", "about:blank")
        before = metadata()
        environment["LOOKOUT_AGENT_BROWSER_FIXTURE_ROOT"] = str(sockets)
        # Run `swift test` in this configuration first. A missing completion result is a failure.
        result = subprocess.run(["swift", "test", "-c", args.configuration, "--skip-build", "--filter",
                                 "AgentBrowserIntegrationTests"], env=environment,
                                capture_output=True, text=True, timeout=90)
        Path(".build").mkdir(exist_ok=True)
        Path(f".build/agent-browser-{args.configuration}-integration.log").write_text(result.stdout + result.stderr)
        completed = "twoDisposableSessionDaemonsAreIdentifiedWithoutCommandsOrMetadataChanges() passed" in result.stdout + result.stderr
        if result.returncode or not completed:
            raise RuntimeError("Discovery integration did not pass; inspect its .build log.")
        if metadata() != before:
            raise RuntimeError("Discovery changed the disposable session metadata.")
        for name in started:
            if command(name, "get", "url").get("url") != "about:blank":
                raise RuntimeError("A disposable browser did not retain its blank page.")
        print("Discovery passed: two verified daemons, unchanged metadata, both browsers still running.")
    finally:
        cleanup_failed = False
        for name in started:
            try:
                command(name, "close")
            except (RuntimeError, subprocess.TimeoutExpired):
                cleanup_failed = True
        directory = sockets / "namespaces/lookout-fixture/run"
        deadline = time.monotonic() + 5
        while directory.exists() and list(directory.glob("*.pid")) and time.monotonic() < deadline:
            time.sleep(0.05)
        if cleanup_failed or (directory.exists() and list(directory.glob("*.pid"))):
            raise RuntimeError(f"Cleanup incomplete; owned fixture files retained at {root}.")
        shutil.rmtree(root)
        print("Both disposable sessions exited and their isolated files were removed.")


if __name__ == "__main__":
    main()
