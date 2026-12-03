#!/usr/bin/env python3
"""APK update tasks executed inside the Wish DDD service container.

The local release scripts only stage the artifact and enqueue this worker. OSS
storage and Wish HTTPS download verification run inside dfp_wish, using its
shared storage client and runtime credentials.
"""
from __future__ import annotations

import argparse
import asyncio
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


def write_status(path: Path, status: str, **fields: object) -> None:
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps({"status": status, **fields}, ensure_ascii=False), encoding="utf-8")
    temp.replace(path)


def http_get(url: str, *, byte_range: tuple[int, int] | None = None):
    headers = {"User-Agent": "dfp-wish-apk-update-worker/1"}
    if byte_range:
        headers["Range"] = f"bytes={byte_range[0]}-{byte_range[1]}"
    request = urllib.request.Request(url, headers=headers)
    return urllib.request.urlopen(request, timeout=90)


async def publish(args: argparse.Namespace) -> dict[str, object]:
    # Wish DDD's shared storage abstraction owns credentials and OSS operations.
    from core.storage.aliyun_oss import OssStore

    apk = Path(args.apk)
    if not apk.is_file() or apk.stat().st_size == 0:
        raise RuntimeError("staged APK is missing or empty")
    base = "remote-dev-terminal/android/stable"
    apk_key = f"{base}/RemoteDevTerminal.apk"
    manifest_key = f"{base}/version.json"
    store = OssStore(
        bucket=args.bucket,
        region_endpoint=args.endpoint,
        cdn_domain=f"https://{args.download_host}",
        access_key=os.getenv("WISH_HEALTH_OSS_ACCESS_KEY_ID", ""),
        secret_key=os.getenv("WISH_HEALTH_OSS_ACCESS_KEY_SECRET", ""),
        error_namespace="remote_dev_terminal_update",
    )

    digest = hashlib.sha256()
    with apk.open("rb") as source:
        while chunk := source.read(1024 * 1024):
            digest.update(chunk)
    sha256 = digest.hexdigest()
    size = apk.stat().st_size
    if sha256 != args.sha256:
        raise RuntimeError("staged APK SHA-256 does not match build metadata")

    with apk.open("rb") as source:
        await store.put_object_file(
            apk_key,
            source,
            size,
            "application/vnd.android.package-archive",
        )
    manifest = {
        "versionCode": args.version_code,
        "versionName": args.version_name,
        "sha256": sha256,
        "size": size,
        "apkUrl": f"https://{args.download_host}/downloads/remote-dev-terminal/RemoteDevTerminal.apk",
        "downloadUrl": f"https://{args.download_host}/downloads/remote-dev-terminal/RemoteDevTerminal.apk",
        "updateLog": args.update_log,
        "buildTime": args.build_time,
        "publishedAt": int(time.time()),
    }
    await store.put_object(
        manifest_key,
        json.dumps(manifest, ensure_ascii=False, separators=(",", ":")).encode("utf-8"),
        "application/json; charset=utf-8",
    )
    return {"manifest": manifest, "apk_key": apk_key, "manifest_key": manifest_key}


def verify(args: argparse.Namespace) -> dict[str, object]:
    manifest_url = f"https://{args.download_host}/downloads/remote-dev-terminal/version.json"
    apk_url = f"https://{args.download_host}/downloads/remote-dev-terminal/RemoteDevTerminal.apk"
    with http_get(manifest_url) as response:
        manifest = json.loads(response.read().decode("utf-8"))
    if int(manifest.get("versionCode", -1)) != args.version_code:
        raise RuntimeError(f"Wish HTTPS manifest version mismatch: {manifest.get('versionCode')}")
    if manifest.get("versionName") != args.version_name:
        raise RuntimeError(f"Wish HTTPS manifest versionName mismatch: {manifest.get('versionName')}")
    if args.sha256 is not None and manifest.get("sha256") != args.sha256:
        raise RuntimeError("Wish HTTPS manifest SHA-256 does not match build metadata")
    with http_get(apk_url, byte_range=(0, 1023)) as response:
        if response.status != 206 or len(response.read()) != 1024:
            raise RuntimeError("Wish HTTPS APK range download did not return 206/1024 bytes")
    digest = hashlib.sha256()
    size = 0
    with http_get(apk_url) as response:
        while chunk := response.read(1024 * 1024):
            digest.update(chunk)
            size += len(chunk)
    if size != int(manifest["size"]) or digest.hexdigest() != manifest["sha256"]:
        raise RuntimeError("Wish HTTPS APK download failed size/SHA-256 verification")
    return {"manifest_url": manifest_url, "apk_url": apk_url, "size": size, "sha256": digest.hexdigest()}


def upload_management_draft(args: argparse.Namespace) -> dict[str, object]:
    """Create or confirm an APK draft directly on APP Test."""
    import httpx

    token_path = Path(args.token_file)
    token = token_path.read_text(encoding="utf-8").strip()
    token_path.unlink(missing_ok=True)
    if not token:
        raise RuntimeError("Wish management upload token is empty")
    apk = Path(args.apk)
    fields = {
        "platform": "android",
        "update_log": args.update_log,
        "force_update": "false",
        "min_supported_version_code": "1",
    }
    endpoint = "https://rxtest.shdmu-ch.com:18801/api/app/wish_adm/app-releases/uploads"
    with httpx.Client(headers={"X-Upload-Token": token}, timeout=httpx.Timeout(900.0, connect=20.0)) as client:
        status = client.get(f"{endpoint}/status", params={"sha256": args.sha256, "platform": "android"}, timeout=20.0)
        if status.status_code != 200:
            raise RuntimeError(f"APP Test upload status check returned HTTP {status.status_code}")
        status_envelope = status.json()
        if status_envelope.get("code") != 0:
            raise RuntimeError("APP Test upload status check failed")
        existing = status_envelope.get("data")
        if existing is not None:
            if existing.get("sha256") != args.sha256 or existing.get("version_code") != args.version_code:
                raise RuntimeError("APP Test existing release does not match this APK")
            return {"id": existing.get("id"), "version_code": args.version_code, "status": existing.get("status")}
        with apk.open("rb") as source:
            response = client.post(
                endpoint,
                data=fields,
                files={"file": (apk.name, source, "application/vnd.android.package-archive")},
            )
    if response.status_code != 200:
        raise RuntimeError(f"Wish management upload returned HTTP {response.status_code}")
    envelope = response.json()
    if not isinstance(envelope, dict) or envelope.get("code") != 0:
        message = envelope.get("msg", "invalid response") if isinstance(envelope, dict) else "invalid response"
        raise RuntimeError(f"Wish management rejected APK upload: {message}")
    data = envelope.get("data") or {}
    if str(data.get("version_code", "")) != str(args.version_code):
        raise RuntimeError("Wish management upload version_code mismatch")
    return {"id": data.get("id"), "version_code": data.get("version_code"), "status": data.get("status")}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--job-dir", required=True)
    subparsers = parser.add_subparsers(dest="operation", required=True)
    upload = subparsers.add_parser("publish")
    upload.add_argument("--apk", required=True)
    upload.add_argument("--bucket", required=True)
    upload.add_argument("--endpoint", required=True)
    upload.add_argument("--download-host", required=True)
    upload.add_argument("--version-code", required=True, type=int)
    upload.add_argument("--version-name", required=True)
    upload.add_argument("--update-log", required=True)
    upload.add_argument("--build-time", required=True)
    upload.add_argument("--sha256", required=True)
    check = subparsers.add_parser("verify")
    check.add_argument("--download-host", required=True)
    check.add_argument("--version-code", required=True, type=int)
    check.add_argument("--version-name", required=True)
    check.add_argument("--sha256")
    draft = subparsers.add_parser("management-upload")
    draft.add_argument("--apk", required=True)
    draft.add_argument("--token-file", required=True)
    draft.add_argument("--version-code", required=True, type=int)
    draft.add_argument("--sha256", required=True)
    draft.add_argument("--update-log", required=True)
    args = parser.parse_args()
    job_dir = Path(args.job_dir)
    status_file = job_dir / "status.json"
    try:
        write_status(status_file, "running", operation=args.operation)
        if args.operation == "publish":
            result = asyncio.run(publish(args))
        elif args.operation == "verify":
            result = verify(args)
        else:
            result = upload_management_draft(args)
        write_status(status_file, "succeeded", operation=args.operation, result=result)
    except Exception as exc:
        write_status(status_file, "failed", operation=args.operation, error=f"{type(exc).__name__}: {exc}")
        print(f"Wish APK task failed: {type(exc).__name__}: {exc}", file=sys.stderr)
        if args.operation == "management-upload":
            Path(args.token_file).unlink(missing_ok=True)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
