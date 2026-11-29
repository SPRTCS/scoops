"""Selbsttest IM laufenden Docker-Container des Servers (docs/docker.md). Nicht Teil der normalen Testläufe.

    docker cp tests/docker_selftest.py ais-scoops-server:/tmp/selftest.py
    docker compose exec ais-scoops python /tmp/selftest.py [--desktop]

Prüft Programme fürs Abo, die Landlock-Sandbox (Hülle für Claude Code und Codex), den Login-Hinweis und mit
--desktop den Linux-Desktop über den Computer-Server. Ruft kein Modell auf und braucht keine Zugangsdaten.
"""

from __future__ import annotations

import os
import shlex
import subprocess
import sys
import tempfile

os.environ.setdefault("AISBOT_HOME", "/data")
FAILS: list[str] = []


def ok(cond: bool, msg: str, detail: str = "") -> None:
    print(("  ✓ " if cond else "  ✗ ") + msg + (f"  [{detail.strip()[:300]}]" if detail and not cond else ""))
    if not cond:
        FAILS.append(msg)


def sh(argv: list[str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(argv, capture_output=True, text=True, timeout=120, **kw)


def main() -> None:
    from aisbot import abos, landlock, tasks
    from aisbot.profile import DATA_DIR

    print("Programme und Abo-Status")
    ok(bool(abos.claude_bin()), "Claude Code (gebündelt) vorhanden", str(abos.claude_bin()))
    ok(bool(abos.codex_bin()), "Codex (gebündelt) vorhanden", str(abos.codex_bin()))
    r = sh(["scoops", "abo-status"])
    ok(r.returncode == 0 and "Claude" in r.stdout and "ChatGPT" in r.stdout, "scoops abo-status", r.stdout + r.stderr)
    print("    " + r.stdout.strip().replace("\n", "\n    "))
    os.environ.pop("AISBOT_OFFLINE", None)
    try:
        abos.start_login("claude")
        ok(False, "start_login meldet den Befehl")
    except RuntimeError as e:
        ok("docker compose exec -it ais-scoops scoops abo-login claude" in str(e), "start_login meldet den Befehl", str(e))
    for prov in ("claude", "openai"):
        cmd = abos.login_argv(prov)
        ok(bool(cmd), f"Login-Befehl {prov}", str(cmd))
    r = sh([abos.codex_bin() or "codex", "login", "--help"])
    ok("--device-auth" in r.stdout, "Codex kennt --device-auth", r.stdout[-400:])
    r = sh([abos.claude_bin() or "claude", "auth", "login", "--help"])
    ok("--claudeai" in (r.stdout + r.stderr), "Claude Code kennt auth login --claudeai", (r.stdout + r.stderr)[-400:])

    print("Sandbox")
    mode = tasks.linux_sandbox()
    print(f"    linux_sandbox() = {mode!r}, Landlock-ABI {landlock.abi()}")
    ok(mode in ("landlock", "bwrap"), "eine Linux-Sandbox ist verfügbar")
    wd = DATA_DIR / "tasks" / "selftest"
    wd.mkdir(parents=True, exist_ok=True)
    secret = DATA_DIR.parent / ".secret-key"
    if not secret.exists():
        from aisbot import secrets_store
        secrets_store.set_secret("selftest", "x", "y")
    hull = tasks.landlock_hull("selftest", [str(wd)], tasks.sensitive_paths())
    # So ruft Claude Code die Hülle auf (CLAUDE_CODE_SHELL_PREFIX): '<hülle>' '<ganzer Befehl>'
    def run(cmd: str) -> subprocess.CompletedProcess:
        return sh(["/bin/zsh", "-c", f"{shlex.quote(hull)} {shlex.quote(cmd)}"], cwd=str(wd))
    r = run("echo drinnen; print -r -- $ZSH_VERSION")
    ok(r.returncode == 0 and "drinnen" in r.stdout and r.stdout.strip().splitlines()[-1], "Befehl läuft in zsh in der Hülle",
       r.stdout + r.stderr)
    r = run(f"echo hallo > {wd}/datei.txt && cat {wd}/datei.txt")
    ok(r.returncode == 0 and "hallo" in r.stdout, "schreiben im Arbeitsordner", r.stderr)
    r = run("echo x > /data/boese.txt")
    ok(r.returncode != 0 and not os.path.exists("/data/boese.txt"), "schreiben außerhalb verboten", r.stderr)
    r = run(f"cat {secret}")
    ok(r.returncode != 0, "Schlüsseldatei .secret-key nicht lesbar", r.stdout + r.stderr)
    r = run(f"cat {DATA_DIR.parent / 'secrets.enc'}")
    ok(r.returncode != 0, "secrets.enc nicht lesbar", r.stdout[:80] + r.stderr)
    r = run("ls /data/home/.claude 2>&1; ls /usr/bin | head -3")
    ok("Permission denied" in r.stdout or "No such file" in r.stdout, "~/.claude (Claude-Login) nicht lesbar", r.stdout)
    from pathlib import Path as P
    cdir = P.home() / ".claude"
    (cdir / "shell-snapshots").mkdir(parents=True, exist_ok=True)
    (cdir / "shell-snapshots" / "selftest.sh").write_text("echo snapshot-ok\n")
    (cdir / "selftest-geheim").write_text("geheim\n")
    hull2 = tasks.landlock_hull("selftest2", [str(wd)], tasks.sensitive_paths(), read=[str(cdir / "shell-snapshots")])
    r = sh(["/bin/zsh", "-c", f"{shlex.quote(hull2)} {shlex.quote('source ' + str(cdir / 'shell-snapshots/selftest.sh') + '; cat ' + str(cdir / 'selftest-geheim'))}"])
    ok("snapshot-ok" in r.stdout and "geheim" not in r.stdout, "Shell-Momentaufnahme lesbar, Rest von ~/.claude nicht",
       r.stdout + r.stderr)
    (cdir / "selftest-geheim").unlink()
    (cdir / "shell-snapshots" / "selftest.sh").unlink()
    r = run("echo t > /tmp/scoops-selftest && cat /tmp/scoops-selftest && git --version && python3 -V")
    ok(r.returncode == 0 and "git version" in r.stdout, "/tmp und Werkzeuge (git, python) nutzbar", r.stdout + r.stderr)
    if landlock.abi() >= 6:
        r = run("kill -0 1; echo rc=$?")
        ok("rc=0" not in r.stdout, "keine Signale an Prozesse außerhalb (Server)", r.stdout + r.stderr)
    r = run("curl -sS -o /dev/null -w '%{http_code}' https://example.com")
    ok(r.stdout.strip() in ("200", "301", "302"), "Netz erlaubt", r.stdout + r.stderr)

    print("Codex in der Hülle")
    codex_home = tempfile.mkdtemp(prefix="codexhome-", dir=str(DATA_DIR / "abo"))
    # Hülle mit Ziel (so startet der Server Codex): erst Landlock, dann das Programm mit allen Argumenten
    shull = tasks.landlock_hull("selftest-ziel", [str(wd)], tasks.sensitive_paths(), rw=[codex_home], target="/bin/sh")
    r = sh([shull, "-c", f"echo z > {wd}/ziel.txt && echo h > {codex_home}/auth-test && cat {wd}/ziel.txt {codex_home}/auth-test; "
            f"cat {secret} && echo LECK; echo x > /data/data/abo/fremd 2>/dev/null && echo LECK2; true"])
    ok(r.stdout.split() == ["z", "h"] and "LECK" not in r.stdout, "Hülle mit Ziel: Bereich und CODEX_HOME beschreibbar, Rest gesperrt",
       r.stdout + r.stderr)
    chull = tasks.landlock_hull("selftest-codex", [str(wd)], tasks.sensitive_paths(), rw=[codex_home], target=abos.codex_bin())
    r = sh([chull, "--version"], env={**os.environ, "CODEX_HOME": codex_home})
    ok(r.returncode == 0 and "codex" in r.stdout.lower(), "Codex startet in der Hülle", r.stdout + r.stderr)
    r = sh([chull, "login", "status"], env={**os.environ, "CODEX_HOME": codex_home})
    ok("not logged in" in (r.stdout + r.stderr).lower(), "Codex liest seinen CODEX_HOME in der Hülle", r.stdout + r.stderr)

    if "--desktop" in sys.argv:
        print("Linux-Desktop")
        from aisbot.computer import Computer
        url = os.environ.get("AISBOT_DESKTOP_URL") or "http://desktop:8000"
        c = Computer(url)
        try:
            c.wait_until_ready(timeout=120)
            ok(c.linux, "Computer-Server meldet Linux")
            s = c.screen
            ok(s.width > 0 and s.height > 0, f"Bildschirm {s.width}x{s.height}")
            png = c.screenshot_png()
            ok(png[:4] == b"\x89PNG" and len(png) > 5000, f"Screenshot ({len(png)} Bytes)")
            with open("/tmp/desktop.png", "wb") as f:
                f.write(png)
            d = c.shell("print -r -- zsh:$ZSH_VERSION; whoami; ls ~")
            ok("zsh:" in (d.get("stdout") or "") and "scoop" in (d.get("stdout") or ""), "terminal läuft in zsh als scoop",
               str(d))
            import time
            t0 = time.time()
            c.shell("nohup chromium about:blank >/dev/null 2>&1 &")
            ok(time.time() - t0 < 5, f"Programm im Hintergrund blockiert terminal nicht ({time.time() - t0:.1f} s)")
            time.sleep(8)
            c.key("ctrl+l")
            c.type_text("https://example.org\n")
            time.sleep(5)
            png = c.screenshot_png()
            with open("/tmp/desktop-chromium.png", "wb") as f:
                f.write(png)
            title = (c.shell("xdotool getactivewindow getwindowname").get("stdout") or "").strip()
            ok(title.startswith("Example Domain"), f"Strg+L und Tippen öffnen die Seite (Fenster: {title!r})")
            c.click("left_click", [s.width // 2, s.height // 2], None)
            x, y = c.cursor_position()
            ok(abs(x - s.width // 2) < 3 and abs(y - s.height // 2) < 3, f"Maus bewegt ({x},{y})")
            d = c.shell("ls ~/Downloads >/dev/null && echo ok")
            ok("ok" in (d.get("stdout") or ""), "Downloads-Ordner vorhanden")
        except Exception as e:  # noqa: BLE001
            ok(False, "Desktop erreichbar", repr(e))

    print()
    if FAILS:
        print(f"{len(FAILS)} Prüfung(en) fehlgeschlagen: " + "; ".join(FAILS))
        sys.exit(1)
    print("Docker-Selbsttest bestanden.")


if __name__ == "__main__":
    main()
