import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class AppUpdateReleaseTests(unittest.TestCase):
    def test_release_constants_match_android_client(self):
        build_file = (ROOT / "android/app/build.gradle.kts").read_text()
        client = (ROOT / "android/app/src/main/java/dev/remote/terminal/update/AppUpdateClient.kt").read_text()
        self.assertIn("/downloads/remote-dev-terminal/version.json", build_file)
        self.assertIn("RemoteDevTerminal-update.apk", client)
        self.assertIn("MessageDigest.getInstance(\"SHA-256\")", client)
        self.assertIn("FileProvider.getUriForFile", client)
        self.assertIn("APP_UPDATE_DOWNLOAD_HOST", build_file)
        self.assertIn("APP_UPDATE_DOWNLOAD_HOST", client)
        self.assertIn("APP_UPDATE_MANIFEST_HOST", build_file)
        self.assertIn("APP_UPDATE_MANIFEST_HOST", client)
        self.assertNotIn("APP_UPDATE_CDN_HOST", build_file + client)
        build_script = (ROOT / "scripts/build-apk.sh").read_text()
        self.assertIn("appUpdateDownloadHost=$UPDATE_DOWNLOAD_HOST", build_script)
        self.assertNotIn("appUpdateManifestHost", build_script)

    def test_build_record_tracks_version_time_and_apk_bytes(self):
        info_script = ROOT / "scripts/apk-build-info.py"
        runner = [sys.executable, str(info_script)]
        version = subprocess.check_output([*runner, "version"], text=True).strip().split("\t")
        built_at = "2026-12-01T23:00:00Z"
        with tempfile.TemporaryDirectory() as directory:
            apk = Path(directory) / "build.apk"
            apk.write_bytes(b"apk bytes")
            subprocess.run([*runner, "record", str(apk), built_at], check=True)
            sidecar = json.loads(apk.with_suffix(".apk.json").read_text())
            self.assertEqual([str(sidecar["versionCode"]), sidecar["versionName"]], version)
            self.assertEqual(sidecar["buildTime"], built_at)
            self.assertTrue(subprocess.check_output([*runner, "verify", str(apk)], text=True))
            apk.write_bytes(b"apk BYTEZ")
            failed = subprocess.run([*runner, "verify", str(apk)], capture_output=True)
            self.assertNotEqual(failed.returncode, 0)

    def test_app_checks_for_updates_on_startup(self):
        activity = (ROOT / "android/app/src/main/java/dev/remote/terminal/MainActivity.kt").read_text()
        self.assertIn("LaunchedEffect(Unit) {\n            dev.remote.terminal.update.AppUpdateController.check(appContext)", activity)

    def test_fixed_release_uses_wish_background_and_test_upload_uses_app_test_directly(self):
        release = (ROOT / "scripts/publish-apk-oss.sh").read_text()
        management = (ROOT / "scripts/upload-apk-test.sh").read_text()
        runner = (ROOT / "scripts/wish-apk-background.sh").read_text()
        worker = (ROOT / "scripts/wish-apk-background-task.py").read_text()
        self.assertIn("wish_start_task publish", release)
        self.assertIn("wish_start_task verify", release)
        self.assertIn('"$SCRIPT_DIR/wish-apk-background-task.py" --job-dir "$JOB_DIR" management-upload', management)
        self.assertNotIn("wish-apk-background.sh", management)
        self.assertIn("https://rxtest.shdmu-ch.com:18801/api/app/wish_adm/app-releases/uploads", worker)
        self.assertIn('client.get(f"{endpoint}/status"', worker)
        self.assertIn("docker exec -d", runner)
        self.assertIn("wish-apk-launch.sh", runner)
        self.assertIn("nohup", (ROOT / "scripts/wish-apk-launch.sh").read_text())
        self.assertIn("from core.storage.aliyun_oss import OssStore", worker)
        self.assertIn("https://{args.download_host}/downloads/remote-dev-terminal/RemoteDevTerminal.apk", worker)

    def test_scripts_have_no_direct_oss_protocol_or_endpoint_calls(self):
        scripts = ROOT / "scripts"
        direct_patterns = (
            r"Authorization.{0,20}OSS",
            r"x-oss-",
            r"https?://[^\s'\"]*\.aliyuncs\.com",
            r"(requests|urllib\.request|httpx)\.(put|delete|head)\(",
            r"RefreshObjectCaches|DeleteCdnDomain|CreateBucketConfiguration",
        )
        offenders = []
        for path in scripts.rglob("*"):
            if path.is_file() and path.suffix in {".py", ".sh"}:
                source = path.read_text(encoding="utf-8")
                if any(re.search(pattern, source, flags=re.IGNORECASE) for pattern in direct_patterns):
                    offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [], f"direct OSS logic remains in scripts: {offenders}")

    def test_legacy_direct_oss_tools_are_removed(self):
        for name in ("publish-apk-oss.py", "create-app-update-bucket.sh", "configure-oss-download-host.sh"):
            self.assertFalse((ROOT / "scripts" / name).exists(), name)

    def test_large_download_resumes_with_settings_controls_and_jarvis(self):
        client = (ROOT / "android/app/src/main/java/dev/remote/terminal/update/AppUpdateClient.kt").read_text()
        controller = (ROOT / "android/app/src/main/java/dev/remote/terminal/update/AppUpdateController.kt").read_text()
        activity = (ROOT / "android/app/src/main/java/dev/remote/terminal/MainActivity.kt").read_text()
        registry = (ROOT / "android/app/src/main/java/dev/remote/terminal/jarvis/mcp/JarvisToolRegistry.kt").read_text()
        self.assertIn('"Range", "bytes=$rangeStart-"', client)
        self.assertIn('FileOutputStream(partial, append)', client)
        self.assertIn("RemoteDevTerminal-update.meta", client)
        self.assertIn("fun cancelDownload()", client)
        self.assertIn("fun cancelDownload()", controller)
        self.assertIn('"继续下载"', activity)
        self.assertIn('"停止下载"', activity)
        self.assertIn('"检查版本"', activity)
        self.assertIn('name = "manage_app_update"', registry)
        self.assertIn('"progress_percent"', activity)


if __name__ == "__main__":
    unittest.main()
