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
import time
from datetime import datetime, timezone
from http.client import HTTPSConnection
from pathlib import Path
from urllib.parse import quote, urlencode
from xml.etree import ElementTree
from xml.sax.saxutils import escape


CHUNK_SIZE = 1024 * 1024
APK_OBJECT_NAME = "RemoteDevTerminal.apk"
MANIFEST_NAME = "version.json"


def object_url(download_host: str, prefix: str, object_name: str) -> str:
    normalized_prefix = prefix.strip("/")
    return f"https://{download_host}/{normalized_prefix}/{object_name}"


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        while chunk := source.read(CHUNK_SIZE):
            digest.update(chunk)
    return digest.hexdigest()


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
                 extra_headers: dict[str, str] | None = None,
                 include_response: bool = False) -> int | tuple[int, bytes]:
        host = f"{self.bucket}.{self.endpoint}"
        request_path = resource
        date = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S GMT")
        headers = {"Host": host, "Date": date}
        if content_type:
            headers["Content-Type"] = content_type
        if extra_headers:
            headers.update(extra_headers)
        content_md5 = headers.get("Content-MD5", "")
        canonical_headers = "".join(
            f"{key.lower()}:{value.strip()}\n"
            for key, value in sorted(headers.items(), key=lambda item: item[0].lower())
            if key.lower().startswith("x-oss-")
        )
        canonical_resource = f"/{self.bucket}{request_path}"
        headers["Authorization"] = "OSS %s:%s" % (
            self.access_key,
            _signature(self.secret_key, method, content_md5, content_type, date,
                       canonical_resource, canonical_headers),
        )
        headers["Content-Length"] = str(len(body))

        connection = HTTPSConnection(self.endpoint, timeout=180)
        try:
            connection.putrequest(method, request_path, skip_host=True)
            for key, value in headers.items():
                connection.putheader(key, value)
            connection.endheaders()
            if body:
                connection.send(body)
            response = connection.getresponse()
            response_body = response.read(2048)
            if response.status < 200 or response.status >= 300:
                try:
                    error_root = ElementTree.fromstring(response_body)
                    code = next((node.text for node in error_root.iter() if node.tag.rsplit("}", 1)[-1] == "Code"), "OSS error")
                    message = next((node.text for node in error_root.iter() if node.tag.rsplit("}", 1)[-1] == "Message"), "")
                    request_id = next((node.text for node in error_root.iter() if node.tag.rsplit("}", 1)[-1] == "RequestId"), "unknown")
                    detail = f"{code}: {message}; request id {request_id}"
                except ElementTree.ParseError:
                    detail = "unparseable error response"
                raise RuntimeError(f"OSS {method} failed with HTTP {response.status}: {detail}")
            if include_response:
                return response.status, response_body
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
                      extra_headers={"x-oss-acl": "private"})
        return True

    def put_file(self, key: str, path: Path, content_type: str, cache_control: str) -> None:
        """Stream one public-read release object to its direct OSS URL."""
        key = key.lstrip("/")
        if not key or ".." in key.split("/"):
            raise ValueError("Invalid OSS object key")
        host = f"{self.bucket}.{self.endpoint}"
        url = f"https://{host}/{quote(key, safe='/')}"
        canonical_resource = f"/{self.bucket}/{key}"
        date = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S GMT")
        acl = "public-read"
        canonical_headers = f"x-oss-object-acl:{acl}\n"
        headers = {
            "Host": host,
            "Date": date,
            "Content-Type": content_type,
            "Content-Length": str(path.stat().st_size),
            "Cache-Control": cache_control,
            "x-oss-object-acl": acl,
            "Authorization": "OSS %s:%s" % (
                self.access_key,
                _signature(self.secret_key, "PUT", "", content_type, date,
                           canonical_resource, canonical_headers),
            ),
        }

        import httpx

        async def file_chunks():
            with path.open("rb") as source:
                while chunk := await asyncio.to_thread(source.read, CHUNK_SIZE):
                    yield chunk

        async def upload() -> None:
            async with httpx.AsyncClient(timeout=httpx.Timeout(180.0, connect=10.0)) as client:
                response = await client.put(url, content=file_chunks(), headers=headers)
            if response.status_code < 200 or response.status_code >= 300:
                try:
                    root = ElementTree.fromstring(response.content)
                    code = next((node.text for node in root.iter() if node.tag.rsplit("}", 1)[-1] == "Code"), "OSS error")
                    request_id = next((node.text for node in root.iter() if node.tag.rsplit("}", 1)[-1] == "RequestId"), "unknown")
                    detail = f"{code}; request id {request_id}"
                except ElementTree.ParseError:
                    detail = "unparseable error response"
                raise RuntimeError(f"OSS PUT failed with HTTP {response.status_code}: {detail}")

        try:
            asyncio.run(upload())
        except RuntimeError as error:
            raise RuntimeError(f"OSS upload failed: {error}") from error

    def allow_public_objects(self) -> None:
        """Remove bucket-level public-access blocking; keep bucket ACL private."""
        try:
            self._request("DELETE", "/?publicAccessBlock", content_type="application/xml")
        except RuntimeError as error:
            if "HTTP 404" not in str(error):
                raise

    def _aliyun_rpc(self, host: str, version: str, action: str, **parameters: str) -> dict:
        values = {
            "Action": action,
            "Version": version,
            "Format": "JSON",
            "AccessKeyId": self.access_key,
            "SignatureMethod": "HMAC-SHA1",
            "SignatureVersion": "1.0",
            "SignatureNonce": hashlib.sha256(os.urandom(32)).hexdigest(),
            "Timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            **parameters,
        }
        canonical = "&".join(
            quote(key, safe="-_.~") + "=" + quote(str(value), safe="-_.~")
            for key, value in sorted(values.items())
        )
        string_to_sign = "GET&%2F&" + quote(canonical, safe="-_.~")
        values["Signature"] = base64.b64encode(
            hmac.new((self.secret_key + "&").encode(), string_to_sign.encode(), hashlib.sha1).digest()
        ).decode("ascii")
        connection = HTTPSConnection(host, timeout=30)
        try:
            connection.request("GET", "/?" + urlencode(values))
            response = connection.getresponse()
            payload = json.loads(response.read(8192).decode("utf-8"))
            if response.status < 200 or response.status >= 300 or payload.get("Code"):
                raise RuntimeError(f"Aliyun {action} failed: {payload.get('Code', response.status)}")
            return payload
        finally:
            connection.close()

    def configure_download_domain(self, download_host: str) -> None:
        """Map a custom hostname directly to OSS; no CDN domain is involved."""
        self.remove_legacy_cdn_route()
        suffix = ".ruixinjiankang.com.cn"
        if not download_host.endswith(suffix) or download_host.count(".") != 3:
            raise ValueError("OSS download host must be a one-level ruixinjiankang.com.cn subdomain")
        rr = download_host[: -len(suffix)]
        dns = self._aliyun_rpc(
            "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "DescribeDomainRecords",
            DomainName="ruixinjiankang.com.cn", RRKeyWord=rr, TypeKeyWord="CNAME", PageSize="500",
        )
        records = dns.get("DomainRecords", {}).get("Record", [])
        matching = next((record for record in records if record.get("RR") == rr), None)
        desired = f"{self.bucket}.{self.endpoint}"
        if matching and matching.get("Value") != desired:
            if matching.get("Type") != "CNAME":
                raise RuntimeError(f"DNS record {rr} already exists with type {matching.get('Type')}")
            self._aliyun_rpc(
                "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "UpdateDomainRecord",
                RecordId=str(matching["RecordId"]), RR=rr, Type="CNAME", Value=desired, TTL="600",
            )
        elif not matching:
            self._aliyun_rpc(
                "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "AddDomainRecord",
                DomainName="ruixinjiankang.com.cn", RR=rr, Type="CNAME", Value=desired, TTL="600",
            )

        token_xml = (
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            "<BucketCnameConfiguration><Cname><Domain>%s</Domain></Cname></BucketCnameConfiguration>"
        ) % escape(download_host)
        try:
            _, token_body = self._request(
                "POST", "/?cname&comp=token", content_type="application/xml",
                body=token_xml.encode(), include_response=True,
            )
            token_root = ElementTree.fromstring(token_body)
            token = next((node.text for node in token_root.iter() if node.tag.rsplit("}", 1)[-1] == "Token"), None)
            if not token:
                raise RuntimeError("OSS returned an empty CNAME ownership token")
        except RuntimeError as error:
            if "NoNeedCreateCnameToken" in str(error):
                token = None
            else:
                raise
        if token:
            self._ensure_dns_txt(f"_dnsauth.{rr}", token)

        cname_xml = (
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            "<BucketCnameConfiguration><Cname><Domain>%s</Domain></Cname></BucketCnameConfiguration>"
        ) % escape(download_host)
        for attempt in range(6):
            try:
                self._request("POST", "/?cname&comp=add", content_type="application/xml", body=cname_xml.encode())
                break
            except RuntimeError as error:
                if "CnameAlreadyExists" in str(error):
                    if self._has_cname(download_host):
                        break
                    raise
                if "NeedVerifyDomainOwnership" not in str(error) or attempt == 5:
                    raise
                time.sleep(10)

    def _has_cname(self, download_host: str) -> bool:
        _, response_body = self._request("GET", "/?cname", include_response=True)
        root = ElementTree.fromstring(response_body)
        return any(
            node.tag.rsplit("}", 1)[-1] == "Domain" and node.text == download_host
            for node in root.iter()
        )

    def _ensure_dns_txt(self, rr: str, token: str) -> None:
        dns = self._aliyun_rpc(
            "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "DescribeDomainRecords",
            DomainName="ruixinjiankang.com.cn", RRKeyWord=rr, TypeKeyWord="TXT", PageSize="500",
        )
        records = dns.get("DomainRecords", {}).get("Record", [])
        matching = next((record for record in records if record.get("RR") == rr), None)
        if matching and str(matching.get("Value", "")).strip('"') == token:
            return
        if matching:
            self._aliyun_rpc(
                "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "UpdateDomainRecord",
                RecordId=str(matching["RecordId"]), RR=rr, Type="TXT", Value=token, TTL="600",
            )
        else:
            self._aliyun_rpc(
                "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "AddDomainRecord",
                DomainName="ruixinjiankang.com.cn", RR=rr, Type="TXT", Value=token, TTL="600",
            )
        print("Added OSS CNAME ownership-verification TXT record")

    def remove_legacy_cdn_route(self) -> None:
        """Remove the earlier app-only CDN domain and its matching DNS record."""
        try:
            self._aliyun_rpc(
                "cdn.aliyuncs.com", "2018-05-10", "DeleteCdnDomain",
                DomainName="download.ruixinjiankang.com.cn",
            )
        except RuntimeError as error:
            if "DomainNotExist" not in str(error) and "InvalidDomain.NotFound" not in str(error):
                print(f"Legacy CDN domain cleanup warning: {error}", file=sys.stderr)

        dns = self._aliyun_rpc(
            "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "DescribeDomainRecords",
            DomainName="ruixinjiankang.com.cn", RRKeyWord="download", TypeKeyWord="CNAME", PageSize="500",
        )
        records = dns.get("DomainRecords", {}).get("Record", [])
        for record in records:
            if record.get("RR") == "download" and str(record.get("Value", "")).endswith(".w.kunlunaq.com"):
                self._aliyun_rpc(
                    "alidns.cn-hangzhou.aliyuncs.com", "2015-01-09", "DeleteDomainRecord",
                    RecordId=str(record["RecordId"]),
                )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("apk", type=Path, nargs="?")
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--endpoint", required=True)
    parser.add_argument("--region", required=True)
    parser.add_argument("--download-host", default="oss-download.ruixinjiankang.com.cn")
    parser.add_argument(
        "--apk-url",
        default="https://rxapp.ruixinjiankang.com.cn/downloads/remote-dev-terminal/RemoteDevTerminal.apk",
    )
    parser.add_argument("--version-code", type=int)
    parser.add_argument("--version-name")
    parser.add_argument("--update-log", default="")
    parser.add_argument("--prefix", default="remote-dev-terminal/android/stable")
    parser.add_argument("--create-bucket", action="store_true")
    parser.add_argument("--create-bucket-only", action="store_true")
    parser.add_argument("--setup-download-host-only", action="store_true")
    parser.add_argument("--delete-apk", action="store_true")
    args = parser.parse_args()

    publisher = OssPublisher(args.bucket, args.endpoint, args.region)
    if args.create_bucket_only:
        created = publisher.ensure_bucket()
        print(f"OSS bucket {'created' if created else 'verified'}: {args.bucket} ({args.region})")
        return 0
    if args.setup_download_host_only:
        publisher.configure_download_domain(args.download_host)
        publisher.allow_public_objects()
        print(f"OSS direct download host configured: {args.download_host}")
        return 0
    if args.apk is None or not args.apk.is_file() or not args.apk.stat().st_size:
        raise SystemExit("APK file is missing or empty")
    if args.delete_apk:
        atexit.register(args.apk.unlink, missing_ok=True)
    if args.version_code is None or args.version_code <= 0 or not args.version_name or not args.version_name.strip():
        raise SystemExit("Invalid Android version metadata")

    size = args.apk.stat().st_size
    checksum = _sha256(args.apk)
    prefix = args.prefix.strip("/")
    if args.apk_url != "https://rxapp.ruixinjiankang.com.cn/downloads/remote-dev-terminal/RemoteDevTerminal.apk":
        raise SystemExit("Invalid Wish HTTPS download URL")
    apk_url = args.apk_url
    manifest_url = object_url(f"{args.bucket}.{args.endpoint}", prefix, MANIFEST_NAME)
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
    publisher.allow_public_objects()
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
    print(f"OSS bucket {'created' if created else 'verified'}: {args.bucket} ({args.region})")
    print(f"APK OSS key: {prefix}/{APK_OBJECT_NAME}")
    print(f"Manifest OSS key: {prefix}/{MANIFEST_NAME}")
    print(f"APK download URL: {apk_url}")
    print(f"Manifest OSS URL: {manifest_url}")
    print(f"Version: {args.version_name} ({args.version_code}); size={size}; sha256={checksum}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"[terminal-apk] OSS publish failed: {exc}", file=sys.stderr)
        raise SystemExit(1)
