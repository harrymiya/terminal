"""Account-scoped SSH transport for the browser terminal."""

import base64
import hashlib
import http.client
import ipaddress
import json
import os
import re
import secrets
import select
import shlex
import signal
import socket
import sqlite3
import ssl
import struct
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from urllib.parse import parse_qs, urlsplit, urlunsplit

from omarchy import core, host_metrics
from backend.credentials import load_host_credential, save_host_credential

if os.name == "posix":
    import fcntl
    import pty
    import termios
    import tty

IDLE_TIMEOUT = 15 * 60
MAX_OUTPUT = 2 * 1024 * 1024
MAX_FILE = 20 * 1024 * 1024
MAX_CONNECTIONS_PER_ACCOUNT = core.MAX_SESSIONS
MAX_CONNECTIONS_TOTAL = 128


def string(data, key, maximum=4096):
    value = data.get(key, "")
    if not isinstance(value, str) or len(value) > maximum or "\0" in value:
        raise ValueError(f"无效的字段 {key}")
    return value


def dimensions(data):
    cols, rows = data.get("cols"), data.get("rows")
    if type(cols) is not int or type(rows) is not int or not (2 <= cols <= 500 and 1 <= rows <= 200):
        raise ValueError("无效的终端尺寸")
    return struct.pack("HHHH", rows, cols, 0, 0)


def session_command(session_id, directory, agent, restore, marker):
    name = "rdt_" + session_id[:18]
    target = name
    script = "command -v tmux >/dev/null 2>&1 || { printf '%s\\n' '远程主机需要安装 tmux'; exit 43; }; "
    if restore:
        script += f"tmux has-session -t {target} 2>/dev/null || exit 42; "
    else:
        path = shlex.quote(directory)
        launch = shlex.quote(core.wrap_agent_command(session_id, agent))
        shell = '"${SHELL:-/bin/sh}"'
        startup = f'{shell} -l -c {launch}; code=$?; printf "\\n[命令退出：%s]\\n" "$code"; exec {shell} -l'
        script += (f"if ! tmux has-session -t {target} 2>/dev/null; then "
                   f"cd -- {path} && tmux new-session -d -s {name} -c {path} {shlex.quote(startup)} "
                   f"|| tmux has-session -t {target} 2>/dev/null || exit 44; fi; ")
    return (script + f"tmux set-option -t {target} mouse on && "
            f"printf '%s\\n' {shlex.quote(marker)} && exec tmux attach-session -t {target}")


class Terminal:
    def __init__(self, argv, env, size, marker, owner, host, session_id, endpoint, notify):
        self.owner = owner
        self.host = host
        self.session_id = session_id
        self.endpoint = endpoint
        self.expires = time.monotonic() + IDLE_TIMEOUT
        self.lock = threading.Lock()
        self.notify = notify
        self.ready = False
        self.code = None
        self.buffer = bytearray()
        self.base = 0
        self.master, slave = pty.openpty()
        try:
            tty.setraw(slave)
            fcntl.ioctl(slave, termios.TIOCSWINSZ, size)
            self.process = subprocess.Popen(argv, env=env, stdin=slave, stdout=slave, stderr=slave,
                                            start_new_session=True)
        except BaseException:
            os.close(self.master)
            raise
        finally:
            os.close(slave)
        os.set_blocking(self.master, False)
        threading.Thread(target=self.receive, args=(marker.encode(),), daemon=True).start()

    def receive(self, marker):
        tail = b""
        try:
            while True:
                if not select.select([self.master], [], [], 1)[0]:
                    if self.process.poll() is not None:
                        break
                    continue
                chunk = os.read(self.master, 65536)
                if not chunk:
                    break
                with self.lock:
                    if not self.ready:
                        chunk = tail + chunk
                        match = re.search(re.escape(marker) + rb"\r?\n", chunk)
                        if match:
                            chunk = chunk[:match.start()] + chunk[match.end():]
                            self.ready = True
                            tail = b""
                        else:
                            limit = len(marker) + 2
                            chunk, tail = chunk[:-limit], chunk[-limit:]
                    self.buffer.extend(chunk)
                    extra = len(self.buffer) - MAX_OUTPUT
                    if extra > 0:
                        del self.buffer[:extra]
                        self.base += extra
                self.notify()
        except OSError:
            pass
        finally:
            try:
                code = self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.kill()
                code = self.process.wait()
            with self.lock:
                os.close(self.master)
                self.buffer.extend(tail)
                self.code = code
            self.notify()

    def read(self, cursor):
        with self.lock:
            start = min(max(cursor - self.base, 0), len(self.buffer))
            end = min(start + 131072, len(self.buffer))
            return {
                "offset": self.base + end,
                "data": base64.b64encode(self.buffer[start:end]).decode("ascii"),
                "ready": self.ready,
                "code": self.code if end == len(self.buffer) else None,
            }

    def send(self, data):
        with self.lock:
            if not self.ready or self.code is not None:
                raise ValueError("终端尚未连接")
            remaining = memoryview(data)
            deadline = time.monotonic() + 2
            while remaining:
                if not select.select([], [self.master], [], max(0, deadline - time.monotonic()))[1]:
                    raise OSError("终端输入超时")
                remaining = remaining[os.write(self.master, remaining):]

    def resize(self, size):
        with self.lock:
            if self.code is None:
                fcntl.ioctl(self.master, termios.TIOCSWINSZ, size)
                self.process.send_signal(signal.SIGWINCH)

    def close(self):
        self.process.terminate()


class WebTerminals:
    def __init__(self, database, endpoints):
        self.database = database
        self.endpoints = endpoints
        self.channels = {}
        self.passwords = {}
        self.changed = threading.Condition()
        self.stopped = threading.Event()
        self.pending = {}
        self.temp = None
        self.jarvis_slots = threading.BoundedSemaphore(2)
        self.jarvis_api_slots = threading.BoundedSemaphore(8)
        threading.Thread(target=self._maintain, daemon=True).start()

    def _maintain(self):
        while not self.stopped.wait(30):
            with self.changed:
                now = time.monotonic()
                for key, (_, expiry) in list(self.passwords.items()):
                    if expiry <= now:
                        del self.passwords[key]
                for channel, term in list(self.channels.items()):
                    if term.expires <= now:
                        del self.channels[channel]
                        term.close()
                self.changed.notify_all()

    def close(self):
        self.stopped.set()
        with self.changed:
            for term in self.channels.values():
                term.close()
            self.channels.clear()
            self.passwords.clear()
            if self.temp:
                self.temp.cleanup()
                self.temp = None
            self.changed.notify_all()

    def set_cached_password(self, user_id, host_id, password):
        with self.changed:
            matching = [key for key in self.passwords if key[0] == user_id and key[2] == host_id]
            if not password:
                for key in matching:
                    self.passwords.pop(key, None)
            else:
                expiry = time.monotonic() + IDLE_TIMEOUT
                for key in matching:
                    self.passwords[key] = (password, expiry)

    def drop_account(self, user_id, bearer=None):
        digest = hashlib.sha256(bearer.encode()).digest() if bearer else None
        with self.changed:
            for channel, term in list(self.channels.items()):
                if term.owner[0] == user_id and (digest is None or term.owner[1] == digest):
                    del self.channels[channel]
                    term.close()
            for key in list(self.passwords):
                if key[0] == user_id and (digest is None or key[1] == digest):
                    del self.passwords[key]
            self.changed.notify_all()

    @staticmethod
    def owner(handler):
        return handler.user_id, hashlib.sha256(handler.headers.get("Authorization", "")[7:].encode()).digest()

    def host(self, owner, data):
        id_ = string(data, "host_id", 64)
        with sqlite3.connect(self.database) as db:
            row = db.execute("SELECT payload FROM account_hosts WHERE user_id=? AND host_id=? AND deleted=0",
                             (owner[0], id_)).fetchone()
        if not row:
            raise ValueError("账号下没有这个主机")
        host = json.loads(row[0])
        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._-]{0,127}", host.get("username", "")):
            raise ValueError("无效的 SSH 用户名")
        return host

    def ssh(self, owner, host, endpoint, command, interactive=False):
        address, port = endpoint
        env = os.environ.copy()
        env["TERM"] = "xterm-256color"
        args = ["ssh", "-F", "/dev/null", "-tt" if interactive else "-T",
                "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none",
                "-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=5",
                "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
                "-o", "NumberOfPasswordPrompts=1", "-o", "ClearAllForwardings=yes"]
        if known_hosts := os.environ.get("RDT_WEB_SSH_KNOWN_HOSTS"):
            args += ["-o", "UserKnownHostsFile=" + known_hosts]
        key = (*owner, host["id"])
        with self.changed:
            if self.stopped.is_set():
                raise OSError("终端服务已停止")
            password, expiry = self.passwords.get(key, ("", 0))
            if expiry <= time.monotonic():
                password = ""
        if not password:
            password = load_host_credential(self.database, owner[0], host["id"])
        if password:
            with self.changed:
                if self.stopped.is_set():
                    raise OSError("终端服务已停止")
                self.passwords[key] = (password, time.monotonic() + IDLE_TIMEOUT)
                if self.temp is None:
                    self.temp = tempfile.TemporaryDirectory(prefix="rdt-web-")
                    helper = Path(self.temp.name) / "askpass"
                    helper.write_text('#!/bin/sh\nprintf "%s\\n" "$RDT_WEB_SSH_PASSWORD"\n')
                    helper.chmod(0o700)
                env.update(SSH_ASKPASS=str(Path(self.temp.name) / "askpass"), SSH_ASKPASS_REQUIRE="force",
                           DISPLAY="rdt-web", RDT_WEB_SSH_PASSWORD=password)
        if password:
            args += ["-o", "IdentityFile=none", "-o", "PreferredAuthentications=password,keyboard-interactive"]
        else:
            key_root = os.environ.get("RDT_WEB_SSH_KEYS")
            identity = Path(key_root) / str(owner[0]) / host["id"] if key_root and re.fullmatch(r"[\w.-]+", host["id"]) else None
            if not identity or host["id"] in {".", ".."} or not identity.is_file():
                raise ValueError("请在主机设置中填写 SSH 密码，或由服务管理员配置 SSH 密钥")
            args += ["-o", "BatchMode=yes", "-i", str(identity)]
        return args + ["-p", str(port), "-l", host["username"], "--", address, command], env

    def run(self, owner, host, command, data=None, endpoints=None, timeout=12):
        error = ""
        for endpoint in endpoints or self.endpoints(host):
            argv, env = self.ssh(owner, host, endpoint, command)
            try:
                result = subprocess.run(argv, input=data or b"", capture_output=True, env=env, timeout=timeout)
            except subprocess.TimeoutExpired:
                continue
            if result.returncode == 0:
                return result.stdout, endpoint
            if result.returncode != 255:
                raise ValueError(result.stderr.decode("utf-8", "replace")[-1024:].strip() or "远端命令执行失败")
            error = result.stderr.decode("utf-8", "replace")[-1024:].strip()
        raise ValueError(error or "SSH 连接超时")

    def terminal(self, owner, channel):
        term = self.channels.get(channel)
        if term and term.owner == owner:
            if term.expires <= time.monotonic():
                del self.channels[channel]
                term.close()
                return None
            term.expires = time.monotonic() + IDLE_TIMEOUT
            key = (*owner, term.host["id"])
            password, expiry = self.passwords.get(key, ("", 0))
            if expiry > time.monotonic():
                self.passwords[key] = (password, term.expires)
            return term
        return None

    def notify(self):
        with self.changed:
            self.changed.notify_all()

    def output(self, handler):
        owner = self.owner(handler)
        items = parse_qs(urlsplit(handler.path).query).get("channel", [])
        if not 1 <= len(items) <= 8 or any(not re.fullmatch(r"[a-f0-9]{32}:\d{1,16}", item) for item in items):
            return handler.reply(400, {"error": "无效的终端输出请求"})
        channels = [item.split(":", 1) for item in items]
        deadline = time.monotonic() + 4
        with self.changed:
            while True:
                output = {}
                for channel, raw in channels:
                    term = self.terminal(owner, channel)
                    if term is None:
                        output[channel] = {"expired": True}
                        continue
                    state = term.read(int(raw))
                    if state["data"] or state["code"] is not None or state["offset"] != int(raw):
                        output[channel] = state
                remaining = deadline - time.monotonic()
                if output or remaining <= 0:
                    # A ready marker can arrive without any application output.
                    for channel, raw in channels:
                        if channel not in output:
                            output[channel] = self.terminal(owner, channel).read(int(raw))
                    break
                self.changed.wait(remaining)
        return handler.reply(200, {"channels": output})

    def connect(self, owner, host, data):
        if os.name != "posix":
            raise ValueError("Web 终端服务需要支持 POSIX PTY 的系统")
        session_id = string(data, "session_id", 32)
        if not re.fullmatch(r"[a-f0-9]{32}", session_id):
            raise ValueError("无效的会话 ID")
        with sqlite3.connect(self.database) as db:
            row = db.execute("SELECT payload FROM account_sessions WHERE user_id=? AND host_id=? AND username=? AND id=?",
                             (owner[0], host["id"], host["username"], session_id)).fetchone()
        if not row:
            raise ValueError("无法找到此主机的共享会话")
        item = json.loads(row[0])
        directory = string(item, "directory_path")
        agent = string(item, "agent_command")
        if not directory.startswith("/") or not agent:
            raise ValueError("无效的工作区或 Agent 命令")
        size = dimensions(data)
        with self.changed:
            for channel, term in list(self.channels.items()):
                if term.owner == owner and term.host["id"] == host["id"] and term.session_id == session_id:
                    del self.channels[channel]
                    term.close()
            active = sum(term.owner[0] == owner[0] and term.code is None for term in self.channels.values())
            if active + self.pending.get(owner[0], 0) >= MAX_CONNECTIONS_PER_ACCOUNT:
                raise ValueError(f"当前账号终端连接已达上限（最多 {MAX_CONNECTIONS_PER_ACCOUNT} 个）")
            if len(self.channels) + sum(self.pending.values()) >= MAX_CONNECTIONS_TOTAL:
                raise ValueError("Web 终端连接服务繁忙，请稍后重试")
            self.pending[owner[0]] = self.pending.get(owner[0], 0) + 1
        try:
            _, endpoint = self.run(owner, host, "true")
            channel = secrets.token_hex(16)
            marker = "RDT_WEB_READY_" + secrets.token_hex(12)
            command = session_command(session_id, directory, agent, data.get("restore_only") is True, marker)
            argv, env = self.ssh(owner, host, endpoint, command, interactive=True)
            with self.changed:
                if self.stopped.is_set():
                    raise OSError("终端服务已停止")
                term = Terminal(argv, env, size, marker, owner, host, session_id, endpoint, self.notify)
                self.channels[channel] = term
            return {"channel": channel, "address": endpoint[0], "port": endpoint[1]}
        finally:
            with self.changed:
                self.pending[owner[0]] -= 1
                if not self.pending[owner[0]]:
                    del self.pending[owner[0]]

    def request(self, handler, action):
        try:
            length = int(handler.headers.get("Content-Length", "-1"))
            maximum = 4 * ((MAX_FILE + 2) // 3) + 4096 if action == "upload" else (524288 if action in {"jarvis-complete", "jarvis-api-complete"} else 262144)
            if not 0 <= length <= maximum:
                raise ValueError("无效的请求大小")
            data = json.loads(handler.rfile.read(length))
            if not isinstance(data, dict):
                raise ValueError("无效的终端请求")
            result = self.action(self.owner(handler), action, data)
        except (ValueError, OSError, subprocess.SubprocessError) as error:
            return handler.reply(400, {"error": str(error)[:1024] or "终端操作失败"})
        return handler.reply(200, result)

    def action(self, owner, action, data):
        if action == "jarvis-complete":
            return self.jarvis_complete(data.get("messages"))
        if action == "jarvis-api-complete":
            return self.jarvis_api_complete(data)
        if action == "detach":
            channels = data.get("channels")
            if not isinstance(channels, list) or len(channels) > 8 or any(
                not isinstance(channel, str) or not re.fullmatch(r"[a-f0-9]{32}", channel) for channel in channels
            ):
                raise ValueError("无效的终端关闭请求")
            with self.changed:
                for channel in channels:
                    term = self.terminal(owner, channel)
                    if term:
                        del self.channels[channel]
                        term.close()
                self.changed.notify_all()
            return {}
        if action in {"input", "resize", "close", "upload"}:
            channel = string(data, "channel", 32)
            with self.changed:
                term = self.terminal(owner, channel)
                if term and action == "close":
                    self.channels.pop(channel)
                    self.changed.notify_all()
            if term is None:
                if action == "close":
                    return {}
                raise ValueError("终端连接已过期")
            if action == "input":
                value = data.get("data", "")
                if not isinstance(value, str) or len(value) > 65536:
                    raise ValueError("终端输入过长")
                term.send(value.encode())
            elif action == "resize":
                term.resize(dimensions(data))
            elif action == "close":
                term.close()
                if data.get("terminate_remote") is True:
                    self.run(owner, term.host, core.close_remote_session_command(term.session_id), endpoints=[term.endpoint])
            else:
                return self.upload(owner, term, data)
            return {}

        if action not in {"password", "connect", "browse", "browse-files", "search-files", "download", "metrics", "quota", "title"}:
            raise ValueError("未知的终端接口")
        host = self.host(owner, data)
        key = (*owner, host["id"])
        if action == "password":
            password = string(data, "password", 1024)
            save_host_credential(self.database, owner[0], host["id"], password)
            with self.changed:
                if password:
                    self.passwords[key] = (password, time.monotonic() + IDLE_TIMEOUT)
                else:
                    self.passwords.pop(key, None)
            self.set_cached_password(owner[0], host["id"], password)
            return {}
        if action == "connect":
            return self.connect(owner, host, data)
        if action == "browse":
            path = string(data, "path")
            if path not in {"", "~"} and not path.startswith("/"):
                raise ValueError("请输入以 / 开头的远端目录")
            directory = shlex.quote(path) if path.startswith("/") else '"$HOME"'
            command = f"cd -- {directory} && printf '\\0%s\\0' \"$PWD\" && find . -mindepth 1 -maxdepth 1 -type d -print0 | head -z -n 500"
            output, _ = self.run(owner, host, command)
            _, current, *paths = output.decode("utf-8", "replace").split("\0")
            if not current.startswith("/"):
                raise ValueError("远端未返回有效目录")
            return {"current": current, "directories": [{"name": path[2:], "path": current.rstrip("/") + path[1:]}
                                                         for path in sorted(paths, key=str.casefold) if path.startswith("./")]}
        if action in {"browse-files", "search-files"}:
            requested = string(data, "path") or "~"
            query = string(data, "query", 256).strip()
            if action == "search-files" and (not query or (not requested.startswith("/") and requested != "~")):
                raise ValueError("请输入搜索目录和文件名关键词")
            if requested not in {"", "~"} and not requested.startswith("/"):
                raise ValueError("请输入以 / 开头的远端目录")
            directory = '"$HOME"' if requested in {"", "~"} else shlex.quote(requested)
            if action == "browse-files":
                script = f'''cd -- {directory} && printf '\\0RDT_FILES\\0%s\\0' "$PWD" && find . -mindepth 1 -maxdepth 1 -type d -printf 'D\\0%f\\0' && find . -mindepth 1 -maxdepth 1 -type f -printf 'F\\0%f\\0%s\\0' '''
            else:
                script = f'''cd -- {directory} && find "$PWD" -type f -iname {shlex.quote("*" + query + "*")} -printf '%p\\0%s\\0' 2>/dev/null | head -z -n 1000'''
            output, _ = self.run(owner, host, script, timeout=90)
            fields = output.decode("utf-8", "replace").split("\0")
            if action == "browse-files":
                marker = "RDT_FILES"
                try: start = fields.index(marker)
                except ValueError as exc: raise ValueError("远端未返回有效目录列表") from exc
                current = fields[start + 1]
                if not current.startswith("/"): raise ValueError("远端未返回有效目录")
                prefix = current.rstrip("/") + "/"; dirs, files = [], []; i = start + 2
                while i < len(fields):
                    kind = fields[i]; i += 1
                    if kind == "D" and i < len(fields):
                        name = fields[i]; i += 1
                        if name: dirs.append({"name": name, "path": prefix + name})
                    elif kind == "F" and i + 1 < len(fields):
                        name, size = fields[i:i+2]; i += 2
                        if name: files.append({"name": name, "path": prefix + name, "size": int(size) if size.isdigit() else 0})
                    else: break
                return {"current": current, "directories": sorted(dirs, key=lambda x: x["name"].casefold()), "files": sorted(files, key=lambda x: x["name"].casefold())}
            files = [{"name": Path(fields[i]).name, "path": fields[i], "size": int(fields[i+1]) if fields[i+1].isdigit() else 0}
                     for i in range(0, len(fields)-1, 2) if fields[i].startswith("/")]
            return {"current": requested, "files": files}
        if action == "download":
            path = string(data, "path", 4096)
            if not path.startswith("/"):
                raise ValueError("请输入远端文件的绝对路径")
            quoted = shlex.quote(path)
            size_output, endpoint = self.run(owner, host, f"test -f {quoted} && test -r {quoted} && wc -c < {quoted}")
            try:
                size = int(size_output.strip())
            except ValueError as exc:
                raise ValueError("无法读取远端文件大小") from exc
            if size <= 0:
                raise ValueError("文件为空")
            content, _ = self.run(owner, host, f"cat -- {quoted}", endpoints=[endpoint], timeout=60)
            if len(content) != size:
                raise ValueError("文件传输不完整，请重试")
            return {"file_name": Path(path).name, "size": size, "data": base64.b64encode(content).decode("ascii")}
        if action == "metrics":
            output, _ = self.run(owner, host, host_metrics.REMOTE_COMMAND)
            values = host_metrics.parse_metrics(output.decode("utf-8", "replace"))
            return {"memory": values[0], "cpu": values[1]} if values else {}
        if action == "title":
            session_id = string(data, "session_id", 32)
            kind = string(data, "kind", 10)
            if not re.fullmatch(r"[a-f0-9]{32}", session_id) or kind not in {"codex", "agy"}:
                raise ValueError("无效的会话信息")
            with sqlite3.connect(self.database) as db:
                row = db.execute("SELECT payload FROM account_sessions WHERE user_id=? AND host_id=? AND username=? AND id=?",
                                 (owner[0], host["id"], host["username"], session_id)).fetchone()
            if not row:
                return {}
            directory = json.loads(row[0]).get("directory_path", "")
            output, _ = self.run(owner, host, core.agent_session_title_command(session_id, kind, directory))
            title = output.decode("utf-8", "replace").strip()
            return {"title": title.removeprefix("RDT_TITLE:")[:512] if title.startswith("RDT_TITLE:") else ""}
        return self.quota(owner, host, data)

    def jarvis_complete(self, messages):
        try:
            command = json.loads(os.environ.get("RDT_WEB_JARVIS_CLI", "null"))
        except ValueError:
            command = None
        if not isinstance(command, list) or not command or any(not isinstance(arg, str) or not arg for arg in command):
            raise ValueError("服务管理员尚未配置 Jarvis CLI。可在系统设置中选择 API 驱动。")
        if (not isinstance(messages, list) or not 1 <= len(messages) <= 64
                or any(not isinstance(message, dict) or message.get("role") not in ("system", "user", "assistant")
                       or not isinstance(message.get("content"), str) for message in messages)):
            raise ValueError("无效的 Jarvis 对话请求。")
        prompt = json.dumps([{"role": message["role"], "content": message["content"]} for message in messages], ensure_ascii=False)
        if len(prompt) > 512 * 1024:
            raise ValueError("Jarvis 请求内容过长。")
        effective_command = list(command)
        if Path(effective_command[0]).stem.lower() in {"codex", "codex2", "codx"} and "exec" in effective_command[1:]:
            exec_idx = effective_command.index("exec", 1) + 1
            extra = []
            if not any("mcp_servers=" in arg for arg in effective_command):
                extra.extend(["-c", "mcp_servers={}"])
            for feature in ("shell_tool", "apps"):
                if feature not in effective_command:
                    extra.extend(["--disable", feature])
            if extra:
                effective_command[exec_idx:exec_idx] = extra
        if not self.jarvis_slots.acquire(blocking=False):
            raise ValueError("Jarvis CLI 正忙，请稍后重试。")
        try:
            with tempfile.TemporaryDirectory(prefix="rdt-web-jarvis-") as directory:
                process = subprocess.run(effective_command, cwd=directory, input=prompt, encoding="utf-8", errors="replace",
                                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=90)
        except subprocess.TimeoutExpired as error:
            raise ValueError("服务端 Jarvis CLI 响应超时。") from error
        except OSError as error:
            raise ValueError("无法启动服务端 Jarvis CLI，请联系服务管理员。") from error
        finally:
            self.jarvis_slots.release()
        if process.returncode or len(process.stdout) > 65536:
            raise ValueError("服务端 Jarvis CLI 返回失败或响应过长。")
        return {"result": process.stdout}

    @staticmethod
    def _normalize_public_jarvis_endpoint(raw):
        value = str(raw or "").strip()
        parsed = urlsplit(value)
        if (parsed.scheme != "https" or not parsed.hostname
                or parsed.username or parsed.password or parsed.fragment):
            raise ValueError("仅支持公网 HTTPS 模型 API 地址。")
        try:
            port = parsed.port or 443
        except ValueError as exc:
            raise ValueError("模型 API 端口无效。") from exc
        if not 1 <= port <= 65535:
            raise ValueError("模型 API 端口无效。")
        path = parsed.path.rstrip("/")
        if re.search(r"/chat/completions$", path, re.I):
            pass
        elif not path:
            path = "/chat/completions" if parsed.hostname.lower() == "api.deepseek.com" else "/v1/chat/completions"
        else:
            path = path + "/chat/completions"
        return urlunsplit((parsed.scheme, parsed.netloc, path, parsed.query, "")), parsed.hostname, port

    @staticmethod
    def _resolve_public_ips(hostname, port):
        try:
            infos = socket.getaddrinfo(hostname, port, type=socket.SOCK_STREAM)
        except OSError as exc:
            raise ValueError("无法解析模型 API 域名。") from exc
        ips = []
        for family, _, _, _, sockaddr in infos:
            if family not in (socket.AF_INET, socket.AF_INET6):
                continue
            raw_ip = sockaddr[0].split("%", 1)[0]
            addr = ipaddress.ip_address(raw_ip)
            if (not addr.is_global or addr.is_private or addr.is_loopback
                    or addr.is_link_local or addr.is_multicast or addr.is_reserved or addr.is_unspecified):
                raise ValueError("服务端仅允许代理公网 HTTPS 模型接口。")
            if raw_ip not in ips:
                ips.append(raw_ip)
        if not ips:
            raise ValueError("无法解析模型 API 地址。")
        return ips

    @staticmethod
    def _extract_api_content(data):
        choice = (data.get("choices") or [None])[0] if isinstance(data, dict) else None
        message = choice.get("message") if isinstance(choice, dict) else None
        if not isinstance(message, dict):
            raise ValueError("模型 API 响应格式无效。")
        content = message.get("content")
        if isinstance(content, list):
            content = "".join(
                part.get("text", "")
                for part in content
                if isinstance(part, dict) and isinstance(part.get("text"), str)
            )
        if isinstance(content, str) and content.strip():
            return content
        raw_tool_calls = message.get("tool_calls")
        if isinstance(raw_tool_calls, list) and raw_tool_calls:
            return json.dumps({"tool_calls": raw_tool_calls}, ensure_ascii=False)
        raise ValueError("模型 API 回复为空。")

    def _post_public_https_json(self, endpoint_url, hostname, port, target_ip, headers, payload):
        parts = urlsplit(endpoint_url)
        request_target = parts.path or "/chat/completions"
        if parts.query:
            request_target += "?" + parts.query
        context = ssl.create_default_context()

        class PinnedHTTPSConnection(http.client.HTTPSConnection):
            def connect(self_conn):
                sock = socket.create_connection((target_ip, port), self_conn.timeout)
                self_conn.sock = context.wrap_socket(sock, server_hostname=hostname)

        conn = PinnedHTTPSConnection(hostname, port=port, timeout=90)
        try:
            conn.request("POST", request_target, body=json.dumps(payload, ensure_ascii=False).encode("utf-8"), headers=headers)
            response = conn.getresponse()
            raw_body = response.read(4 * 1024 * 1024)
            return response.status, raw_body
        finally:
            conn.close()

    def jarvis_api_complete(self, data):
        endpoint_url, hostname, port = self._normalize_public_jarvis_endpoint(data.get("endpoint"))
        model = str(data.get("model") or "").strip()
        if not model or len(model) > 256 or re.search(r"[\r\n\0]", model):
            raise ValueError("请填写 API 模型名称。")
        key = data.get("key") or ""
        if not isinstance(key, str) or len(key) > 4096 or re.search(r"[\r\n\0]", key):
            raise ValueError("无效的 API Key。")
        key = key.strip()
        messages = data.get("messages")
        if (not isinstance(messages, list) or not 1 <= len(messages) <= 64
                or any(not isinstance(m, dict) or m.get("role") not in ("system", "user", "assistant")
                       or not isinstance(m.get("content"), str) for m in messages)):
            raise ValueError("无效的 Jarvis 对话请求。")
        clean_messages = [{"role": m["role"], "content": m["content"]} for m in messages]
        if len(json.dumps(clean_messages, ensure_ascii=False)) > 480 * 1024:
            raise ValueError("Jarvis 请求内容过长。")

        ips = self._resolve_public_ips(hostname, port)
        headers = {
            "Host": urlsplit(endpoint_url).netloc,
            "Content-Type": "application/json",
            "Accept": "application/json",
        }
        if key:
            headers["Authorization"] = "Bearer " + key

        if not self.jarvis_api_slots.acquire(blocking=False):
            raise ValueError("模型 API 请求正忙，请稍后重试。")
        try:
            for include_compat in (True, False):
                payload = {"model": model, "messages": clean_messages, "stream": False}
                if include_compat:
                    payload["response_format"] = {"type": "json_object"}
                    if hostname.lower() == "api.deepseek.com":
                        payload["thinking"] = {"type": "disabled"}
                    elif "siliconflow" in hostname.lower():
                        payload["enable_thinking"] = False
                try:
                    status, raw_body = self._post_public_https_json(endpoint_url, hostname, port, ips[0], headers, payload)
                except OSError as exc:
                    raise ValueError("模型 API 连接失败或响应超时。") from exc
                if not 200 <= status < 300:
                    detail = ""
                    try:
                        err = (json.loads(raw_body.decode("utf-8", errors="replace")).get("error") or {}).get("message")
                        if isinstance(err, str) and err.strip():
                            detail = "：" + " ".join(err.split())[:160]
                    except Exception:
                        pass
                    if include_compat and status in (400, 422) and any(
                        tok in detail.lower() for tok in (
                            "response_format", "json_object", "thinking", "enable_thinking",
                            "unsupported", "not support", "unrecognized", "unknown", "extra", "additional",
                        )
                    ):
                        continue
                    hint = "（当前网页会话未设置 API Key，请在 Jarvis 模型设置中填写）" if status == 401 and not key else ""
                    raise ValueError(f"模型 API 返回 HTTP {status}{detail}。{hint}")
                try:
                    parsed = json.loads(raw_body)
                except ValueError as exc:
                    raise ValueError("模型 API 响应格式无效。") from exc
                return {"result": self._extract_api_content(parsed)}
            raise ValueError("模型 API 请求失败。")
        finally:
            self.jarvis_api_slots.release()

    def quota(self, owner, host, data):
        kind, executable = core.quota_agent(string(data, "command"))
        if not kind:
            return {"windows": []}
        # Execute the configured Agent only if this host has that preset.
        with sqlite3.connect(self.database) as db:
            row = db.execute("SELECT payload FROM account_agents WHERE user_id=? AND host_id=?",
                             (owner[0], host["id"])).fetchone()
        allowed = json.loads(row[0]) if row else core.DEFAULT_AGENTS
        if not any(item["command"] == data["command"] for item in allowed):
            return {"windows": []}
        argv_tail = '-p "/usage" --output-format json' if kind == "agy" else "app-server --listen stdio://"
        command = core.quota_remote_command(None, executable, argv_tail)
        _, endpoint = self.run(owner, host, "true")
        argv, env = self.ssh(owner, host, endpoint, command)
        return {"windows": [{"label": "7d" if mins == 10080 else f"{mins // 60}h" if mins % 60 == 0 else f"{mins}min",
                             "remaining": percent, "reset": reset}
                            for mins, percent, reset in core.read_quota_from_argv(kind, argv, env)]}

    def upload(self, owner, term, data):
        raw_data = data.get("data", "")
        if not isinstance(raw_data, str) or "\0" in raw_data:
            raise ValueError("无效的字段 data")
        content = base64.b64decode(raw_data, validate=True)
        if not content:
            raise ValueError("文件为空")
        if data.get("image") is True:
            command = core.image_upload_command(".jpg")
            instruction = "请查看这张图片："
        else:
            extension = Path(string(data, "file_name", 256)).suffix.lower()
            command = core.file_upload_command(extension if re.fullmatch(r"\.[a-z0-9]{1,15}", extension) else "")
            file_name = Path(string(data, "file_name", 256)).name
            instruction = f"请查看文件 {shlex.quote(file_name)}："
        output, _ = self.run(owner, term.host, command, data=content, endpoints=[term.endpoint], timeout=60)
        parts = output.split(b"\0")
        path = parts[-2].decode("utf-8", "replace") if len(parts) >= 3 and parts[-1] == b"" else ""
        if not path.startswith("/") or "\r" in path or "\n" in path:
            raise ValueError("远端未返回有效的文件路径")
        prompt = " ".join(string(data, "prompt", 4000).split())
        message = (prompt + " " if prompt else "") + instruction + shlex.quote(path)
        term.send((message + "\r").encode())
        return {"path": path}
