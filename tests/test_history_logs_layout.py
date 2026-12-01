import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class HistoryLogsLayoutTests(unittest.TestCase):
    def test_history_cards_keep_spacing_without_separators(self):
        source = (ROOT / "android/app/src/main/java/dev/remote/terminal/MainActivity.kt").read_text()
        history = source.split("private fun OperationLogsScreen(", 1)[1].split("@Composable\nprivate fun AgentsScreen(", 1)[0]
        self.assertIn("Arrangement.spacedBy(12.dp)", history)
        self.assertNotIn("Divider(", history)
        self.assertNotIn("height(1.dp).background(Edge)", history)


if __name__ == "__main__":
    unittest.main()
