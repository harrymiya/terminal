import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import tempfile
import unittest

from shared import rdt_auto_confirm as remote


class FakeTmux:
    def __init__(self):
        self.panes = {"rdt_a1b2c3": ""}
        self.sends = []
        self.socket_path = "/tmp/tmux-default"
        self.fail_after_send = False
        self.fail_capture_after_probe = False

    def has_session(self, session_name, socket_path=None):
        return session_name in self.panes and (socket_path is None or socket_path == self.socket_path)

    def capture_pane(self, session_name, socket_path=None):
        if self.fail_capture_after_probe:
            self.fail_capture_after_probe = False
            raise remote.TmuxSessionMissing(session_name)
        if not self.has_session(session_name, socket_path):
            raise remote.TmuxSessionMissing(session_name)
        return self.panes[session_name]

    def send_enter(self, session_name, socket_path=None):
        if not self.has_session(session_name, socket_path):
            raise remote.TmuxSessionMissing(session_name)
        self.sends.append(session_name)
        if self.fail_after_send:
            raise OSError("connection lost after tmux send")


class RemoteAutoConfirmTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.tmux = FakeTmux()
        self.store = remote.AutoConfirmStore(Path(self.temp.name), self.tmux)
        self.store.configure(enabled=True, delay_seconds=2, policy_version=1)
        self.store.start_monitor("rdt_a1b2c3", socket_path=self.tmux.socket_path)

    def tearDown(self):
        self.temp.cleanup()

    def test_protocol_reply_reports_version_and_unknown_operations(self):
        reply = remote.handle_request({"protocol_version": 1, "operation": "not-a-command"}, self.store)
        self.assertEqual(reply["protocol_version"], 1)
        self.assertFalse(reply["ok"])
        self.assertIn("error", reply)

    def test_monitor_start_is_idempotent_and_rejects_other_tmux_socket(self):
        first = self.store.start_monitor("rdt_a1b2c3", socket_path=self.tmux.socket_path)
        second = self.store.start_monitor("rdt_a1b2c3", socket_path=self.tmux.socket_path)
        self.assertEqual(first["monitor_id"], second["monitor_id"])
        with self.assertRaises(remote.TmuxSessionMissing):
            self.store.start_monitor("rdt_a1b2c3", socket_path="/tmp/other-tmux")
        with self.assertRaises(ValueError):
            self.store.start_monitor("bad;rm -rf")

    def test_concurrent_clients_start_only_one_monitor_for_a_pane(self):
        with tempfile.TemporaryDirectory() as directory:
            tmux = FakeTmux()
            remote.AutoConfirmStore(Path(directory), tmux).configure(enabled=True, delay_seconds=2)

            def start(_):
                store = remote.AutoConfirmStore(Path(directory), tmux)
                return store.start_monitor("rdt_a1b2c3", socket_path=tmux.socket_path)

            with ThreadPoolExecutor(max_workers=8) as pool:
                results = list(pool.map(start, range(16)))
            self.assertEqual(len({result["monitor_id"] for result in results}), 1)
            self.assertEqual(sum(1 for result in results if result["started"]), 1)

    def test_monitor_state_and_countdowns_are_independent_per_session(self):
        other_session = "rdt_b2c3d4"
        self.tmux.panes[other_session] = "Run the other command? [Y/n]"
        self.store.start_monitor(other_session, socket_path=self.tmux.socket_path)
        self.tmux.panes["rdt_a1b2c3"] = "Run this command? [Y/n]"
        self.store.tick("rdt_a1b2c3", now=10)
        self.store.tick(other_session, now=11)
        self.assertEqual(self.store.tick("rdt_a1b2c3", now=12.1)["state"], "sent")
        self.assertEqual(self.tmux.sends, ["rdt_a1b2c3"])
        self.assertEqual(self.store.tick(other_session, now=13.1)["state"], "sent")
        self.assertEqual(self.tmux.sends, ["rdt_a1b2c3", other_session])

    def test_task_monitor_stays_running_and_records_completion_when_auto_confirm_is_disabled(self):
        self.store.configure(enabled=False, delay_seconds=2, monitoring_enabled=True)
        status = self.store.monitor_status("rdt_a1b2c3")
        self.assertTrue(status["config"]["monitoring_enabled"])
        self.assertFalse(status["config"]["enabled"])
        self.assertEqual(status["monitor"]["status"], "running")
        self.tmux.panes["rdt_a1b2c3"] = "All 12 tests passed"

        result = self.store.tick("rdt_a1b2c3", now=10)

        self.assertEqual(result["state"], "completed")
        self.assertEqual([event["kind"] for event in self.store.list_events()], ["completed"])
        self.assertEqual(self.tmux.sends, [])

    def test_legacy_configure_keeps_monitoring_tied_to_auto_confirm(self):
        self.store.configure(enabled=False, delay_seconds=2)
        self.assertFalse(self.store.monitor_status()["config"]["monitoring_enabled"])
        self.assertEqual(self.store.monitor_status("rdt_a1b2c3")["monitor"]["status"], "stopped")

    def test_only_stable_supported_prompt_is_sent_once(self):
        self.tmux.panes["rdt_a1b2c3"] = "Do you want to run this command?\n> 1. Yes, proceed\n  2. No"
        first = self.store.tick("rdt_a1b2c3", now=10)
        self.assertEqual(first["state"], "countdown")
        self.assertEqual(self.tmux.sends, [])
        second = self.store.tick("rdt_a1b2c3", now=12.1)
        self.assertEqual(second["state"], "sent")
        third = self.store.tick("rdt_a1b2c3", now=20)
        self.assertEqual(third["state"], "handled")
        self.assertEqual(self.tmux.sends, ["rdt_a1b2c3"])

    def test_prompt_change_resets_stability_countdown(self):
        self.tmux.panes["rdt_a1b2c3"] = "Run this command? [Y/n]"
        self.store.tick("rdt_a1b2c3", now=10)
        self.tmux.panes["rdt_a1b2c3"] = "Run another command? [Y/n]"
        changed = self.store.tick("rdt_a1b2c3", now=12.1)
        self.assertEqual(changed["state"], "countdown")
        self.assertEqual(self.tmux.sends, [])

    def test_manual_input_lease_blocks_confirm_until_release_and_stability_restarts(self):
        self.tmux.panes["rdt_a1b2c3"] = "Run this command? [Y/n]"
        self.store.tick("rdt_a1b2c3", now=10)
        lease = self.store.acquire_input_lease("rdt_a1b2c3", "phone-1", now=11, ttl_seconds=4)
        self.assertTrue(lease["granted"])
        other_owner = self.store.acquire_input_lease("rdt_a1b2c3", "tablet-2", now=12, ttl_seconds=4)
        self.assertFalse(other_owner["granted"])
        blocked = self.store.tick("rdt_a1b2c3", now=14.9)
        self.assertEqual(blocked["state"], "paused")
        self.assertEqual(self.tmux.sends, [])
        self.store.release_input_lease("rdt_a1b2c3", "phone-1")
        restarted = self.store.tick("rdt_a1b2c3", now=15.2)
        self.assertEqual(restarted["state"], "countdown")
        self.assertEqual(self.tmux.sends, [])

    def test_ambiguous_sending_state_is_never_retried_after_crash(self):
        self.tmux.panes["rdt_a1b2c3"] = "Run this command? [Y/n]"
        self.store.tick("rdt_a1b2c3", now=10)
        self.tmux.fail_after_send = True
        with self.assertRaises(OSError):
            self.store.tick("rdt_a1b2c3", now=12.1)
        self.tmux.fail_after_send = False
        recovered = self.store.tick("rdt_a1b2c3", now=20)
        self.assertEqual(recovered["state"], "uncertain")
        self.assertEqual(self.tmux.sends, ["rdt_a1b2c3"])

    def test_session_disappearing_between_probe_and_capture_stops_monitor_and_cleans_lease(self):
        self.tmux.panes["rdt_a1b2c3"] = "waiting"
        self.store.acquire_input_lease("rdt_a1b2c3", "phone-1", now=10)
        self.tmux.fail_capture_after_probe = True
        result = self.store.tick("rdt_a1b2c3", now=11)
        self.assertEqual(result["state"], "ended")
        self.assertEqual(self.store.monitor_status("rdt_a1b2c3")["monitor"]["status"], "ended")
        self.assertNotIn("rdt_a1b2c3", self.store._read_state()["leases"])

    def test_event_ids_are_durable_deduplicated_and_acknowledgements_idempotent(self):
        first = self.store.record_event("rdt_a1b2c3", "completed", "task done")
        duplicate = self.store.record_event("rdt_a1b2c3", "completed", "task done")
        self.assertEqual(first["event_id"], duplicate["event_id"])
        self.assertEqual(len(self.store.list_events()), 1)
        self.assertTrue(self.store.ack_event(first["event_id"]))
        self.assertTrue(self.store.ack_event(first["event_id"]))
        self.assertEqual(self.store.list_events(), [])

    def test_completion_baseline_is_not_alerted_and_same_task_text_can_alert_on_a_later_turn(self):
        with tempfile.TemporaryDirectory() as directory:
            tmux = FakeTmux()
            tmux.panes["rdt_a1b2c3"] = "Task completed"
            store = remote.AutoConfirmStore(Path(directory), tmux)
            store.configure(enabled=True, delay_seconds=2, policy_version=1)
            store.start_monitor("rdt_a1b2c3", socket_path=tmux.socket_path)
            store.tick("rdt_a1b2c3", now=10)
            self.assertEqual(store.list_events(), [])

            tmux.panes["rdt_a1b2c3"] = "Working..."
            store.tick("rdt_a1b2c3", now=11)
            tmux.panes["rdt_a1b2c3"] = "Task completed"
            store.tick("rdt_a1b2c3", now=12)
            first = store.list_events()[0]
            store.ack_event(first["event_id"])

            tmux.panes["rdt_a1b2c3"] = "Working..."
            store.tick("rdt_a1b2c3", now=13)
            tmux.panes["rdt_a1b2c3"] = "Task completed"
            store.tick("rdt_a1b2c3", now=14)
            events = store.list_events()
            self.assertEqual(len(events), 1)
            self.assertNotEqual(first["event_id"], events[0]["event_id"])

    def test_prompt_detection_matches_versioned_android_policy_vectors(self):
        vectors = json.loads((Path(__file__).resolve().parents[1] / "shared" / "auto_confirm_vectors.json").read_text(encoding="utf-8"))
        for vector in vectors:
            with self.subTest(name=vector["name"]):
                self.assertEqual(remote.detect_prompt_signature(vector["screen"]), vector["signature"])

    def test_prompt_signature_normalization_removes_clock_and_spinner_noise(self):
        self.assertEqual(remote.normalize_prompt_signature("Continue? [Y/n] 10:24:51 ⠋"), "Continue? [Y/n]")

    def test_task_state_classification_handles_input_failure_completion_and_busy_precedence(self):
        self.assertEqual(remote.classify_task_state("Waiting for user input"), "needs_action")
        self.assertEqual(remote.classify_task_state("permission denied: cannot open file"), "failed")
        self.assertEqual(remote.classify_task_state("Task completed\n› Ask Code to do anything"), "completed")
        self.assertEqual(remote.classify_task_state("Task completed\nEsc to interrupt"), "running")


if __name__ == "__main__":
    unittest.main()
