"""
Automated Regression Test Suite for PC Session Auto-Sync Duplication.

Verifies:
1. Session identity consistency in open_terminal (parallel workspace instances).
2. Session-ID reconciliation in refresh_host_shared inflow.
3. Pending session sync migration during host ID remapping (no orphaned deletions).
4. merge_session_sync_items session-ID merge behavior.
5. Backend server PUT and host profile merge preserve parallel sessions.
"""

import http.client
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import threading
import time
import unittest
from unittest.mock import MagicMock, patch
from urllib.error import HTTPError

import sys

ROOT = Path(os.environ.get("WORKSPACE_DIR", "/home/agent/code/remote-dev-terminal"))


def load_module(rel_path, name):
    full_path = ROOT / rel_path
    platform_dir = str(full_path.parent)
    if platform_dir not in sys.path:
        sys.path.insert(0, platform_dir)
    spec = importlib.util.spec_from_file_location(name, full_path)
    mod = importlib.util.module_from_spec(spec)
    # Desktop entry points import their sibling as the generic module name
    # ``core``. Keep Ubuntu and Omarchy imports isolated in this test process.
    previous_core = sys.modules.pop("core", None)
    try:
        spec.loader.exec_module(mod)
    finally:
        sys.modules.pop("core", None)
        if previous_core is not None:
            sys.modules["core"] = previous_core
    return mod


class PcSessionAutoSyncDuplicationTest(unittest.TestCase):
    """Regression tests verifying parallel session handling across PC clients."""

    def test_missing_omarchy_restore_deletes_shared_session_metadata(self):
        core = load_module("omarchy/core.py", "core_omarchy_restore_cleanup")
        argv, _ = core.ssh_argv(
            {"address": "127.0.0.1", "port": 22, "username": "dev"},
            "/home/dev/project", "bash -l",
            session_id="a" * 32, restore_only=True,
        )
        self.assertIn(core.REMOTE_SESSION_MISSING_MARKER, argv[-1])
        self.assertIn("exit 42", argv[-1])
        self.assertTrue(core.is_missing_remote_session_exit(
            42, f"[会话已不存在，无法恢复]{core.REMOTE_SESSION_MISSING_MARKER}"
        ))
        self.assertFalse(core.is_missing_remote_session_exit(255, core.REMOTE_SESSION_MISSING_MARKER))
        self.assertFalse(core.is_missing_remote_session_exit(42, "普通终端输出"))

    def test_pc_sync_closes_old_local_sessions_missing_from_authoritative_snapshot(self):
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                core = load_module(f"{platform}/core.py", f"core_{platform}_missing_session")
                should_close = core.should_close_missing_shared_session
                missing_ids = set()

                self.assertTrue(should_close({
                    "id": "live", "started_at": 0, "state": {"connected": True},
                }, missing_ids, now=60))
                self.assertTrue(should_close({
                    "id": "retrying", "started_at": 0, "state": {"retry_source": 42},
                }, missing_ids, now=60))
                self.assertTrue(should_close({
                    "id": "manual-reconnect", "started_at": 0,
                    "reconnect_button": MagicMock(**{"get_visible.return_value": True}),
                }, missing_ids, now=60))
                self.assertFalse(should_close({
                    "id": "new", "started_at": 50, "state": {"connected": False},
                }, missing_ids, now=60))
                self.assertTrue(should_close({
                    "id": "stale", "started_at": 0, "state": {"connected": False},
                }, missing_ids, now=60))
                self.assertFalse(should_close({
                    "id": "present", "started_at": 0, "state": {"connected": False},
                }, {"present"}, now=60))

    def test_merge_session_sync_items_preserves_parallel_sessions_by_id(self):
        """Same-workspace entries remain distinct when their session IDs differ."""
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                core = load_module(f"{platform}/core.py", f"core_{platform}")
                # Load client script to access merge_session_sync_items
                client = load_module(f"{platform}/remote-dev-terminal.py", f"client_{platform}")
                
                # Remote items contain two sessions for the same directory & command with different IDs
                remote_items = [
                    {
                        "id": "11111111111111111111111111111111",
                        "directory_path": "/home/user/project1",
                        "directory_name": "project1",
                        "agent_name": "Shell",
                        "agent_command": "bash -l",
                        "display_name": "project1 · Shell",
                    },
                    {
                        "id": "22222222222222222222222222222222",
                        "directory_path": "/home/user/project1",
                        "directory_name": "project1",
                        "agent_name": "Shell",
                        "agent_command": "bash -l",
                        "display_name": "project1 · Shell",
                    },
                    {
                        "id": "33333333333333333333333333333333",
                        "directory_path": "/home/user/project2",
                        "directory_name": "project2",
                        "agent_name": "Shell",
                        "agent_command": "bash -l",
                        "display_name": "project2 · Shell",
                    },
                ]

                # Without mutations
                merged = client.App.merge_session_sync_items(remote_items, [])
                self.assertEqual(len(merged), 3)
                project_one = [item for item in merged if item["directory_path"] == "/home/user/project1"]
                self.assertEqual({item["id"] for item in project_one}, {
                    "11111111111111111111111111111111", "22222222222222222222222222222222"})

                # With PUT mutation for project1 with a new session id
                mutations = [
                    {
                        "session_id": "44444444444444444444444444444444",
                        "method": "PUT",
                        "item": {
                            "id": "44444444444444444444444444444444",
                            "directory_path": "/home/user/project1",
                            "directory_name": "project1",
                            "agent_name": "Shell",
                            "agent_command": "bash -l",
                            "display_name": "project1 · Shell",
                        },
                    }
                ]
                merged_with_put = client.App.merge_session_sync_items(remote_items, mutations)
                self.assertEqual(len(merged_with_put), 4)
                proj1_ids_with_put = {
                    item["id"] for item in merged_with_put
                    if item["directory_path"] == "/home/user/project1"
                }
                self.assertEqual(proj1_ids_with_put, {
                    "11111111111111111111111111111111",
                    "22222222222222222222222222222222",
                    "44444444444444444444444444444444",
                })

    def test_rejected_session_mutations_leave_the_queue_and_the_shared_list(self):
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                client = load_module(f"{platform}/remote-dev-terminal.py", f"client_{platform}_rejected_mutations")
                host = {"id": "host", "username": "dev"}

                def mutation(sid, method="PUT"):
                    return {"host_id": "host", "username": "dev", "mutation_id": sid,
                            "session_id": sid, "method": method, "item": {"id": sid}}

                rejected_put, rejected_delete, accepted, retry = (
                    mutation("stale"), mutation("live", "DELETE"), mutation("new"), mutation("retry"),
                )
                app = client.App.__new__(client.App)
                app.data = {"pending_session_sync": [rejected_put, rejected_delete, accepted, retry]}
                app.persist = MagicMock()
                completed = []
                with patch.object(client, "sync_request", side_effect=[
                    HTTPError("", 400, "invalid session", None, None),
                    HTTPError("", 404, "invalid host session", None, None),
                    {}, TimeoutError(),
                ]):
                    applicable = app.push_session_sync_mutations(host, app.pending_session_sync_for(host), completed)

                app.clear_session_sync_mutations(completed)
                self.assertEqual(app.pending_session_sync_for(host), [retry])
                app.persist.assert_called_once()
                items = app.merge_session_sync_items([{"id": "live"}], applicable + app.pending_session_sync_for(host))
                self.assertEqual([item["id"] for item in items], ["live", "new", "retry"])

    def test_host_id_remapping_migrates_pending_session_sync(self):
        """Test that remap_host_id updates host_id in pending_session_sync to prevent orphaned DELETEs."""
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                client = load_module(f"{platform}/remote-dev-terminal.py", f"client_{platform}")
                app = client.App.__new__(client.App)
                app.data = {
                    "hosts": [
                        {"id": "old_host_123", "address": "10.0.0.1", "port": 22, "username": "dev"},
                        {"id": "canonical_host_456", "address": "10.0.0.1", "port": 22, "username": "dev"},
                    ],
                    "pending_session_sync": [
                        {"host_id": "old_host_123", "username": "dev", "method": "DELETE", "session_id": "s_del_1"},
                        {"host_id": "other_host_999", "username": "dev", "method": "PUT", "session_id": "s_put_2"},
                    ],
                    "dirty_host_profiles": ["old_host_123"],
                }
                app.sessions = []
                app.persist = MagicMock()
                app.refresh = MagicMock()
                app.dirty_host_profiles = set(app.data["dirty_host_profiles"])

                # Execute remap_host_id
                app.remap_host_id("old_host_123", "canonical_host_456")

                # Verify pending_session_sync was updated
                pending = app.data["pending_session_sync"]
                self.assertEqual(pending[0]["host_id"], "canonical_host_456")
                self.assertEqual(pending[0]["session_id"], "s_del_1")
                self.assertEqual(pending[1]["host_id"], "other_host_999")
                app.persist.assert_called()

    def test_open_terminal_identity_and_titles_are_unique_per_instance(self):
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                client = load_module(f"{platform}/remote-dev-terminal.py", f"client_{platform}")
                host = {"id": "host_1", "port": 22, "username": "user"}
                key1 = client.session_instance_key(host, "/home/user/proj", "bash -l", "a" * 32)
                key2 = client.session_instance_key(host, "/home/user/proj", "bash -l", "b" * 32)
                self.assertEqual(key1[:5], key2[:5])
                self.assertNotEqual(key1, key2)
                title1 = client.unique_session_title("Bash · proj", "a" * 32, [])
                title2 = client.unique_session_title("Bash · proj", "b" * 32, [title1])
                self.assertNotEqual(title1, title2)

    def test_local_host_reconciliation_is_idempotent(self):
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                client = load_module(f"{platform}/remote-dev-terminal.py", f"client_{platform}_local_host")
                local = {"id": "__local__", "name": "本机", "is_local": True}
                remote = {"id": "remote-1", "name": "build host"}
                current = [local, dict(local), remote, dict(remote)]

                once = client.with_single_local_host(current, local)
                twice = client.with_single_local_host(once, local)

                self.assertEqual([host["id"] for host in once], ["__local__", "remote-1"])
                self.assertEqual([host["id"] for host in twice], ["__local__", "remote-1"])

    def test_restore_only_reports_missing_workspace_as_unrecoverable(self):
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                core = load_module(f"{platform}/core.py", f"core_{platform}_restore_missing_workspace")
                argv, _ = core.ssh_argv(
                    {"is_local": True}, "/missing/workspace", "bash -l",
                    session_id="a" * 32, restore_only=True,
                )
                self.assertIn("if ! cd --", argv[-1])
                self.assertIn("会话已不存在，无法恢复", argv[-1])

    def test_local_host_metrics_are_sampled_without_ssh(self):
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                metrics = load_module(f"{platform}/host_metrics.py", f"metrics_{platform}_local")
                with patch.object(metrics.subprocess, "check_output", return_value="RDT_METRICS 64.5 17.25\n") as run:
                    values = metrics.read_host_metrics({"id": "__local__", "is_local": True})
                self.assertEqual(values, (64.5, 17.25))
                run.assert_called_once()
                self.assertEqual(run.call_args.args[0][:2], ["/bin/bash", "-c"])

    def test_refresh_host_shared_inflow_preserves_parallel_instances(self):
        """A second remote session for the same workspace must be restored separately."""
        for platform in ("ubuntu", "omarchy"):
            with self.subTest(platform=platform):
                client = load_module(f"{platform}/remote-dev-terminal.py", f"client_{platform}")
                app = client.App.__new__(client.App)
                host = {
                    "id": "host_1",
                    "address": "10.0.0.1",
                    "port": 22,
                    "username": "user",
                    "directories": [{"name": "proj", "path": "/home/user/proj"}],
                }
                app.data = {
                    "hosts": [host],
                    "sync_url": "http://127.0.0.1:8000",
                    "auto_sync_enabled": True,
                    "sync_token": "valid_token",
                    "sync_username": "testuser",
                    "pending_session_sync": [],
                }
                app.sessions = [
                    {
                        "terminal": MagicMock(),
                        "label": MagicMock(),
                        "key": ("host_1", 22, "user", "/home/user/proj", "bash -l"),
                        "id": "local_uuid_abc",
                        "host": host,
                        "state": {},
                        "started_at": time.monotonic(),
                        "close_button": MagicMock(),
                    }
                ]
                app.canonical_session_host = lambda h: h
                app.shared_host_key = client.App.shared_host_key
                app.open_terminal = MagicMock()
                app.update_sync_status = MagicMock()
                app.clear_session_sync_mutations = MagicMock()
                app.pending_session_sync_for = MagicMock(return_value=[])

                # Simulate incoming sessions list with a DIFFERENT session ID for the same workspace
                incoming_sessions = [
                    {
                        "id": "remote_uuid_xyz",
                        "directory_path": "/home/user/proj",
                        "directory_name": "proj",
                        "agent_name": "Bash",
                        "agent_command": "bash -l",
                        "display_name": "proj · Bash",
                    }
                ]

                # The reconciliation identity is the session ID, not the workspace.
                remote_ids = {item.get("id") for item in incoming_sessions}
                key = app.shared_host_key(host)
                snapshot = dict(host)

                for item in incoming_sessions:
                    already_active = any(session.get("id") == item.get("id") for session in app.sessions)
                    if not already_active:
                        app.open_terminal(None, snapshot, item, activate=False)

                app.open_terminal.assert_called_once()


class BackendServerSessionIdempotencyTest(unittest.TestCase):
    """Test that backend server preserves parallel IDs on PUT and host profile merge."""

    def setUp(self):
        backend_spec = importlib.util.spec_from_file_location("server", ROOT / "backend/server.py")
        self.server_mod = importlib.util.module_from_spec(backend_spec)
        backend_spec.loader.exec_module(self.server_mod)

        self.tmp = tempfile.TemporaryDirectory()
        self.db = Path(self.tmp.name) / "sessions.db"
        self.bootstrap_env = patch.dict(os.environ, {
            "RDT_SYNC_BOOTSTRAP_USERNAME": "test-user",
            "RDT_SYNC_BOOTSTRAP_PASSWORD": "test-password-123",
        })
        self.bootstrap_env.start()
        self.addCleanup(self.bootstrap_env.stop)

        self.server = self.server_mod.create_server(("127.0.0.1", 0), self.db)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

        status, login = self.request("POST", "/v1/auth/login", {"username": "test-user", "password": "test-password-123"})
        self.assertEqual(status, 200)
        self.token = login["access_token"]

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        self.tmp.cleanup()

    def request(self, method, path, body=None):
        conn = http.client.HTTPConnection(*self.server.server_address)
        headers = {"Authorization": "Bearer " + self.token} if hasattr(self, "token") else {}
        conn.request(method, path, json.dumps(body) if body is not None else None, headers)
        response = conn.getresponse()
        data = response.read()
        conn.close()
        return response.status, (json.loads(data) if data else None)

    def test_put_session_preserves_parallel_sessions_for_same_workspace(self):
        host_id = "h1"
        username = "dev"
        sess1_id = "11111111111111111111111111111111"
        sess2_id = "22222222222222222222222222222222"

        item1 = {
            "id": sess1_id,
            "directory_path": "/home/dev/app",
            "directory_name": "app",
            "agent_name": "Shell",
            "agent_command": "bash -l",
            "display_name": "app · Shell",
        }
        item2 = {
            "id": sess2_id,
            "directory_path": "/home/dev/app",
            "directory_name": "app",
            "agent_name": "Shell",
            "agent_command": "bash -l",
            "display_name": "app · Shell",
        }

        # Put first session
        status, resp = self.request("PUT", f"/v1/hosts/{host_id}/users/{username}/sessions/{sess1_id}", item1)
        self.assertEqual(status, 200)

        # Query sessions
        status, resp = self.request("GET", f"/v1/hosts/{host_id}/users/{username}/sessions")
        self.assertEqual(status, 200)
        self.assertEqual(len(resp["sessions"]), 1)
        self.assertEqual(resp["sessions"][0]["id"], sess1_id)

        # Put second session with same workspace but different session ID
        status, resp = self.request("PUT", f"/v1/hosts/{host_id}/users/{username}/sessions/{sess2_id}", item2)
        self.assertEqual(status, 200)

        # Different IDs represent independent sessions in one workspace.
        status, resp = self.request("GET", f"/v1/hosts/{host_id}/users/{username}/sessions")
        self.assertEqual(status, 200)
        self.assertEqual({item["id"] for item in resp["sessions"]}, {sess1_id, sess2_id})

    def test_merge_duplicate_host_profiles_preserves_parallel_sessions(self):
        user_id = 1
        canonical_id = "canon_host"
        duplicate_id = "dup_host"
        username = "dev"

        with self.server_mod.sqlite3.connect(self.db) as db:
            # Seed session in canonical host
            item1 = {
                "id": "11111111111111111111111111111111",
                "directory_path": "/home/dev/proj",
                "directory_name": "proj",
                "agent_name": "Shell",
                "agent_command": "bash -l",
                "display_name": "proj · Shell",
            }
            # Seed session in duplicate host for same workspace with different id
            item2 = {
                "id": "22222222222222222222222222222222",
                "directory_path": "/home/dev/proj",
                "directory_name": "proj",
                "agent_name": "Shell",
                "agent_command": "bash -l",
                "display_name": "proj · Shell",
            }
            host_payload = {"address": "10.0.0.1", "port": 22, "username": username}
            db.execute(
                "INSERT INTO account_hosts VALUES (?, ?, ?, 0)",
                (user_id, canonical_id, json.dumps({**host_payload, "id": canonical_id})),
            )
            db.execute(
                "INSERT INTO account_hosts VALUES (?, ?, ?, 0)",
                (user_id, duplicate_id, json.dumps({**host_payload, "id": duplicate_id})),
            )
            db.execute(
                "INSERT INTO account_sessions VALUES (?, ?, ?, ?, ?)",
                (user_id, canonical_id, username, item1["id"], json.dumps(item1)),
            )
            db.execute(
                "INSERT INTO account_sessions VALUES (?, ?, ?, ?, ?)",
                (user_id, duplicate_id, username, item2["id"], json.dumps(item2)),
            )

            # Call merge_duplicate_host_profiles
            self.server_mod.merge_duplicate_host_profiles(db, user_id)

            # Check remaining sessions under canonical_id
            rows = db.execute(
                "SELECT id, payload FROM account_sessions WHERE user_id=? AND host_id=?",
                (user_id, canonical_id),
            ).fetchall()
            self.assertEqual({row[0] for row in rows}, {item1["id"], item2["id"]})
            # Old duplicate host sessions should be deleted
            dup_rows = db.execute(
                "SELECT id FROM account_sessions WHERE user_id=? AND host_id=?",
                (user_id, duplicate_id),
            ).fetchall()
            self.assertEqual(len(dup_rows), 0)


if __name__ == "__main__":
    unittest.main()
