#!/usr/bin/env python3
"""Generate and verify metadata belonging to a built Android APK."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
GRADLE = ROOT / "android/app/build.gradle.kts"
CODE = re.compile(r"^([ \t]*versionCode\s*=\s*)(\d+)$", re.MULTILINE)
NAME = re.compile(r'^([ \t]*versionName\s*=\s*)"(\d+\.\d+\.\d+)"$', re.MULTILINE)


def version(bump=False):
    """Read Gradle's version and optionally advance the patch and version code."""
    source = GRADLE.read_text()
    code_match, name_match = CODE.search(source), NAME.search(source)
    if not code_match or not name_match:
        raise SystemExit("Cannot read Android versionCode/versionName")
    code, name = int(code_match[2]), name_match[2]
    if bump:
        prefix, patch = name.rsplit(".", 1)
        code, name = code + 1, f"{prefix}.{int(patch) + 1}"
        changed = CODE.sub(lambda m: m[1] + str(code), source, count=1)
        changed = NAME.sub(lambda m: f'{m[1]}"{name}"', changed, count=1)
        GRADLE.write_text(changed)
    return code, name


def metadata(apk, built_at=None):
    """Write the build record or verify it against the actual APK."""
    path = apk.with_name(apk.name + ".json")
    sha = hashlib.sha256()
    with apk.open("rb") as source:
        while chunk := source.read(1024 * 1024):
            sha.update(chunk)
    facts = {"file": apk.name, "sha256": sha.hexdigest(), "size": apk.stat().st_size}
    if built_at:
        code, name = version()
        info = {"versionCode": code, "versionName": name, "buildTime": built_at, **facts}
        temporary = path.with_suffix(".tmp")
        temporary.write_text(json.dumps(info, indent=2) + "\n")
        temporary.replace(path)
    else:
        info = json.loads(path.read_text())
        if any(info.get(key) != value for key, value in facts.items()):
            raise SystemExit(f"APK metadata does not match {apk}")
    return info


def main():
    """Provide version, path and verified build records to the release scripts."""
    cli = argparse.ArgumentParser()
    cli.add_argument("operation", choices=("version", "bump", "path", "time", "record", "verify"))
    cli.add_argument("apk", type=Path, nargs="?")
    cli.add_argument("built_at", nargs="?")
    args = cli.parse_args()
    if args.operation == "time":
        print(datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
    elif args.operation in {"version", "bump", "path"}:
        code, name = version(args.operation == "bump")
        print(ROOT / f"dist/RemoteDevTerminal-{name}-debug.apk" if args.operation == "path" else f"{code}\t{name}")
    else:
        if args.apk is None or (args.operation == "record" and not args.built_at):
            cli.error("APK path is required; recording also requires a build time")
        info = metadata(args.apk, args.built_at if args.operation == "record" else None)
        if args.operation == "verify":
            print(*(info[key] for key in ("versionCode", "versionName", "buildTime", "sha256")), sep="\t")


if __name__ == "__main__":
    main()
