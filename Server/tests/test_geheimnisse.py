"""Geheimnis-Speicher (v1.5, secrets_store.py): Ohne macOS-Programm `security` (Linux/Docker) fallen alle
Schlüsselbund-Zugriffe sauber auf die verschlüsselte Datei bzw. Umgebungsvariablen zurück (Anthropic, Composio, eigene
MCP-Server, Notion); Passphrasen werden mit scrypt und gespeichertem Salz abgeleitet, alte Dateien (SHA-256)
transparent umgeschlüsselt. Nie der echte Schlüsselbund: `security` wird im Test durch einen Fehler ersetzt."""

from __future__ import annotations

import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

TMP = Path(tempfile.mkdtemp(prefix="aisbot-geheim-"))
os.environ["AISBOT_HOME"] = str(TMP)
os.environ["AISBOT_OFFLINE"] = "1"
os.environ["AISBOT_SECRETS_BACKEND"] = "keychain"  # erzwingen: muss trotzdem ohne `security` funktionieren
os.environ["AISBOT_KEYCHAIN_PREFIX"] = "ais-scoops-geheimtest-" + os.urandom(3).hex()
for k in ("ANTHROPIC_API_KEY", "COMPOSIO_API_KEY", "AISBOT_SECRET_KEY"):
    os.environ.pop(k, None)

from cryptography.fernet import Fernet  # noqa: E402

from aisbot import secrets_store  # noqa: E402


def _no_security(*a, **kw):
    if a and a[0] and a[0][0] == "security":
        raise FileNotFoundError("security")
    return subprocess.run(*a, **kw)


secrets_store.subprocess = type("S", (), {"run": staticmethod(_no_security), "CompletedProcess": subprocess.CompletedProcess})


def test_ohne_security_programm() -> None:
    real_which = secrets_store.shutil.which
    secrets_store.shutil.which = lambda name: None
    try:
        assert secrets_store.backend() == "file", "ohne `security` gilt der Datei-Speicher"
    finally:
        secrets_store.shutil.which = real_which
    # `security` scheinbar da, aber nicht ausführbar (FileNotFoundError): ebenfalls Datei
    secrets_store.shutil.which = lambda name: "/usr/bin/security"
    try:
        from aisbot import config, connections, custom_mcp, notion_mcp
        from aisbot.profile import kc
        secrets_store.set_secret(config.KEYCHAIN_SERVICE, config.KEYCHAIN_ACCOUNT, "sk-ant-test-123")
        assert config.anthropic_api_key() == "sk-ant-test-123"
        assert connections._key() is None
        os.environ["COMPOSIO_API_KEY"] = "comp-test-456"
        try:
            assert connections._key() == "comp-test-456", "Composio über die Umgebungsvariable"
        finally:
            os.environ.pop("COMPOSIO_API_KEY")
        secrets_store.set_secret(kc("composio"), "api-key", "comp-file-789")
        assert connections._key() == "comp-file-789"
        for store in (custom_mcp.KeychainStore("testserver"), notion_mcp.KeychainStore()):
            assert store.get() == {}
            store.set({"token": "abc", "n": 1})
            assert store.get() == {"token": "abc", "n": 1}
            store.delete()
            assert store.get() == {}
        assert b"sk-ant-test-123" not in (TMP / "secrets.enc").read_bytes()
    finally:
        secrets_store.shutil.which = real_which
    print("  ✓ ohne `security`: Anthropic, Composio, eigene MCP-Server und Notion über Datei/Umgebung")


def test_passphrase_scrypt_und_umschluesseln() -> None:
    store = TMP / "pass" / "secrets.enc"
    os.environ.update(AISBOT_SECRETS_BACKEND="file", AISBOT_SECRETS_FILE=str(store),
                      AISBOT_SECRETS_KEY_FILE=str(TMP / "pass" / ".secret-key"), AISBOT_SECRET_KEY="meine lange passphrase")
    store.parent.mkdir(parents=True)
    legacy = Fernet(base64.urlsafe_b64encode(hashlib.sha256(b"meine lange passphrase").digest()))
    store.write_bytes(legacy.encrypt(json.dumps({"svc": {"acc": "alter-wert"}}).encode()))
    try:
        assert secrets_store.get_secret("svc", "acc") == "alter-wert", "alte Datei bleibt lesbar"
        blob = store.read_bytes()
        try:
            legacy.decrypt(blob)
            raise AssertionError("Datei muss mit dem neuen Schlüssel neu verschlüsselt sein")
        except Exception as e:  # noqa: BLE001
            assert type(e).__name__ == "InvalidToken", e
        salt = (TMP / "pass" / ".secret-salt")
        assert salt.exists() and len(salt.read_bytes()) == 16 and (salt.stat().st_mode & 0o777) == 0o600
        dk = hashlib.scrypt(b"meine lange passphrase", salt=salt.read_bytes(), n=secrets_store.SCRYPT_N,
                            r=secrets_store.SCRYPT_R, p=secrets_store.SCRYPT_P, maxmem=64 * 1024 * 1024, dklen=32)
        assert json.loads(Fernet(base64.urlsafe_b64encode(dk)).decrypt(blob))["svc"]["acc"] == "alter-wert"
        secrets_store.set_secret("svc", "neu", "x")
        assert secrets_store.get_secret("svc", "neu") == "x" and secrets_store.get_secret("svc", "acc") == "alter-wert"
    finally:
        for k in ("AISBOT_SECRETS_FILE", "AISBOT_SECRETS_KEY_FILE", "AISBOT_SECRET_KEY"):
            os.environ.pop(k, None)
    print("  ✓ Passphrase: scrypt mit Salz, alte SHA-256-Datei transparent umgeschlüsselt")


if __name__ == "__main__":
    n = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            n += 1
    print(f"Alle {n} Geheimnis-Tests bestanden.")
