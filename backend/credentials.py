"""Encrypted per-account host SSH credential persistence using stdlib primitives."""

import hashlib
import hmac
import os
import secrets
import sqlite3
import threading
import time
from pathlib import Path

_KEY_LOCK = threading.Lock()
_MAGIC = b"RDT1"


def ensure_credentials_table(db):
    db.execute(
        "CREATE TABLE IF NOT EXISTS account_host_credentials ("
        "user_id INTEGER NOT NULL, "
        "host_id TEXT NOT NULL, "
        "ciphertext BLOB NOT NULL, "
        "updated_at INTEGER NOT NULL, "
        "PRIMARY KEY(user_id, host_id))"
    )


def _master_key(database):
    configured = os.environ.get("RDT_CREDENTIAL_KEY", "")
    if configured:
        return hashlib.sha256(configured.encode("utf-8")).digest()
    key_path = Path(str(database) + ".key")
    with _KEY_LOCK:
        try:
            existing = key_path.read_bytes()
            if len(existing) >= 32:
                return existing[:32]
        except OSError:
            pass
        key_path.parent.mkdir(parents=True, exist_ok=True)
        generated = secrets.token_bytes(32)
        try:
            fd = os.open(str(key_path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            existing = key_path.read_bytes()
            if len(existing) >= 32:
                return existing[:32]
            fd = os.open(str(key_path), os.O_WRONLY | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as handle:
            handle.write(generated)
        return generated


def _keystream(enc_key, length):
    output = bytearray()
    counter = 0
    while len(output) < length:
        output.extend(hmac.new(enc_key, counter.to_bytes(4, "big"), "sha256").digest())
        counter += 1
    return bytes(output[:length])


def encrypt_host_password(database, user_id, password):
    master = _master_key(database)
    nonce = secrets.token_bytes(16)
    enc_key = hmac.new(master, b"rdt-host-cred-enc:" + nonce, "sha256").digest()
    mac_key = hmac.new(master, b"rdt-host-cred-mac:" + nonce, "sha256").digest()
    plaintext = password.encode("utf-8")
    stream = _keystream(enc_key, len(plaintext))
    ciphertext = bytes(a ^ b for a, b in zip(plaintext, stream))
    aad = str(int(user_id)).encode("utf-8")
    tag = hmac.new(mac_key, nonce + aad + ciphertext, "sha256").digest()
    return _MAGIC + nonce + tag + ciphertext


def decrypt_host_password(database, user_id, blob):
    if not isinstance(blob, (bytes, bytearray)) or len(blob) < len(_MAGIC) + 16 + 32:
        return ""
    if not blob.startswith(_MAGIC):
        return ""
    nonce = bytes(blob[4:20])
    tag = bytes(blob[20:52])
    ciphertext = bytes(blob[52:])
    master = _master_key(database)
    enc_key = hmac.new(master, b"rdt-host-cred-enc:" + nonce, "sha256").digest()
    mac_key = hmac.new(master, b"rdt-host-cred-mac:" + nonce, "sha256").digest()
    aad = str(int(user_id)).encode("utf-8")
    expected_tag = hmac.new(mac_key, nonce + aad + ciphertext, "sha256").digest()
    if not hmac.compare_digest(tag, expected_tag):
        return ""
    stream = _keystream(enc_key, len(ciphertext))
    plaintext = bytes(a ^ b for a, b in zip(ciphertext, stream))
    try:
        return plaintext.decode("utf-8")
    except UnicodeDecodeError:
        return ""


def save_host_credential(database, user_id, host_id, password):
    now = int(time.time() * 1000)
    with sqlite3.connect(database) as db:
        ensure_credentials_table(db)
        if password:
            blob = encrypt_host_password(database, user_id, password)
            db.execute(
                "INSERT INTO account_host_credentials(user_id, host_id, ciphertext, updated_at) "
                "VALUES (?, ?, ?, ?) "
                "ON CONFLICT(user_id, host_id) DO UPDATE SET ciphertext=excluded.ciphertext, updated_at=excluded.updated_at",
                (user_id, host_id, blob, now),
            )
        else:
            db.execute(
                "DELETE FROM account_host_credentials WHERE user_id=? AND host_id=?",
                (user_id, host_id),
            )


def load_host_credential(database, user_id, host_id):
    if not host_id:
        return ""
    with sqlite3.connect(database) as db:
        ensure_credentials_table(db)
        row = db.execute(
            "SELECT ciphertext FROM account_host_credentials WHERE user_id=? AND host_id=?",
            (user_id, host_id),
        ).fetchone()
    if not row:
        return ""
    return decrypt_host_password(database, user_id, row[0])


def load_all_host_credentials(database, user_id):
    with sqlite3.connect(database) as db:
        ensure_credentials_table(db)
        rows = db.execute(
            "SELECT c.host_id, c.ciphertext "
            "FROM account_host_credentials c "
            "JOIN account_hosts h ON h.user_id = c.user_id AND h.host_id = c.host_id "
            "WHERE c.user_id=? AND h.deleted=0",
            (user_id,),
        ).fetchall()
    result = {}
    for host_id, blob in rows:
        password = decrypt_host_password(database, user_id, blob)
        if password:
            result[host_id] = password
    return result


def saved_host_credential_ids(database, user_id):
    with sqlite3.connect(database) as db:
        ensure_credentials_table(db)
        rows = db.execute(
            "SELECT host_id FROM account_host_credentials WHERE user_id=?",
            (user_id,),
        ).fetchall()
    return {row[0] for row in rows}


def delete_host_credential(database, user_id, host_id):
    with sqlite3.connect(database) as db:
        ensure_credentials_table(db)
        db.execute(
            "DELETE FROM account_host_credentials WHERE user_id=? AND host_id=?",
            (user_id, host_id),
        )


def migrate_host_credential_in_tx(db, user_id, old_host_id, new_host_id):
    if not old_host_id or not new_host_id or old_host_id == new_host_id:
        return
    ensure_credentials_table(db)
    db.execute(
        "INSERT OR IGNORE INTO account_host_credentials(user_id, host_id, ciphertext, updated_at) "
        "SELECT user_id, ?, ciphertext, updated_at FROM account_host_credentials WHERE user_id=? AND host_id=?",
        (new_host_id, user_id, old_host_id),
    )
    db.execute(
        "DELETE FROM account_host_credentials WHERE user_id=? AND host_id=?",
        (user_id, old_host_id),
    )
