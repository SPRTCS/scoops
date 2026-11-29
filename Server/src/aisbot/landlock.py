"""Linux-Sandbox für Shell-Befehle der Scoops (docs/docker.md): Landlock statt macOS-`sandbox-exec`.

Landlock ist ab Linux 5.13 im Kernel und braucht keine Sonderrechte. Es läuft deshalb auch in einem normalen
Docker-Container mit Standard-Seccomp, wo bubblewrap (die Sandbox von Claude Code und Codex) keine User-Namespaces
anlegen darf. Regeln wie auf dem Mac: schreiben nur in den Ordnern des Bereichs, /tmp und /dev, lesen überall außer den
gesperrten Pfaden (Zugangsdaten, Server-Daten, Geheimnis-Speicher). Netz bleibt offen. Ab Landlock-ABI 6 dürfen die
Befehle außerdem keine Signale an Prozesse außerhalb der Sandbox schicken (z. B. den Server beenden).

Aufruf als Hülle (nur Standardbibliothek, damit es ohne Paketpfad startet):
    python -I landlock.py --profile <profil.json> -- /bin/zsh -c 'befehl'
    python -I landlock.py --profile <profil.json> --shell-prefix 'befehl'   (CLAUDE_CODE_SHELL_PREFIX)
Profil: {"write": [...], "deny": [...], "rw": [...], "read": [...]}. `rw`: zusätzlich ganz lesbar und beschreibbar,
auch wenn ein Elternordner gesperrt ist (z. B. der eigene CODEX_HOME); `read`: ebenso, aber nur lesbar (z. B. die
Shell-Momentaufnahmen von Claude Code in ~/.claude/shell-snapshots). Fehlt Landlock, verweigert die Hülle den Befehl (fail closed).
"""

from __future__ import annotations

import ctypes
import json
import os
import sys

SYS_CREATE_RULESET, SYS_ADD_RULE, SYS_RESTRICT_SELF = 444, 445, 446  # auf allen Linux-Architekturen gleich
CREATE_RULESET_VERSION = 1
RULE_PATH_BENEATH = 1
PR_SET_NO_NEW_PRIVS = 38
SCOPE_SIGNAL = 1 << 1

EXECUTE, WRITE_FILE, READ_FILE, READ_DIR = 1 << 0, 1 << 1, 1 << 2, 1 << 3
REMOVE_DIR, REMOVE_FILE, MAKE_CHAR, MAKE_DIR = 1 << 4, 1 << 5, 1 << 6, 1 << 7
MAKE_REG, MAKE_SOCK, MAKE_FIFO, MAKE_BLOCK, MAKE_SYM = 1 << 8, 1 << 9, 1 << 10, 1 << 11, 1 << 12
REFER, TRUNCATE, IOCTL_DEV = 1 << 13, 1 << 14, 1 << 15

FILE_ONLY = EXECUTE | WRITE_FILE | READ_FILE | TRUNCATE | IOCTL_DEV  # Rechte, die eine Regel auf eine Datei tragen darf
READ = EXECUTE | READ_FILE | READ_DIR
DEV = READ | WRITE_FILE | IOCTL_DEV
DEFAULT_WRITE = ("/tmp", "/var/tmp", "/dev/shm")


class _RulesetAttr(ctypes.Structure):
    _fields_ = [("handled_access_fs", ctypes.c_uint64), ("handled_access_net", ctypes.c_uint64),
                ("scoped", ctypes.c_uint64)]


class _PathBeneath(ctypes.Structure):
    _pack_ = 1
    _fields_ = [("allowed_access", ctypes.c_uint64), ("parent_fd", ctypes.c_int32)]


def _libc():
    lib = ctypes.CDLL(None, use_errno=True)
    lib.syscall.restype = ctypes.c_long
    return lib


def abi() -> int:
    """Landlock-ABI-Version des Kernels, 0 = nicht verfügbar (kein Linux, zu alter Kernel, abgeschaltet)."""
    if not sys.platform.startswith("linux"):
        return 0
    try:
        r = _libc().syscall(SYS_CREATE_RULESET, None, ctypes.c_size_t(0), ctypes.c_uint32(CREATE_RULESET_VERSION))
    except Exception:  # noqa: BLE001
        return 0
    return int(r) if r > 0 else 0


def _all_fs(v: int) -> int:
    m = (1 << 13) - 1
    if v >= 2:
        m |= REFER
    if v >= 3:
        m |= TRUNCATE
    if v >= 5:
        m |= IOCTL_DEV
    return m


def _under(path: str, root: str) -> bool:
    return path == root or path.startswith(root.rstrip("/") + "/")


def read_allowlist(deny: list[str], extra: list[str] | None = None) -> list[str]:
    """Landlock kennt nur Erlaubnisse: „alles lesen außer `deny`“ wird zu den Pfaden, die übrig bleiben, wenn man von
    / aus jeden Ordner mit einem gesperrten Pfad darunter in seine Einträge zerlegt."""
    denied = sorted({os.path.realpath(d) for d in deny if d})
    keep = {os.path.realpath(e) for e in (extra or [])}
    out: list[str] = []

    def split(p: str, depth: int) -> None:
        if any(_under(p, d) for d in denied):
            return
        inner = [d for d in denied if _under(d, p) and d != p]
        if not inner or depth > 12:
            out.append(p)
            return
        try:
            names = os.listdir(p)
        except OSError:
            return
        for n in names:
            split(os.path.join(p, n), depth + 1)

    split("/", 0)
    return out + sorted(keep)


def restrict(write: list[str], deny: list[str], rw: list[str] | None = None, read: list[str] | None = None) -> int:
    """Beschränkt diesen Prozess (und alles, was er startet) dauerhaft. Gibt die ABI-Version zurück; wirft OSError,
    wenn Landlock fehlt oder eine Regel nicht greift."""
    v = abi()
    if v <= 0:
        raise OSError("Landlock ist auf diesem Linux nicht verfügbar (Kernel ab 5.13 nötig)")
    lib = _libc()
    fs = _all_fs(v)
    attr = _RulesetAttr(fs, 0, SCOPE_SIGNAL if v >= 6 else 0)
    size = ctypes.sizeof(_RulesetAttr) if v >= 6 else 8  # ältere Kernel kennen nur handled_access_fs
    fd = lib.syscall(SYS_CREATE_RULESET, ctypes.byref(attr), ctypes.c_size_t(size), ctypes.c_uint32(0))
    if fd < 0:
        e = ctypes.get_errno()
        raise OSError(e, f"landlock_create_ruleset: {os.strerror(e)}")
    rules: dict[str, int] = {}

    def add(path: str, access: int) -> None:
        real = os.path.realpath(path)
        if os.path.exists(real):
            rules[real] = rules.get(real, 0) | (access & fs)

    writable = [*DEFAULT_WRITE, *write, *(rw or [])]
    for p in read_allowlist(deny, extra=[*writable, *(read or [])]):
        add(p, READ)
    for p in writable:
        add(p, fs)
    add("/dev", DEV)
    try:
        for path, access in rules.items():
            pfd = os.open(path, os.O_PATH | os.O_CLOEXEC)
            try:
                if not os.path.isdir(path):
                    access &= FILE_ONLY
                rule = _PathBeneath(access, pfd)
                if lib.syscall(SYS_ADD_RULE, ctypes.c_int(fd), ctypes.c_int(RULE_PATH_BENEATH), ctypes.byref(rule),
                               ctypes.c_uint32(0)) != 0:
                    e = ctypes.get_errno()
                    raise OSError(e, f"landlock_add_rule {path}: {os.strerror(e)}")
            finally:
                os.close(pfd)
        if lib.prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0:
            raise OSError(ctypes.get_errno(), "PR_SET_NO_NEW_PRIVS")
        if lib.syscall(SYS_RESTRICT_SELF, ctypes.c_int(fd), ctypes.c_uint32(0)) != 0:
            e = ctypes.get_errno()
            raise OSError(e, f"landlock_restrict_self: {os.strerror(e)}")
    finally:
        os.close(fd)
    return v


def write_profile(path: str, write: list[str], deny: list[str], rw: list[str] | None = None,
                  read: list[str] | None = None) -> str:
    """Profil für die Hülle schreiben (außerhalb der beschreibbaren Ordner ablegen, sonst könnte der Befehl es ändern)."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"write": list(write), "deny": list(deny), "rw": list(rw or []), "read": list(read or [])}, f)
    os.replace(tmp, path)
    return path


def hull_argv(profile: str, argv: list[str]) -> list[str]:
    """Befehl in der Hülle: erst Landlock, dann `argv`."""
    return [sys.executable, "-I", os.path.abspath(__file__), "--profile", profile, "--", *argv]


def main(args: list[str]) -> int:
    profile, shell_prefix, rest = None, False, []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--profile" and i + 1 < len(args):
            profile, i = args[i + 1], i + 2
        elif a == "--shell-prefix":
            shell_prefix, rest, i = True, args[i + 1:], len(args)
        elif a == "--":
            rest, i = args[i + 1:], len(args)
        else:
            print(f"landlock: unbekannte Option {a}", file=sys.stderr)
            return 2
    if not profile or not rest:
        print("landlock: --profile <datei> und ein Befehl nötig", file=sys.stderr)
        return 2
    try:
        with open(profile) as f:
            p = json.load(f)
        restrict(p.get("write") or [], p.get("deny") or [], p.get("rw") or [], p.get("read") or [])
    except (OSError, ValueError) as e:
        print(f"Sandbox nicht verfügbar, Befehl nicht ausgeführt: {e}", file=sys.stderr)
        return 126
    if shell_prefix:  # Claude Code: '<hülle>' '<ganzer Befehl>' → in der Shell von Claude Code ausführen
        shell = os.environ.get("CLAUDE_CODE_SHELL") or "/bin/zsh"
        rest = [shell, "-c", " ".join(rest)]
    try:
        os.execvp(rest[0], rest)
    except OSError as e:
        print(f"landlock: {rest[0]}: {e}", file=sys.stderr)
        return 127
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
