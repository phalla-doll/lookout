#!/usr/bin/env python3
"""Run Swift tests and require completion evidence, optionally in a user app session."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import uuid


def completed(output, required_test=None, allow_empty=False):
    """An exit status alone can miss an AppKit test host that terminates early."""
    reports = re.findall(r"Test run with (\d+) tests?(?: in \d+ suites?)? passed after", output)
    starts = output.count("Test run started.")
    started = Counter(re.findall(r"Suite (.+?) started\.", output))
    finished = Counter(re.findall(r"Suite (.+?) passed after", output))
    return (starts > 0 and starts == len(reports) and started == finished
            and (allow_empty or any(int(count) > 0 for count in reports))
            and (required_test is None or required_test + "() passed after" in output))


def worker(manifest_path):
    manifest = json.loads(Path(manifest_path).read_text())
    environment = os.environ.copy()
    environment.update(manifest["environment"])
    results = []
    for item in manifest["commands"]:
        try:
            result = subprocess.run(item["command"], env=environment, capture_output=True, text=True, timeout=180)
            output = result.stdout + result.stderr
            status = result.returncode
        except subprocess.TimeoutExpired:
            output, status = "Test host exceeded its execution deadline.\n", 1
        Path(item["log"]).write_text(output)
        # A filtered bundle with no matching tests may legitimately report zero.
        results.append(status == 0 and completed(output, manifest["required_test"], allow_empty=manifest["filtered"]))
    Path(manifest["result"]).write_text(json.dumps(results))
    return 0 if all(results) else 1


def run_user_session(root, configuration, filter_name, required_test, output_directory):
    """Stage owned tests outside Documents so a fresh app needs no broad file access."""
    developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
    helper = developer / "Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
    # SwiftPM maintains this link for both the native and Xcode build systems.
    # Avoid regenerating a non-test build plan after building testable bundles.
    binary_directory = (root / ".build" / configuration).resolve()
    bundles = sorted(binary_directory.glob("*.xctest"))
    if not bundles or not helper.is_file():
        raise RuntimeError("Built test bundles or the Swift Testing helper are unavailable.")
    stage = Path(tempfile.mkdtemp(prefix="lookout-test-session-"))
    try:
        shutil.copytree(root / "scripts", stage / "scripts")
        shutil.copy2(root / "Package.swift", stage / "Package.swift")
        (stage / ".git").write_text("Disposable test project boundary.\n")
        commands = []
        for bundle in bundles:
            target = stage / bundle.name
            if bundle.is_dir():
                shutil.copytree(bundle, target)
                executable = target / "Contents/MacOS" / bundle.stem
                command = [str(helper), "--test-bundle-path", str(executable), "--testing-library", "swift-testing"]
            else:
                shutil.copy2(bundle, target)
                command = [str(target), "--testing-library", "swift-testing"]
            if filter_name:
                command += ["--filter", filter_name]
            commands.append({"command": command, "log": str(stage / (bundle.stem + ".log"))})
        environment = {
            "DYLD_FRAMEWORK_PATH": str(developer / "Platforms/MacOSX.platform/Developer/Library/Frameworks")
                                   + ":" + str(developer / "Library/Frameworks"),
            "DYLD_LIBRARY_PATH": str(developer / "Platforms/MacOSX.platform/Developer/usr/lib"),
        }
        if required_test:
            environment["LOOKOUT_NATIVE_VISIBILITY"] = "1"
        manifest = stage / "manifest.json"
        manifest.write_text(json.dumps({"commands": commands, "environment": environment, "filtered": bool(filter_name),
                                        "required_test": required_test, "result": str(stage / "result.json")}))
        app = stage / "Lookout Test Verification.app"
        executable = app / "Contents/MacOS/verify"
        executable.parent.mkdir(parents=True)
        executable.write_text("#!/bin/bash\ncd " + shlex.quote(str(stage)) + " || exit 1\nexec "
                              + shlex.join(["/usr/bin/python3", str(stage / "scripts/verify-tests.py"),
                                            "--worker", str(manifest)]) + "\n")
        executable.chmod(0o755)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": "verify", "CFBundleIdentifier": "dev.lookout.tests." + uuid.uuid4().hex,
            "CFBundleName": "Lookout Test Verification", "CFBundlePackageType": "APPL", "LSUIElement": True,
        }))
        subprocess.run(["open", "-n", "-g", "-W", str(app)], check=True, timeout=420)
        reports = []
        for item in commands:
            log = Path(item["log"])
            if log.exists():
                shutil.copy2(log, output_directory / log.name)
                reports.append(log.read_text())
        result = stage / "result.json"
        if not result.exists() or not all(json.loads(result.read_text())):
            raise RuntimeError("The user-session tests did not complete successfully; inspect the saved logs.")
        if not any(completed(report, required_test) for report in reports):
            raise RuntimeError("No matching test completion report was produced.")
    finally:
        # The worker is bounded; a timed-out launch may still own running fixtures.
        if (stage / "result.json").exists():
            shutil.rmtree(stage)
        else:
            print(f"Incomplete test host retained at {stage}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-c", "--configuration", choices=["debug", "release"], default="debug")
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--user-session", action="store_true", help="Launch isolated copies of built tests through a local app.")
    parser.add_argument("--native-visibility", action="store_true")
    parser.add_argument("--filter")
    parser.add_argument("--worker", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.worker:
        return worker(args.worker)
    root = Path(__file__).resolve().parent.parent
    os.chdir(root)
    check_name = "visibility" if args.native_visibility else "filtered" if args.filter else "suite"
    output_directory = root / ".build/verification-tests" / args.configuration / check_name
    output_directory.mkdir(parents=True, exist_ok=True)
    required_test = "compositorReportsCoveredRevealedAndClosedWindows" if args.native_visibility else None
    filter_name = "NativeVisibilityTests" if args.native_visibility else args.filter
    if args.user_session and args.native_visibility:
        raise RuntimeError("Run native visibility from the terminal host: omit --user-session.")
    if args.user_session:
        if not args.skip_build:
            with (output_directory / "build.log").open("w") as log:
                # `swift test list` builds with testable imports, including release builds.
                subprocess.run(["swift", "test", "-c", args.configuration, "list"], stdout=log, stderr=log, check=True, timeout=600)
        run_user_session(root, args.configuration, filter_name, required_test, output_directory)
    else:
        command = ["swift", "test", "-c", args.configuration]
        if args.skip_build:
            command.append("--skip-build")
        if filter_name:
            command += ["--filter", filter_name]
        environment = os.environ.copy()
        if args.native_visibility:
            environment["LOOKOUT_NATIVE_VISIBILITY"] = "1"
        result = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=600)
        output = result.stdout + result.stderr
        (output_directory / "tests.log").write_text(output)
        if result.returncode or not completed(output, required_test):
            print("\n".join(output.splitlines()[-30:]), file=sys.stderr)
            raise RuntimeError("Swift tests failed or did not produce a complete passing report.")
    print(f"Tests completed successfully. Logs: {output_directory.relative_to(root)}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
