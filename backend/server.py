#!/usr/bin/env python3
"""Small authenticated, persistent registry of remote terminal sessions."""
import argparse
import base64
from datetime import datetime, timezone
import hmac
import hashlib
import json
import os
import re
import secrets
import shlex
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qsl, urlencode, urlsplit
from urllib.request import ProxyHandler, Request, build_opener

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from backend.web_terminal import WebTerminals
from backend.credentials import (
    ensure_credentials_table,
    load_all_host_credentials,
    load_host_credential,
    migrate_host_credential_in_tx,
    save_host_credential,
    saved_host_credential_ids,
)

MAX_BODY = 65536
MAX_MEMORY_BODY = 2 * 1024 * 1024
FIELDS = ("id", "directory_path", "directory_name", "agent_name", "agent_command", "display_name")
OPTIONAL_SESSION_FIELDS = ("title_source",)
WORKSPACE_FIELDS = ("id", "name", "path", "icon")
AGENT_FIELDS = ("id", "name", "command", "icon")
MEMORY_CATEGORIES = {"profile", "preference", "project", "decision", "goal", "environment", "general"}
MEM0_DEFAULT_URL = "http://192.168.20.45:8888"
READER_CONNECTIONS = {}
READER_CONNECTIONS_LOCK = threading.RLock()
READER_CREDENTIALS = {}
READER_CONNECTION_TTL = 15 * 60

# Run on the SSH host. Only use the thread bound to this shared session.
READER_CODEX_HISTORY_SCRIPT = r"""
from collections import deque
import json
import os
import re
import sys
from pathlib import Path

home = Path.home()
mapping = home / ".remote-dev-terminal" / "agent-sessions" / sys.argv[1]
try:
    thread = mapping.read_text(encoding="utf-8").strip().replace("-", "").lower()
except OSError:
    sys.exit(0)
if not re.fullmatch(r"[0-9a-f]{32}", thread):
    sys.exit(0)
thread = "-".join((thread[:8], thread[8:12], thread[12:16], thread[16:20], thread[20:]))
homes = [home / ".codex", *home.glob(".codex-*")]
if os.environ.get("CODEX_HOME"):
    homes.insert(0, Path(os.environ["CODEX_HOME"]).expanduser())
for root in homes:
    for path in (root / "sessions").glob("*/*/*/rollout-*-" + thread + ".jsonl"):
        lines = deque(maxlen=600)
        try:
            with path.open(encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    try:
                        row = json.loads(line)
                    except ValueError:
                        continue
                    if not isinstance(row, dict) or row.get("type") != "response_item":
                        continue
                    message = row.get("payload")
                    if not isinstance(message, dict) or message.get("type") != "message":
                        continue
                    role = message.get("role")
                    if role not in ("user", "assistant"):
                        continue
                    parts = message.get("content")
                    if not isinstance(parts, list):
                        continue
                    kind = "input_text" if role == "user" else "output_text"
                    body = "\n".join(part["text"] for part in parts if isinstance(part, dict)
                                     and part.get("type") == kind and isinstance(part.get("text"), str)).strip()
                    if body:
                        lines.append("用户" if role == "user" else "Codex")
                        lines.extend(body.split("\n"))
                        lines.append("")
        except OSError:
            continue
        print("\n".join(lines))
        sys.exit(0)
"""


def reader_tmux_target(session_id):
    normalized = str(session_id or "").replace("-", "").lower()
    if not re.fullmatch(r"[0-9a-f]{32}", normalized):
        raise ValueError("invalid session id")
    return "rdt_" + normalized[:18]


def reader_ssh_endpoints(host):
    endpoints = []
    for address_key, port_key in (("lan_address", "lan_port"), ("external_address", "external_port")):
        address = str(host.get(address_key, "")).strip()
        if not address or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9:.%_-]{0,252}", address):
            continue
        try:
            port = int(host.get(port_key, host.get("port")))
        except (TypeError, ValueError):
            continue
        if 1 <= port <= 65535 and (address, port) not in endpoints:
            endpoints.append((address, port))
    if not endpoints:
        raise ValueError("主机没有可用的 SSH 地址和端口")
    return endpoints


def reader_ssh(connection, remote_command):
    username = connection["username"]
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._-]{0,127}", username):
        return 255, "SSH 用户名格式不支持"
    errors = []
    password = connection.get("password", "")
    endpoints = connection["endpoints"]
    preferred = connection.get("preferred_endpoint", 0)
    order = list(range(len(endpoints)))
    if preferred in order:
        order.remove(preferred)
        order.insert(0, preferred)
    for endpoint_index in order:
        address, port = endpoints[endpoint_index]
        env = os.environ.copy()
        askpass_path = ""
        args = [
            "ssh", "-T", "-p", str(port),
            "-o", "ControlMaster=auto",
            "-o", "ControlPath=" + connection["control_path"],
            "-o", "ControlPersist=900",
            "-o", "ConnectTimeout=8",
            "-o", "ConnectionAttempts=1",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
        ]
        if password:
            try:
                with tempfile.NamedTemporaryFile("w", encoding="utf-8", prefix="rdt-reader-askpass-", delete=False) as helper:
                    askpass_path = helper.name
                    helper.write("#!/bin/sh\nprintf '%s\\n' \"$RDT_READER_SSH_PASSWORD\"\n")
                os.chmod(askpass_path, 0o700)
            except OSError:
                return 500, "无法准备 SSH 登录"
            env["SSH_ASKPASS"] = askpass_path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = "rdt-reader"
            env["RDT_READER_SSH_PASSWORD"] = password
            args += ["-o", "BatchMode=no", "-o", "PreferredAuthentications=password,keyboard-interactive,publickey", "-o", "NumberOfPasswordPrompts=1"]
        else:
            args += ["-o", "BatchMode=yes"]
        args += [username + "@" + address, remote_command]
        try:
            result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    timeout=18, env=env, check=False)
        except subprocess.TimeoutExpired:
            errors.append("SSH 连接超时")
            continue
        except OSError:
            return 500, "系统没有可用的 SSH 客户端"
        finally:
            if askpass_path:
                try:
                    os.unlink(askpass_path)
                except OSError:
                    pass
        if result.returncode == 0:
            connection["preferred_endpoint"] = endpoint_index
            return 0, result.stdout.decode("utf-8", "replace")
        error_text = result.stderr.decode("utf-8", "replace")[-2048:]
        if "Permission denied" in error_text or "Authentication failed" in error_text:
            errors.append("SSH 认证失败，请检查登录页填写的主机 SSH 密码")
        elif "RDT_SESSION_NOT_FOUND" in error_text:
            errors.append("这个共享 tmux 实例已不存在")
        elif "Could not resolve hostname" in error_text:
            errors.append("无法解析主机地址 " + address)
        elif "Connection timed out" in error_text or "Connection refused" in error_text or "No route to host" in error_text:
            errors.append("无法连接 " + address + ":" + str(port))
        else:
            errors.append(error_text.strip() or "SSH 连接失败")
    return 502, errors[-1] if errors else "SSH 连接失败"


def reader_capture(connection, target):
    status, screen = reader_ssh(connection, "tmux has-session -t " + target +
                               " 2>/dev/null || { echo RDT_SESSION_NOT_FOUND >&2; exit 20; }; "
                               "tmux capture-pane -p -S - -t " + target)
    if status:
        return status, screen, ""
    now = time.monotonic()
    if now >= connection.get("history_refresh_at", 0):
        command = "python3 -c " + shlex.quote(READER_CODEX_HISTORY_SCRIPT) + " " + shlex.quote(connection["session_id"])
        history_status, history = reader_ssh(connection, command)
        if not history_status:
            connection["history"] = history
        connection["history_refresh_at"] = time.monotonic() + 15
    return 0, screen, connection.get("history", "")


def reader_close_ssh(connection):
    endpoint_index = connection.get("preferred_endpoint", 0)
    if endpoint_index >= len(connection.get("endpoints", [])):
        return
    address, port = connection["endpoints"][endpoint_index]
    try:
        subprocess.run(
            ["ssh", "-S", connection["control_path"], "-O", "exit", "-p", str(port),
             "-o", "BatchMode=yes", connection["username"] + "@" + address],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            timeout=3, check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass
    try:
        os.unlink(connection["control_path"])
    except OSError:
        pass


def reader_connection_for(user_id, connection_id):
    now = time.time()
    expired = []
    with READER_CONNECTIONS_LOCK:
        for old_id in [key for key, item in READER_CONNECTIONS.items() if item["expires_at"] < now]:
            expired.append(READER_CONNECTIONS.pop(old_id, None))
        item = READER_CONNECTIONS.get(connection_id)
        if not item or item["user_id"] != user_id:
            result = None
        else:
            item["expires_at"] = now + READER_CONNECTION_TTL
            result = item
            credential = READER_CREDENTIALS.get(user_id)
            if credential and credential["expires_at"] >= now:
                credential["expires_at"] = now + READER_CONNECTION_TTL
    for connection in expired:
        if connection:
            reader_close_ssh(connection)
    return result


def reader_credential_for(user_id):
    now = time.time()
    with READER_CONNECTIONS_LOCK:
        credential = READER_CREDENTIALS.get(user_id)
        if not credential:
            return ""
        if credential["expires_at"] < now:
            READER_CREDENTIALS.pop(user_id, None)
            return ""
        credential["expires_at"] = now + READER_CONNECTION_TTL
        return credential["password"]


def call_mem0(method, path, payload=None):
    """Call the machine-local Mem0 service without exposing its key to clients or logs."""
    base_url = os.environ.get("RDT_MEM0_URL", MEM0_DEFAULT_URL).rstrip("/")
    api_key = os.environ.get("MEM0_API_KEY", "").strip()
    if not api_key:
        key_file = os.environ.get("MEM0_API_KEY_FILE", "/home/agent/.config/mem0/api-key")
        try:
            api_key = Path(key_file).read_text(encoding="utf-8").strip()
        except OSError:
            api_key = ""
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8") if payload is not None else None
    headers = {"Accept": "application/json", "Connection": "close"}
    if body is not None:
        headers["Content-Type"] = "application/json"
    if api_key:
        headers["X-API-Key"] = api_key
    request = Request(base_url + path, data=body, headers=headers, method=method)
    try:
        opener = build_opener(ProxyHandler({}))
        with opener.open(request, timeout=45) as response:
            raw = response.read(1_048_577)
    except HTTPError as error:
        raise RuntimeError(f"Mem0 service returned HTTP {error.code}") from None
    except (URLError, TimeoutError, OSError):
        raise RuntimeError("Mem0 service is unavailable") from None
    if len(raw) > 1_048_576:
        raise RuntimeError("Mem0 response is too large")
    try:
        result = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        raise RuntimeError("Mem0 returned an invalid response") from None
    if not isinstance(result, dict):
        raise RuntimeError("Mem0 returned an invalid response")
    return result


def memory_category(text):
    value = str(text).lower()
    if any(word in value for word in ("喜欢", "偏好", "习惯", "prefer", "favorite")):
        return "preference"
    if any(word in value for word in ("项目", "工作区", "代码库", "仓库", "project", "repository")):
        return "project"
    if any(word in value for word in ("决定", "约定", "规则", "decision", "agreed")):
        return "decision"
    if any(word in value for word in ("目标", "计划", "想要", "goal", "plan")):
        return "goal"
    if any(word in value for word in ("环境", "设备", "主机", "系统", "environment", "device")):
        return "environment"
    if any(word in value for word in ("我叫", "我是", "我的", "家人", "生日", "name is", "my family")):
        return "profile"
    return "general"


def memory_timestamp(value, fallback):
    if isinstance(value, (int, float)):
        return int(value)
    text = str(value or "").strip()
    try:
        return int(text)
    except ValueError:
        try:
            parsed = datetime.fromisoformat(text.replace("Z", "+00:00"))
            if parsed.tzinfo is None:
                parsed = parsed.replace(tzinfo=timezone.utc)
            return int(parsed.timestamp() * 1000)
        except ValueError:
            return fallback


def normalize_memory_result(result, now_ms=None):
    if not isinstance(result, dict):
        return None
    content = str(result.get("memory") or result.get("text") or "").strip()[:2000]
    if not content:
        return None
    metadata = result.get("metadata") if isinstance(result.get("metadata"), dict) else {}
    category = str(metadata.get("category") or memory_category(content))
    if category not in MEMORY_CATEGORIES:
        category = memory_category(content)
    try:
        importance = max(1, min(5, int(metadata.get("importance", 3))))
    except (TypeError, ValueError):
        importance = 3
    now = int(now_ms or time.time() * 1000)
    memory_id = str(result.get("id") or hashlib.sha256(content.casefold().encode()).hexdigest())[:128]
    return {
        "id": memory_id,
        "content": content,
        "category": category,
        "importance": importance,
        "created_at": memory_timestamp(result.get("created_at"), now),
        "updated_at": memory_timestamp(result.get("updated_at"), now),
        "last_recalled_at": 0,
        "recall_count": 0,
        "source": "mem0",
    }


def upsert_short_memory(db, user_id, item):
    db.execute(
        "INSERT INTO jarvis_short_memories(user_id,id,content,category,importance,created_at,updated_at,last_recalled_at,recall_count,source) "
        "VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(user_id,id) DO UPDATE SET "
        "content=CASE WHEN excluded.updated_at >= jarvis_short_memories.updated_at THEN excluded.content ELSE jarvis_short_memories.content END, "
        "category=CASE WHEN excluded.updated_at >= jarvis_short_memories.updated_at THEN excluded.category ELSE jarvis_short_memories.category END, "
        "importance=MAX(jarvis_short_memories.importance,excluded.importance), "
        "created_at=MIN(jarvis_short_memories.created_at,excluded.created_at), updated_at=MAX(jarvis_short_memories.updated_at,excluded.updated_at), "
        "last_recalled_at=MAX(jarvis_short_memories.last_recalled_at,excluded.last_recalled_at), "
        "recall_count=MAX(jarvis_short_memories.recall_count,excluded.recall_count), source=excluded.source",
        (user_id, item["id"], item["content"], item["category"], item["importance"], item["created_at"], item["updated_at"], item["last_recalled_at"], item["recall_count"], item["source"]),
    )


def host_endpoint_keys(host):
    pairs = set()
    for address_key, port_key in (("lan_address", "lan_port"), ("external_address", "external_port")):
        address = str(host.get(address_key, "")).strip().casefold()
        if address:
            raw_port = host.get(port_key, host.get("port"))
            if raw_port is None:
                continue
            try:
                port = int(raw_port)
            except (TypeError, ValueError):
                continue
            if 1 <= port <= 65535:
                pairs.add((address, port))
    if not pairs and host.get("address") and host.get("port") is not None:
        try:
            port = int(host["port"])
        except (TypeError, ValueError):
            port = 0
        if 1 <= port <= 65535:
            pairs.add((str(host["address"]).strip().casefold(), port))
    return pairs


def merge_duplicate_host_profiles(db, user_id, *args):
    rows = db.execute("SELECT host_id, payload FROM account_hosts WHERE user_id=? AND deleted=0 ORDER BY rowid", (user_id,)).fetchall()
    groups = {}
    for host_id, payload in rows:
        try:
            host = json.loads(payload)
            endpoints = tuple(sorted(host_endpoint_keys(host)))
            username = str(host.get("username", "")).casefold()
        except (AttributeError, TypeError, ValueError, json.JSONDecodeError):
            continue
        if endpoints and username:
            groups.setdefault((username, endpoints), []).append((host_id, host))
    for profiles in groups.values():
        if len(profiles) < 2:
            continue
        canonical_id, _ = profiles[0]
        canonical = dict(profiles[-1][1])
        canonical["id"] = canonical_id
        legacy_keys = []
        for _, profile in profiles:
            for key in profile.get("legacy_keys", []):
                if isinstance(key, str) and key not in legacy_keys:
                    legacy_keys.append(key)
        canonical["legacy_keys"] = legacy_keys[:16]
        db.execute("UPDATE account_hosts SET payload=? WHERE user_id=? AND host_id=?", (json.dumps(canonical, ensure_ascii=False), user_id, canonical_id))
        for duplicate_id, duplicate in profiles[1:]:
            old_workspace = db.execute("SELECT payload FROM account_workspaces WHERE user_id=? AND host_id=?", (user_id, duplicate_id)).fetchone()
            current_workspace = db.execute("SELECT payload FROM account_workspaces WHERE user_id=? AND host_id=?", (user_id, canonical_id)).fetchone()
            if old_workspace:
                items = {}
                for item in (json.loads(current_workspace[0]) if current_workspace else []) + json.loads(old_workspace[0]):
                    items[item.get("id") or item.get("path")] = item
                merged = json.dumps(list(items.values()), ensure_ascii=False)
                db.execute("INSERT INTO account_workspaces VALUES (?, ?, ?) ON CONFLICT(user_id, host_id) DO UPDATE SET payload=excluded.payload", (user_id, canonical_id, merged))
                for revision, history_payload in db.execute("SELECT revision, payload FROM workspace_history WHERE user_id=? AND host_id=?", (user_id, duplicate_id)).fetchall():
                    db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, ?, ?)", (user_id, canonical_id, revision, history_payload))
                next_revision = db.execute("SELECT COALESCE(MAX(revision), 0) + 1 FROM workspace_history WHERE user_id=? AND host_id=?", (user_id, canonical_id)).fetchone()[0]
                db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, ?, ?)", (user_id, canonical_id, next_revision, merged))
            old_state = db.execute("SELECT revision, payload FROM account_host_state WHERE user_id=? AND host_id=?", (user_id, duplicate_id)).fetchone()
            if old_state:
                current_state = db.execute("SELECT revision FROM account_host_state WHERE user_id=? AND host_id=?", (user_id, canonical_id)).fetchone()
                if current_state is None:
                    db.execute("INSERT INTO account_host_state VALUES (?, ?, ?, ?)", (user_id, canonical_id, old_state[0], old_state[1]))
                elif old_state[0] > current_state[0]:
                    db.execute("UPDATE account_host_state SET revision=?, payload=? WHERE user_id=? AND host_id=?", (old_state[0], old_state[1], user_id, canonical_id))
            db.execute("INSERT OR IGNORE INTO account_sessions(user_id, host_id, username, id, payload) SELECT user_id, ?, username, id, payload FROM account_sessions WHERE user_id=? AND host_id=?", (canonical_id, user_id, duplicate_id))
            db.execute("DELETE FROM account_sessions WHERE user_id=? AND host_id=?", (user_id, duplicate_id))
            old_agents = db.execute("SELECT payload FROM account_agents WHERE user_id=? AND host_id=?", (user_id, duplicate_id)).fetchone()
            current_agents = db.execute("SELECT payload FROM account_agents WHERE user_id=? AND host_id=?", (user_id, canonical_id)).fetchone()
            if old_agents and not current_agents:
                db.execute("INSERT INTO account_agents VALUES (?, ?, ?)", (user_id, canonical_id, old_agents[0]))
            for revision, agent_payload in db.execute("SELECT revision, payload FROM agent_history WHERE user_id=? AND host_id=?", (user_id, duplicate_id)).fetchall():
                db.execute("INSERT OR IGNORE INTO agent_history VALUES (?, ?, ?, ?)", (user_id, canonical_id, revision, agent_payload))
            migrate_host_credential_in_tx(db, user_id, duplicate_id, canonical_id)
            duplicate["canonical_id"] = canonical_id
            db.execute("UPDATE account_hosts SET payload=?, deleted=1 WHERE user_id=? AND host_id=?", (json.dumps(duplicate, ensure_ascii=False), user_id, duplicate_id))


def workspace_revision(payload):
    return hashlib.sha256((payload if payload is not None else "").encode("utf-8")).hexdigest()


def merge_workspaces(base, current, incoming, order_changed=None):
    base_by_id = {item["id"]: item for item in base}
    current_by_id = {item["id"]: item for item in current}
    incoming_by_id = {item["id"]: item for item in incoming}
    merged = {}
    for item_id in base_by_id.keys() | current_by_id.keys() | incoming_by_id.keys():
        before, remote, local = base_by_id.get(item_id), current_by_id.get(item_id), incoming_by_id.get(item_id)
        if local == before:
            value = remote
        elif remote == before or local == remote:
            value = local
        elif remote is None:
            value = local
        else:
            value = local
        if value is not None:
            merged[item_id] = value
    base_order = [item["id"] for item in base if item["id"] in merged]
    remote_order = [item["id"] for item in current if item["id"] in merged]
    local_order = [item["id"] for item in incoming if item["id"] in merged]
    base_ids = set(base_order)
    remote_ids = set(remote_order)
    local_ids = set(local_order)
    remote_existing = [item_id for item_id in remote_order if item_id in base_ids]
    local_existing = [item_id for item_id in local_order if item_id in base_ids]
    remote_reordered = remote_existing != base_order
    local_reordered = local_existing != base_order
    if order_changed is False:
        # A normal add/edit/delete sends the complete local list, but does not
        # claim ownership of its order. Keep the server order and append new
        # local entries in the order supplied by the client.
        order = remote_order + [item_id for item_id in local_order if item_id not in remote_ids]
    elif order_changed is True:
        # Reorder is an explicit user action. Apply that order to items known
        # to the server, while retaining concurrent additions after it.
        order = local_order + [item_id for item_id in remote_order if item_id not in local_ids]
    elif not base_order and remote_ids.issubset(local_ids):
        order = local_order
    elif not remote_reordered and local_reordered:
        order = local_order + [item_id for item_id in remote_order if item_id not in local_ids]
    elif remote_reordered and not local_reordered:
        order = remote_order + [item_id for item_id in local_order if item_id not in remote_ids]
    elif local_reordered and remote_reordered:
        order = local_order + [item_id for item_id in remote_order if item_id not in local_ids]
    else:
        order = remote_order + [item_id for item_id in local_order if item_id not in remote_ids]
    order += [item_id for item_id in merged if item_id not in order]
    return [merged[item_id] for item_id in order]


merge_agents = merge_workspaces


def create_server(address, database, token=None, *, enable_web=False, memory_maintenance_enabled=True):
    database = str(database)
    web_terminals = WebTerminals(database, reader_ssh_endpoints) if enable_web else None
    memory_consolidation_lock = threading.Lock()
    memory_consolidation_users = set()
    memory_consolidation_force_users = set()
    with sqlite3.connect(database) as db:
        db.execute("CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, payload TEXT NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS host_sessions (host_id TEXT NOT NULL, username TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(host_id, username, id))")
        db.execute("CREATE TABLE IF NOT EXISTS host_state (host_id TEXT PRIMARY KEY, revision INTEGER NOT NULL, payload TEXT NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS workspaces (host_id TEXT PRIMARY KEY, payload TEXT NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS agents (host_id TEXT PRIMARY KEY, payload TEXT NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS users (id INTEGER PRIMARY KEY, username TEXT UNIQUE NOT NULL, salt BLOB NOT NULL, password_hash BLOB NOT NULL, must_change INTEGER NOT NULL DEFAULT 0, is_admin INTEGER NOT NULL DEFAULT 0, theme TEXT NOT NULL DEFAULT '')")
        try:
            db.execute("ALTER TABLE users ADD COLUMN must_change INTEGER NOT NULL DEFAULT 0")
        except sqlite3.OperationalError:
            pass
        try:
            db.execute("ALTER TABLE users ADD COLUMN is_admin INTEGER NOT NULL DEFAULT 0")
        except sqlite3.OperationalError:
            pass
        try:
            db.execute("ALTER TABLE users ADD COLUMN theme TEXT NOT NULL DEFAULT ''")
        except sqlite3.OperationalError:
            pass
        db.execute("CREATE TABLE IF NOT EXISTS auth_tokens (token_hash BLOB PRIMARY KEY, user_id INTEGER NOT NULL, expires_at INTEGER NOT NULL)")
        db.execute("CREATE TABLE IF NOT EXISTS account_sessions (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, username TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, host_id, username, id))")
        db.execute("CREATE TABLE IF NOT EXISTS account_workspaces (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, host_id))")
        db.execute("CREATE TABLE IF NOT EXISTS workspace_history (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, revision INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, host_id, revision))")
        db.execute("CREATE TABLE IF NOT EXISTS account_agents (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, host_id))")
        db.execute("CREATE TABLE IF NOT EXISTS agent_history (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, revision INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, host_id, revision))")
        db.execute("CREATE TABLE IF NOT EXISTS account_host_state (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, revision INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, host_id))")
        db.execute("CREATE TABLE IF NOT EXISTS account_hosts (user_id INTEGER NOT NULL, host_id TEXT NOT NULL, payload TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(user_id, host_id))")
        ensure_credentials_table(db)
        db.execute("CREATE TABLE IF NOT EXISTS account_operation_logs (user_id INTEGER NOT NULL, id TEXT NOT NULL, created_at INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(user_id, id))")
        db.execute("CREATE TABLE IF NOT EXISTS jarvis_short_memories (user_id INTEGER NOT NULL, id TEXT NOT NULL, content TEXT NOT NULL, category TEXT NOT NULL, importance INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, last_recalled_at INTEGER NOT NULL DEFAULT 0, recall_count INTEGER NOT NULL DEFAULT 0, source TEXT NOT NULL DEFAULT 'jarvis', PRIMARY KEY(user_id, id))")
        db.execute("CREATE INDEX IF NOT EXISTS idx_jarvis_short_memories_user_rank ON jarvis_short_memories(user_id, importance DESC, updated_at DESC)")
        db.execute("CREATE TABLE IF NOT EXISTS jarvis_memory_turns (user_id INTEGER NOT NULL, id TEXT NOT NULL, created_at INTEGER NOT NULL, user_text TEXT NOT NULL, assistant_text TEXT NOT NULL, PRIMARY KEY(user_id, id))")
        db.execute("CREATE INDEX IF NOT EXISTS idx_jarvis_memory_turns_user_time ON jarvis_memory_turns(user_id, created_at ASC)")
        db.execute("CREATE TABLE IF NOT EXISTS jarvis_memory_recalls (user_id INTEGER NOT NULL, memory_id TEXT NOT NULL, recall_count INTEGER NOT NULL DEFAULT 0, last_recalled_at INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(user_id, memory_id))")
        db.execute("CREATE TABLE IF NOT EXISTS jarvis_memory_namespaces (user_id INTEGER PRIMARY KEY, namespace TEXT NOT NULL UNIQUE)")
        db.execute("CREATE INDEX IF NOT EXISTS idx_operation_logs_user_time ON account_operation_logs(user_id, created_at DESC)")
        db.execute("UPDATE users SET must_change = 0 WHERE must_change != 0")
        if db.execute("SELECT COUNT(*) FROM users").fetchone()[0] == 0:
            username = os.environ.get("RDT_SYNC_BOOTSTRAP_USERNAME", "lirui").strip().lower()
            password = os.environ.get("RDT_SYNC_BOOTSTRAP_PASSWORD", "123123")
            if not re.fullmatch(r"[a-z0-9_.-]{3,64}", username):
                raise ValueError("RDT_SYNC_BOOTSTRAP_USERNAME must be 3–64 lowercase letters, digits, dots, underscores, or hyphens")
            if not isinstance(password, str) or not 6 <= len(password) <= 1024:
                raise ValueError("RDT_SYNC_BOOTSTRAP_PASSWORD must be 6–1024 characters")
            salt = secrets.token_bytes(16)
            password_hash = hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1, dklen=32)
            db.execute("INSERT INTO users(username, salt, password_hash, must_change, is_admin) VALUES (?, ?, ?, 0, 1)", (username, salt, password_hash))

    def memory_items_for(user_id, limit=512):
        with sqlite3.connect(database) as db:
            rows = db.execute(
                "SELECT id, content, category, importance, created_at, updated_at, last_recalled_at, recall_count, source "
                "FROM jarvis_short_memories WHERE user_id=? ORDER BY importance DESC, updated_at DESC LIMIT ?",
                (user_id, max(1, min(512, int(limit)))),
            ).fetchall()
        keys = ("id", "content", "category", "importance", "created_at", "updated_at", "last_recalled_at", "recall_count", "source")
        return [dict(zip(keys, row)) for row in rows]

    def memory_namespace(user_id):
        with sqlite3.connect(database) as db:
            namespace = "rdt-" + uuid.uuid4().hex
            db.execute("INSERT OR IGNORE INTO jarvis_memory_namespaces(user_id,namespace) VALUES(?,?)", (user_id, namespace))
            return db.execute("SELECT namespace FROM jarvis_memory_namespaces WHERE user_id=?", (user_id,)).fetchone()[0]

    def consolidate_memory_turns(user_id, force=False):
        now = int(time.time() * 1000)
        with sqlite3.connect(database) as db:
            rows = db.execute(
                "SELECT id, created_at, user_text, assistant_text FROM jarvis_memory_turns WHERE user_id=? ORDER BY created_at ASC LIMIT 20",
                (user_id,),
            ).fetchall()
        if not rows:
            return {"consolidated": False, "memories": []}
        should_run = force or len(rows) >= 5 or (len(rows) >= 2 and now - int(rows[0][1]) >= 24 * 60 * 60 * 1000)
        if not should_run:
            return {"consolidated": False, "memories": []}
        messages = []
        for _, _, user_text, assistant_text in rows:
            messages.append({"role": "user", "content": user_text})
            if assistant_text:
                messages.append({"role": "assistant", "content": assistant_text})
        response = call_mem0("POST", "/v1/memories", {
            "messages": messages,
            "infer": True,
            "user_id": memory_namespace(user_id),
            "agent_id": "jarvis",
            "metadata": {"source": "jarvis_voice", "tier": "long", "category": "general"},
        })
        raw_results = response.get("results", [])
        memories = []
        with sqlite3.connect(database) as db:
            for result in raw_results if isinstance(raw_results, list) else []:
                if not isinstance(result, dict):
                    continue
                memory_id = str(result.get("id") or "")[:128]
                event = str(result.get("event") or "").upper()
                if memory_id and event == "DELETE":
                    db.execute("DELETE FROM jarvis_short_memories WHERE user_id=? AND id=?", (user_id, memory_id))
                    continue
                item = normalize_memory_result(result)
                if item is not None:
                    upsert_short_memory(db, user_id, item)
                    memories.append(item)
            db.executemany("DELETE FROM jarvis_memory_turns WHERE user_id=? AND id=?", [(user_id, row[0]) for row in rows])
            db.execute(
                "DELETE FROM jarvis_short_memories WHERE user_id=? AND id NOT IN "
                "(SELECT id FROM jarvis_short_memories WHERE user_id=? ORDER BY importance DESC, updated_at DESC LIMIT 512)",
                (user_id, user_id),
            )
        return {"consolidated": True, "memories": memories}

    def schedule_memory_consolidation(user_id, force=False):
        with memory_consolidation_lock:
            if user_id in memory_consolidation_users:
                if force:
                    memory_consolidation_force_users.add(user_id)
                return
            memory_consolidation_users.add(user_id)

        def worker():
            should_force = force
            while True:
                try:
                    consolidate_memory_turns(user_id, force=should_force)
                except Exception:
                    # Keep candidates for retry on a later turn; never log conversation content or service keys.
                    pass
                with memory_consolidation_lock:
                    should_force = user_id in memory_consolidation_force_users
                    memory_consolidation_force_users.discard(user_id)
                    if should_force:
                        continue
                    memory_consolidation_users.discard(user_id)
                    return

        threading.Thread(target=worker, name="jarvis-memory-consolidation", daemon=True).start()

    class Handler(BaseHTTPRequestHandler):
        def serve_frontend_asset(self, path):
            reader_assets = {
                "/reader": ("index.html", "text/html; charset=utf-8"),
                "/reader/": ("index.html", "text/html; charset=utf-8"),
                "/reader/app.js": ("app.js", "application/javascript; charset=utf-8"),
                "/reader/style.css": ("style.css", "text/css; charset=utf-8"),
            }
            web_assets = {
                "/web": ("web-terminal", "index.html", "text/html"),
                "/web/": ("web-terminal", "index.html", "text/html"),
                "/web/bridge.js": ("web-terminal", "app.js", "application/javascript"),
                "/web/web.css": ("web-terminal", "style.css", "text/css"),
                "/web/app.js": ("windows/native/www", "app.js", "application/javascript"),
                **{f"/web/{name}.css": ("windows/native/www", f"{name}.css", "text/css")
                   for name in ("app", "layout", "scale", "xterm", "jarvis")},
            }
            asset = web_assets.get(path) if web_terminals else None
            if web_terminals and not asset and (icon := re.fullmatch(r"/web/agent-icons/([a-z0-9-]+\.png)", path)):
                asset = ("assets/agent-icons", icon[1], "image/png")
            is_web = asset is not None
            if not asset and (reader_asset := reader_assets.get(path)):
                filename, content_type = reader_asset
                asset = ("kindle-reader", filename, content_type)
            if asset is None:
                return False
            directory, filename, content_type = asset
            try:
                body = (Path(__file__).resolve().parent.parent / directory / filename).read_bytes()
            except OSError:
                self.send_error(404)
                return True
            self.send_response(200)
            self.send_header("Content-Type", content_type + "; charset=utf-8"
                             if is_web and not content_type.startswith("image/") else content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            styles = "'self' 'unsafe-inline'" if is_web else "'self'"
            images = "'self' data: blob:" if is_web else "'self' data:"
            connections = "'self' https: http://localhost:* http://127.0.0.1:* http://[::1]:*" if is_web else "'self'"
            self.send_header("Content-Security-Policy", f"default-src 'self'; script-src 'self'; style-src {styles}; connect-src {connections}; img-src {images}; object-src 'none'; base-uri 'none'; frame-ancestors 'none'")
            self.end_headers()
            self.wfile.write(body)
            return True

        def issue_token(self, user_id):
            raw = secrets.token_urlsafe(36)
            digest = hashlib.sha256(raw.encode()).digest()
            expiry = int(time.time()) + 30 * 24 * 60 * 60
            with sqlite3.connect(database) as db:
                db.execute("INSERT INTO auth_tokens VALUES (?, ?, ?)", (digest, user_id, expiry))
            return raw, expiry

        def authenticate(self):
            supplied = self.headers.get("Authorization", "")
            bearer = supplied[7:] if supplied.startswith("Bearer ") else ""
            if not bearer:
                return False
            digest = hashlib.sha256(bearer.encode()).digest()
            with sqlite3.connect(database) as db:
                row = db.execute("SELECT user_id, expires_at FROM auth_tokens WHERE token_hash = ?", (digest,)).fetchone()
                if row and row[1] >= int(time.time()):
                    self.user_id = row[0]
                    account = db.execute("SELECT must_change FROM users WHERE id = ?", (self.user_id,)).fetchone()
                    self.must_change = bool(account and account[0])
                    return True
                if row:
                    db.execute("DELETE FROM auth_tokens WHERE token_hash = ?", (digest,))
            return False

        def log_message(self, format, *args):
            # Do not log request headers or credentials.
            super().log_message(format, *args)

        def reply(self, status, payload):
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def authorized(self):
            if not self.authenticate():
                self.reply(401, {"error": "unauthorized"})
                return False
            return True

        def admin_authorized(self):
            if not self.authorized(): return False
            with sqlite3.connect(database) as db:
                row = db.execute("SELECT is_admin FROM users WHERE id = ?", (self.user_id,)).fetchone()
            if not row or not row[0]:
                self.reply(403, {"error": "administrator required"})
                return False
            return True

        def auth_request(self, register=False):
            try:
                length = int(self.headers.get("Content-Length", "-1"))
                if length < 0 or length > 8192:
                    raise ValueError()
                data = json.loads(self.rfile.read(length))
                username, password = data.get("username", "").strip().lower(), data.get("password", "")
                if not isinstance(username, str) or not re.fullmatch(r"[a-z0-9_.-]{3,64}", username):
                    raise ValueError("用户名需为 3–64 位字母、数字、点、下划线或连字符")
                min_password = 8 if register else 6
                if not isinstance(password, str) or not min_password <= len(password) <= 1024:
                    raise ValueError(f"密码长度需为 {min_password}–1024 个字符")
            except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError) as exc:
                return self.reply(400, {"error": str(exc) or "invalid credentials"})
            with sqlite3.connect(database) as db:
                row = db.execute("SELECT id, salt, password_hash, must_change FROM users WHERE username = ?", (username,)).fetchone()
                if register:
                    if row:
                        return self.reply(409, {"error": "username already exists"})
                    salt = secrets.token_bytes(16)
                    password_hash = hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1, dklen=32)
                    user_id = db.execute("INSERT INTO users(username, salt, password_hash, must_change) VALUES (?, ?, ?, 0)", (username, salt, password_hash)).lastrowid
                else:
                    if not row:
                        return self.reply(401, {"error": "invalid username or password"})
                    user_id, salt, password_hash, must_change = row
                    candidate = hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1, dklen=32)
                    if not hmac.compare_digest(candidate, password_hash):
                        return self.reply(401, {"error": "invalid username or password"})
            with sqlite3.connect(database) as db:
                account = db.execute("SELECT is_admin, theme FROM users WHERE id = ?", (user_id,)).fetchone()
            access_token, expiry = self.issue_token(user_id)
            return self.reply(200, {"username": username, "access_token": access_token, "expires_at": expiry,
                                   "must_change": bool(must_change) if not register else False,
                                   "is_admin": bool(account and account[0]),
                                   "theme": (account[1] or "") if account else ""})

        def do_GET(self):
            path = urlsplit(self.path).path
            if self.serve_frontend_asset(path):
                return
            if not web_terminals and (path in {"/web", "/web/"} or path.startswith(("/web/", "/v1/web/"))):
                return self.reply(404, {"error": "not found"})
            if path == "/v1/web/output":
                if not self.authorized(): return
                return web_terminals.output(self)
            if urlsplit(self.path).path == "/v1/reader/screen":
                if not self.authorized(): return
                query = dict(parse_qsl(urlsplit(self.path).query))
                connection_id = query.get("id", "")
                if not re.fullmatch(r"[A-Za-z0-9_-]{24,64}", connection_id):
                    return self.reply(400, {"error": "无效的终端连接"})
                connection = reader_connection_for(self.user_id, connection_id)
                if not connection:
                    return self.reply(410, {"error": "终端连接已过期，请重新连接"})
                target = reader_tmux_target(connection["session_id"])
                with connection["io_lock"]:
                    status, screen, history = reader_capture(connection, target)
                if status != 0:
                    return self.reply(status, {"error": screen or "无法读取终端画面"})
                return self.reply(200, {"screen": screen, "history": history, "updated_at": int(time.time() * 1000)})
            if urlsplit(self.path).path == "/v1/hosts":
                if not self.authorized(): return
                with sqlite3.connect(database) as db:
                    db.execute("BEGIN IMMEDIATE")
                    merge_duplicate_host_profiles(db, self.user_id)
                    rows = db.execute("SELECT payload, deleted FROM account_hosts WHERE user_id = ? ORDER BY rowid", (self.user_id,)).fetchall()
                saved_ids = saved_host_credential_ids(database, self.user_id)
                hosts = []
                for payload, deleted in rows:
                    item = json.loads(payload)
                    item["deleted"] = bool(deleted)
                    item["credential_saved"] = (not deleted) and (item.get("id") in saved_ids)
                    hosts.append(item)
                return self.reply(200, {"hosts": hosts})
            if urlsplit(self.path).path == "/v1/hosts/ssh-passwords":
                if not self.authorized(): return
                return self.reply(200, {"passwords": load_all_host_credentials(database, self.user_id)})
            if urlsplit(self.path).path == "/v1/admin/users":
                if not self.admin_authorized(): return
                with sqlite3.connect(database) as db:
                    rows = db.execute("SELECT id, username, is_admin, must_change FROM users ORDER BY username").fetchall()
                return self.reply(200, {"users": [{"id": r[0], "username": r[1], "is_admin": bool(r[2]), "must_change": bool(r[3])} for r in rows]})
            if urlsplit(self.path).path == "/v1/auth/me":
                if not self.authorized(): return
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT username, must_change, is_admin, theme FROM users WHERE id = ?", (self.user_id,)).fetchone()
                return self.reply(200, {"username": row[0] if row else "legacy", "must_change": bool(row and row[1]), "is_admin": bool(row and row[2]), "theme": (row[3] or "") if row else ""})
            if urlsplit(self.path).path == "/v1/preferences":
                if not self.authorized(): return
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT theme FROM users WHERE id = ?", (self.user_id,)).fetchone()
                return self.reply(200, {"theme": (row[0] or "") if row else ""})
            if not self.authorized():
                return
            path = urlsplit(self.path).path
            parts = path.strip("/").split("/")
            if path == "/v1/jarvis/short-memory":
                return self.reply(200, {"items": memory_items_for(self.user_id)})
            if path == "/v1/jarvis/long-memory":
                try:
                    raw_limit = dict(parse_qsl(urlsplit(self.path).query)).get("limit", "100")
                    limit = max(1, min(500, int(raw_limit)))
                    namespace = memory_namespace(self.user_id)
                    result = call_mem0("GET", "/v1/memories?" + urlencode({"user_id": namespace, "agent_id": "jarvis", "limit": limit}))
                    memories = result.get("results", []) if isinstance(result.get("results"), list) else []
                    ids = [str(item.get("id", ""))[:128] for item in memories if isinstance(item, dict) and item.get("id")]
                    recall_map = {}
                    if ids:
                        with sqlite3.connect(database) as db:
                            marks = ",".join("?" for _ in ids)
                            recall_map = {row[0]: {"recall_count": row[1], "last_recalled_at": row[2]} for row in db.execute(
                                f"SELECT memory_id, recall_count, last_recalled_at FROM jarvis_memory_recalls WHERE user_id=? AND memory_id IN ({marks})",
                                (self.user_id, *ids),
                            )}
                    for item in memories:
                        if not isinstance(item, dict):
                            continue
                        item.update(recall_map.get(str(item.get("id", "")), {"recall_count": 0, "last_recalled_at": 0}))
                        metadata = item.get("metadata") if isinstance(item.get("metadata"), dict) else {}
                        metadata.setdefault("category", memory_category(item.get("memory") or item.get("text") or ""))
                        item["metadata"] = metadata
                    return self.reply(200, {"results": memories})
                except (ValueError, RuntimeError):
                    return self.reply(502, {"error": "Mem0 长期记忆服务暂不可用"})
            if len(parts) == 4 and parts[:2] == ["v1", "hosts"] and parts[3] == "state":
                host_id = parts[2]
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT revision, payload FROM account_host_state WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()
                return self.reply(200, {"state": json.loads(row[1]) if row else {}, "revision": row[0] if row else 0, "configured": row is not None})
            if len(parts) == 6 and parts[:2] == ["v1", "hosts"] and parts[3] == "users" and parts[5] == "sessions":
                host_id, username = parts[2], __import__("urllib.parse", fromlist=["unquote"]).unquote(parts[4])
                if not host_id or len(host_id) > 256 or not username or len(username) > 256:
                    return self.reply(404, {"error": "invalid host or user"})
                with sqlite3.connect(database) as db:
                    rows = db.execute("SELECT payload FROM account_sessions WHERE user_id = ? AND host_id = ? AND username = ? ORDER BY rowid", (self.user_id, host_id, username)).fetchall()
                return self.reply(200, {"sessions": [json.loads(row[0]) for row in rows]})
            if path.startswith("/v1/agents/"):
                host_id = path.removeprefix("/v1/agents/")
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT payload FROM account_agents WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()
                    payload = row[0] if row else json.dumps([], ensure_ascii=False)
                    revision = db.execute("SELECT MAX(revision) FROM agent_history WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()[0]
                    if revision is None:
                        db.execute("INSERT OR IGNORE INTO agent_history VALUES (?, ?, 0, ?)", (self.user_id, host_id, json.dumps([], ensure_ascii=False)))
                        if row:
                            db.execute("INSERT OR IGNORE INTO agent_history VALUES (?, ?, 1, ?)", (self.user_id, host_id, payload))
                            revision = 1
                        else:
                            revision = 0
                return self.reply(200, {"agents": json.loads(payload), "configured": row is not None, "revision": revision})
            if path.startswith("/v1/workspaces/"):
                host_id = path.removeprefix("/v1/workspaces/")
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT payload FROM account_workspaces WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()
                    current_payload = row[0] if row else json.dumps([], ensure_ascii=False)
                    history = db.execute("SELECT MAX(revision) FROM workspace_history WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()[0]
                    if history is None:
                        db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, 0, ?)", (self.user_id, host_id, json.dumps([], ensure_ascii=False)))
                        if row:
                            db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, 1, ?)", (self.user_id, host_id, current_payload))
                            history = 1
                        else:
                            history = 0
                    configured = row is not None
                return self.reply(200, {"workspaces": json.loads(current_payload), "configured": configured,
                                        "revision": history, "etag": workspace_revision(current_payload)})
            if path == "/v1/operation-logs":
                try:
                    raw_limit = dict(parse_qsl(urlsplit(self.path).query)).get("limit", "200")
                    limit = max(1, min(500, int(raw_limit)))
                except (TypeError, ValueError):
                    limit = 200
                with sqlite3.connect(database) as db:
                    rows = db.execute(
                        "SELECT payload FROM account_operation_logs WHERE user_id = ? ORDER BY created_at DESC, rowid DESC LIMIT ?",
                        (self.user_id, limit),
                    ).fetchall()
                return self.reply(200, {"logs": [json.loads(r[0]) for r in rows]})
            if path != "/v1/sessions":
                return self.reply(404, {"error": "not found"})
            with sqlite3.connect(database) as db:
                sessions = [json.loads(row[0]) for row in db.execute("SELECT payload FROM account_sessions WHERE user_id = ? AND host_id = 'legacy' AND username = 'legacy' ORDER BY rowid", (self.user_id,))]
            self.reply(200, {"sessions": sessions})

        def do_POST(self):
            path = urlsplit(self.path).path
            if path.startswith("/v1/web/") and not web_terminals:
                return self.reply(404, {"error": "not found"})
            if path.startswith("/v1/web/") and path != "/v1/web/logout":
                if not self.authorized(): return
                return web_terminals.request(self, path.rsplit("/", 1)[-1])
            if path == "/v1/admin/users":
                if not self.admin_authorized(): return
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > 8192: raise ValueError()
                    data = json.loads(self.rfile.read(length))
                    username, password = data.get("username", "").strip().lower(), data.get("password", "")
                    is_admin = bool(data.get("is_admin", False))
                    if not isinstance(username, str) or not re.fullmatch(r"[a-z0-9_.-]{3,64}", username): raise ValueError("用户名需为 3–64 位字母、数字、点、下划线或连字符")
                    if not isinstance(password, str) or not 6 <= len(password) <= 1024: raise ValueError("密码至少 6 个字符")
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError) as exc:
                    return self.reply(400, {"error": str(exc) or "invalid user"})
                salt = secrets.token_bytes(16)
                password_hash = hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1, dklen=32)
                try:
                    with sqlite3.connect(database) as db:
                        cursor = db.execute("INSERT INTO users(username, salt, password_hash, must_change, is_admin) VALUES (?, ?, ?, 0, ?)", (username, salt, password_hash, int(is_admin)))
                except sqlite3.IntegrityError:
                    return self.reply(409, {"error": "username already exists"})
                return self.reply(201, {"id": cursor.lastrowid, "username": username, "is_admin": is_admin, "must_change": False})
            if path == "/v1/auth/register":
                if not self.admin_authorized(): return
                return self.auth_request(register=True)
            if path == "/v1/auth/login":
                return self.auth_request(register=False)
            if path == "/v1/auth/password":
                if not self.authenticate(): return self.reply(401, {"error": "unauthorized"})
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > 8192: raise ValueError()
                    new_password = json.loads(self.rfile.read(length)).get("new_password", "")
                    if not isinstance(new_password, str) or not 8 <= len(new_password) <= 1024:
                        raise ValueError("新密码至少 8 个字符")
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError) as exc:
                    return self.reply(400, {"error": str(exc) or "invalid password"})
                salt = secrets.token_bytes(16)
                password_hash = hashlib.scrypt(new_password.encode(), salt=salt, n=2**14, r=8, p=1, dklen=32)
                with sqlite3.connect(database) as db:
                    db.execute("UPDATE users SET salt = ?, password_hash = ?, must_change = 0 WHERE id = ?", (salt, password_hash, self.user_id))
                self.must_change = False
                return self.reply(200, {"password_changed": True})
            if path in {"/v1/auth/logout", "/v1/web/logout"}:
                if not self.authorized(): return
                bearer = self.headers.get("Authorization", "")[7:]
                if bearer:
                    with sqlite3.connect(database) as db:
                        db.execute("DELETE FROM auth_tokens WHERE token_hash = ?", (hashlib.sha256(bearer.encode()).digest(),))
                if web_terminals:
                    web_terminals.drop_account(self.user_id, bearer)
                if path == "/v1/web/logout":
                    return self.reply(200, {"logged_out": True})
                with READER_CONNECTIONS_LOCK:
                    dropped = [READER_CONNECTIONS.pop(connection_id) for connection_id in [key for key, item in READER_CONNECTIONS.items() if item["user_id"] == self.user_id]]
                    READER_CREDENTIALS.pop(self.user_id, None)
                for connection in dropped:
                    with connection["io_lock"]:
                        reader_close_ssh(connection)
                return self.reply(200, {"logged_out": True})
            if path.startswith("/v1/reader/"):
                if not self.authorized(): return
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > 8192: raise ValueError()
                    data = json.loads(self.rfile.read(length))
                    if not isinstance(data, dict): raise ValueError()
                except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "无效的终端请求"})

                if path == "/v1/reader/ssh-password":
                    password = data.get("password", "")
                    if not isinstance(password, str) or len(password) > 1024 or "\x00" in password:
                        return self.reply(400, {"error": "主机 SSH 密码无效"})
                    with READER_CONNECTIONS_LOCK:
                        if password:
                            READER_CREDENTIALS[self.user_id] = {"password": password, "expires_at": time.time() + READER_CONNECTION_TTL}
                        else:
                            READER_CREDENTIALS.pop(self.user_id, None)
                    return self.reply(200, {"stored_in_memory": bool(password), "expires_in": READER_CONNECTION_TTL})

                if path == "/v1/reader/connect":
                    host_id = str(data.get("host_id", ""))
                    session_id = str(data.get("session_id", "")).replace("-", "").lower()
                    try:
                        target = reader_tmux_target(session_id)
                    except ValueError:
                        return self.reply(400, {"error": "无效的会话 ID"})
                    if not host_id or len(host_id) > 256:
                        return self.reply(400, {"error": "主机无效"})
                    with sqlite3.connect(database) as db:
                        host_row = db.execute("SELECT payload FROM account_hosts WHERE user_id=? AND host_id=? AND deleted=0", (self.user_id, host_id)).fetchone()
                    if not host_row:
                        return self.reply(404, {"error": "账号下没有这个主机或共享实例"})
                    host = json.loads(host_row[0])
                    username = str(host.get("username", ""))
                    with sqlite3.connect(database) as db:
                        session_row = db.execute("SELECT 1 FROM account_sessions WHERE user_id=? AND host_id=? AND username=? AND id=?", (self.user_id, host_id, username, session_id)).fetchone()
                    if not session_row:
                        return self.reply(404, {"error": "账号下没有这个主机或共享实例"})
                    try:
                        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._-]{0,127}", username): raise ValueError()
                        endpoints = reader_ssh_endpoints(host)
                    except ValueError as exc:
                        return self.reply(400, {"error": str(exc) or "主机 SSH 配置无效"})
                    now = time.time()
                    expired = []
                    with READER_CONNECTIONS_LOCK:
                        for old_id in [key for key, item in READER_CONNECTIONS.items() if item["expires_at"] < now]:
                            expired.append(READER_CONNECTIONS.pop(old_id, None))
                        user_connections = sum(1 for item in READER_CONNECTIONS.values() if item["user_id"] == self.user_id)
                    for old_connection in expired:
                        if old_connection:
                            reader_close_ssh(old_connection)
                    if user_connections >= 4:
                        return self.reply(429, {"error": "同时最多连接 4 个共享实例"})
                    connection = {
                        "user_id": self.user_id,
                        "host_id": host_id,
                        "session_id": session_id,
                        "username": username,
                        "endpoints": endpoints,
                        "preferred_endpoint": 0,
                        "password": reader_credential_for(self.user_id) or load_host_credential(database, self.user_id, host_id),
                        "control_path": os.path.join(tempfile.gettempdir(), "rdt-" + secrets.token_hex(12)),
                        "expires_at": now + READER_CONNECTION_TTL,
                        "io_lock": threading.Lock(),
                    }
                    with connection["io_lock"]:
                        status, screen, history = reader_capture(connection, target)
                    if status != 0:
                        reader_close_ssh(connection)
                        return self.reply(status, {"error": screen or "无法读取终端画面"})
                    connection_id = secrets.token_urlsafe(24)
                    with READER_CONNECTIONS_LOCK:
                        READER_CONNECTIONS[connection_id] = connection
                    return self.reply(200, {"id": connection_id, "screen": screen, "history": history, "updated_at": int(time.time() * 1000)})

                connection_id = str(data.get("id", ""))
                if not re.fullmatch(r"[A-Za-z0-9_-]{24,64}", connection_id):
                    return self.reply(400, {"error": "无效的终端连接"})
                if path == "/v1/reader/disconnect":
                    with READER_CONNECTIONS_LOCK:
                        connection = READER_CONNECTIONS.get(connection_id)
                        if connection and connection["user_id"] == self.user_id:
                            READER_CONNECTIONS.pop(connection_id, None)
                        else:
                            connection = None
                    if connection:
                        with connection["io_lock"]:
                            reader_close_ssh(connection)
                    return self.reply(200, {"disconnected": True})
                if path == "/v1/reader/input":
                    connection = reader_connection_for(self.user_id, connection_id)
                    if not connection:
                        return self.reply(410, {"error": "终端连接已过期，请重新连接"})
                    target = reader_tmux_target(connection["session_id"])
                    key = str(data.get("key", ""))
                    key_map = {"enter": "Enter", "tab": "Tab", "escape": "Escape", "backspace": "BSpace", "up": "Up", "down": "Down", "left": "Left", "right": "Right", "page_up": "PageUp", "page_down": "PageDown", "ctrl_c": "C-c"}
                    text = data.get("text", "")
                    enter = data.get("enter", True)
                    if key:
                        if key not in key_map: return self.reply(400, {"error": "不支持的按键"})
                        command = "tmux send-keys -t " + target + " " + key_map[key]
                    else:
                        if not isinstance(text, str) or len(text) > 4096 or "\x00" in text or not isinstance(enter, bool):
                            return self.reply(400, {"error": "输入内容无效"})
                        encoded = base64.b64encode(text.encode("utf-8")).decode("ascii")
                        command = "true"
                        if encoded:
                            command = "printf '%s' '" + encoded + "' | base64 -d | tmux load-buffer - && tmux paste-buffer -d -t " + target
                        if enter:
                            command += " && tmux send-keys -t " + target + " Enter"
                    with connection["io_lock"]:
                        status, result = reader_ssh(connection, command)
                    if status != 0:
                        return self.reply(status, {"error": result or "发送输入失败"})
                    return self.reply(200, {"sent": True})
                return self.reply(404, {"error": "未知的终端接口"})
            if path.startswith("/v1/jarvis/"):
                if not self.authorized(): return
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > MAX_MEMORY_BODY:
                        raise ValueError()
                    request_data = json.loads(self.rfile.read(length))
                    if not isinstance(request_data, dict):
                        raise ValueError()
                except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid Jarvis memory request"})

                if path == "/v1/jarvis/short-memory/sync":
                    items = request_data.get("items", [])
                    if not isinstance(items, list) or len(items) > 512:
                        return self.reply(400, {"error": "invalid short memory batch"})
                    normalized = []
                    now = int(time.time() * 1000)
                    for raw in items:
                        if not isinstance(raw, dict):
                            return self.reply(400, {"error": "invalid short memory item"})
                        memory_id = str(raw.get("id", "")).strip()[:128]
                        content = str(raw.get("content", "")).strip()[:2000]
                        category = str(raw.get("category", "general"))
                        try:
                            importance = max(1, min(5, int(raw.get("importance", 3))))
                            created_at = max(1, int(raw.get("created_at", now)))
                            updated_at = max(created_at, int(raw.get("updated_at", now)))
                            last_recalled_at = max(0, int(raw.get("last_recalled_at", 0)))
                            recall_count = max(0, min(1_000_000, int(raw.get("recall_count", 0))))
                        except (TypeError, ValueError):
                            return self.reply(400, {"error": "invalid short memory metadata"})
                        if not memory_id or not content or category not in MEMORY_CATEGORIES:
                            return self.reply(400, {"error": "invalid short memory item"})
                        normalized.append({
                            "id": memory_id, "content": content, "category": category,
                            "importance": importance, "created_at": created_at, "updated_at": updated_at,
                            "last_recalled_at": last_recalled_at, "recall_count": recall_count,
                            "source": str(raw.get("source", "jarvis"))[:64] or "jarvis",
                        })
                    with sqlite3.connect(database) as db:
                        for item in normalized:
                            upsert_short_memory(db, self.user_id, item)
                        db.execute(
                            "DELETE FROM jarvis_short_memories WHERE user_id=? AND id NOT IN "
                            "(SELECT id FROM jarvis_short_memories WHERE user_id=? ORDER BY importance DESC, updated_at DESC LIMIT 512)",
                            (self.user_id, self.user_id),
                        )
                    return self.reply(200, {"items": memory_items_for(self.user_id, 512)})

                if path == "/v1/jarvis/memory/turns":
                    turns = request_data.get("turns", [])
                    if not isinstance(turns, list) or len(turns) > 20:
                        return self.reply(400, {"error": "invalid conversation batch"})
                    now = int(time.time() * 1000)
                    normalized_turns = []
                    for turn in turns:
                        if not isinstance(turn, dict):
                            return self.reply(400, {"error": "invalid conversation item"})
                        turn_id = str(turn.get("id", "")).strip()[:64]
                        user_text = str(turn.get("user_text", "")).strip()[:2000]
                        assistant_text = str(turn.get("assistant_text", "")).strip()[:2000]
                        try:
                            created_at = max(1, int(turn.get("created_at", now)))
                        except (TypeError, ValueError):
                            return self.reply(400, {"error": "invalid conversation timestamp"})
                        if not turn_id or not user_text:
                            return self.reply(400, {"error": "invalid conversation item"})
                        normalized_turns.append((self.user_id, turn_id, created_at, user_text, assistant_text))
                    with sqlite3.connect(database) as db:
                        db.executemany(
                            "INSERT OR IGNORE INTO jarvis_memory_turns(user_id,id,created_at,user_text,assistant_text) VALUES(?,?,?,?,?)",
                            normalized_turns,
                        )
                        db.execute(
                            "DELETE FROM jarvis_memory_turns WHERE user_id=? AND created_at < ?",
                            (self.user_id, now - 30 * 24 * 60 * 60 * 1000),
                        )
                    schedule_memory_consolidation(self.user_id, force=bool(request_data.get("force", False)))
                    return self.reply(202, {"queued": True})

                if path == "/v1/jarvis/long-memory/search":
                    query = str(request_data.get("query", "")).strip()[:1000]
                    try:
                        limit = max(1, min(10, int(request_data.get("limit", 5))))
                    except (TypeError, ValueError):
                        return self.reply(400, {"error": "invalid memory search limit"})
                    if not query:
                        return self.reply(400, {"error": "query is required"})
                    try:
                        namespace = memory_namespace(self.user_id)
                        result = call_mem0("POST", "/v1/memories/search", {
                            "query": query, "user_id": namespace, "agent_id": "jarvis", "limit": limit,
                        })
                    except RuntimeError:
                        return self.reply(502, {"error": "Mem0 长期记忆服务暂不可用"})
                    memories = result.get("results", []) if isinstance(result.get("results"), list) else []
                    now = int(time.time() * 1000)
                    response_items = []
                    with sqlite3.connect(database) as db:
                        for item in memories:
                            if not isinstance(item, dict):
                                continue
                            memory_id = str(item.get("id", ""))[:128]
                            if memory_id:
                                db.execute(
                                    "INSERT INTO jarvis_memory_recalls(user_id,memory_id,recall_count,last_recalled_at) VALUES(?,?,1,?) "
                                    "ON CONFLICT(user_id,memory_id) DO UPDATE SET recall_count=recall_count+1,last_recalled_at=excluded.last_recalled_at",
                                    (self.user_id, memory_id, now),
                                )
                                recall = db.execute("SELECT recall_count FROM jarvis_memory_recalls WHERE user_id=? AND memory_id=?", (self.user_id, memory_id)).fetchone()
                                item["recall_count"] = recall[0] if recall else 1
                                item["last_recalled_at"] = now
                            metadata = item.get("metadata") if isinstance(item.get("metadata"), dict) else {}
                            metadata.setdefault("category", memory_category(item.get("memory") or item.get("text") or ""))
                            item["metadata"] = metadata
                            response_items.append(item)
                    return self.reply(200, {"results": response_items})

                return self.reply(404, {"error": "unknown Jarvis memory endpoint"})
            if path == "/v1/operation-logs":
                if not self.authorized(): return
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > MAX_BODY * 16:
                        raise ValueError()
                    data = json.loads(self.rfile.read(length))
                    raw_logs = data.get("logs") if isinstance(data, dict) and isinstance(data.get("logs"), list) else ([data] if isinstance(data, dict) else None)
                    if raw_logs is None:
                        raise ValueError()
                    normalized = []
                    for entry in raw_logs:
                        if not isinstance(entry, dict):
                            raise ValueError()
                        log_id = str(entry.get("id", "")).strip()
                        if not log_id or len(log_id) > 64:
                            raise ValueError()
                        created_at = int(entry.get("created_at", 0))
                        if created_at <= 0:
                            created_at = int(time.time() * 1000)
                        updated_at = int(entry.get("updated_at", created_at))
                        if updated_at <= 0:
                            updated_at = created_at
                        clean = {
                            "id": log_id,
                            "created_at": created_at,
                            "updated_at": updated_at,
                            "host_id": str(entry.get("host_id", ""))[:256],
                            "host_name": str(entry.get("host_name", ""))[:256],
                            "ssh_username": str(entry.get("ssh_username", ""))[:256],
                            "directory_id": str(entry.get("directory_id", ""))[:256],
                            "directory_name": str(entry.get("directory_name", ""))[:256],
                            "directory_path": str(entry.get("directory_path", ""))[:4096],
                            "agent_id": str(entry.get("agent_id", ""))[:256],
                            "agent_name": str(entry.get("agent_name", ""))[:256],
                            "agent_command": str(entry.get("agent_command", ""))[:4096],
                            "agent_icon": str(entry.get("agent_icon", ""))[:128],
                            "session_id": str(entry.get("session_id", ""))[:256],
                            "session_name": str(entry.get("session_name", ""))[:512],
                            "title_source": entry.get("title_source") if isinstance(entry.get("title_source"), str) and entry.get("title_source") in {"default", "agent", "manual"} else "default",
                            "client": str(entry.get("client", ""))[:64],
                            "action": str(entry.get("action", "open"))[:64] or "open",
                        }
                        if not clean["host_id"] or not clean["directory_path"] or not clean["agent_command"] or not clean["session_id"]:
                            raise ValueError()
                        normalized.append(clean)
                except (ValueError, TypeError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid operation log"})
                with sqlite3.connect(database) as db:
                    db.execute("BEGIN IMMEDIATE")
                    for item in normalized:
                        existing = db.execute(
                            "SELECT payload FROM account_operation_logs WHERE user_id = ? AND id = ?",
                            (self.user_id, item["id"]),
                        ).fetchone()
                        if existing:
                            try:
                                old = json.loads(existing[0])
                                if int(old.get("updated_at", old.get("created_at", 0))) > item["updated_at"]:
                                    continue
                            except (TypeError, ValueError, json.JSONDecodeError):
                                pass
                        db.execute(
                            "INSERT INTO account_operation_logs(user_id, id, created_at, payload) VALUES (?, ?, ?, ?) "
                            "ON CONFLICT(user_id, id) DO UPDATE SET created_at=excluded.created_at, payload=excluded.payload",
                            (self.user_id, item["id"], item["created_at"], json.dumps(item, ensure_ascii=False)),
                        )
                    db.execute(
                        "DELETE FROM account_operation_logs WHERE user_id = ? AND id NOT IN (SELECT id FROM account_operation_logs WHERE user_id = ? ORDER BY created_at DESC, rowid DESC LIMIT 500)",
                        (self.user_id, self.user_id),
                    )
                    rows = db.execute(
                        "SELECT payload FROM account_operation_logs WHERE user_id = ? ORDER BY created_at DESC, rowid DESC LIMIT 200",
                        (self.user_id,),
                    ).fetchall()
                return self.reply(200, {"logs": [json.loads(r[0]) for r in rows]})
            return self.reply(404, {"error": "not found"})

        def do_PUT(self):
            if not self.authorized():
                return
            path = urlsplit(self.path).path
            if path == "/v1/preferences":
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > 4096: raise ValueError()
                    data = json.loads(self.rfile.read(length))
                    theme = str(data.get("theme", "")).strip()
                    if not re.fullmatch(r"[a-z0-9_-]{0,64}", theme):
                        raise ValueError("invalid theme")
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid preferences"})
                with sqlite3.connect(database) as db:
                    db.execute("UPDATE users SET theme = ? WHERE id = ?", (theme, self.user_id))
                return self.reply(200, {"theme": theme})
            if path.startswith("/v1/hosts/") and path.endswith("/ssh-password") and path.count("/") == 4:
                host_id = path.removeprefix("/v1/hosts/").removesuffix("/ssh-password")
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > 8192: raise ValueError()
                    data = json.loads(self.rfile.read(length))
                    password = data.get("password", "") if isinstance(data, dict) else None
                    if not isinstance(password, str) or len(password) > 1024 or "\x00" in password:
                        raise ValueError()
                except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid host ssh password"})
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT 1 FROM account_hosts WHERE user_id=? AND host_id=? AND deleted=0", (self.user_id, host_id)).fetchone()
                if not row:
                    return self.reply(404, {"error": "host not found"})
                save_host_credential(database, self.user_id, host_id, password)
                if web_terminals:
                    web_terminals.set_cached_password(self.user_id, host_id, password)
                return self.reply(200, {"host_id": host_id, "saved": bool(password)})
            if path.startswith("/v1/hosts/") and path.count("/") == 3:
                host_id = path.removeprefix("/v1/hosts/")
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if not host_id or len(host_id) > 64 or length < 0 or length > MAX_BODY: raise ValueError()
                    host = json.loads(self.rfile.read(length))
                    fields = ("id", "name", "lan_address", "external_address", "username", "icon", "selected_agent_command")
                    if not isinstance(host, dict) or host.get("id") != host_id: raise ValueError()
                    if any(not isinstance(host.get(key, ""), str) or len(host.get(key, "")) > 4096 for key in fields): raise ValueError()
                    port = host.get("port")
                    lan_port = host.get("lan_port", port)
                    external_port = host.get("external_port", port)
                    aliases = host.get("legacy_keys", [])
                    if any(not isinstance(value, int) or isinstance(value, bool) or not 1 <= value <= 65535 for value in (port, lan_port, external_port)): raise ValueError()
                    if not isinstance(aliases, list) or len(aliases) > 16 or any(not isinstance(key, str) or len(key) > 256 for key in aliases): raise ValueError()
                    host = {key: host.get(key, "") for key in fields} | {"port": port, "lan_port": lan_port, "external_port": external_port, "legacy_keys": list(dict.fromkeys(aliases))}
                    host["id"] = host_id
                    payload = json.dumps(host, ensure_ascii=False)
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid host profile"})
                with sqlite3.connect(database) as db:
                    db.execute("BEGIN IMMEDIATE")
                    requested_host_id = host_id
                    duplicate_host_ids = []
                    existing = db.execute("SELECT deleted, payload FROM account_hosts WHERE user_id=? AND host_id=?", (self.user_id, host_id)).fetchone()
                    if existing and existing[0]:
                        try:
                            canonical_id = json.loads(existing[1]).get("canonical_id")
                        except (AttributeError, TypeError, json.JSONDecodeError):
                            canonical_id = None
                        canonical_exists = db.execute("SELECT 1 FROM account_hosts WHERE user_id=? AND host_id=? AND deleted=0", (self.user_id, canonical_id)).fetchone() if canonical_id else None
                        if canonical_exists:
                            host_id = canonical_id
                            duplicate_host_ids = [requested_host_id]
                            host["id"] = host_id
                            payload = json.dumps(host, ensure_ascii=False)
                    if existing is None:
                        incoming_aliases = set(host["legacy_keys"])
                        incoming_endpoints = host_endpoint_keys(host)
                        candidates = []
                        for candidate_id, candidate_payload in db.execute("SELECT host_id, payload FROM account_hosts WHERE user_id=? AND deleted=0 ORDER BY rowid", (self.user_id,)):
                            candidate = json.loads(candidate_payload)
                            if candidate.get("username", "").casefold() != host.get("username", "").casefold():
                                continue
                            candidates.append((candidate_id, candidate, host_endpoint_keys(candidate)))
                        exact_routes = [item for item in candidates if incoming_endpoints and incoming_endpoints == item[2]]
                        alias_matches = [item for item in candidates if incoming_aliases.intersection(item[1].get("legacy_keys", []))]
                        alias_signatures = {tuple(sorted(item[2])) for item in alias_matches}
                        match = exact_routes[0] if exact_routes else alias_matches[0] if len(alias_matches) == 1 or (alias_matches and len(alias_signatures) == 1) else None
                        if match:
                            host_id = match[0]
                            equivalent = exact_routes if exact_routes else [item for item in alias_matches if item[2] == match[2]]
                            duplicate_host_ids = [item[0] for item in equivalent if item[0] != host_id]
                            host["legacy_keys"] = list(dict.fromkeys(host["legacy_keys"] + [key for item in equivalent for key in item[1].get("legacy_keys", [])]))[:16]
                            host["id"] = host_id
                            payload = json.dumps(host, ensure_ascii=False)
                    db.execute("INSERT INTO account_hosts(user_id, host_id, payload, deleted) VALUES (?, ?, ?, 0) ON CONFLICT(user_id, host_id) DO UPDATE SET payload=excluded.payload, deleted=0", (self.user_id, host_id, payload))
                    legacy_ids = set(host["legacy_keys"])
                    if requested_host_id != host_id: legacy_ids.add(requested_host_id)
                    legacy_ids.update(duplicate_host_ids)
                    matched_names = []
                    for old_id, state_payload in db.execute("SELECT host_id, payload FROM account_host_state WHERE user_id=?", (self.user_id,)):
                        try: old_name = json.loads(state_payload).get("name", "")
                        except (AttributeError, json.JSONDecodeError): old_name = ""
                        if old_id in legacy_ids and old_name.casefold() == host["name"].casefold(): matched_names.append(old_id)
                    other_named_profiles = [row[0] for row in db.execute("SELECT host_id, payload FROM account_hosts WHERE user_id=? AND host_id!=? AND deleted=0", (self.user_id, host_id))
                                            if json.loads(row[1]).get("name", "").casefold() == host["name"].casefold()]
                    if matched_names and not other_named_profiles:
                        for old_id, state_payload in db.execute("SELECT host_id, payload FROM account_host_state WHERE user_id=?", (self.user_id,)):
                            try: old_name = json.loads(state_payload).get("name", "")
                            except (AttributeError, json.JSONDecodeError): old_name = ""
                            if old_name.casefold() == host["name"].casefold(): legacy_ids.add(old_id)
                    for old_id in legacy_ids:
                        if old_id == host_id: continue
                        old = db.execute("SELECT payload FROM account_workspaces WHERE user_id=? AND host_id=?", (self.user_id, old_id)).fetchone()
                        current = db.execute("SELECT payload FROM account_workspaces WHERE user_id=? AND host_id=?", (self.user_id, host_id)).fetchone()
                        if old:
                            items = {item.get("id") or item.get("path"): item for item in json.loads(old[0]) + (json.loads(current[0]) if current else [])}
                            merged = json.dumps(list(items.values()), ensure_ascii=False)
                            db.execute("INSERT INTO account_workspaces VALUES (?, ?, ?) ON CONFLICT(user_id, host_id) DO UPDATE SET payload=excluded.payload", (self.user_id, host_id, merged))
                            revision = db.execute("SELECT COALESCE(MAX(revision), 0) + 1 FROM workspace_history WHERE user_id=? AND host_id=?", (self.user_id, host_id)).fetchone()[0]
                            db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, ?, ?)", (self.user_id, host_id, revision, merged))
                        old_state = db.execute("SELECT revision, payload FROM account_host_state WHERE user_id=? AND host_id=?", (self.user_id, old_id)).fetchone()
                        if old_state: db.execute("INSERT OR IGNORE INTO account_host_state VALUES (?, ?, ?, ?)", (self.user_id, host_id, old_state[0], old_state[1]))
                        db.execute("INSERT OR IGNORE INTO account_sessions(user_id, host_id, username, id, payload) SELECT user_id, ?, username, id, payload FROM account_sessions WHERE user_id=? AND host_id=?", (host_id, self.user_id, old_id))
                        db.execute("DELETE FROM account_sessions WHERE user_id=? AND host_id=?", (self.user_id, old_id))
                        migrate_host_credential_in_tx(db, self.user_id, old_id, host_id)
                    for duplicate_id in duplicate_host_ids:
                        row = db.execute("SELECT payload FROM account_hosts WHERE user_id=? AND host_id=?", (self.user_id, duplicate_id)).fetchone()
                        if row:
                            duplicate_profile = json.loads(row[0])
                            duplicate_profile["canonical_id"] = host_id
                            db.execute("UPDATE account_hosts SET payload=?, deleted=1 WHERE user_id=? AND host_id=?", (json.dumps(duplicate_profile, ensure_ascii=False), self.user_id, duplicate_id))
                return self.reply(200, {"host": host, "configured": True})
            if path.startswith("/v1/admin/users/"):
                if not self.admin_authorized(): return
                try:
                    user_id = int(path.rsplit("/", 1)[1])
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > 8192: raise ValueError()
                    data = json.loads(self.rfile.read(length))
                    username = data.get("username", "").strip().lower()
                    password = data.get("password", "")
                    is_admin = bool(data.get("is_admin", False))
                    if user_id < 1 or not re.fullmatch(r"[a-z0-9_.-]{3,64}", username): raise ValueError("用户信息无效")
                    if password and (not isinstance(password, str) or not 6 <= len(password) <= 1024): raise ValueError("密码至少 6 个字符")
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError) as exc:
                    return self.reply(400, {"error": str(exc) or "invalid user"})
                try:
                    with sqlite3.connect(database) as db:
                        current = db.execute("SELECT is_admin FROM users WHERE id = ?", (user_id,)).fetchone()
                        if not current: return self.reply(404, {"error": "user not found"})
                        if user_id == self.user_id and not is_admin: return self.reply(400, {"error": "cannot remove your own administrator access"})
                        admin_count = db.execute("SELECT COUNT(*) FROM users WHERE is_admin = 1").fetchone()[0]
                        if current[0] and not is_admin and admin_count <= 1: return self.reply(400, {"error": "at least one administrator is required"})
                        if password:
                            salt = secrets.token_bytes(16)
                            password_hash = hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1, dklen=32)
                            db.execute("UPDATE users SET username = ?, salt = ?, password_hash = ?, must_change = 0, is_admin = ? WHERE id = ?", (username, salt, password_hash, int(is_admin), user_id))
                            active_token = self.headers.get("Authorization", "")[7:]
                            if user_id == self.user_id and active_token:
                                active_hash = hashlib.sha256(active_token.encode()).digest()
                                db.execute("DELETE FROM auth_tokens WHERE user_id = ? AND token_hash != ?", (user_id, active_hash))
                            else:
                                db.execute("DELETE FROM auth_tokens WHERE user_id = ?", (user_id,))
                        else:
                            db.execute("UPDATE users SET username = ?, is_admin = ? WHERE id = ?", (username, int(is_admin), user_id))
                except sqlite3.IntegrityError:
                    return self.reply(409, {"error": "username already exists"})
                return self.reply(200, {"id": user_id, "username": username, "is_admin": is_admin})
            parts = path.strip("/").split("/")
            if len(parts) == 4 and parts[:2] == ["v1", "hosts"] and parts[3] == "state":
                host_id = parts[2]
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > MAX_BODY:
                        raise ValueError()
                    request = json.loads(self.rfile.read(length))
                    state, base_revision = request.get("state"), request.get("base_revision")
                    if not isinstance(state, dict) or not isinstance(base_revision, int) or base_revision < 0:
                        raise ValueError()
                    payload = json.dumps(state, ensure_ascii=False)
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid host state"})
                with sqlite3.connect(database) as db:
                    db.execute("BEGIN IMMEDIATE")
                    row = db.execute("SELECT revision FROM account_host_state WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()
                    revision = row[0] if row else 0
                    if base_revision != revision:
                        return self.reply(409, {"error": "host state conflict", "revision": revision})
                    revision += 1
                    db.execute("INSERT INTO account_host_state VALUES (?, ?, ?, ?) ON CONFLICT(user_id, host_id) DO UPDATE SET revision=excluded.revision, payload=excluded.payload", (self.user_id, host_id, revision, payload))
                return self.reply(200, {"state": state, "revision": revision, "configured": True})
            if len(parts) == 7 and parts[:2] == ["v1", "hosts"] and parts[3] == "users" and parts[5] == "sessions":
                host_id, username, session_id = parts[2], __import__("urllib.parse", fromlist=["unquote"]).unquote(parts[4]), parts[6]
                if not host_id or len(host_id) > 256 or not username or len(username) > 256 or len(session_id) != 32 or any(c not in "0123456789abcdef" for c in session_id):
                    return self.reply(404, {"error": "invalid host session"})
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > MAX_BODY:
                        raise ValueError()
                    item = json.loads(self.rfile.read(length))
                    if (not isinstance(item, dict) or not set(FIELDS).issubset(item)
                            or set(item) - set(FIELDS) - set(OPTIONAL_SESSION_FIELDS)
                            or item["id"] != session_id):
                        raise ValueError()
                    if any(not isinstance(item[field], str) or not item[field] or len(item[field]) > 4096 for field in FIELDS):
                        raise ValueError()
                    title_source = item.get("title_source", "default")
                    if not isinstance(title_source, str) or title_source not in {"default", "agent", "manual"}:
                        raise ValueError()
                    item["title_source"] = title_source
                except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid session"})
                with sqlite3.connect(database) as db:
                    db.execute("INSERT INTO account_sessions VALUES (?, ?, ?, ?, ?) ON CONFLICT(user_id, host_id, username, id) DO UPDATE SET payload=excluded.payload", (self.user_id, host_id, username, session_id, json.dumps(item, ensure_ascii=False)))
                return self.reply(200, item)
            if path.startswith("/v1/agents/"):
                host_id = path.removeprefix("/v1/agents/")
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > MAX_BODY:
                        raise ValueError()
                    request = json.loads(self.rfile.read(length))
                    items = request.get("agents")
                    base_revision = request.get("base_revision")
                    if base_revision is not None and (not isinstance(base_revision, int) or isinstance(base_revision, bool) or base_revision < 0):
                        raise ValueError()
                    if not isinstance(items, list) or len(items) > 1000:
                        raise ValueError()
                    seen = set()
                    for item in items:
                        if not isinstance(item, dict) or set(item) != set(AGENT_FIELDS):
                            raise ValueError()
                        if any(not isinstance(item[field], str) or not item[field] or len(item[field]) > 4096 for field in AGENT_FIELDS):
                            raise ValueError()
                        if item["id"] in seen:
                            raise ValueError()
                        seen.add(item["id"])
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid agents"})
                items = [{**item, "id": hashlib.sha256(item["command"].encode("utf-8")).hexdigest()[:32]} for item in items]
                with sqlite3.connect(database) as db:
                    db.execute("BEGIN IMMEDIATE")
                    row = db.execute("SELECT payload FROM account_agents WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()
                    current = json.loads(row[0]) if row else []
                    current_revision = db.execute("SELECT MAX(revision) FROM agent_history WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()[0]
                    if current_revision is None:
                        db.execute("INSERT OR IGNORE INTO agent_history VALUES (?, ?, 0, ?)", (self.user_id, host_id, json.dumps([], ensure_ascii=False)))
                        if row:
                            db.execute("INSERT OR IGNORE INTO agent_history VALUES (?, ?, 1, ?)", (self.user_id, host_id, row[0]))
                            current_revision = 1
                        else:
                            current_revision = 0
                    if base_revision is None: base_revision = current_revision
                    base_row = db.execute("SELECT payload FROM agent_history WHERE user_id = ? AND host_id = ? AND revision = ?", (self.user_id, host_id, base_revision)).fetchone()
                    if base_row is None: return self.reply(409, {"error": "agent revision expired", "revision": current_revision})
                    merged = merge_agents(json.loads(base_row[0]), current, items)
                    payload = json.dumps(merged, ensure_ascii=False)
                    new_revision = current_revision + 1
                    db.execute("INSERT INTO account_agents VALUES (?, ?, ?) ON CONFLICT(user_id, host_id) DO UPDATE SET payload=excluded.payload", (self.user_id, host_id, payload))
                    db.execute("INSERT INTO agent_history VALUES (?, ?, ?, ?)", (self.user_id, host_id, new_revision, payload))
                return self.reply(200, {"agents": merged, "configured": True, "revision": new_revision})
            if path.startswith("/v1/workspaces/"):
                host_id = path.removeprefix("/v1/workspaces/")
                if not host_id or len(host_id) > 256:
                    return self.reply(404, {"error": "invalid host id"})
                try:
                    length = int(self.headers.get("Content-Length", "-1"))
                    if length < 0 or length > MAX_BODY:
                        raise ValueError()
                    request = json.loads(self.rfile.read(length))
                    items = request.get("workspaces")
                    base_revision = request.get("base_revision")
                    # Older clients do not send this field. Preserve the
                    # original order-diff merge behavior for those requests;
                    # only explicit false means the client is not changing
                    # the order.
                    order_changed = request.get("order_changed")
                    if order_changed is not None and not isinstance(order_changed, bool):
                        raise ValueError()
                    if base_revision is not None and (not isinstance(base_revision, int) or isinstance(base_revision, bool) or base_revision < 0):
                        raise ValueError()
                    if not isinstance(items, list) or len(items) > 1000:
                        raise ValueError()
                    seen = set()
                    for item in items:
                        if not isinstance(item, dict) or set(item) != set(WORKSPACE_FIELDS):
                            raise ValueError()
                        if any(not isinstance(item[field], str) or not item[field] or len(item[field]) > 4096 for field in WORKSPACE_FIELDS):
                            raise ValueError()
                        if item["id"] in seen:
                            raise ValueError()
                        seen.add(item["id"])
                except (ValueError, AttributeError, UnicodeDecodeError, json.JSONDecodeError):
                    return self.reply(400, {"error": "invalid workspaces"})
                items = [{**item, "id": hashlib.sha256(item["path"].encode("utf-8")).hexdigest()[:32]} for item in items]
                if len({item["id"] for item in items}) != len(items):
                    return self.reply(400, {"error": "duplicate workspace path"})
                with sqlite3.connect(database) as db:
                    db.execute("BEGIN IMMEDIATE")
                    row = db.execute("SELECT payload FROM account_workspaces WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()
                    current = json.loads(row[0]) if row else []
                    current_revision = db.execute("SELECT MAX(revision) FROM workspace_history WHERE user_id = ? AND host_id = ?", (self.user_id, host_id)).fetchone()[0]
                    if current_revision is None:
                        db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, 0, ?)", (self.user_id, host_id, json.dumps([], ensure_ascii=False)))
                        if row:
                            db.execute("INSERT OR IGNORE INTO workspace_history VALUES (?, ?, 1, ?)", (self.user_id, host_id, row[0]))
                            current_revision = 1
                        else:
                            current_revision = 0
                    if base_revision is None:
                        base_revision = current_revision
                    base_row = db.execute("SELECT payload FROM workspace_history WHERE user_id = ? AND host_id = ? AND revision = ?", (self.user_id, host_id, base_revision)).fetchone()
                    if base_row is None:
                        return self.reply(409, {"error": "workspace revision expired", "revision": current_revision})
                    merged = merge_workspaces(json.loads(base_row[0]), current, items, order_changed)
                    payload = json.dumps(merged, ensure_ascii=False)
                    new_revision = current_revision + 1
                    db.execute("INSERT INTO account_workspaces VALUES (?, ?, ?) ON CONFLICT(user_id, host_id) DO UPDATE SET payload=excluded.payload", (self.user_id, host_id, payload))
                    db.execute("INSERT INTO workspace_history VALUES (?, ?, ?, ?)", (self.user_id, host_id, new_revision, payload))
                return self.reply(200, {"workspaces": merged, "configured": True, "revision": new_revision, "etag": workspace_revision(payload)})
            session_id = path.removeprefix("/v1/sessions/")
            if not path.startswith("/v1/sessions/") or len(session_id) != 32 or any(c not in "0123456789abcdef" for c in session_id):
                return self.reply(404, {"error": "invalid session id"})
            try:
                length = int(self.headers.get("Content-Length", "-1"))
                if length < 0 or length > MAX_BODY:
                    raise ValueError()
                item = json.loads(self.rfile.read(length))
                if (not isinstance(item, dict) or not set(FIELDS).issubset(item)
                        or set(item) - set(FIELDS) - set(OPTIONAL_SESSION_FIELDS)
                        or item["id"] != session_id):
                    raise ValueError()
                if any(not isinstance(item[field], str) or not item[field] or len(item[field]) > 4096 for field in FIELDS):
                    raise ValueError()
                title_source = item.get("title_source", "default")
                if not isinstance(title_source, str) or title_source not in {"default", "agent", "manual"}:
                    raise ValueError()
                item["title_source"] = title_source
            except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
                return self.reply(400, {"error": "invalid session"})
            with sqlite3.connect(database) as db:
                db.execute("INSERT INTO account_sessions VALUES (?, ?, ?, ?, ?) ON CONFLICT(user_id, host_id, username, id) DO UPDATE SET payload=excluded.payload", (self.user_id, "legacy", "legacy", session_id, json.dumps(item, ensure_ascii=False)))
            self.reply(200, item)

        def do_DELETE(self):
            path = urlsplit(self.path).path
            if path.startswith("/v1/admin/users/"):
                if not self.admin_authorized(): return
                try: user_id = int(path.rsplit("/", 1)[1])
                except ValueError: return self.reply(404, {"error": "user not found"})
                if user_id == self.user_id: return self.reply(400, {"error": "cannot delete current account"})
                with sqlite3.connect(database) as db:
                    row = db.execute("SELECT is_admin FROM users WHERE id = ?", (user_id,)).fetchone()
                    if not row: return self.reply(404, {"error": "user not found"})
                    if row[0] and db.execute("SELECT COUNT(*) FROM users WHERE is_admin = 1").fetchone()[0] <= 1:
                        return self.reply(400, {"error": "at least one administrator is required"})
                    for table in ("auth_tokens", "account_sessions", "account_workspaces", "workspace_history", "account_agents", "agent_history", "account_host_state", "account_hosts", "account_host_credentials", "account_operation_logs", "jarvis_short_memories", "jarvis_memory_turns", "jarvis_memory_recalls", "jarvis_memory_namespaces"):
                        db.execute(f"DELETE FROM {table} WHERE user_id = ?", (user_id,))
                    db.execute("DELETE FROM users WHERE id = ?", (user_id,))
                if web_terminals:
                    web_terminals.drop_account(user_id)
                return self.reply(200, {"deleted": user_id})
            if not self.authorized(): return
            if path.startswith("/v1/hosts/") and path.count("/") == 3:
                host_id = path.removeprefix("/v1/hosts/")
                with sqlite3.connect(database) as db:
                    db.execute("UPDATE account_hosts SET deleted=1 WHERE user_id=? AND host_id=?", (self.user_id, host_id))
                    db.execute("DELETE FROM account_host_credentials WHERE user_id=? AND host_id=?", (self.user_id, host_id))
                if web_terminals:
                    web_terminals.set_cached_password(self.user_id, host_id, "")
                return self.reply(200, {"deleted": True})
            parts = path.strip("/").split("/")
            if len(parts) == 7 and parts[:2] == ["v1", "hosts"] and parts[3] == "users" and parts[5] == "sessions":
                host_id, username, session_id = parts[2], __import__("urllib.parse", fromlist=["unquote"]).unquote(parts[4]), parts[6]
                if not host_id or len(host_id) > 256 or not username or len(username) > 256 or len(session_id) != 32 or any(c not in "0123456789abcdef" for c in session_id):
                    return self.reply(404, {"error": "invalid host session"})
                with sqlite3.connect(database) as db:
                    alias_host_ids = set()
                    canonical_profile = db.execute("SELECT payload FROM account_hosts WHERE user_id=? AND host_id=?", (self.user_id, host_id)).fetchone()
                    if canonical_profile:
                        try:
                            alias_host_ids.update(json.loads(canonical_profile[0]).get("legacy_keys", []))
                        except (TypeError, json.JSONDecodeError):
                            pass
                    for alias_id, payload in db.execute("SELECT host_id, payload FROM account_hosts WHERE user_id=? AND deleted=1 AND host_id!=?", (self.user_id, host_id)):
                        try:
                            alias = json.loads(payload)
                        except (TypeError, json.JSONDecodeError):
                            continue
                        if alias.get("canonical_id") == host_id:
                            alias_host_ids.add(alias_id)
                    for target_host_id in [host_id, *alias_host_ids]:
                        db.execute("DELETE FROM account_sessions WHERE user_id = ? AND host_id = ? AND username = ? AND id = ?", (self.user_id, target_host_id, username, session_id))
                return self.reply(200, {"deleted": session_id})
            session_id = path.removeprefix("/v1/sessions/")
            if not path.startswith("/v1/sessions/") or len(session_id) != 32 or any(c not in "0123456789abcdef" for c in session_id):
                return self.reply(404, {"error": "invalid session id"})
            with sqlite3.connect(database) as db:
                db.execute("DELETE FROM account_sessions WHERE user_id = ? AND host_id = 'legacy' AND username = 'legacy' AND id = ?", (self.user_id, session_id))
            self.reply(200, {"deleted": session_id})

    class SyncHTTPServer(ThreadingHTTPServer):
        def server_close(self):
            if web_terminals:
                web_terminals.close()
            super().server_close()

    server = SyncHTTPServer(address, Handler)
    server.memory_maintenance_stop = threading.Event()

    def memory_maintenance():
        try:
            interval = max(60, min(24 * 60 * 60, int(os.environ.get("RDT_MEMORY_MAINTENANCE_SECONDS", "3600"))))
        except ValueError:
            interval = 3600
        while not server.memory_maintenance_stop.is_set():
            try:
                with sqlite3.connect(database) as db:
                    user_ids = [row[0] for row in db.execute("SELECT DISTINCT user_id FROM jarvis_memory_turns")]
                for user_id in user_ids:
                    schedule_memory_consolidation(user_id)
            except Exception:
                pass
            server.memory_maintenance_stop.wait(interval)

    if memory_maintenance_enabled:
        threading.Thread(target=memory_maintenance, name="jarvis-memory-maintenance", daemon=True).start()
    return server


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--database", default="~/.local/share/remote-dev-terminal/sessions.db")
    parser.add_argument("--enable-web-terminal", action="store_true", help="serve the Web terminal and its SSH API")
    parser.add_argument("--no-memory-maintenance", action="store_true", help="skip the scheduled Jarvis memory worker")
    args = parser.parse_args()
    database = Path(args.database).expanduser()
    database.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    server = create_server((args.host, args.port), database, enable_web=args.enable_web_terminal,
                           memory_maintenance_enabled=not args.no_memory_maintenance)
    os.chmod(database, 0o600)
    try:
        server.serve_forever()
    finally:
        server.memory_maintenance_stop.set()
        server.server_close()


if __name__ == "__main__":
    main()
