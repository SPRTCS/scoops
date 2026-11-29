"""Linux/Docker (docs/docker.md): Abo-Anmeldung ohne Mac-Oberfläche, Geheimnis-Speicher für Aufgaben gesperrt,
Shell-Sandbox unter Linux. Läuft auch auf dem Mac (Linux wird über AISBOT_HEADLESS bzw. Attrappen nachgestellt)."""

from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

TMP = Path(tempfile.mkdtemp(prefix="aisbot-linux-"))
os.environ["AISBOT_HOME"] = str(TMP)
os.environ["AISBOT_OFFLINE"] = "1"
os.environ["AISBOT_SECRETS_BACKEND"] = "file"

from aisbot import abos, access, computer, landlock, tasks  # noqa: E402

FAILS: list[str] = []


def ok(cond: bool, msg: str) -> None:
    print(("  ✓ " if cond else "  ✗ ") + msg)
    if not cond:
        FAILS.append(msg)


def test_login_headless() -> None:
    print("Abo-Anmeldung ohne Mac-Oberfläche")
    os.environ["AISBOT_HEADLESS"] = "1"
    try:
        argv, extra = abos.login_argv("openai") or ([], {})
        ok("--device-auth" in argv and argv[-2:] == ["login", "--device-auth"], "Codex headless mit Gerätecode")
        ok(extra.get("CODEX_HOME") == str(abos.codex_home()), "Codex mit eigenem CODEX_HOME der Scoops")
        argv, _ = abos.login_argv("openai", device=False) or ([], {})
        ok("--device-auth" not in argv, "--browser: Rückruf statt Gerätecode")
        argv, _ = abos.login_argv("claude") or ([], {})
        ok(argv[-3:] == ["auth", "login", "--claudeai"], "Claude Code: offizieller Login mit Claude-Abo")
        cmd = abos.login_command("claude") or ""
        ok(cmd.startswith("env -u ANTHROPIC_API_KEY") and "auth login --claudeai" in cmd, "Login-Befehl leert Schlüssel")
        os.environ["AISBOT_IN_DOCKER"] = "1"
        shown = abos.login_command("openai", shown=True) or ""
        ok(shown == "docker compose exec -it ais-scoops scoops abo-login chatgpt", "Docker: kurzer Befehl für die App")
        # Ohne Test-Sperre: Linux öffnet kein Terminal, sondern meldet den Befehl als Fehlertext an die App
        os.environ.pop("AISBOT_OFFLINE")
        try:
            abos.start_login("claude")
            ok(False, "start_login meldet headless einen Fehler")
        except RuntimeError as e:
            ok("scoops abo-login claude" in str(e), "start_login nennt den Befehl im Container")
        finally:
            os.environ["AISBOT_OFFLINE"] = "1"
    finally:
        os.environ.pop("AISBOT_HEADLESS", None)
        os.environ.pop("AISBOT_IN_DOCKER", None)


def test_secret_store_locked() -> None:
    print("Geheimnis-Speicher für Aufgaben gesperrt")
    files = [str(TMP / n) for n in ("secrets.enc", ".secret-key", ".secret-salt")]
    sens = tasks.sensitive_paths()
    priv = tasks.server_private_paths()
    ok(all(f in sens for f in files), "Arbeitsordner-Aufgaben: secrets.enc, .secret-key, .secret-salt gesperrt")
    ok(all(f in priv for f in files), "auch mit Bereich „Überall“ gesperrt")
    ok(all(access.is_secret(f) for f in files), "Read-Werkzeug behandelt sie als Zugangsdaten")
    ok(not access.is_secret(str(TMP / "data" / "tasks" / "x" / "notiz.md")), "Arbeitsordner bleibt lesbar")


def test_landlock_allowlist() -> None:
    print("Landlock: Lesesperren als Erlaubnisliste")
    root = TMP / "ll"
    for d in ("a/geheim", "a/offen", "b"):
        (root / d).mkdir(parents=True, exist_ok=True)
    (root / "a" / "key").write_text("x")
    real = os.path.realpath(root)
    allow = landlock.read_allowlist([str(root / "a" / "geheim"), str(root / "a" / "key")], extra=[str(root / "a" / "geheim" / "ws")])
    ok(f"{real}/a/offen" in allow and f"{real}/b" in allow, "Nachbarordner bleiben lesbar")
    ok(not any(x == f"{real}/a" or x.startswith(f"{real}/a/geheim") and not x.endswith("/ws") for x in allow),
       "gesperrter Ordner und sein Elternordner nicht pauschal erlaubt")
    ok(f"{real}/a/key" not in allow, "gesperrte Datei fehlt")
    ok(allow[-1].endswith("/a/geheim/ws"), "ausdrücklich erlaubte Ordner kommen dazu (Arbeitsordner)")
    ok(landlock.abi() == 0 if sys.platform != "linux" else True, "auf dem Mac kein Landlock (Hülle verweigert dort)")
    argv = landlock.hull_argv("/x/p.json", ["/bin/zsh", "-c", "ls"])
    ok(argv[1] == "-I" and argv[-4:] == ["--", "/bin/zsh", "-c", "ls"], "Hülle: isoliertes Python, dann der Befehl")


def test_linux_keys() -> None:
    print("Tastennamen für den Linux-Desktop")
    ok(computer.to_linux_key("Page_Down") == "page_down" and computer.to_linux_key("Return") == "enter",
       "pynput-Namen (page_down, enter)")
    ok(computer.to_linux_key("cmd") == "ctrl" and computer.to_linux_key("alt") == "alt", "Command → Strg, Alt bleibt Alt")
    ok(computer.to_linux_key("super") == "cmd", "Super-Taste ausdrücklich")
    ok(computer.to_pyautogui_key("alt") == "option", "Mac unverändert (alt → option)")


def test_desktop_builtin() -> None:
    print("Linux-Desktop als eingebauter Rechner")
    from aisbot import profile, prompts
    os.environ["AISBOT_DESKTOP_URL"] = "http://desktop:8000"
    try:
        ok(profile.builtin_computer() and profile.desktop_url() == "http://desktop:8000", "Desktop aktiv über AISBOT_DESKTOP_URL")
        rules = prompts.base_rules(1440, 900, "Alex", frozenset())
        ok("Linux-Desktop" in rules and "Safari" not in rules, "Arbeitsregeln beschreiben Linux statt Mac/Safari")
    finally:
        os.environ.pop("AISBOT_DESKTOP_URL")
    ok(not profile.linux_desktop(), "ohne Variable kein Desktop")
    ok("Linux-Desktop" not in prompts.base_rules(1440, 900, "Alex", frozenset()), "Mac-Regeln unverändert")


if __name__ == "__main__":
    test_login_headless()
    test_secret_store_locked()
    test_landlock_allowlist()
    test_linux_keys()
    test_desktop_builtin()
    if FAILS:
        print(f"\n{len(FAILS)} Prüfung(en) fehlgeschlagen")
        sys.exit(1)
    print("\nAlle Linux-Prüfungen bestanden.")
