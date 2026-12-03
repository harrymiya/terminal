from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
MAIN_ACTIVITY = ROOT / "android/app/src/main/java/dev/remote/terminal/MainActivity.kt"
WATCH_NOTIFICATIONS = ROOT / "android/app/src/main/java/dev/remote/terminal/jarvis/watcher/WatchNotifications.kt"
TASK_TRACKER = ROOT / "android/app/src/main/java/dev/remote/terminal/jarvis/watcher/WorkspaceTaskTracker.kt"


class AndroidWorkspaceAndSnackbarTests(unittest.TestCase):
    def test_no_white_snackbar_or_watch_alert_popup(self):
        main_src = MAIN_ACTIVITY.read_text(encoding="utf-8")
        watch_src = WATCH_NOTIFICATIONS.read_text(encoding="utf-8")
        self.assertNotIn("WatchNotifications.alerts", main_src)
        self.assertNotIn("WatchAlert", watch_src)
        self.assertIn("inverseSurface = PanelRaised", main_src)
        self.assertIn("inverseOnSurface = White", main_src)
        self.assertIn("inversePrimary = Mint", main_src)
        self.assertIn("containerColor = PanelRaised", main_src)

    def test_initial_connecting_not_marked_disconnected(self):
        tracker_src = TASK_TRACKER.read_text(encoding="utf-8")
        self.assertIn('connectionStatus == "等待连接" || connectionStatus.startsWith("正在连接")', tracker_src)

    def test_same_agent_same_workspace_blocked_across_entry_points(self):
        main_src = MAIN_ACTIVITY.read_text(encoding="utf-8")
        self.assertIn("private fun isSameAgent(a: AgentPreset, b: AgentPreset): Boolean", main_src)
        self.assertIn("val existingIndex = findOpenWorkspaceSessionIndex(sessions, host.id, directory, agent)", main_src)
        self.assertIn("val sameWorkspaceAgent = findOpenWorkspaceSessionIndex(sessions, updatedHost.id, directory, agent)", main_src)
        self.assertIn("val runningIndex = findOpenWorkspaceSessionIndex(sessions, selectedHost?.id.orEmpty(), dir, selectedAgent)", main_src)
        self.assertIn("val sameAgentIdx = findOpenWorkspaceSessionIndex(sessions, targetHost.id, targetDir, targetAgent)", main_src)
        self.assertIn("val hadExisting = findOpenWorkspaceSessionIndex(sessions, targetHost.id, effectiveDirectory, targetAgent) >= 0", main_src)


if __name__ == "__main__":
    unittest.main()
