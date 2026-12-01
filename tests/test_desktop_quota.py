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

    def test_ubuntu_local_quota_finds_clis_added_to_interactive_bashrc_path(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / "home"
            bindir = home / "bin"
            bindir.mkdir(parents=True)
            (home / ".bash_profile").write_text('. "$HOME/.bashrc"\n', encoding="utf-8")
            (home / ".bashrc").write_text(
                f'export PATH="{bindir}:$PATH"\nprintf "bashrc loaded\\n"\n', encoding="utf-8",
            )
            codex = bindir / "codex"
            codex.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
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
                "import json\n"
                f"print(json.dumps({{'command':{{'data':{{'groups':[{{'name':'Gemini Models','buckets':[{{'id':'gemini-5h','remaining_fraction':0.75}},{{'id':'gemini-weekly','remaining_fraction':0.4,'reset_time':'{future}'}}]}}]}}}}}}))\n",
                encoding="utf-8",
            )
            agy.chmod(0o755)
            core = load_core("ubuntu")
            with patch.dict(os.environ, {"HOME": str(home), "PATH": "/usr/bin:/bin"}):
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
