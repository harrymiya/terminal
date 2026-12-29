#!/usr/bin/env python3
"""Remote tmux auto-confirm monitor and coordination protocol.

The helper is copied to the remote SSH account by supported clients. It keeps
only prompt signatures, leases, monitor state and short task event details.
"""

from __future__ import annotations

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid


PROTOCOL_VERSION = 1
PROMPT_POLICY_VERSION = 1
DEFAULT_DELAY_SECONDS = 3
MIN_DELAY_SECONDS = 1
MAX_DELAY_SECONDS = 300
MIN_LEASE_SECONDS = 2
MAX_LEASE_SECONDS = 30
POLL_SECONDS = 0.5
SESSION_NAME = re.compile(r"^rdt_[A-Za-z0-9_-]{1,64}$")
ANSI_ESCAPE = re.compile(r"\x1B\[[0-?]*[ -/]*[@-~]")
TMUX_STATUS = re.compile(r"^\[(?:rdt_[0-9a-fA-F]+|\d+)\]\s+\d+:\S+")
TIME_NOISE = re.compile(r"\b\d{1,2}:\d{2}(?::\d{2})?\b")
DURATION_NOISE = re.compile(r"\(\d+(?:\.\d+)?(?:ms|s|m|h)(?:\s+\d+(?:\.\d+)?s)?\)", re.I)
SPINNER_NOISE = re.compile(r"[\u2800-\u28ff◐◓◑◒]")
REQUEST = re.compile(
    r"(?:approv(?:e|al)?|allow|would you like|do you want|proceed|continue|resume|recover|restore|permission|needs your approval|run this command\?|run the following|confirm|execute|apply|install|是否|授权|批准|允许|确认|继续|恢复|执行)", re.I,
)
YES_DEFAULT = re.compile(r"(?:\[Y/(?:n|no)\]|\(Y/(?:n|no)\)|\[Yes/no\]|\(Yes/no\)|\[Y\]/n)\s*[:?？>›❯.!]*\s*$", re.I)
ENTER_PROMPT = re.compile(
    r"(?:press|hit)\s+(?:<enter>|\[enter\]|enter|return)\b.*?(?:continue|confirm|approve|resume|proceed|accept|apply|run|execute|继续|确认|批准|同意|恢复|执行)|按\s*(?:<回车>|\[回车\]|回车|enter)\s*(?:键)?.*?(?:继续|确认|批准|同意|恢复|执行)|\[enter\]\s*(?:continue|confirm|approve|resume|proceed|继续|确认|恢复)", re.I,
)
OPTION = re.compile(r"^\s*(?:[›❯>➜→*●◉▸▶►➤]|\[[xX*]\]|\([xX*]\))\s*(?:\d+[.)]\s*)?(.*)$")
NUMBERED_OPTION = re.compile(r"^\s*(?:[›❯>➜→*●◉▸▶►➤]|\[[xX*]\]|\([xX*]\))\s*\d+[.)]")
EXPLICIT_CURSOR = re.compile(r"^\s*(?:[›❯●◉▸▶►➤]|\[[xX*]\]|\([xX*]\))")
AFFIRMATIVE = re.compile(r"^(?:yes\b|allow\b|approve\b|proceed\b|continue\b|resume\b|restore\b|confirm\b|always\b|accept\b|apply\b|run\b|execute\b|ok\b|允许|批准|同意|继续|确认|总是|恢复|执行|确定|应用)", re.I)
NEGATIVE = re.compile(r"^(?:no\b|deny\b|reject\b|cancel\b|abort\b|decline\b|skip\b|stop\b|dismiss\b|never\b|don't\b|do not\b|exit\b|quit\b|否\b|拒绝|取消|中止|跳过|停止|不允许|不执行|不同意|不继续|不确认)", re.I)
WRAPPED_FOOTER = re.compile(r"press\s+(?:enter|return)\s+to\s+confirm\s+or\s+(?:esc|escape)\s+to\s+cancel[.!]?", re.I)
APPROVAL_CURSOR = re.compile(r"^(?:[›❯➜●◉▸▶►➤]|>\s*\d+[.)])")
APPROVAL_CHOICE = re.compile(r"^(?:[›❯>➜●◉▸▶►➤]\s*)?\d+[.)]\s*(.*)$")
APPROVE_ONCE = re.compile(r"(?:yes,\s*(?:proceed|just this once|grant these permissions for this turn|grant for this turn with strict auto review)|allow once)\s*(?:\([a-z]\))?", re.I)
SHELL_PROMPT = re.compile(r"^(?:(?:\([^)]*\)\s+)?[\w.@:/~\[\]()-]+(?:\s+[\w./~\[\]()-]+)*\s*)?[$#%]$")
AGENT_PROMPT = re.compile(r"^[›❯>](?:\s*(?:Ask|Type|Send|Message|Use|输入|提问|Implement|Explain|Find|Write|Run|Refactor|Fix)\b.*)?$", re.I)
BUSY = re.compile(r"\b(?:esc(?:ape)? to (?:interrupt|stop)|ctrl\+c to (?:interrupt|stop))\b|^(?:working|thinking|running|处理中|思考中)(?:\.{1,3}|…|\s*\()", re.I)
MENU_CURSOR = re.compile(r"^[›❯>]\s*(?:\d+[.)]|(?:yes|no|allow|deny)\b)", re.I)
APPROVAL_TEXT = re.compile(r"\[(?:y/n|y/yes|yes/no)\]|\((?:y/n|yes/no)\)|^(?:are you sure|do you (?:want|approve)|would you like to|allow .+\?|press\s+(?:y|enter|return|any key)\s+to\s+(?:continue|confirm|proceed)|waiting for (?:your )?(?:confirmation|approval)|\u9009\u62e9\u8bf7|\u662f\u5426(?:\u7ee7\u7eed|\u5141\u8bb8|\u786e\u8ba4|\u6279\u51c6|\u8986\u76d6|\u6267\u884c)|\u7b49\u5f85(?:\u7528\u6237)?(?:\u786e\u8ba4|\u5ba1\u6279))", re.I)
INPUT_PROMPT = re.compile(r"(?:\b(?:password|passphrase)\s*(?:for\s+[^:]+)?\s*:\s*$|^(?:enter|provide)\s+(?:your\s+)?(?:password|passphrase|api\s+key|token|secret|verification\s+code|input)\b|请输入|请填写|waiting for (?:user )?input)", re.I)
ERROR = re.compile(r"^(?:BUILD FAILED|fatal:|fatal error\b|error(?:\s*[:\[]|\s+[A-Z]+\d+:)|(?:syntax|assertion|type|reference)error\b|exception in thread\b|Traceback \(most recent call last\):|panic:|npm ERR!|npm error\b|segmentation fault|permission denied|任务失败|执行失败|发生错误|编译失败)|\b(?:exited with (?:code|status)|exit (?:code|status))\s*[:=]?\s*[1-9]\d*\b", re.I)
BLOCKED = re.compile(r"^(?:blocked\b|task blocked\b|waiting for (?:network|connection|credentials|authentication)|retrying in\b|reconnecting\b|(?:connection|request) timed out\b|任务卡住|任务受阻|等待(?:网络|连接|凭据|认证)|正在重试|连接超时|请求超时)", re.I)
COMPLETION = re.compile(r"^(?:(?:the )?(?:task|work|implementation|changes|fix) (?:is |are |has been )?(?:complete[d]?|finished|done)\b|(?:completed|implemented|fixed) (?:the )?(?:task|implementation|requested changes|issue|bug)\b|各项任务已完成|(?:任务|工作|需求)(?:已|全部)?完成|已(?:全部)?(?:完成(?:本次|任务|修改|修复|实现|更新|改动|提交并推送)|修复|实现|解决|提交并推送))", re.I)
STANDALONE_COMPLETION = re.compile(r"^(?:(?:the )?task (?:is |has been )?completed(?: successfully)?|(?:本次)?任务(?:已|全部)?完成)[.!。！]?$", re.I)
SHELL_SUCCESS = re.compile(r"^(?:BUILD SUCCESSFUL\b|all \d+ tests passed\b|process completed with exit code 0\b)", re.I)
TURN_END = re.compile(r"^(?:worked|ran|crunched|baked|cooked|simmered|churned|sautéed) for \d[\dhms .]+$", re.I)


class TmuxSessionMissing(RuntimeError):
    """The requested tmux session or socket does not exist."""


def normalize_prompt_signature(signature: str) -> str:
    value = TIME_NOISE.sub("", signature)
    value = DURATION_NOISE.sub("", value)
    value = SPINNER_NOISE.sub("", value)
    return value.strip()


def detect_prompt_signature(text: str) -> str | None:
    visible = ANSI_ESCAPE.sub("", text).rstrip()
    lines = []
    for raw in visible.splitlines():
        line = raw.strip().strip("│┃║| ").strip()
        if line and not TMUX_STATUS.search(line):
            lines.append(line)
    if not lines:
        return None

    option_start = max(0, len(lines) - 45)
    for index in range(len(lines) - 1, option_start - 1, -1):
        match = OPTION.match(lines[index])
        if not match:
            continue
        label = match.group(1).strip()
        if not label:
            continue
        if AFFIRMATIVE.search(label):
            request_index = -1
            for prior in range(index - 1, max(-1, index - 101), -1):
                if REQUEST.search(lines[prior]) or "?" in lines[prior] or "？" in lines[prior]:
                    request_index = prior
                    break
            start = max(0, (request_index if request_index >= 0 else index) - 4)
            return normalize_prompt_signature("\n".join(lines[start:index + 1]))
        if EXPLICIT_CURSOR.search(lines[index]) and (NEGATIVE.search(label) or NUMBERED_OPTION.match(lines[index])):
            return None

    for index in range(len(lines) - 1, max(-1, len(lines) - 21), -1):
        if YES_DEFAULT.search(lines[index]) or ENTER_PROMPT.search(lines[index]):
            return normalize_prompt_signature("\n".join(lines[max(0, index - 4):index + 1]))

    clean = [line for line in lines if not re.fullmatch(r"[─━═╭╮╰╯┌┐└┘+ ]+", line)]
    for start in range(len(clean) - 1, max(-1, len(clean) - 7), -1):
        for end in range(start + 1, min(len(clean), start + 3) + 1):
            if not WRAPPED_FOOTER.search(" ".join(clean[start:end])):
                continue
            selected = next((prior for prior in range(start - 1, -1, -1) if APPROVAL_CURSOR.search(clean[prior])), -1)
            if selected < 0:
                return None
            choice = APPROVAL_CHOICE.match(clean[selected])
            if not choice:
                return None
            continuation = []
            for following in range(selected + 1, min(start, selected + 6)):
                if APPROVAL_CHOICE.search(clean[following]):
                    break
                if clean[following]:
                    continuation.append(clean[following])
            label = re.sub(r"\s+", " ", " ".join([choice.group(1), *continuation])).strip()
            if not APPROVE_ONCE.search(label) and not AFFIRMATIVE.search(label):
                return None
            return normalize_prompt_signature("\n".join([*clean[max(0, selected - 2):selected], label]))
    return None


def classify_task_state(text: str, needs_action: bool = False) -> str:
    if needs_action or detect_prompt_signature(text):
        return "needs_action"
    lines = _screen_lines(text)
    tail = lines[-14:]
    if not tail:
        return "running"
    shell_ready = bool(SHELL_PROMPT.fullmatch(tail[-1]))
    agent_ready = any(AGENT_PROMPT.fullmatch(line) for line in tail[-5:])
    busy = any(BUSY.search(line) for line in tail[-5:])
    ready_index = max((i for i, line in enumerate(tail) if SHELL_PROMPT.fullmatch(line) or AGENT_PROMPT.fullmatch(line)), default=-1)
    active_tail = tail[ready_index + 1:] if ready_index >= 0 else tail
    input_line = next((line for line in reversed(active_tail[-4:]) if INPUT_PROMPT.search(line)), None)
    menu = any(MENU_CURSOR.search(line) for line in active_tail) and any(
        line.endswith(("?", "？")) or APPROVAL_TEXT.search(line) for line in active_tail
    )
    approval = next((line for line in reversed(active_tail[-4:]) if APPROVAL_TEXT.search(line)), None)
    if not busy and (input_line is not None or menu or approval is not None):
        return "needs_action"
    if busy:
        return "running"
    terminal_error = next((line for line in reversed(tail) if ERROR.search(line)), None)
    if terminal_error:
        return "failed"
    terminal_completion = next((line for line in reversed(tail) if STANDALONE_COMPLETION.fullmatch(line)), None)
    if terminal_completion or SHELL_SUCCESS.search(tail[-1]) or (shell_ready or agent_ready) and any(
        COMPLETION.search(line) for line in tail
    ):
        return "completed"
    if any(BLOCKED.search(line) for line in tail[-4:]):
        return "blocked"
    return "running"


def _screen_lines(text: str) -> list[str]:
    lines = []
    for raw in ANSI_ESCAPE.sub("", text).splitlines():
        line = raw.strip().strip("│┃║─━═╭╮╰╯ ").strip()
        line = SPINNER_NOISE.sub("", line).removeprefix("• ").removeprefix("● ").strip()
        if line:
            lines.append(line)
    return lines


@contextmanager
def _exclusive_lock(path: Path):
    path.parent.mkdir(parents=True, exist_ok=True)
    handle = path.open("a+b")
    try:
        if os.name == "nt":
            import msvcrt
            handle.seek(0, os.SEEK_END)
            if handle.tell() == 0:
                handle.write(b"\0")
                handle.flush()
            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
            try:
                yield
            finally:
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
        else:
            import fcntl
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
    finally:
        handle.close()


class TmuxAdapter:
    def _run(self, args: list[str], timeout: float = 5.0) -> str:
        result = subprocess.run(args, capture_output=True, text=True, timeout=timeout, check=False)
        if result.returncode != 0:
            raise TmuxSessionMissing((result.stderr or result.stdout or "tmux command failed").strip())
        return result.stdout

    def resolve_socket(self, session_name: str) -> str:
        socket_path = self._run(["tmux", "display-message", "-p", "-t", session_name, "#{socket_path}"]).strip()
        if not socket_path:
            raise TmuxSessionMissing(session_name)
        return socket_path

    def has_session(self, session_name: str, socket_path: str | None = None) -> bool:
        args = ["tmux"]
        if socket_path:
            args.extend(["-S", socket_path])
        args.extend(["has-session", "-t", session_name])
        return subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5, check=False).returncode == 0

    def capture_pane(self, session_name: str, socket_path: str | None = None) -> str:
        args = ["tmux"]
        if socket_path:
            args.extend(["-S", socket_path])
        args.extend(["capture-pane", "-p", "-t", session_name, "-S", "-100"])
        return self._run(args)

    def send_enter(self, session_name: str, socket_path: str | None = None) -> None:
        args = ["tmux"]
        if socket_path:
            args.extend(["-S", socket_path])
        args.extend(["send-keys", "-t", session_name, "Enter"])
        self._run(args)


class AutoConfirmStore:
    def __init__(self, root: Path | str, tmux=None):
        self.root = Path(root).expanduser()
        self.state_file = self.root / "state.json"
        self.state_lock = self.root / "state.lock"
        self.tmux = tmux if tmux is not None else TmuxAdapter()
        self.root.mkdir(parents=True, exist_ok=True)
        self._private_directory(self.root)

    @staticmethod
    def _private_directory(path: Path) -> None:
        if os.name != "nt":
            path.chmod(0o700)

    def _pane_lock(self, session_name: str) -> Path:
        self._validate_session(session_name)
        return self.root / "locks" / (session_name + ".lock")

    @staticmethod
    def _validate_session(session_name: str) -> None:
        if not isinstance(session_name, str) or not SESSION_NAME.fullmatch(session_name):
            raise ValueError("Invalid tmux session name; expected an rdt_ session identifier")

    def _default_state(self) -> dict:
        return {
            "schema_version": PROTOCOL_VERSION,
            "config": {"enabled": False, "monitoring_enabled": False,
                       "delay_seconds": DEFAULT_DELAY_SECONDS,
                       "policy_version": PROMPT_POLICY_VERSION},
            "monitors": {},
            "leases": {},
            "events": [],
        }

    def _read_state(self) -> dict:
        if not self.state_file.exists():
            return self._default_state()
        try:
            value = json.loads(self.state_file.read_text(encoding="utf-8"))
            if value.get("schema_version") != PROTOCOL_VERSION:
                raise RuntimeError("Remote state protocol mismatch; upgrade the client and sidecar")
            config = value.setdefault("config", {})
            config.setdefault("monitoring_enabled", bool(config.get("enabled", False)))
            return value
        except (OSError, json.JSONDecodeError, AttributeError) as error:
            raise RuntimeError("Remote auto-confirm state is unreadable") from error

    def _write_state(self, state: dict) -> None:
        self.root.mkdir(parents=True, exist_ok=True)
        fd, temporary = tempfile.mkstemp(prefix="state-", suffix=".json", dir=self.root)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as stream:
                json.dump(state, stream, ensure_ascii=False, separators=(",", ":"))
                stream.flush()
                os.fsync(stream.fileno())
            if os.name != "nt":
                os.chmod(temporary, 0o600)
            os.replace(temporary, self.state_file)
            self._private_directory(self.root)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    def configure(self, enabled: bool, delay_seconds: int = DEFAULT_DELAY_SECONDS,
                  policy_version: int = PROMPT_POLICY_VERSION,
                  monitoring_enabled: bool | None = None) -> dict:
        if not isinstance(enabled, bool):
            raise ValueError("enabled must be a boolean")
        if monitoring_enabled is None:
            monitoring_enabled = enabled
        if not isinstance(monitoring_enabled, bool):
            raise ValueError("monitoring_enabled must be a boolean")
        if isinstance(delay_seconds, bool) or not isinstance(delay_seconds, int) or not MIN_DELAY_SECONDS <= delay_seconds <= MAX_DELAY_SECONDS:
            raise ValueError(f"delay_seconds must be between {MIN_DELAY_SECONDS} and {MAX_DELAY_SECONDS}")
        if policy_version != PROMPT_POLICY_VERSION:
            raise ValueError("Unsupported prompt policy version; auto-confirm remains disabled")
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            state["config"] = {"enabled": enabled, "monitoring_enabled": monitoring_enabled,
                               "delay_seconds": delay_seconds,
                               "policy_version": policy_version}
            if not monitoring_enabled:
                for monitor in state["monitors"].values():
                    monitor["status"] = "stopped"
                    monitor["prompt_signature"] = ""
                    monitor["first_seen"] = 0
                    monitor["send_state"] = "idle"
                state["leases"] = {}
            elif not enabled:
                for monitor in state["monitors"].values():
                    monitor["prompt_signature"] = ""
                    monitor["first_seen"] = 0
                    monitor["send_state"] = "idle"
                state["leases"] = {}
            self._write_state(state)
        if not monitoring_enabled:
            self._terminate_workers()
        return {"enabled": enabled, "monitoring_enabled": monitoring_enabled,
                "delay_seconds": delay_seconds,
                "policy_version": policy_version}

    def start_monitor(self, session_name: str, socket_path: str | None = None, now: float | None = None) -> dict:
        self._validate_session(session_name)
        if socket_path is None:
            socket_path = self.tmux.resolve_socket(session_name)
        if not isinstance(socket_path, str) or not socket_path or "\0" in socket_path:
            raise ValueError("A valid tmux server socket is required")
        if not self.tmux.has_session(session_name, socket_path):
            raise TmuxSessionMissing(f"tmux session {session_name} is not available on {socket_path}")
        timestamp = time.time() if now is None else float(now)
        with _exclusive_lock(self._pane_lock(session_name)):
            try:
                baseline_state = classify_task_state(self.tmux.capture_pane(session_name, socket_path))
            except TmuxSessionMissing:
                raise TmuxSessionMissing(f"tmux session {session_name} disappeared while starting its monitor")
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                if not state["config"].get("monitoring_enabled", state["config"].get("enabled", False)):
                    raise RuntimeError("Remote task monitoring is disabled in the host-wide configuration")
                existing = state["monitors"].get(session_name)
                if existing and existing.get("status") == "running" and existing.get("socket_path") == socket_path:
                    return {"monitor_id": existing["monitor_id"], "started": False,
                            "status": existing["status"]}
                monitor = {
                    "monitor_id": uuid.uuid4().hex,
                    "status": "running",
                    "socket_path": socket_path,
                    "pid": None,
                    "prompt_signature": "",
                    "first_seen": 0,
                    "handled_signature": "",
                    "send_state": "idle",
                    "task_state": baseline_state,
                    "event_sequence": 0,
                    "started_at": timestamp,
                }
                state["monitors"][session_name] = monitor
                state["leases"].pop(session_name, None)
                self._write_state(state)
                return {"monitor_id": monitor["monitor_id"], "started": True,
                        "status": monitor["status"]}

    def set_worker_pid(self, session_name: str, monitor_id: str, pid: int) -> bool:
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            monitor = state["monitors"].get(session_name)
            if not monitor or monitor["monitor_id"] != monitor_id or monitor["status"] != "running":
                return False
            monitor["pid"] = int(pid)
            self._write_state(state)
            return True

    def stop_monitor(self, session_name: str) -> bool:
        self._validate_session(session_name)
        pid = None
        with _exclusive_lock(self._pane_lock(session_name)):
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                monitor = state["monitors"].get(session_name)
                if not monitor:
                    return False
                pid = monitor.get("pid")
                monitor["status"] = "stopped"
                monitor["prompt_signature"] = ""
                state["leases"].pop(session_name, None)
                self._write_state(state)
        self._signal_worker(pid)
        return True

    def acquire_input_lease(self, session_name: str, owner: str, now: float | None = None,
                            ttl_seconds: int = 8) -> dict:
        self._validate_session(session_name)
        self._validate_owner(owner)
        if isinstance(ttl_seconds, bool) or not isinstance(ttl_seconds, int):
            raise ValueError("ttl_seconds must be an integer")
        ttl = max(MIN_LEASE_SECONDS, min(MAX_LEASE_SECONDS, ttl_seconds))
        timestamp = time.time() if now is None else float(now)
        with _exclusive_lock(self._pane_lock(session_name)):
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                current = state["leases"].get(session_name)
                if current and current["expires_at"] > timestamp and current["owner"] != owner:
                    return {"granted": False, "expires_at": current["expires_at"]}
                expires = timestamp + ttl
                state["leases"][session_name] = {"owner": owner, "expires_at": expires}
                monitor = state["monitors"].get(session_name)
                if monitor:
                    monitor["prompt_signature"] = ""
                    monitor["first_seen"] = 0
                self._write_state(state)
        return {"granted": True, "owner": owner, "expires_at": expires}

    def release_input_lease(self, session_name: str, owner: str) -> bool:
        self._validate_session(session_name)
        self._validate_owner(owner)
        with _exclusive_lock(self._pane_lock(session_name)):
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                current = state["leases"].get(session_name)
                if not current or current["owner"] != owner:
                    return False
                state["leases"].pop(session_name, None)
                if session_name in state["monitors"]:
                    state["monitors"][session_name]["prompt_signature"] = ""
                    state["monitors"][session_name]["first_seen"] = 0
                self._write_state(state)
                return True

    def tick(self, session_name: str, now: float | None = None) -> dict:
        self._validate_session(session_name)
        timestamp = time.time() if now is None else float(now)
        with _exclusive_lock(self._pane_lock(session_name)):
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                monitor = state["monitors"].get(session_name)
                config = state["config"]
                if not monitor or monitor.get("status") != "running":
                    return {"state": "stopped"}
                if not config.get("monitoring_enabled", config.get("enabled", False)):
                    monitor["status"] = "stopped"
                    self._write_state(state)
                    return {"state": "monitoring_disabled"}
                socket_path = monitor["socket_path"]
                monitor_id = monitor["monitor_id"]

            if not self.tmux.has_session(session_name, socket_path):
                self._mark_monitor_ended(session_name, monitor_id)
                return {"state": "ended"}

            try:
                screen = self.tmux.capture_pane(session_name, socket_path)
            except TmuxSessionMissing:
                self._mark_monitor_ended(session_name, monitor_id)
                return {"state": "ended"}
            prompt = detect_prompt_signature(screen)
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                monitor = state["monitors"].get(session_name)
                lease = state["leases"].get(session_name)
                if not monitor or monitor.get("monitor_id") != monitor_id or monitor.get("status") != "running":
                    return {"state": "stopped"}
                config = state["config"]
                if not config.get("monitoring_enabled", config.get("enabled", False)):
                    monitor["status"] = "stopped"
                    self._write_state(state)
                    return {"state": "monitoring_disabled"}
                if lease and lease["expires_at"] > timestamp:
                    monitor["prompt_signature"] = ""
                    monitor["first_seen"] = 0
                    monitor["send_state"] = "idle"
                    self._write_state(state)
                    return {"state": "paused", "expires_at": lease["expires_at"]}
                if lease:
                    state["leases"].pop(session_name, None)
                if monitor.get("send_state") == "sending":
                    monitor["send_state"] = "uncertain"
                    self._write_state(state)
                    return {"state": "uncertain", "signature": monitor.get("prompt_signature", "")}
                if monitor.get("send_state") == "uncertain":
                    return {"state": "uncertain", "signature": monitor.get("prompt_signature", "")}
                if not prompt:
                    monitor["prompt_signature"] = ""
                    monitor["first_seen"] = 0
                    monitor["handled_signature"] = ""
                    monitor["send_state"] = "idle"
                    task_state = classify_task_state(screen)
                    if task_state in ("completed", "failed") and monitor.get("task_state") != task_state:
                        monitor["task_state"] = task_state
                        monitor["event_sequence"] = int(monitor.get("event_sequence", 0)) + 1
                        self._record_event_in_state(state, session_name, task_state, screen[-240:],
                                                    f"{monitor_id}:{monitor['event_sequence']}:{task_state}")
                    elif task_state == "running":
                        monitor["task_state"] = "running"
                    self._write_state(state)
                    return {"state": task_state}
                if not config.get("enabled"):
                    monitor["prompt_signature"] = ""
                    monitor["first_seen"] = 0
                    monitor["send_state"] = "idle"
                    monitor["task_state"] = "needs_action"
                    self._write_state(state)
                    return {"state": "needs_action", "signature": prompt}
                if monitor.get("handled_signature") == prompt:
                    return {"state": "handled", "signature": prompt}
                if monitor.get("prompt_signature") != prompt:
                    monitor["prompt_signature"] = prompt
                    monitor["first_seen"] = timestamp
                    monitor["send_state"] = "countdown"
                    self._write_state(state)
                    return {"state": "countdown", "signature": prompt,
                            "deadline": timestamp + config["delay_seconds"]}
                if timestamp - float(monitor.get("first_seen", timestamp)) < config["delay_seconds"]:
                    return {"state": "countdown", "signature": prompt,
                            "deadline": float(monitor["first_seen"]) + config["delay_seconds"]}

            # We still own the pane lock. Re-read the screen immediately before
            # committing the at-most-once send marker.
            try:
                current_screen = self.tmux.capture_pane(session_name, socket_path)
            except TmuxSessionMissing:
                self._mark_monitor_ended(session_name, monitor_id)
                return {"state": "ended"}
            if detect_prompt_signature(current_screen) != prompt:
                with _exclusive_lock(self.state_lock):
                    state = self._read_state()
                    monitor = state["monitors"].get(session_name)
                    if monitor and monitor.get("monitor_id") == monitor_id:
                        monitor["prompt_signature"] = ""
                        monitor["first_seen"] = 0
                        monitor["send_state"] = "idle"
                        self._write_state(state)
                return {"state": "changed"}

            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                monitor = state["monitors"].get(session_name)
                lease = state["leases"].get(session_name)
                if (not monitor or monitor.get("monitor_id") != monitor_id or monitor.get("status") != "running" or
                        not state["config"].get("enabled") or (lease and lease["expires_at"] > timestamp) or
                        monitor.get("prompt_signature") != prompt or monitor.get("send_state") != "countdown"):
                    return {"state": "paused" if lease else "changed"}
                monitor["send_state"] = "sending"
                monitor["handled_signature"] = prompt
                self._write_state(state)

            # Persisting `sending` before the side effect intentionally chooses
            # safety over retry if the SSH/tmux result becomes ambiguous.
            self.tmux.send_enter(session_name, socket_path)
            with _exclusive_lock(self.state_lock):
                state = self._read_state()
                monitor = state["monitors"].get(session_name)
                if monitor and monitor.get("monitor_id") == monitor_id:
                    monitor["send_state"] = "sent"
                    self._write_state(state)
            return {"state": "sent", "signature": prompt}

    def _mark_monitor_ended(self, session_name: str, monitor_id: str) -> None:
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            monitor = state["monitors"].get(session_name)
            if monitor and monitor.get("monitor_id") == monitor_id:
                monitor["status"] = "ended"
                monitor["prompt_signature"] = ""
                monitor["first_seen"] = 0
                state["leases"].pop(session_name, None)
                self._write_state(state)

    def monitor_status(self, session_name: str | None = None) -> dict:
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            if session_name is not None:
                self._validate_session(session_name)
                return {"config": dict(state["config"]),
                        "monitor": dict(state["monitors"].get(session_name, {}))}
            return {"config": dict(state["config"]),
                    "monitors": {key: dict(value) for key, value in state["monitors"].items()}}

    def record_event(self, session_name: str, kind: str, detail: str,
                     event_key: str | None = None) -> dict:
        self._validate_session(session_name)
        if kind not in {"completed", "failed", "needs_action", "auto_confirm"}:
            raise ValueError("Unsupported event kind")
        key = event_key or f"{session_name}:{kind}:{detail}"
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            event = self._record_event_in_state(state, session_name, kind, detail, key)
            self._write_state(state)
            return dict(event)

    def _record_event_in_state(self, state: dict, session_name: str, kind: str,
                               detail: str, event_key: str) -> dict:
        event_id = hashlib.sha256(event_key.encode("utf-8")).hexdigest()[:32]
        for event in state["events"]:
            if event["event_id"] == event_id:
                return event
        event = {"event_id": event_id, "session_id": session_name, "kind": kind,
                 "detail": str(detail)[-240:], "created_at": time.time(), "acknowledged": False}
        state["events"].append(event)
        state["events"] = state["events"][-200:]
        return event

    def list_events(self) -> list[dict]:
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            return [dict(event) for event in state["events"] if not event.get("acknowledged")]

    def ack_event(self, event_id: str) -> bool:
        if not isinstance(event_id, str) or not re.fullmatch(r"[a-f0-9]{32}", event_id):
            raise ValueError("Invalid event ID")
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            for event in state["events"]:
                if event["event_id"] == event_id:
                    event["acknowledged"] = True
                    self._write_state(state)
                    return True
            return True  # Repeated acknowledgements are idempotent.

    def _terminate_workers(self) -> None:
        with _exclusive_lock(self.state_lock):
            state = self._read_state()
            pids = [monitor.get("pid") for monitor in state["monitors"].values()]
        for pid in pids:
            self._signal_worker(pid)

    @staticmethod
    def _validate_owner(owner: str) -> None:
        if not isinstance(owner, str) or not owner or len(owner) > 128 or "\0" in owner:
            raise ValueError("Invalid input lease owner")

    @staticmethod
    def _signal_worker(pid) -> None:
        if not isinstance(pid, int) or pid <= 0:
            return
        try:
            os.kill(pid, signal.SIGTERM)
        except (OSError, ProcessLookupError):
            pass

    @staticmethod
    def _pid_alive(pid) -> bool:
        if not isinstance(pid, int) or pid <= 0:
            return False
        try:
            os.kill(pid, 0)
            return True
        except OSError:
            return False


def _ensure_worker(store: AutoConfirmStore, session_name: str, monitor: dict) -> None:
    if store._pid_alive(monitor.get("pid")):
        return
    with _exclusive_lock(store._pane_lock(session_name)):
        current = store.monitor_status(session_name)["monitor"]
        if current.get("monitor_id") != monitor.get("monitor_id") or current.get("status") != "running":
            return
        if store._pid_alive(current.get("pid")):
            return
        log_path = store.root / "monitor.log"
        stream = log_path.open("ab")
        try:
            process = subprocess.Popen(
                [sys.executable, str(Path(__file__).resolve()), "--watch", session_name,
                 str(current["socket_path"]), current["monitor_id"], str(store.root)],
                stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT,
                start_new_session=(os.name != "nt"), close_fds=True,
            )
        finally:
            stream.close()
        store.set_worker_pid(session_name, current["monitor_id"], process.pid)


def handle_request(request: dict, store: AutoConfirmStore) -> dict:
    if not isinstance(request, dict):
        return {"protocol_version": PROTOCOL_VERSION, "ok": False, "error": "Request must be a JSON object"}
    if request.get("protocol_version") != PROTOCOL_VERSION:
        return {"protocol_version": PROTOCOL_VERSION, "ok": False,
                "error": "Protocol version mismatch; update the client and remote sidecar"}
    operation = request.get("operation")
    try:
        if operation == "install":
            if shutil.which("python3") is None and shutil.which("python") is None:
                raise RuntimeError("Python 3 is required on this host")
            if shutil.which("tmux") is None:
                raise RuntimeError("tmux is required on this host")
            store.root.mkdir(parents=True, exist_ok=True)
            store._private_directory(store.root)
            result = {"ready": True, "state_dir": str(store.root)}
        elif operation == "configure":
            result = store.configure(request.get("enabled"), request.get("delay_seconds", DEFAULT_DELAY_SECONDS),
                                     request.get("policy_version", PROMPT_POLICY_VERSION),
                                     request.get("monitoring_enabled"))
        elif operation == "start":
            session_name = request.get("session_id", "")
            result = store.start_monitor(session_name, request.get("socket_path"))
            _ensure_worker(store, session_name, store.monitor_status(session_name)["monitor"])
        elif operation == "stop":
            result = {"stopped": store.stop_monitor(request.get("session_id", ""))}
        elif operation == "input-lease":
            session_name = request.get("session_id", "")
            owner = request.get("owner", "")
            action = request.get("action")
            if action in ("acquire", "renew"):
                result = store.acquire_input_lease(session_name, owner, ttl_seconds=request.get("ttl_seconds", 8))
            elif action == "release":
                result = {"released": store.release_input_lease(session_name, owner)}
            else:
                raise ValueError("input-lease action must be acquire, renew, or release")
        elif operation == "status":
            result = store.monitor_status(request.get("session_id"))
        elif operation == "events":
            result = {"events": store.list_events()}
        elif operation == "ack":
            result = {"acknowledged": store.ack_event(request.get("event_id", ""))}
        else:
            return {"protocol_version": PROTOCOL_VERSION, "ok": False,
                    "error": f"Unsupported operation: {operation}"}
        return {"protocol_version": PROTOCOL_VERSION, "ok": True, **result}
    except Exception as error:  # CLI errors are returned as actionable protocol responses.
        return {"protocol_version": PROTOCOL_VERSION, "ok": False, "error": str(error)}


def _watch(session_name: str, socket_path: str, monitor_id: str, root: str) -> int:
    store = AutoConfirmStore(root)
    store.set_worker_pid(session_name, monitor_id, os.getpid())
    while True:
        with _exclusive_lock(store.state_lock):
            state = store._read_state()
            monitor = state["monitors"].get(session_name)
            if not monitor or monitor.get("monitor_id") != monitor_id or monitor.get("status") != "running":
                return 0
        try:
            result = store.tick(session_name)
        except TmuxSessionMissing:
            result = {"state": "ended"}
        except Exception as error:
            store.record_event(session_name, "failed", f"远端自动确认监视器错误：{error}",
                               f"monitor-error:{monitor_id}:{type(error).__name__}:{error}")
            result = {"state": "error"}
        if result["state"] in {"ended", "stopped", "disabled", "monitoring_disabled"}:
            return 0
        time.sleep(POLL_SECONDS)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--watch", nargs=4, metavar=("SESSION", "SOCKET", "MONITOR_ID", "STATE_DIR"))
    args, _ = parser.parse_known_args(argv)
    if args.watch:
        return _watch(*args.watch)
    state_dir = os.environ.get("RDT_AUTO_CONFIRM_STATE_DIR") or str(Path.home() / ".cache/remote-dev-terminal/auto-confirm")
    store = AutoConfirmStore(state_dir)
    try:
        request = json.loads(sys.stdin.readline())
        response = handle_request(request, store)
    except Exception as error:
        response = {"protocol_version": PROTOCOL_VERSION, "ok": False, "error": str(error)}
    print(json.dumps(response, ensure_ascii=False, separators=(",", ":")), flush=True)
    return 0 if response.get("ok") else 2


if __name__ == "__main__":
    raise SystemExit(main())
