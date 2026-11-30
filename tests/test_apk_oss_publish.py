import importlib.util
import hashlib
import hmac
import json
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MODULE_PATH = ROOT / "scripts" / "publish-apk-oss.py"
SPEC = importlib.util.spec_from_file_location("publish_apk_oss", MODULE_PATH)
publisher = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(publisher)


class AppUpdateReleaseTests(unittest.TestCase):
    def test_fixed_object_names_are_stable(self):
        self.assertEqual(publisher.APK_OBJECT_NAME, "RemoteDevTerminal.apk")
        self.assertEqual(publisher.MANIFEST_NAME, "version.json")
        self.assertEqual(
            publisher.object_url("oss-download.example.com", "remote/stable", publisher.APK_OBJECT_NAME),
            "https://oss-download.example.com/remote/stable/RemoteDevTerminal.apk",
        )

    def test_oss_signature_matches_wish_admin_v1_signature_shape(self):
        expected_text = "PUT\nabc=\napplication/json\nMon, 30 Nov 2026 00:00:00 GMT\nx-oss-object-acl:private\n/bucket/releases/version.json"
        expected = publisher.base64.b64encode(
            hmac.new(b"test-secret", expected_text.encode(), hashlib.sha1).digest()
        ).decode()
        actual = publisher._signature(
            "test-secret", "PUT", "abc=", "application/json", "Mon, 30 Nov 2026 00:00:00 GMT",
            "/bucket/releases/version.json", "x-oss-object-acl:private\n",
        )
        self.assertEqual(actual, expected)

    def test_release_constants_match_android_client(self):
        build_file = (ROOT / "android/app/build.gradle.kts").read_text()
        client = (ROOT / "android/app/src/main/java/dev/remote/terminal/update/AppUpdateClient.kt").read_text()
        self.assertIn("remote-dev-terminal/android/stable/version.json", build_file)
        self.assertIn("RemoteDevTerminal-update.apk", client)
        self.assertIn("MessageDigest.getInstance(\"SHA-256\")", client)
        self.assertIn("FileProvider.getUriForFile", client)
        self.assertIn("APP_UPDATE_DOWNLOAD_HOST", build_file)
        self.assertIn("APP_UPDATE_DOWNLOAD_HOST", client)
        self.assertIn("APP_UPDATE_MANIFEST_HOST", build_file)
        self.assertIn("APP_UPDATE_MANIFEST_HOST", client)
        self.assertNotIn("APP_UPDATE_CDN_HOST", build_file + client)
        build_script = (ROOT / "scripts/build-apk.sh").read_text()
        self.assertIn("appUpdateManifestHost=$UPDATE_OSS_BUCKET.$UPDATE_OSS_ENDPOINT", build_script)
        self.assertIn("appUpdateDownloadHost=$UPDATE_DOWNLOAD_HOST", build_script)

    def test_manifest_apk_uses_fixed_wish_https_download_url(self):
        source = (ROOT / "scripts/publish-apk-oss.py").read_text()
        self.assertIn('"apkUrl": apk_url', source)
        self.assertIn("https://rxapp.ruixinjiankang.com.cn/downloads/remote-dev-terminal/RemoteDevTerminal.apk", source)

    def test_public_release_acl_is_object_scoped(self):
        source = MODULE_PATH.read_text()
        self.assertIn('acl = "public-read"', source)
        self.assertIn('"x-oss-object-acl": acl', source)
        self.assertIn('self._request("DELETE", "/?publicAccessBlock"', source)
        self.assertNotIn("RefreshObjectCaches", source)
        self.assertIn('"DeleteCdnDomain"', source)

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
