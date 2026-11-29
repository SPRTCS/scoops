"""Test für `client_id` beim Senden (App 1.5, Sende-Warteschlange): dieselbe Kennung binnen 24 h im selben Chat legt
keine zweite Nachricht an und startet keinen zweiten Lauf; ohne bzw. mit anderer Kennung wie bisher.

Eigene Testinstanz im Prozess (Temp-Ordner, eigener Port, Fake-Engine ohne KI-Aufruf) – niemals die Produktion.

    cd Server && uv run python tests/test_client_id.py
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

TMP = Path(tempfile.mkdtemp(prefix="aisbot-clientid-test-"))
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


def main() -> None:
    srv = uvicorn.Server(uvicorn.Config(server.app, host="127.0.0.1", port=PORT, log_level="warning"))
    threading.Thread(target=srv.run, daemon=True).start()
    wait_for(lambda: srv.started, 15, "Server startet")
    mila = http.post("/api/bots", headers=H, json={"name": "Mila", "mascot": MASCOT}).json()["id"]
    time.sleep(0.3)
    calls: list = []
    orig = FakeEngine.run

    def counting(**kw):
        calls.append(1)
        return orig(**kw)

    service.engine.run = counting
    FakeEngine.script = []
    print("client_id")
    a = http.post(f"/api/bots/{mila}/messages", headers=H, json={"text": "Hallo", "client_id": "loc_1"}).json()
    wait_for(lambda: not service.runs and len(calls) == 1, 15, "erster Lauf")
    b = http.post(f"/api/bots/{mila}/messages", headers=H, json={"text": "Hallo", "client_id": "loc_1"}).json()
    time.sleep(0.5)
    users = [m for m in db.messages(mila, limit=50) if m["role"] == "user"]
    ok(a["id"] == b["id"] and len(users) == 1, "gleiche client_id: dieselbe Nachricht zurück, keine zweite")
    ok(len(calls) == 1 and not service.runs, "gleiche client_id: kein zweiter Lauf")
    http.post(f"/api/bots/{mila}/messages", headers=H, json={"text": "Hallo", "client_id": "loc_2"})
    wait_for(lambda: not service.runs and len(calls) == 2, 15, "zweiter Lauf")
    http.post(f"/api/bots/{mila}/messages", headers=H, json={"text": "Hallo"})
    wait_for(lambda: not service.runs and len(calls) == 3, 15, "dritter Lauf")
    ok(len([m for m in db.messages(mila, limit=50) if m["role"] == "user"]) == 3, "andere bzw. keine client_id: wie bisher")
    srv.should_exit = True


if __name__ == "__main__":
    try:
        main()
        print(f"\nAlle {passed} Prüfungen bestanden.")
    finally:
        import shutil

        shutil.rmtree(TMP, ignore_errors=True)
