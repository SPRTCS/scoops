"""Aufgaben-Ketten (v1.5): Folgeaufgabe auch bei zwei gleichzeitigen „Abnehmen“ nur einmal; Kette an einen Scoop
ohne Aufgabenmodus wird gleich beim Anlegen abgelehnt.

Eigene Testinstanz (Temp-Ordner, AISBOT_OFFLINE), nie echte Serverdaten.

    cd Server && uv run python tests/test_task_chains.py
"""

from __future__ import annotations

import os
import sys
import tempfile
import threading
import time
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="aisbot-chains-"))
for k in ("AISBOT_CONFIG", "AISBOT_DATA"):
    os.environ.pop(k, None)
os.environ.update(AISBOT_HOME=str(TMP), AISBOT_OFFLINE="1", AISBOT_SECRETS_BACKEND="file")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import server  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
db, tasks = server.db, server.tasks
OWNER = {"Authorization": f"Bearer {server.TOKEN}"}
c = TestClient(server.app)
passed = 0


def ok(cond, msg: str) -> None:
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print(f"  ✓ {msg}")


def bot(name: str) -> str:
    return db.create_bot(name=name, label="Test", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots",
                                                          "accessory": "none"}, character="kurz", model="claude-haiku-5-5")


rex, mila, ohne = bot("Rex"), bot("Mila"), bot("Ohne")
orig_enabled = tasks.enabled_for
tasks.enabled_for = lambda b: b != ohne and orig_enabled(b)

print("Kette an Scoop ohne Aufgabenmodus")
r = c.post("/api/tasks", headers=OWNER, json={"chat_id": rex, "actor_id": rex, "title": "A", "prompt": "Tu was.",
                                              "backlog": True, "next_bot_id": ohne})
ok(r.status_code == 400 and "Folge-Scoop" in r.json()["error"], "Anlegen → 400 mit klarem Hinweis")
r = c.post("/api/tasks", headers=OWNER, json={"chat_id": rex, "actor_id": rex, "title": "A", "prompt": "Tu was.",
                                              "backlog": True})
tid = r.json()["id"]
r = c.patch(f"/api/tasks/{tid}", headers=OWNER, json={"next_bot_id": ohne})
ok(r.status_code in (400, 409) and "Folge-Scoop" in r.json()["error"], "Ändern → 4xx mit klarem Hinweis")

print("Gleichzeitiges Abnehmen")
r = c.post("/api/tasks", headers=OWNER, json={"chat_id": rex, "actor_id": rex, "title": "Recherche", "prompt": "Finde was.",
                                              "backlog": True, "next_bot_id": mila, "next_mode": "after_accept"})
ok(r.status_code == 200, "Kette Rex → Mila angelegt")
tid = r.json()["id"]
tasks._set(tasks.row(tid), state="done", review="review", result="Ergebnis")

started: list[str] = []
orig_start = tasks.start


def slow_start(*a, **k):
    time.sleep(0.3)  # Fenster zwischen Prüfen und Setzen von child_task_id weit öffnen
    child = orig_start(*a, **k)
    started.append(child["id"])
    return child


tasks.start = slow_start
barrier = threading.Barrier(2)
results: list = []


def accept():
    barrier.wait()
    try:
        results.append(tasks.accept(tid))
    except Exception as e:  # noqa: BLE001
        results.append(e)


ths = [threading.Thread(target=accept) for _ in range(2)]
for t in ths:
    t.start()
for t in ths:
    t.join(10)
tasks.start = orig_start
ok(len(started) == 1, "nur eine Folgeaufgabe gestartet")
children = db.q("SELECT id FROM tasks WHERE parent_task_id=?", (tid,))
ok(len(children) == 1 and tasks.row(tid)["child_task_id"] == children[0]["id"], "Vorgänger verweist auf genau diese Folgeaufgabe")

print(f"\n{passed} Prüfungen bestanden.")
