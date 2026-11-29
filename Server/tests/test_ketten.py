"""Aufgaben-Ketten (v1.5): Folgeauftrag per PATCH leeren ("" oder null), fehlendes Feld lässt ihn stehen."""

from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

TMP = Path(tempfile.mkdtemp(prefix="aisbot-ketten-"))
os.environ["AISBOT_HOME"] = str(TMP)
os.environ["AISBOT_OFFLINE"] = "1"
os.environ["AISBOT_SECRETS_BACKEND"] = "file"

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import server  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
H = {"Authorization": f"Bearer {server.TOKEN}"}
MASCOT = {"shape": "bean", "color": "#7C5CFF", "eyes": "dots", "accessory": "none"}


def test_folgeauftrag_leeren() -> None:
    db, tasks = server.db, server.service.tasks
    tasks.enabled_for = lambda b: True
    a = db.create_bot(name="Anna", label="T", mascot=MASCOT, character="k", model="claude-haiku-5-5")
    b = db.create_bot(name="Ben", label="T", mascot=MASCOT, character="k", model="claude-haiku-5-5")
    t = tasks.start(a, a, "Recherche", "Such etwas", backlog=True, next_bot_id=b, next_prompt="Schreib einen Text")
    c = TestClient(server.app)
    r = c.patch(f"/api/tasks/{t['id']}", headers=H, json={"title": "Recherche 2"})
    assert r.status_code == 200 and r.json()["next_prompt"] == "Schreib einen Text", "ohne Feld bleibt der Folgeauftrag"
    r = c.patch(f"/api/tasks/{t['id']}", headers=H, json={"next_prompt": ""})
    assert r.status_code == 200, r.text
    d = r.json()
    assert not d["next_prompt"] and d["next_bot_id"] == b, d
    assert not tasks.row(t["id"])["next_prompt"], "auch in der Datenbank geleert"
    c.patch(f"/api/tasks/{t['id']}", headers=H, json={"next_prompt": "Neu"})
    r = c.patch(f"/api/tasks/{t['id']}", headers=H, json={"next_prompt": None})
    assert not r.json()["next_prompt"], "null leert ebenfalls"
    print("  ✓ Folgeauftrag: \"\"/null leeren, fehlendes Feld lässt ihn stehen")


if __name__ == "__main__":
    test_folgeauftrag_leeren()
    print("Alle Ketten-Tests bestanden.")
