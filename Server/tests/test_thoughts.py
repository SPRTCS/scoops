"""Test für den aktuellen Gedanken in der Statuskarte (`thoughts.py`, `meta.thought`, Server 1.42.1):
Bausteine (säubern, kürzen, ersetzen, entfernen, Codex-Element) und ein Chat-Lauf mit Fake-Engine (neuester Gedanke
während des Laufs, kein Verlauf danach, zählt nicht als Schritt, keine Karte nur für Gedanken).

Eigene Testinstanz im Prozess (Temp-Ordner, eigener Port, Fake-Engine ohne KI-Aufruf) – niemals die Produktion.

    cd Server && uv run python tests/test_thoughts.py
"""

from __future__ import annotations

import json
import os
import socket
import sys
import tempfile
import threading
import time
from pathlib import Path
from types import SimpleNamespace

TMP = Path(tempfile.mkdtemp(prefix="aisbot-thoughts-test-"))
TOKEN = "test-token-" + os.urandom(6).hex()
with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    PORT = s.getsockname()[1]
(TMP / "config.json").write_text(json.dumps({"api_token": TOKEN, "user_name": "Arman"}))
os.environ.update(AISBOT_DATA=str(TMP / "data"), AISBOT_CONFIG=str(TMP / "config.json"), AISBOT_OFFLINE="1",
                  AISBOT_PORT=str(PORT), AISBOT_COMPUTER_URL="http://127.0.0.1:9")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

import httpx  # noqa: E402
import uvicorn  # noqa: E402

from aisbot import server, thoughts  # noqa: E402
from aisbot.engine import Outcome  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
db, service = server.db, server.service
H = {"Authorization": f"Bearer {TOKEN}"}
http = httpx.Client(base_url=f"http://127.0.0.1:{PORT}", timeout=30)
passed = 0
MASCOT = {"shape": "bean", "color": "#7C5CFF", "eyes": "dots", "accessory": "none"}


def ok(cond, msg: str) -> None:
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print(f"  ✓ {msg}")


def wait_for(fn, timeout=10.0, msg="Bedingung"):
    end = time.time() + timeout
    while time.time() < end:
        if fn():
            return True
        time.sleep(0.05)
    raise AssertionError(f"Zeitüberschreitung: {msg}")


class FakeEngine:
    """Drehbuch: Liste aus ("line", text) und ("thought", text) in dieser Reihenfolge."""

    script: list[tuple[str, str]] = []
    saw_on_thought = False

    @classmethod
    def run(cls, **kw):
        cls.saw_on_thought = callable(kw.get("on_thought"))
        u = SimpleNamespace(dollars=0.0, input_tokens=1, output_tokens=1, cache_read_tokens=0, cache_write_tokens=0)
        usage = SimpleNamespace(by_model={kw["model"]: u}, dollars=0.0)
        lines = []
        for kind, text in cls.script:
            if kind == "line":
                kw["on_line"](text)
                lines.append(text)
            else:
                kw["on_thought"](text)
        return Outcome("Fertig.", "end_turn", usage, lines, False, kw["model"], 1)


service.engine.run = FakeEngine.run
service.openai_engine.run = FakeEngine.run


def units() -> None:
    print("Bausteine")
    ok(thoughts.clean("**Planung**\n\n\n\nIch prüfe zuerst die Tabelle.") == "Planung\nIch prüfe zuerst die Tabelle.",
       "Markdown-Fett weg, Leerzeilen zusammengefasst")
    long = thoughts.clean("x" * 5000)
    ok(len(long) == thoughts.THOUGHT_MAX and long.endswith("…"), "lange Gedanken gekürzt")
    meta: dict = {"lines": ["A"]}
    ok(thoughts.put(meta, "Erst schauen") and meta["thought"] == "Erst schauen", "Gedanke gesetzt")
    ok(not thoughts.put(meta, "Erst schauen") and not thoughts.put(meta, "   "), "unverändert oder leer: nichts")
    ok(thoughts.put(meta, "Jetzt vergleichen") and meta["thought"] == "Jetzt vergleichen", "neuer Gedanke ersetzt den alten")
    thoughts.clear(meta)
    ok("thought" not in meta, "am Ende entfernt")
    item = SimpleNamespace(summary=["**Plan**\nOrdner lesen", " ", "Dann zusammenfassen"])
    ok(thoughts.from_codex_item(item) == "**Plan**\nOrdner lesen\n\nDann zusammenfassen", "Codex-Zusammenfassung zu einem Text")


def run_chat() -> None:
    srv = uvicorn.Server(uvicorn.Config(server.app, host="127.0.0.1", port=PORT, log_level="warning"))
    threading.Thread(target=srv.run, daemon=True).start()
    wait_for(lambda: srv.started, 15, "Server startet")
    r = http.post("/api/bots", headers=H, json={"name": "Mila", "mascot": MASCOT})
    mila = r.json()["id"]
    time.sleep(0.3)

    print("Chat-Lauf mit Gedanken")
    seen: list = []
    orig = service.publish

    def spy(typ, data):
        if typ == "message.updated" and (data.get("meta") or {}).get("thought"):
            seen.append(data["meta"]["thought"])
        orig(typ, data)

    service.publish = spy
    FakeEngine.script = [("thought", "Ich schaue zuerst in die Tabelle."), ("line", "Liest die Tabelle"),
                         ("thought", "**Zwei Leads** sind neu."), ("line", "Bereitet eine Mail vor"),
                         ("thought", "Fertig, kurz zusammenfassen.")]
    http.post(f"/api/bots/{mila}/messages", headers=H, json={"text": "Neue Leads?"})
    wait_for(lambda: not service.runs and any(m["role"] == "bot" for m in db.messages(mila, limit=50)), 15, "Lauf fertig")
    time.sleep(0.2)
    service.publish = orig
    ok(FakeEngine.saw_on_thought, "Engine bekommt on_thought")
    ok("Zwei Leads sind neu." in seen and "Fertig, kurz zusammenfassen." in seen, "Karte zeigt während des Laufs den aktuellen Gedanken")
    status = next(m for m in db.messages(mila, limit=50) if m["role"] == "status")
    meta = status["meta"]
    ok(meta["lines"] == ["Liest die Tabelle", "Bereitet eine Mail vor"], "Schritte unverändert (Gedanke nicht in lines)")
    ok("thought" not in meta and "thoughts" not in meta, "nach dem Lauf kein Gedanke gespeichert")
    reply = [m for m in db.messages(mila, limit=50) if m["role"] == "bot"][-1]
    ok(reply["meta"]["run_info"]["steps"] == 2, "run_info.steps zählt nur Schritte")

    print("Nur Gedanken, keine Schritte")
    FakeEngine.script = [("thought", "Einfache Frage, direkt antworten.")]
    n_status = sum(1 for m in db.messages(mila, limit=100) if m["role"] == "status")
    http.post(f"/api/bots/{mila}/messages", headers=H, json={"text": "Wie spät ist es?"})
    wait_for(lambda: not service.runs and sum(1 for m in db.messages(mila, limit=100) if m["role"] == "bot") >= 2, 15,
             "zweiter Lauf fertig")
    time.sleep(0.2)
    ok(sum(1 for m in db.messages(mila, limit=100) if m["role"] == "status") == n_status,
       "reine Antwort mit Gedanke: keine zusätzliche Statuskarte")
    srv.should_exit = True


if __name__ == "__main__":
    try:
        units()
        run_chat()
        print(f"\nAlle {passed} Prüfungen bestanden.")
    finally:
        import shutil

        shutil.rmtree(TMP, ignore_errors=True)
