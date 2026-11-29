"""Plattformunabhängiger Geheimnis-Speicher für macOS und Linux/Docker (v1.5).

- **macOS (Standard):** macOS-Schlüsselbund über `security -i` (stdin, Geheimnisse erscheinen nie in `ps`).
- **Linux / Docker** (`sys.platform != "darwin"` oder `AISBOT_SECRETS_BACKEND=file`):
  verschlüsselte Datei `<HOME>/secrets.enc` (Fernet / AES-128-CBC + HMAC-SHA256, Modus 0600),
  gesichert über `AISBOT_SECRET_KEY` oder eine automatisch erzeugte Schlüsseldatei `<HOME>/.secret-key` (0600).
  Ist `AISBOT_SECRET_KEY` eine Passphrase (kein Fernet-Schlüssel), wird der Schlüssel mit scrypt und einem
  gespeicherten Salz (`<HOME>/.secret-salt`, 0600) abgeleitet; ältere Dateien (SHA-256 ohne Salz) werden beim
  ersten Lesen transparent neu verschlüsselt.
- macOS ohne `security` (oder Linux mit erzwungenem Schlüsselbund): fällt sauber auf die Datei zurück.
- Optionaler Fallback auf Umgebungsvariablen (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `COMPOSIO_API_KEY`)
  für schlanke Container-Deployments.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
from pathlib import Path

from cryptography.fernet import Fernet, InvalidToken

from . import profile

_LOCK = threading.RLock()
_KDF_CACHE: dict[tuple[str, bytes], bytes] = {}
SCRYPT_N, SCRYPT_R, SCRYPT_P = 2 ** 15, 8, 1

# Umgebungsvariablen-Fallback für Container/Linux (Dienst-Suffix + Account → Env-Name)
_ENV_MAP = {
    ("anthropic", "api-key"): "ANTHROPIC_API_KEY",
    ("openai", "api-key"): "OPENAI_API_KEY",
    ("composio", "api-key"): "COMPOSIO_API_KEY",
}


def backend() -> str:
    """Aktiver Speicher: 'keychain' (macOS) oder 'file' (Linux/Docker/Test)."""
    forced = (os.environ.get("AISBOT_SECRETS_BACKEND") or "").strip().lower()
    if forced == "file":
        return "file"
    if forced == "keychain" or sys.platform == "darwin":
        # Ohne `security` (Linux, Docker, abgespecktes System) bleibt nur die Datei
        return "keychain" if shutil.which("security") else "file"
    return "file"


def _security(args: list[str], **kw) -> subprocess.CompletedProcess | None:
    """`security` aufrufen; None, wenn das Programm fehlt (dann gilt der Datei-Speicher)."""
    try:
        return subprocess.run(["security", *args], capture_output=True, text=True, **kw)
    except (FileNotFoundError, PermissionError):
        return None


def _store_path() -> Path:
    return Path(os.environ.get("AISBOT_SECRETS_FILE") or (profile.HOME / "secrets.enc"))


def _key_path() -> Path:
    return Path(os.environ.get("AISBOT_SECRETS_KEY_FILE") or (profile.HOME / ".secret-key"))


def _salt_path() -> Path:
    return _key_path().with_name(".secret-salt")


def _salt() -> bytes:
    sp = _salt_path()
    if sp.exists():
        data = sp.read_bytes()
        if len(data) >= 16:
            return data
    sp.parent.mkdir(parents=True, exist_ok=True)
    salt = os.urandom(16)
    tmp = sp.with_suffix(".tmp")
    tmp.write_bytes(salt)
    os.chmod(tmp, 0o600)
    os.replace(tmp, sp)
    return salt


def _passphrase_key(raw: str) -> bytes:
    """Fernet-Schlüssel aus einer Passphrase: scrypt mit gespeichertem Salz (langsam gegen Durchprobieren)."""
    salt = _salt()
    hit = _KDF_CACHE.get((raw, salt))
    if hit is None:
        dk = hashlib.scrypt(raw.encode("utf-8"), salt=salt, n=SCRYPT_N, r=SCRYPT_R, p=SCRYPT_P, maxmem=64 * 1024 * 1024,
                            dklen=32)
        hit = _KDF_CACHE[(raw, salt)] = base64.urlsafe_b64encode(dk)
    return hit


def _legacy_fernet() -> Fernet | None:
    """Schlüssel älterer Versionen (SHA-256 der Passphrase ohne Salz), nur zum einmaligen Umschlüsseln."""
    raw = (os.environ.get("AISBOT_SECRET_KEY") or "").strip()
    if not raw:
        return None
    try:
        Fernet(raw.encode())
        return None  # echter Fernet-Schlüssel: wurde nie abgeleitet
    except ValueError:
        return Fernet(base64.urlsafe_b64encode(hashlib.sha256(raw.encode("utf-8")).digest()))


def _fernet() -> Fernet:
    raw = (os.environ.get("AISBOT_SECRET_KEY") or "").strip()
    if raw:
        try:
            return Fernet(raw.encode())
        except ValueError:
            return Fernet(_passphrase_key(raw))
    kp = _key_path()
    kp.parent.mkdir(parents=True, exist_ok=True)
    if kp.exists():
        key = kp.read_bytes().strip()
    else:
        key = Fernet.generate_key()
        tmp = kp.with_suffix(".tmp")
        tmp.write_bytes(key)
        os.chmod(tmp, 0o600)
        os.replace(tmp, kp)
    return Fernet(key)


def _read_file_store() -> dict[str, dict[str, str]]:
    p = _store_path()
    if not p.exists():
        return {}
    try:
        blob = p.read_bytes()
    except OSError:
        return {}
    migrate = False
    try:
        plain = _fernet().decrypt(blob)
    except InvalidToken:
        legacy = _legacy_fernet()
        try:
            if legacy is None:
                return {}
            plain = legacy.decrypt(blob)
            migrate = True
        except InvalidToken:
            return {}
    try:
        data = json.loads(plain.decode("utf-8"))
    except ValueError:
        return {}
    if not isinstance(data, dict):
        return {}
    if migrate:  # mit dem neuen, gesalzenen Schlüssel neu schreiben
        _write_file_store(data)
    return data


def _write_file_store(data: dict[str, dict[str, str]]) -> None:
    p = _store_path()
    p.parent.mkdir(parents=True, exist_ok=True)
    blob = _fernet().encrypt(json.dumps(data, separators=(",", ":"), sort_keys=True).encode("utf-8"))
    tmp = p.with_suffix(".tmp")
    tmp.write_bytes(blob)
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)


def _env_fallback(service: str, account: str) -> str | None:
    prefix = profile.KEYCHAIN_PREFIX + "-"
    short = service[len(prefix):] if service.startswith(prefix) else service
    env_name = _ENV_MAP.get((short, account))
    if not env_name:
        return None
    val = (os.environ.get(env_name) or "").strip()
    return val or None


def _escape_security(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def _decode_hex_if_needed(value: str) -> str:
    if re.fullmatch(r"[0-9a-f]+", value) and len(value) % 2 == 0 and len(value) >= 16:
        try:
            dec = bytes.fromhex(value).decode("utf-8")
            if dec.isprintable():
                return dec
        except ValueError:
            pass
    return value


def _file_get(service: str, account: str) -> str | None:
    with _LOCK:
        val = (_read_file_store().get(service) or {}).get(account)
    return val if val else _env_fallback(service, account)


def get_secret(service: str, account: str) -> str | None:
    """Liest ein Geheimnis aus dem aktiven Speicher (mit Env-Fallback für bekannte API-Schlüssel)."""
    if backend() == "file":
        return _file_get(service, account)
    r = _security(["find-generic-password", "-s", service, "-a", account, "-w"])
    if r is None:
        return _file_get(service, account)
    if r.returncode != 0:
        return _env_fallback(service, account)
    val = r.stdout.rstrip("\n")
    return _decode_hex_if_needed(val) if val else _env_fallback(service, account)


def set_secret(service: str, account: str, secret: str, *, label: str | None = None) -> None:
    """Speichert ein Geheimnis sicher (auf macOS über `security -i` via stdin, nie als CLI-Argument)."""
    if backend() == "file":
        _file_set(service, account, secret)
        return
    # Auf macOS: bei Zeilenumbrüchen oder Sonderzeichen sicher über stdin-Kommando speichern
    if "\n" in secret or "\r" in secret:
        # `security -i` liest zeilenweise; mehrzeilige Werte als Hex (-X) übergeben
        hex_val = secret.encode("utf-8").hex()
        parts = [f'add-generic-password -U -s "{_escape_security(service)}" -a "{_escape_security(account)}"']
        if label:
            parts.append(f'-l "{_escape_security(label)}"')
        parts.append(f'-X "{hex_val}"')
        cmd = " ".join(parts) + "\n"
    else:
        parts = [f'add-generic-password -U -s "{_escape_security(service)}" -a "{_escape_security(account)}"']
        if label:
            parts.append(f'-l "{_escape_security(label)}"')
        parts.append(f'-w "{_escape_security(secret)}"')
        cmd = " ".join(parts) + "\n"
    r = _security(["-i"], input=cmd)
    if r is None:
        _file_set(service, account, secret)
        return
    if r.returncode != 0 or "security: sec" in (r.stderr or "").lower():
        raise RuntimeError(f"Schlüsselbund-Fehler: {(r.stderr or '').strip()[:200]}")


def _file_set(service: str, account: str, secret: str) -> None:
    with _LOCK:
        data = _read_file_store()
        svc = dict(data.get(service) or {})
        svc[account] = secret
        data[service] = svc
        _write_file_store(data)


def _file_delete(service: str, account: str) -> None:
    with _LOCK:
        data = _read_file_store()
        svc = data.get(service)
        if isinstance(svc, dict) and account in svc:
            del svc[account]
            if not svc:
                del data[service]
            _write_file_store(data)


def delete_secret(service: str, account: str) -> None:
    """Entfernt ein Geheimnis (ohne Fehler, falls es nicht existiert)."""
    if backend() == "file" or _security(["delete-generic-password", "-s", service, "-a", account]) is None:
        _file_delete(service, account)
