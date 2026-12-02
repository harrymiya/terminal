import importlib.util
import os
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


def load_core(folder):
    spec = importlib.util.spec_from_file_location(f"{folder}_core_quota_test", ROOT / folder / "core.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class DesktopQuotaTest(unittest.TestCase):
    def test_gnome_manual_proxy_is_read_without_printing_credentials(self):
        core = load_core("ubuntu")
        settings = {
            ("org.gnome.system.proxy", "mode"): b"'manual'",
            ("org.gnome.system.proxy", "use-same-proxy"): b"true",
            ("org.gnome.system.proxy", "ignore-hosts"): b"['localhost', '127.0.0.1']",
            ("org.gnome.system.proxy.http", "host"): b"'proxy.example.test'",
            ("org.gnome.system.proxy.http", "port"): b"8080",
            ("org.gnome.system.proxy.http", "use-authentication"): b"false",
        }
        def fake_gsettings(argv, **_kwargs):
            return settings[(argv[2], argv[3])]

        core.gnome_proxy_settings.cache_clear()
        with patch.object(core.subprocess, "check_output", side_effect=fake_gsettings):
            configured = core.gnome_proxy_settings()
        self.assertEqual(configured["HTTP_PROXY"], "http://proxy.example.test:8080")
        self.assertEqual(configured["HTTPS_PROXY"], configured["HTTP_PROXY"])
        self.assertEqual(configured["NO_PROXY"], "localhost,127.0.0.1")
        core.gnome_proxy_settings.cache_clear()

    def test_codex_quota_is_read_from_the_local_host_process(self):
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "codex"
            executable.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                "for line in sys.stdin:\n"
                " request=json.loads(line)\n"
                " if request.get('id') == 1: print(json.dumps({'id':1,'result':{}}), flush=True)\n"
                " if request.get('id') == 2: print(json.dumps({'id':2,'result':{'rateLimits':{'primary':{'windowDurationMins':300,'usedPercent':25},'secondary':{'windowDurationMins':10080,'usedPercent':60}}}}), flush=True)\n",
                encoding="utf-8",
            )
            executable.chmod(0o755)
            for folder in ("ubuntu", "omarchy"):
                with self.subTest(platform=folder):
                    core = load_core(folder)
                    quota = core.read_agent_quota(
                        {"id": "__local__", "is_local": True}, str(executable), directory,
                    )
                    self.assertEqual([item[:2] for item in quota], [(300, 75), (10080, 40)])

    def test_ubuntu_local_quota_uses_login_path_and_system_proxy(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / "home"
            bindir = home / "bin"
            bindir.mkdir(parents=True)
            (home / ".profile").write_text(
                f'export PATH="{bindir}:$PATH"\nprintf "profile loaded\\n"\n', encoding="utf-8",
            )
            codex = bindir / "codex"
            codex.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os, sys\n"
                "if not os.environ.get('HTTPS_PROXY'): sys.exit(13)\n"
                "for line in sys.stdin:\n"
                " request=json.loads(line)\n"
                " if request.get('id') == 1: print(json.dumps({'id':1,'result':{}}), flush=True)\n"
                " if request.get('id') == 2: print(json.dumps({'id':2,'result':{'rateLimits':{'primary':{'windowDurationMins':300,'usedPercent':25},'secondary':{'windowDurationMins':10080,'usedPercent':60}}}}), flush=True)\n",
                encoding="utf-8",
            )
            codex.chmod(0o755)
            future = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 3 * 86400 + 3600))
            agy = bindir / "agy"
            agy.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os, sys\n"
                "if not os.environ.get('HTTPS_PROXY'): sys.exit(13)\n"
                f"print(json.dumps({{'command':{{'data':{{'groups':[{{'name':'Gemini Models','buckets':[{{'id':'gemini-5h','remaining_fraction':0.75}},{{'id':'gemini-weekly','remaining_fraction':0.4,'reset_time':'{future}'}}]}}]}}}}}}))\n",
                encoding="utf-8",
            )
            agy.chmod(0o755)
            core = load_core("ubuntu")
            proxy = "http://proxy.example.invalid:8080"
            with patch.dict(os.environ, {"HOME": str(home), "PATH": "/usr/bin:/bin", "USER": "quota-test"}, clear=True):
                with patch.object(core, "gnome_proxy_settings", return_value={
                    "HTTP_PROXY": proxy, "HTTPS_PROXY": proxy, "ALL_PROXY": proxy,
                }):
                    host = {"id": "__local__", "is_local": True}
                    codex_quota = core.read_agent_quota(host, "codex")
                    agy_quota = core.read_agent_quota(host, "agy")
            self.assertEqual([item[:2] for item in codex_quota], [(300, 75), (10080, 40)])
            self.assertEqual([item[:2] for item in agy_quota], [(300, 75), (10080, 40)])
            self.assertEqual(dict((mins, days) for mins, _, days in agy_quota)[10080], "3d")

    def test_agy_and_agy2_quota_agent_and_reset_days(self):
        future_weekly = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 3 * 86400 + 3600))
        future_5h = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 7200))
        argon_group = {
            "name": "Gemini Argon",
            "buckets": [
                {"id": "gemini-weekly", "remaining_fraction": 0.9, "reset_time": future_5h},
            ],
        }
        sample = {
            "command": {
                "data": {
                    "groups": [
                        {
                            "name": "Gemini Models",
                            "buckets": [
                                {"id": "gemini-5h", "remaining_fraction": 0.75, "reset_time": future_5h},
                                {"id": "gemini-weekly", "remaining_fraction": 0.4, "reset_time": future_weekly},
                            ]
                        },
                        argon_group,
                    ]
                }
            }
        }
        argon_only = {"command": {"data": {"groups": [argon_group]}}}
        for folder in ("omarchy", "ubuntu"):
            core = load_core(folder)
            self.assertEqual(core.quota_agent("agy"), ("agy", "agy"), folder)
            self.assertEqual(core.quota_agent("agy2"), ("agy", "agy2"), folder)
            self.assertEqual(core.quota_agent("/opt/bin/agy2 --resume"), ("agy", "/opt/bin/agy2"), folder)
            parsed = dict((m, (pct, days)) for m, pct, days in core.quota_from_agy(sample))
            self.assertEqual(parsed[300], (75, "<1d"), folder)
            self.assertEqual(parsed[10080], (40, "3d"), folder)
            self.assertEqual(core.quota_from_agy(argon_only), [], folder)
            remote_cmd = core.quota_remote_command("/home/dev/proj", "agy2", '-p "/usage" --output-format json')
            self.assertIn("-l -i -c", remote_cmd, folder)
            self.assertIn('agy2 -p "/usage" --output-format json', remote_cmd, folder)
            close_cmd = core.close_remote_session_command("a" * 32)
            self.assertIn("tmux kill-session -t rdt_" + "a" * 18, close_cmd, folder)
            self.assertIn("pkill -TERM -P", close_cmd, folder)
            with self.assertRaises(ValueError):
                core.close_remote_session_command("bad;rm")

    def test_codex_reads_multi_bucket_rate_limits_and_reset_days(self):
        core = load_core("ubuntu")
        future = time.time() + 3 * 86400 + 3600
        payload = {
            "result": {
                "rateLimitsByLimitId": {
                    "codex": {
                        "primary": {"windowDurationMins": 300, "usedPercent": 25, "resetsAt": future},
                        "secondary": {"windowDurationMins": 10080, "usedPercent": 60, "resetsAt": future},
                    }
                }
            }
        }
        parsed = dict((minutes, (percent, days)) for minutes, percent, days in core.quota_from_codex(payload))
        self.assertEqual(parsed, {300: (75, "3d"), 10080: (40, "3d")})
        self.assertEqual(core.hourly_quota([(60, 90, None), (300, 70, None)]), (300, 70, None))


if __name__ == "__main__":
    unittest.main()
