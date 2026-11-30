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


if __name__ == "__main__":
    unittest.main()
