#!/usr/bin/env python3
"""Create the dedicated APK bucket and publish a fixed APK + version manifest."""
from __future__ import annotations

import argparse
import atexit
import asyncio
import base64
import hashlib
import hmac
import json
import os
import sys
from datetime import datetime, timezone
from http.client import HTTPSConnection
from pathlib import Path
from urllib.parse import quote, urlencode
from xml.etree import ElementTree
from xml.sax.saxutils import escape


CHUNK_SIZE = 1024 * 1024
APK_OBJECT_NAME = "RemoteDevTerminal.apk"
MANIFEST_NAME = "version.json"


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        while chunk := source.read(CHUNK_SIZE):
            digest.update(chunk)
    return digest.hexdigest()


def _md5_base64(path: Path) -> str:
    digest = hashlib.md5()
    with path.open("rb") as source:
        while chunk := source.read(CHUNK_SIZE):
            digest.update(chunk)
    return base64.b64encode(digest.digest()).decode("ascii")


def _signature(secret: str, method: str, content_md5: str, content_type: str, date: str,
               canonical_resource: str, canonical_headers: str = "") -> str:
    text = f"{method}\n{content_md5}\n{content_type}\n{date}\n{canonical_headers}{canonical_resource}"
    return base64.b64encode(hmac.new(secret.encode(), text.encode(), hashlib.sha1).digest()).decode()


class OssPublisher:
    def __init__(self, bucket: str, endpoint: str, region: str) -> None:
        self.bucket = bucket
        self.endpoint = endpoint
        self.region = region
        self.access_key = os.environ.get("WISH_HEALTH_OSS_ACCESS_KEY_ID", "").strip()
        self.secret_key = os.environ.get("WISH_HEALTH_OSS_ACCESS_KEY_SECRET", "").strip()
        if not self.access_key or not self.secret_key:
            raise RuntimeError("Wish OSS credentials are unavailable in the deployment container")

    def _request(self, method: str, resource: str, *, content_type: str = "", body: bytes = b"",
                 extra_headers: dict[str, str] | None = None, file_path: Path | None = None,
                 file_offset: int = 0, file_length: int | None = None,
                 include_response: bool = False) -> int | tuple[int, bytes, dict[str, str]]:
        host = f"{self.bucket}.{self.endpoint}"
        request_path = resource
        date = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S GMT")
        headers = {"Host": host, "Date": date}
        if content_type:
            headers["Content-Type"] = content_type
        if extra_headers:
            headers.update(extra_headers)
        content_md5 = headers.get("Content-MD5", "")
        canonical_headers = ""
        if "x-oss-object-acl" in headers:
            canonical_headers = f"x-oss-object-acl:{headers['x-oss-object-acl'].lower()}\n"
        canonical_resource = f"/{self.bucket}{request_path}"
        headers["Authorization"] = "OSS %s:%s" % (
            self.access_key,
            _signature(self.secret_key, method, content_md5, content_type, date,
                       canonical_resource, canonical_headers),
        )
        if file_path is not None:
            headers["Content-Length"] = str(file_length if file_length is not None else file_path.stat().st_size)
        else:
            headers["Content-Length"] = str(len(body))

        connection = HTTPSConnection(self.endpoint, timeout=180)
        try:
            connection.putrequest(method, request_path, skip_host=True)
            for key, value in headers.items():
                connection.putheader(key, value)
            connection.endheaders()
            if file_path is not None:
                with file_path.open("rb") as source:
                    source.seek(file_offset)
                    remaining = file_length if file_length is not None else file_path.stat().st_size
                    while remaining and (chunk := source.read(min(CHUNK_SIZE, remaining))):
                        connection.send(chunk)
                        remaining -= len(chunk)
            elif body:
                connection.send(body)
            response = connection.getresponse()
            response_body = response.read() if include_response else response.read(2048)
            if response.status < 200 or response.status >= 300:
                try:
                    error_root = ElementTree.fromstring(response_body)
                    code = next((node.text for node in error_root.iter() if node.tag.rsplit("}", 1)[-1] == "Code"), "OSS error")
                    request_id = next((node.text for node in error_root.iter() if node.tag.rsplit("}", 1)[-1] == "RequestId"), "unknown")
                    detail = f"{code}; request id {request_id}"
                    if code == "SignatureDoesNotMatch":
                        server_string = next((node.text for node in error_root.iter()
                                               if node.tag.rsplit("}", 1)[-1] == "StringToSign"), None)
                        if server_string:
                            detail += f"; server string-to-sign={server_string!r}"
                except ElementTree.ParseError:
                    detail = "unparseable error response"
                raise RuntimeError(f"OSS {method} failed with HTTP {response.status}: {detail}")
            if include_response:
                return response.status, response_body, {key.lower(): value for key, value in response.getheaders()}
            return response.status
        finally:
            connection.close()

    def ensure_bucket(self) -> bool:
        """Create a private bucket once; only release APK objects are public-read."""
        try:
            status = self._request("HEAD", "/")
            if 200 <= status < 300:
                return False
        except RuntimeError as error:
            if "HTTP 404" not in str(error):
                raise
        body = (
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            "<CreateBucketConfiguration><LocationConstraint>%s</LocationConstraint></CreateBucketConfiguration>"
        ) % escape(self.region)
        self._request("PUT", "/", content_type="application/xml", body=body.encode(),
                      extra_headers={"x-oss-object-acl": "private"})
        return True

    def put_file(self, key: str, path: Path, content_type: str, cache_control: str) -> None:
        # Call Wish Admin's deployed OSS store directly so URL construction,
        # private ACL, credentials, streaming, and signing stay identical.
        sys.path.insert(0, "/app/domain")
        from core.storage.aliyun_oss import OssStore as WishOssStore

        store = WishOssStore(
            bucket=self.bucket,
            region_endpoint=self.endpoint,
            cdn_domain="https://download.ruixinjiankang.com.cn",
            access_key=self.access_key,
            secret_key=self.secret_key,
            error_namespace="terminal_apk_oss",
        )

        async def upload() -> None:
            with path.open("rb") as source:
                await store.put_object_file(key, source, path.stat().st_size, content_type)

        try:
            asyncio.run(upload())
        except RuntimeError as error:
            # Wish's storage abstraction intentionally hides provider details.
            raise RuntimeError(f"Wish OSS upload failed: {error}") from error

    def refresh_cdn(self, cdn_base: str, prefix: str) -> str:
        """Purge the fixed APK path (query variants included) and version manifest."""
        params = {
            "Action": "RefreshObjectCaches", "Version": "2018-05-10", "Format": "JSON",
            "AccessKeyId": self.access_key, "SignatureMethod": "HMAC-SHA1",
            "SignatureVersion": "1.0", "SignatureNonce": hashlib.sha256(os.urandom(32)).hexdigest(),
            "Timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "ObjectPath": "\n".join((f"{cdn_base.rstrip('/')}/{prefix}/{APK_OBJECT_NAME}",
                                        f"{cdn_base.rstrip('/')}/{prefix}/{MANIFEST_NAME}")),
            "ObjectType": "IgnoreParams",
        }
        canonical = "&".join(
            quote(key, safe="-_.~") + "=" + quote(value, safe="-_.~")
            for key, value in sorted(params.items())
        )
        string_to_sign = "POST&%2F&" + quote(canonical, safe="-_.~")
        params["Signature"] = base64.b64encode(
            hmac.new((self.secret_key + "&").encode(), string_to_sign.encode(), hashlib.sha1).digest()
        ).decode("ascii")
        body = urlencode(params).encode()
        connection = HTTPSConnection("cdn.aliyuncs.com", timeout=30)
        try:
            connection.request("POST", "/", body=body, headers={"Content-Type": "application/x-www-form-urlencoded"})
            response = connection.getresponse()
            data = json.loads(response.read(4096).decode("utf-8"))
            if response.status < 200 or response.status >= 300 or not data.get("RefreshTaskId"):
                raise RuntimeError(f"CDN refresh failed: {data.get('Code', response.status)} {data.get('Message', '')}")
            return str(data["RefreshTaskId"])
        finally:
            connection.close()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("apk", type=Path, nargs="?")
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--endpoint", required=True)
    parser.add_argument("--region", required=True)
    parser.add_argument("--cdn-base")
    parser.add_argument("--version-code", type=int)
    parser.add_argument("--version-name")
    parser.add_argument("--update-log", default="")
    parser.add_argument("--prefix", default="remote-dev-terminal/android/stable")
    parser.add_argument("--create-bucket", action="store_true")
    parser.add_argument("--create-bucket-only", action="store_true")
    parser.add_argument("--delete-apk", action="store_true")
    args = parser.parse_args()

    publisher = OssPublisher(args.bucket, args.endpoint, args.region)
    if args.create_bucket_only:
        created = publisher.ensure_bucket()
        print(f"OSS bucket {'created' if created else 'verified'}: {args.bucket} ({args.region})")
        return 0
    if args.apk is None or not args.apk.is_file() or not args.apk.stat().st_size:
        raise SystemExit("APK file is missing or empty")
    if args.delete_apk:
        atexit.register(args.apk.unlink, missing_ok=True)
    if not args.cdn_base or not args.cdn_base.startswith("https://"):
        raise SystemExit("CDN base URL must use HTTPS")
    if args.version_code is None or args.version_code <= 0 or not args.version_name or not args.version_name.strip():
        raise SystemExit("Invalid Android version metadata")

    size = args.apk.stat().st_size
    checksum = _sha256(args.apk)
    cdn = args.cdn_base.rstrip("/")
    prefix = args.prefix.strip("/")
    apk_url = f"{cdn}/{prefix}/{APK_OBJECT_NAME}?version_code={args.version_code}"
    manifest = {
        "packageName": "dev.remote.terminal",
        "versionCode": args.version_code,
        "versionName": args.version_name.strip(),
        "apkUrl": apk_url,
        "sha256": checksum,
        "size": size,
        "updateLog": args.update_log.strip(),
        "publishedAt": datetime.now(timezone.utc).isoformat(),
    }
    created = publisher.ensure_bucket() if args.create_bucket else False
    root = prefix
    publisher.put_file(root + "/" + APK_OBJECT_NAME, args.apk,
                       "application/vnd.android.package-archive", "no-cache, max-age=0, must-revalidate")
    print(f"Uploaded APK: {root}/{APK_OBJECT_NAME} ({size} bytes)")
    manifest_path = args.apk.with_name("RemoteDevTerminal-version.json")
    try:
        manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        publisher.put_file(root + "/" + MANIFEST_NAME, manifest_path, "application/json", "no-store, max-age=0")
        print(f"Uploaded manifest: {root}/{MANIFEST_NAME}")
    finally:
        manifest_path.unlink(missing_ok=True)
    try:
        refresh_task = publisher.refresh_cdn(cdn, prefix)
    except Exception as error:  # Upload is already committed; fixed versioned URL remains usable after CDN setup.
        refresh_task = "deferred"
        print(f"CDN refresh warning: {error}", file=sys.stderr)

    print(f"OSS bucket {'created' if created else 'verified'}: {args.bucket} ({args.region})")
    print(f"APK OSS key: {prefix}/{APK_OBJECT_NAME}")
    print(f"Manifest OSS key: {prefix}/{MANIFEST_NAME}")
    print(f"APK CDN URL: {apk_url}")
    print(f"Manifest CDN URL: {cdn}/{prefix}/{MANIFEST_NAME}")
    print(f"CDN refresh task: {refresh_task}")
    print(f"Version: {args.version_name} ({args.version_code}); size={size}; sha256={checksum}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[terminal-apk] OSS publish failed: {exc}", file=sys.stderr)
        raise SystemExit(1)
