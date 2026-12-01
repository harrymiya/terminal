from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
ROUTER = ROOT / "android/app/src/main/java/dev/remote/terminal/jarvis/intent/JarvisIntentRouter.kt"
POLICY = ROOT / "android/app/src/main/java/dev/remote/terminal/jarvis/api/JarvisInterfaces.kt"


class JarvisWakeReplyPolicyTests(unittest.TestCase):
    def test_wake_and_greeting_are_local_one_line_replies(self):
        source = ROUTER.read_text(encoding="utf-8")
        self.assertIn('private const val BRIEF_WAKE_REPLY = "我在，请讲。"', source)
        self.assertIn("if (pureWakeRegex.matches(rawText))", source)
        self.assertIn("return@withContext JarvisAction.DirectReply(BRIEF_WAKE_REPLY)", source)
        self.assertIn("if (GreetingRegex.matches(cleanText))", source)
        self.assertEqual(source.count("return@withContext JarvisAction.DirectReply(BRIEF_WAKE_REPLY)"), 2)

    def test_model_policy_suppresses_unsolicited_workspace_rollups(self):
        source = POLICY.read_text(encoding="utf-8")
        self.assertIn("不得调用工具、查询或汇报工作区状态", source)
        self.assertIn("用户未明确询问状态时，不列举工作区或复述全部任务", source)
        self.assertIn("有实质进展、报错或需要用户确认时", source)


if __name__ == "__main__":
    unittest.main()
