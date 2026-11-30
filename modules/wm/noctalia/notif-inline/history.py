# noctalia encrypts its notification history at rest and gives plugins no way to read
# it, so decrypt it the way noctalia does (src/security/): master key from the Secret
# Service, libsodium crypto_kdf subkey 1 with context NOCTNOTI, XChaCha20-Poly1305 over
# a NOCTALIAENC1 envelope. Prints one compact line per change: the newest entry still
# flagged active (exactly the window a toast would have been on screen for) and whether
# anything is unread, small enough for runStream's 64KiB line cap.
import hashlib
import json
import os
import struct
import sys
import time

import secretstorage
from nacl.bindings import crypto_aead_xchacha20poly1305_ietf_decrypt

POLL_S = 0.1
MAGIC = b"NOCTALIAENC1"
HEADER = len(MAGIC) + 2 + 24

state = os.environ.get("NOCTALIA_STATE_HOME") or os.path.join(
    os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "noctalia"
)
path = os.path.join(state, "notification_history.enc")


def field(value):
    return struct.pack(">Q", len(value)) + value


AAD = MAGIC + bytes([1, 1]) + field(b"notification-history-v1") + field(b"history")


def master_key():
    bus = secretstorage.dbus_init()
    collection = secretstorage.get_default_collection(bus)
    attrs = {
        "application": "noctalia",
        "scope": "storage",
        "owner": "encrypted-state",
        "name": "master-key",
        "version": "1",
    }
    for item in collection.search_items(attrs):
        if item.is_locked():
            item.unlock()
        return item.get_secret()
    raise LookupError("noctalia storage master key not found")


def subkey(master):
    # crypto_kdf_derive_from_key(id=1, ctx="NOCTNOTI") is keyed blake2b with id/ctx as salt/personal
    salt = struct.pack("<Q", 1) + bytes(8)
    person = b"NOCTNOTI" + bytes(8)
    return hashlib.blake2b(digest_size=32, key=master, salt=salt, person=person).digest()


def summarize(history):
    live = None
    unread = False
    for entry in history.get("entries") or []:
        if entry.get("seen") is not True:
            unread = True
        serial = entry.get("event_serial") or 0
        if entry.get("active") is True and (live is None or serial > live["serial"]):
            n = entry.get("notification") or {}
            live = {
                "serial": serial,
                "app_name": n.get("app_name") or "",
                "desktop_entry": n.get("desktop_entry") or "",
                "summary": n.get("summary") or "",
                "body": (n.get("body") or "")[:2000],
                "urgency": n.get("urgency") or "normal",
                "actions": n.get("actions") or [],
            }
    return {"live": live, "unread": unread}


key = None
while key is None:
    try:
        key = subkey(master_key())
    except Exception as e:
        print(f"notif-inline: waiting for the storage key: {e}", file=sys.stderr, flush=True)
        time.sleep(5)

last_stat = None
last_line = None
while True:
    try:
        st = os.stat(path)
        stamp = (st.st_ino, st.st_mtime_ns, st.st_size)
        if stamp != last_stat:
            last_stat = stamp
            with open(path, "rb") as f:
                data = f.read()
            if data[: len(MAGIC)] == MAGIC:
                nonce = data[len(MAGIC) + 2: HEADER]
                plain = crypto_aead_xchacha20poly1305_ietf_decrypt(data[HEADER:], AAD, nonce, key)
                line = json.dumps(summarize(json.loads(plain)), separators=(",", ":"))
                if line != last_line:
                    last_line = line
                    print(line, flush=True)
    except FileNotFoundError:
        pass
    except Exception as e:
        print(f"notif-inline: {e}", file=sys.stderr, flush=True)
    time.sleep(POLL_S)
