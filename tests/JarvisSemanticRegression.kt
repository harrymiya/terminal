package dev.remote.terminal.jarvis

import dev.remote.terminal.jarvis.intent.TaskSpeechFilter
import dev.remote.terminal.jarvis.intent.WakeWordMatcher
import dev.remote.terminal.jarvis.perception.VoiceInputGate
import dev.remote.terminal.jarvis.watcher.WorkspaceTaskPhase.*
import dev.remote.terminal.jarvis.watcher.WorkspaceTaskTracker

private fun expect(actual: Any?, expected: Any?) {
    check(actual == expected) { "Expected <$expected>, got <$actual>" }
}

private fun taskStatusChecks() {
    val tracker = WorkspaceTaskTracker()
    tracker.beginTask("BUILD SUCCESSFUL\nTask completed.\n›")
    repeat(100) {
        expect(tracker.observe("BUILD SUCCESSFUL\nTask completed.\n›").phase, RUNNING)
    }
    expect(tracker.observe("BUILD SUCCESSFUL\nWorking (19s · esc to interrupt)").phase, RUNNING)
    expect(tracker.observe("BUILD SUCCESSFUL\nAllow this command? [y/N]").phase, CONFIRMATION)
    val pending = tracker.observe("BUILD SUCCESSFUL\nAllow this command? [y/N]")
    expect(tracker.observe("BUILD SUCCESSFUL\nAllow this command? [y/N]"), pending)
    expect(tracker.observe("Password for git:").phase, INPUT)
    expect(tracker.observe("", pendingHostKey = true, connected = false).phase, CONFIRMATION)
    expect(tracker.observe("Retrying in 5s\nWorking (esc to interrupt)").phase, BLOCKED)
    expect(tracker.observe("Working (7s · esc to interrupt)").phase, RUNNING)
    expect(tracker.observe("error: compilation failed\nWorking (esc to interrupt)").phase, RUNNING)
    expect(tracker.observe("error: compilation failed\n─ Worked for 12s ─\n›").phase, ERROR)
    expect(tracker.observe("error: compilation failed\nWorking (esc to interrupt)").phase, RUNNING)
    expect(tracker.observe("error: compilation failed\n• 已修复编译问题并通过验证\n›").phase, COMPLETED)

    val shell = WorkspaceTaskTracker()
    expect(shell.observe("BUILD SUCCESSFUL").phase, RUNNING)
    expect(shell.observe("BUILD SUCCESSFUL\nuser@host:~/repo$").phase, COMPLETED)
    val ended = WorkspaceTaskTracker()
    expect(ended.observe("", connected = false, connectionStatus = "远端终端已结束（退出码 1）").phase, ERROR)
    expect(WorkspaceTaskTracker().observe("", connected = false, connectionStatus = "远端终端已结束（退出码 0）").phase, ENDED)
    expect(WorkspaceTaskTracker().observe("", connected = false, shellSession = true, connectionStatus = "远端终端已结束（退出码 0）").phase, COMPLETED)
    expect(WorkspaceTaskTracker().observe("", connected = false, connectionStatus = "5 秒后重连").phase, DISCONNECTED)
}

private fun speechChecks() {
    val noise = listOf("嗯，呃，啊……", "…", "【背景噪声】", "今天天气真不错。", "我吃了碗面。今天天气很热。", "老六，今天天气真冷")
    for (text in noise) expect(TaskSpeechFilter.retainInstructions(text, wakeWord = "老六"), null)
    val commands = listOf(
        "跑一下单测", "只跑单测", "继续", "不对，用 Claude", "确认", "不确认", "取消", "对",
        "以后默认用手机响铃", "下次先跑单测再提交", "这个", "就是刚才那个", "再来一次", "重试",
        "先验证后台监工，再打包并推送。", "先等等，我还没确认"
    )
    for (text in commands) expect(TaskSpeechFilter.retainInstructions(text), text)
    expect(TaskSpeechFilter.retainInstructions("我吃了碗面。帮我跑单测。今天天气真不错。"), "帮我跑单测。")
    expect(TaskSpeechFilter.retainInstructions("今天天气真好，然后帮我跑单测。"), "然后帮我跑单测。")
    expect(TaskSpeechFilter.retainInstructions("今天天气真不错", listOf("修复天气页面的刷新问题")), "今天天气真不错")
    expect(TaskSpeechFilter.retainInstructions("我喝了茶，以后默认静音"), "我喝了茶，以后默认静音")
    expect(TaskSpeechFilter.retainInstructions("老六", wakeWord = "老六"), "老六")
    expect("老 6，继续".replaceFirst(WakeWordMatcher.prefix("老六"), ""), "继续")
    expect(WakeWordMatcher.prefix("老六").containsMatchIn("跟老六吃饭"), false)
    expect(WakeWordMatcher.prefix("老六").containsMatchIn("贾维斯，继续"), false)
    expect(WakeWordMatcher.prefix("贾维斯").containsMatchIn("喂，家维斯，继续"), true)
}

private fun acousticChecks() {
    expect(VoiceInputGate.isAudible(FloatArray(16000) { 0.0005f }, false), false)
    expect(VoiceInputGate.isAudible(FloatArray(6000) { if (it < 320) 0.006f else 0.0001f }, false), true)
    expect(VoiceInputGate.isAudible(FloatArray(6000) { 0.0014f }, true), true)
    val owner = floatArrayOf(1f, 0f, 0f)
    expect(VoiceInputGate.matchesSpeaker(owner, floatArrayOf(0.98f, 0.2f, 0f), 3f), true)
    expect(VoiceInputGate.matchesSpeaker(owner, floatArrayOf(0f, 0f, 1f), 2f), false)
    expect(VoiceInputGate.matchesSpeaker(owner, floatArrayOf(0.22f, 0.98f, 0f), 0.5f), true)
    expect(VoiceInputGate.matchesSpeaker(owner, floatArrayOf(0.22f, 0.98f, 0f), 2f), false)
}

fun main() {
    taskStatusChecks()
    speechChecks()
    acousticChecks()
    println("Jarvis task, speech, wake word and acoustic checks passed")
}
