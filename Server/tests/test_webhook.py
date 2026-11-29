"""Öffentlicher Webhook-Eingang `POST /api/hooks/{tid}` (triggers.py, v1.5): Geheimnis zuerst (nur Header),
Größenlimit beim Streamen, Arbeit im Thread-Pool, klare 4xx statt 500.

Eigene Testinstanz (Temp-Ordner, AISBOT_OFFLINE), nie echte Serverdaten.

    cd Server && uv run python tests/test_webhook.py
"""

from __future__ import annotations

import asyncio
import os
import sys
import tempfile
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="aisbot-webhook-"))
for k in ("AISBOT_CONFIG", "AISBOT_DATA"):
    os.environ.pop(k, None)
os.environ.update(AISBOT_HOME=str(TMP), AISBOT_OFFLINE="1", AISBOT_SECRETS_BACKEND="file")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import server, triggers  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
db, svc = server.db, server.trigger_svc
OWNER = {"Authorization": f"Bearer {server.TOKEN}"}
c = TestClient(server.app)
passed = 0
server.service.enqueue = lambda *a, **k: None  # kein echter Chat-Lauf


def ok(cond, msg: str) -> None:
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print(f"  ✓ {msg}")


def bot(name: str) -> str:
    return db.create_bot(name=name, label="Test", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots",
                                                          "accessory": "none"}, character="kurz", model="claude-haiku-5-5")


def hook(bid: str, **cfg) -> tuple[str, str]:
    r = c.post(f"/api/bots/{bid}/triggers", headers=OWNER, json={"kind": "webhook", "title": "Hook", "prompt": "Mach was.",
                                                                 "config": cfg})
    assert r.status_code == 200, r.text
    return r.json()["id"], r.json()["secret"]


b1 = bot("Hooky")
tid, secret = hook(b1)
H = {"X-Scoops-Secret": secret}

print("Geheimnis")
ok(c.post(f"/api/hooks/{tid}", headers=H, json={"a": 1}).status_code == 200, "richtiges Geheimnis im Header → 200")
ok(c.post(f"/api/hooks/{tid}", headers={"Authorization": f"Bearer {secret}"}, json={}).status_code == 200, "Bearer-Header → 200")
ok(c.post(f"/api/hooks/{tid}", params={"secret": secret}, json={}).status_code == 401, "?secret= in der URL wird nicht mehr angenommen")
ok(c.post(f"/api/hooks/{tid}", headers={"X-Scoops-Secret": "falsch"}, json={}).status_code == 401, "falsches Geheimnis → 401")
ok(c.post("/api/hooks/trg_gibtsnicht", headers=H, json={}).status_code == 401, "unbekannter Auslöser → 401 (verrät nichts)")

print("Pausiert")
c.patch(f"/api/triggers/{tid}", headers=OWNER, json={"enabled": False})
ok(c.post(f"/api/hooks/{tid}", headers={"X-Scoops-Secret": "falsch"}, json={}).status_code == 401,
   "pausiert + falsches Geheimnis → 401, nicht 409")
ok(c.post(f"/api/hooks/{tid}", json={}).status_code == 401, "pausiert ohne Geheimnis → 401")
ok(c.post(f"/api/hooks/{tid}", headers=H, json={}).status_code == 409, "pausiert + richtiges Geheimnis → 409")
c.patch(f"/api/triggers/{tid}", headers=OWNER, json={"enabled": True})

print("Größe")
big = b"x" * (triggers.MAX_WEBHOOK_BYTES + 1)
ok(c.post(f"/api/hooks/{tid}", headers={"X-Scoops-Secret": "falsch"}, content=big).status_code == 401,
   "zu groß + falsches Geheimnis → 401 (Geheimnis zuerst)")
ok(c.post(f"/api/hooks/{tid}", headers=H, content=big).status_code == 413, "zu groß mit Content-Length → 413")


def chunks():
    for _ in range(40):
        yield b"y" * 1024


ok(c.post(f"/api/hooks/{tid}", headers=H, content=chunks()).status_code == 413, "zu groß ohne Content-Length (gestreamt) → 413")
ok(c.post(f"/api/hooks/{tid}", headers=H, content=b"z" * triggers.MAX_WEBHOOK_BYTES).status_code == 200, "genau 16 KB → 200")

print("Thread-Pool")
where: list[bool] = []
orig_fire = svc.fire


def probe(*a, **k):
    try:
        asyncio.get_running_loop()
        where.append(True)
    except RuntimeError:
        where.append(False)
    return orig_fire(*a, **k)


svc.fire = probe
try:
    c.post(f"/api/hooks/{tid}", headers=H, json={"b": 2})
finally:
    svc.fire = orig_fire
ok(where == [False], "Auslöser-Arbeit läuft nicht auf dem Event-Loop")

print("Klare Fehler")
b2 = bot("Aufgabenlos")
tid2, sec2 = hook(b2, as_task=True)
server.tasks.enabled_for = lambda bot_id: False
r = c.post(f"/api/hooks/{tid2}", headers={"X-Scoops-Secret": sec2}, json={})
ok(r.status_code == 409 and "Aufgabenmodus" in r.text, "Aufgabenmodus aus → 409 mit Hinweis")
ok(c.post(f"/api/triggers/{tid2}/test", headers=OWNER, json={}).status_code == 409, "Test-Auslösen dabei ebenfalls 409")
b3 = bot("Weg")
tid3, sec3 = hook(b3)
db.q("DELETE FROM bots WHERE id=?", (b3,))  # Altlast: Auslöser eines gelöschten Scoops
r = c.post(f"/api/hooks/{tid3}", headers={"X-Scoops-Secret": sec3}, json={})
ok(r.status_code == 410, "Scoop gelöscht → 410 statt 500")

print(f"\n{passed} Prüfungen bestanden.")
