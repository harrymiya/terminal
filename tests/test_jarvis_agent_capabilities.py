import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


def load_module(folder, filename, mod_name):
    folder_path = str(ROOT / folder)
    sys.path.insert(0, folder_path)
    for cached in ("core", "mcp_server", "jarvis", "version"):
        sys.modules.pop(cached, None)
    try:
        spec = importlib.util.spec_from_file_location(mod_name, ROOT / folder / filename)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod
    finally:
        if sys.path and sys.path[0] == folder_path:
            sys.path.pop(0)


class JarvisDesktopCapabilitiesTest(unittest.TestCase):
    def test_ubuntu_and_omarchy_jarvis_and_mcp_match(self):
        self.assertEqual(
            (ROOT / "ubuntu/jarvis.py").read_text(encoding="utf-8"),
            (ROOT / "omarchy/jarvis.py").read_text(encoding="utf-8"),
        )
        self.assertEqual(
            (ROOT / "ubuntu/mcp_server.py").read_text(encoding="utf-8"),
            (ROOT / "omarchy/mcp_server.py").read_text(encoding="utf-8"),
        )

    def test_parse_reply_and_truncate_tool_result(self):
        jarvis = load_module("ubuntu", "jarvis.py", "ubuntu_jarvis_test")
        reply, thought, tool_calls, actions = jarvis.parse_reply(
            '```json\n{"thought":"查看 A1","tool_calls":[{"name":"read_terminal_screen","arguments":"{\\"instance_code\\":\\"A1\\"}"}]}\n```'
        )
        self.assertEqual(reply, "")
        self.assertEqual(thought, "查看 A1")
        self.assertEqual(tool_calls, [{"name": "read_terminal_screen", "arguments": {"instance_code": "A1"}}])
        self.assertEqual(actions, [])

        reply2, _, tool_calls2, _ = jarvis.parse_reply("纯文本回复")
        self.assertEqual(reply2, "纯文本回复")
        self.assertEqual(tool_calls2, [])

        with self.assertRaises(ValueError):
            jarvis.parse_reply('{"tool_calls":[{"name":""}]}')

        truncated = jarvis.truncate_tool_result({"text": "x" * 5000, "logs": list(range(50))}, max_chars=400)
        self.assertIn("已截断", truncated["text"])
        self.assertEqual(len(truncated["logs"]), 30)

        legacy_args = ["-a", "never", "exec", "--sandbox", "read-only", "--skip-git-repo-check", "-"]
        eff = jarvis.effective_cli_arguments("codex", legacy_args)
        self.assertIn("mcp_servers={}", eff)
        self.assertIn("shell_tool", eff)
        self.assertIn("apps", eff)
        self.assertEqual(jarvis.effective_cli_arguments("claude", ["--print"]), ["--print"])

        self.assertEqual(jarvis.normalize_api_endpoint("https://api.deepseek.com"), "https://api.deepseek.com/chat/completions")
        self.assertEqual(jarvis.normalize_api_endpoint("https://api.deepseek.com/v1/"), "https://api.deepseek.com/v1/chat/completions")
        self.assertEqual(jarvis.normalize_api_endpoint("https://api.deepseek.com/chat/completions"), "https://api.deepseek.com/chat/completions")
        self.assertEqual(jarvis.normalize_api_endpoint("https://generativelanguage.googleapis.com/v1beta/openai"), "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        self.assertEqual(jarvis.normalize_api_endpoint("http://127.0.0.1:11434"), "http://127.0.0.1:11434/v1/chat/completions")
        self.assertEqual(jarvis.normalize_api_endpoint("http://127.0.0.1:11434/v1"), "http://127.0.0.1:11434/v1/chat/completions")

        think_reply, _, think_calls, _ = jarvis.parse_reply(
            "<think>先检查 B1 终端</think>\n```json\n{\"tool_calls\":[{\"name\":\"read_terminal_screen\",\"arguments\":{\"instance_code\":\"B1\"}}]}\n```"
        )
        self.assertEqual(think_reply, "")
        self.assertEqual(think_calls, [{"name": "read_terminal_screen", "arguments": {"instance_code": "B1"}}])

        mixed_reply, mixed_thought, mixed_calls, _ = jarvis.parse_reply(
            "说明：参数如 {instance_code} 所示。\n"
            "```json\n{\"thought\":\"先看 A1\"}\n```\n"
            "{\"tool_calls\":[{\"function\":{\"name\":\"read_terminal_screen\",\"arguments\":\"{\\\"instance_code\\\":\\\"A1\\\"}\"}}]}\n"
            "结尾注释 {done}"
        )
        self.assertEqual(mixed_reply, "")
        self.assertEqual(mixed_thought, "先看 A1")
        self.assertEqual(mixed_calls, [{"name": "read_terminal_screen", "arguments": {"instance_code": "A1"}}])

        plain_with_braces, _, plain_calls, _ = jarvis.parse_reply("终端输出包含 ${HOME} 和 {A1}，当前运行正常。")
        self.assertEqual(plain_with_braces, "终端输出包含 ${HOME} 和 {A1}，当前运行正常。")
        self.assertEqual(plain_calls, [])

        alt_reply, _, alt_calls, _ = jarvis.parse_reply('{"answer":"服务运行正常"}')
        self.assertEqual(alt_reply, "服务运行正常")
        self.assertEqual(alt_calls, [])

        dsml_reply, dsml_thought, dsml_calls, _ = jarvis.parse_reply(
            '先看一下进度。\n'
            '<｜DSML｜calls><｜DSML｜invoke name="read_terminal_screen">'
            '<｜DSML｜parameter name="instance_code" string="true">C1</｜DSML｜parameter>'
            '<｜DSML｜parameter name="tail_lines" string="false">40</｜DSML｜parameter>'
            '</｜DSML｜invoke>'
            '<｜DSML｜invoke name="get_app_state" /></｜DSML｜calls>'
        )
        self.assertEqual(dsml_reply, "")
        self.assertEqual(dsml_thought, "先看一下进度。")
        self.assertEqual(
            dsml_calls,
            [
                {"name": "read_terminal_screen", "arguments": {"instance_code": "C1", "tail_lines": 40}},
                {"name": "get_app_state", "arguments": {}},
            ],
        )

        with self.assertRaises(ValueError):
            jarvis.parse_reply("<｜DSML｜calls><｜DSML｜invoke name=\"broken\">")

    def test_jarvis_save_settings_preserves_url_and_complete_sends_json_mode(self):
        jarvis = load_module("omarchy", "jarvis.py", "omarchy_jarvis_api_test")
        with tempfile.TemporaryDirectory() as tmpdir:
            settings_path = Path(tmpdir) / "jarvis.json"
            stored_keys = {}
            with (
                patch.object(jarvis, "SETTINGS", settings_path),
                patch.object(jarvis, "save_host_password", side_effect=lambda cid, val: stored_keys.__setitem__(cid, val)),
                patch.object(jarvis, "load_host_password", side_effect=lambda cid: stored_keys.get(cid, "")),
            ):
                jarvis.save_settings(
                    {"mode": "api", "executable": "codex", "arguments": "[]", "endpoint": "https://api.deepseek.com", "model": "deepseek-chat"},
                    "sk-test-secret",
                )
                loaded = jarvis.load_settings()
                self.assertEqual(loaded["endpoint"], "https://api.deepseek.com")
                self.assertEqual(loaded["model"], "deepseek-chat")
                self.assertEqual(stored_keys[jarvis.credential_id("https://api.deepseek.com/chat/completions")], "sk-test-secret")

                # Re-saving without re-entering key keeps existing key
                jarvis.save_settings(loaded, "")
                self.assertEqual(stored_keys[jarvis.credential_id("https://api.deepseek.com/chat/completions")], "sk-test-secret")

                captured = {}

                class FakeResponse:
                    def __init__(self, payload):
                        self._data = json.dumps(payload).encode("utf-8")

                    def read(self, _limit=-1):
                        return self._data

                    def __enter__(self):
                        return self

                    def __exit__(self, *_):
                        return False

                class FakeOpener:
                    def open(self, req, timeout=90):
                        captured["url"] = req.full_url
                        captured["auth"] = req.get_header("Authorization")
                        captured["body"] = json.loads(req.data.decode("utf-8"))
                        return FakeResponse({"choices": [{"message": {"content": '{"reply":"ok"}'}}]})

                with patch.object(jarvis, "build_opener", return_value=FakeOpener()):
                    reply = jarvis.complete_messages(loaded, [{"role": "user", "content": "hi"}])
                self.assertEqual(reply, '{"reply":"ok"}')
                self.assertEqual(captured["url"], "https://api.deepseek.com/chat/completions")
                self.assertEqual(captured["auth"], "Bearer sk-test-secret")
                self.assertEqual(captured["body"]["response_format"], {"type": "json_object"})
                self.assertEqual(captured["body"]["thinking"], {"type": "disabled"})
                self.assertIs(captured["body"]["stream"], False)

    def test_mcp_session_group_numbering_and_new_tools(self):
        mcp = load_module("ubuntu", "mcp_server.py", "ubuntu_mcp_caps_test")

        class FakeTerminal:
            def __init__(self, focused=False):
                self._focused = focused

            def has_focus(self):
                return self._focused

            def grab_focus(self):
                self._focused = True

            def get_cursor_position(self):
                return 0, 1

            def get_row_count(self):
                return 24

            def get_column_count(self):
                return 80

            def get_text_format(self, *_):
                return "$ pwd\n/proj"

        class FakeControl:
            def get_active(self):
                return 0

            def set_active(self, _):
                pass

            def get_value_as_int(self):
                return 1000

            def set_value(self, _):
                pass

            def set_label(self, _):
                pass

            def get_reveal_child(self):
                return True

            def get_position(self):
                return 260

        class FakeApp:
            def __init__(self):
                self.tiled = False
                self.tile_layout = "grid"
                self.scale = 100
                self.edit_mode = False
                self.hosts = FakeControl()
                self.agents = FakeControl()
                self.directories = FakeControl()
                self.auto_enter = FakeControl()
                self.delay = FakeControl()
                self.sidebar_revealer = FakeControl()
                self.sidebar_paned = FakeControl()
                self.view_button = FakeControl()
                self.layout_button = FakeControl()
                self.menu_toggle = FakeControl()
                self.edit_toggle = FakeControl()
                self.zoom_spin = FakeControl()
                self.tabs = type("Tabs", (), {"get_current_page": lambda *_: 0, "get_nth_page": lambda *_: None, "page_num": lambda *_: 0, "set_current_page": lambda *_: None})()
                self.data = {
                    "theme": "cyberpunk",
                    "agents": [{"name": "Harry", "command": "harry"}, {"name": "Solo", "command": "solo"}, {"name": "Pro", "command": "pro"}],
                    "hosts": [{"id": "h1", "name": "Dev", "username": "dev", "lan_address": "10.0.0.2", "lan_port": 22, "directories": [{"name": "app", "path": "/app"}]}],
                    "operation_logs": [{"session_name": "修登录", "host_name": "Dev"}],
                }
                self.metrics_cache = {("h1", "dev"): (42.5, 18.2)}
                self.quota_cache = {}
                self.renamed = []
                self.minimized = []
                self.floated = []
                self.moved_agents = []
                self.sessions = [
                    {
                        "id": "s1",
                        "host": self.data["hosts"][0],
                        "item": {"directory_name": "app", "directory_path": "/app", "agent_name": "Harry", "agent_command": "harry", "display_name": "Harry · app"},
                        "agent": {"name": "Harry", "command": "harry"},
                        "state": {"connected": True, "closed": False},
                        "terminal": FakeTerminal(True),
                    },
                    {
                        "id": "s2",
                        "host": self.data["hosts"][0],
                        "item": {"directory_name": "api", "directory_path": "/api", "agent_name": "Harry", "agent_command": "harry", "display_name": "修登录"},
                        "agent": {"name": "Harry", "command": "harry"},
                        "state": {"connected": True, "closed": False},
                        "terminal": FakeTerminal(False),
                    },
                    {
                        "id": "s_solo",
                        "host": self.data["hosts"][0],
                        "item": {"directory_name": "solo-dir", "directory_path": "/solo", "agent_name": "Solo", "agent_command": "solo", "display_name": "Solo · solo-dir"},
                        "agent": {"name": "Solo", "command": "solo"},
                        "state": {"connected": True, "closed": False},
                        "terminal": FakeTerminal(False),
                    },
                    {
                        "id": "s3",
                        "host": self.data["hosts"][0],
                        "item": {"directory_name": "ui", "directory_path": "/ui", "agent_name": "Pro", "agent_command": "pro", "display_name": "Pro · ui"},
                        "agent": {"name": "Pro", "command": "pro"},
                        "state": {"connected": True, "closed": False},
                        "terminal": FakeTerminal(False),
                    },
                    {
                        "id": "s4",
                        "host": self.data["hosts"][0],
                        "item": {"directory_name": "docs", "directory_path": "/docs", "agent_name": "Pro", "agent_command": "pro", "display_name": "Pro · docs"},
                        "agent": {"name": "Pro", "command": "pro"},
                        "state": {"connected": True, "closed": False},
                        "terminal": FakeTerminal(False),
                    },
                ]

            def current_host(self):
                return self.data["hosts"][0]

            def session_matches_host(self, s, h):
                return (s.get("host") or {}).get("id") == (h or {}).get("id")

            def host_agents(self, h):
                if "agents" not in h:
                    h["agents"] = [dict(a) for a in self.data.get("agents", [])]
                return h["agents"]

            def get_size(self):
                return (1200, 800)

            def set_session_name(self, s, title, sync=True, title_source="manual"):
                s["item"]["display_name"] = title
                self.renamed.append((s["id"], title, sync, title_source))

            def minimize_session(self, s):
                s["minimized_button"] = object()
                self.minimized.append(s["id"])

            def restore_minimized_session(self, s):
                s.pop("minimized_button", None)

            def toggle_floating_session(self, s):
                if s.get("floating_window"):
                    s.pop("floating_window")
                else:
                    s["floating_window"] = object()
                self.floated.append(s["id"])

            def move_agent(self, _btn, idx, offset):
                self.moved_agents.append((idx, offset))

            def apply_theme(self):
                pass

            def save_settings(self):
                pass

            def configure_sync_polling(self):
                pass

        app = FakeApp()
        deps = {"platform": "ubuntu", "version": "1.0.0"}
        state = mcp.execute_app_tool_sync(app, "get_app_state", {}, deps)
        self.assertEqual(state["hosts"][0]["metrics"], {"memory": 42.5, "cpu": 18.2})
        self.assertEqual([a["name"] for a in state["hosts"][0]["agents"]], ["Harry", "Solo", "Pro"])
        self.assertEqual(state["sessions"][0]["developer_heading"], "A. Harry")
        self.assertEqual(state["sessions"][0]["instance_code"], "A1")
        self.assertEqual(state["sessions"][0]["instance_label"], "A1.app")
        self.assertEqual(state["sessions"][1]["instance_code"], "A2")
        self.assertEqual(state["sessions"][1]["instance_label"], "A2.修登录 · api")
        self.assertEqual(state["sessions"][2]["instance_code"], "B")
        self.assertEqual(state["sessions"][2]["instance_label"], "B. Solo · solo-dir")
        self.assertEqual(state["sessions"][3]["developer_heading"], "C. Pro")
        self.assertEqual(state["sessions"][3]["instance_code"], "C1")
        self.assertEqual(state["sessions"][4]["instance_code"], "C2")

        # Resolve by instance_code & query & group_index (including single-task B / B1)
        self.assertEqual(mcp._resolve_session(app, {"instance_code": "A2"})[1]["id"], "s2")
        self.assertEqual(mcp._resolve_session(app, {"instance_code": "B"})[1]["id"], "s_solo")
        self.assertEqual(mcp._resolve_session(app, {"query": "B1"})[1]["id"], "s_solo")
        self.assertEqual(mcp._resolve_session(app, {"query": "C1"})[1]["id"], "s3")
        self.assertEqual(mcp._resolve_session(app, {"group_index": 2, "agent_name": "Pro"})[1]["id"], "s4")

        # Rename, minimize/float, move_agent, get_operation_logs, update_settings(theme)
        mcp.execute_app_tool_sync(app, "rename_terminal", {"instance_code": "A2", "title": "新任务"}, deps)
        self.assertEqual(app.renamed[-1], ("s2", "新任务", True, "manual"))

        mcp.execute_app_tool_sync(app, "set_terminal_window_state", {"instance_code": "C1", "minimized": True}, deps)
        self.assertEqual(app.minimized, ["s3"])

        mcp.execute_app_tool_sync(app, "move_agent", {"agent_name": "Pro", "offset": -1}, deps)
        self.assertEqual(app.moved_agents, [(2, -1)])

        logs = mcp.execute_app_tool_sync(app, "get_operation_logs", {"limit": 5}, deps)
        self.assertEqual(len(logs["logs"]), 1)

        updated = mcp.execute_app_tool_sync(app, "update_settings", {"theme": "classic"}, deps)
        self.assertEqual(updated["theme"], "classic")

    def test_web_terminal_jarvis_complete_accepts_multistep_messages(self):
        from backend.web_terminal import WebTerminals

        with tempfile.TemporaryDirectory() as tmpdir:
            db_path = Path(tmpdir) / "test.db"
            wt = WebTerminals(str(db_path), lambda h: [])
            try:
                cli_cmd = [sys.executable, "-c", "import sys,json; msgs=json.loads(sys.stdin.read()); print(json.dumps({'reply': f'steps:{len(msgs)}', 'actions': []}))"]
                msgs = [{"role": "system", "content": "sys"}] + [{"role": "user" if i % 2 == 0 else "assistant", "content": f"m{i}"} for i in range(18)]
                with patch.dict(os.environ, {"RDT_WEB_JARVIS_CLI": json.dumps(cli_cmd)}):
                    res = wt.jarvis_complete(msgs)
                self.assertIn("steps:19", res["result"])

                with self.assertRaises(ValueError):
                    wt._normalize_public_jarvis_endpoint("http://127.0.0.1:11434")
                with patch("socket.getaddrinfo", return_value=[(2, 1, 6, "", ("127.0.0.1", 443))]):
                    with self.assertRaises(ValueError):
                        wt._resolve_public_ips("localhost", 443)
                with patch("socket.getaddrinfo", return_value=[(2, 1, 6, "", ("10.0.0.5", 443))]):
                    with self.assertRaises(ValueError):
                        wt._resolve_public_ips("internal.example", 443)

                captured_proxy = {}

                def fake_post(endpoint_url, hostname, port, target_ip, headers, payload):
                    captured_proxy.update({
                        "url": endpoint_url,
                        "hostname": hostname,
                        "target_ip": target_ip,
                        "auth": headers.get("Authorization"),
                        "payload": payload,
                    })
                    return 200, json.dumps({"choices": [{"message": {"content": '{"reply":"proxied ok"}'}}]}).encode("utf-8")

                with (
                    patch.object(wt, "_resolve_public_ips", return_value=["104.18.1.1"]),
                    patch.object(wt, "_post_public_https_json", side_effect=fake_post),
                ):
                    api_res = wt.jarvis_api_complete({
                        "endpoint": "https://api.deepseek.com",
                        "model": "deepseek-chat",
                        "key": "sk-web-secret",
                        "messages": [{"role": "user", "content": "hello"}],
                    })
                self.assertEqual(api_res["result"], '{"reply":"proxied ok"}')
                self.assertEqual(captured_proxy["url"], "https://api.deepseek.com/chat/completions")
                self.assertEqual(captured_proxy["auth"], "Bearer sk-web-secret")
                self.assertEqual(captured_proxy["payload"]["response_format"], {"type": "json_object"})
                self.assertEqual(captured_proxy["payload"]["thinking"], {"type": "disabled"})
            finally:
                wt.close()


if __name__ == "__main__":
    unittest.main()
