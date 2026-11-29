"""Braindump anlegen (v1.5, braindump.py): Ein Fehler mittendrin hinterlässt keine verlorenen Einträge, Wiederholen mit
`client_key` legt nichts doppelt an, Erinnerungszeiten vom Modell (UTC) landen in Serverzeit. Eigene Testdaten."""

from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

TMP = Path(tempfile.mkdtemp(prefix="aisbot-braindump-"))
os.environ["AISBOT_HOME"] = str(TMP)
os.environ["AISBOT_OFFLINE"] = "1"
os.environ["AISBOT_SECRETS_BACKEND"] = "file"

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import braindump, server  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
db = server.db
H = {"Authorization": f"Bearer {server.TOKEN}"}


def test_reminder_utc_in_serverzeit() -> None:
    assert braindump._next_reminder_iso("2030-06-01T07:00:00Z") == "2030-06-01T09:00:00+02:00"
    assert braindump._next_reminder_iso("2030-01-15T08:30:00+00:00") == "2030-01-15T09:30:00+01:00"
    assert braindump._next_reminder_iso("2030-01-15T09:30:00") == "2030-01-15T09:30:00+01:00"
    print("  ✓ Erinnerung: UTC-Zeit → Serverzeit, wie der Planer sie vergleicht")


def test_commit_teilfehler_und_wiederholung() -> None:
    bid = db.create_bot(name="Mila", label="T", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots",
                                                         "accessory": "none"}, character="k", model="claude-haiku-5-5")
    tasks = server.service.tasks
    tasks.enabled_for = lambda b: True
    real_start = tasks.start
    fail = {"on": True}

    def flaky(*a, **kw):
        if fail["on"] and a[2] == "Zweite Aufgabe":
            raise RuntimeError("Aufgaben-Limit erreicht")
        return real_start(*a, **kw)

    tasks.start = flaky
    items = [
        {"id": "bd_1", "kind": "memory", "title": "Hafermilch", "details": "trinkt Hafermilch", "bot_id": bid},
        {"id": "bd_2", "kind": "task", "title": "Erste Aufgabe", "details": "a", "bot_id": bid, "start_mode": "open"},
        {"id": "bd_3", "kind": "task", "title": "Zweite Aufgabe", "details": "b", "bot_id": bid, "start_mode": "open"},
        {"id": "bd_4", "kind": "reminder", "title": "Steuer", "details": "Steuerberater", "bot_id": bid,
         "when": "2030-06-01T07:00:00Z"},
    ]
    c = TestClient(server.app)
    try:
        r = c.post("/api/braindump/commit", headers=H, json={"items": items, "client_key": "k-123"})
        assert r.status_code == 200, r.text
        d = r.json()
        assert d["ok"] is False and [f["id"] for f in d["failed"]] == ["bd_3"], d
        assert d["created_item_ids"] == ["bd_1", "bd_2", "bd_4"], d
        rem = db.one("SELECT next_run FROM routines WHERE bot_id=? AND title='Steuer'", (bid,))
        assert rem["next_run"] == "2030-06-01T09:00:00+02:00"
        fail["on"] = False
        r2 = c.post("/api/braindump/commit", headers=H, json={"items": items, "client_key": "k-123"})
        d2 = r2.json()
        assert d2["ok"] is True and d2["created_item_ids"] == ["bd_3"], d2
        assert sorted(d2["skipped_item_ids"]) == ["bd_1", "bd_2", "bd_4"]
    finally:
        tasks.start = real_start
    assert len(db.q("SELECT id FROM tasks WHERE bot_id=? AND title='Erste Aufgabe'", (bid,))) == 1, "nicht doppelt"
    assert len(db.q("SELECT id FROM tasks WHERE bot_id=? AND title='Zweite Aufgabe'", (bid,))) == 1
    assert len(db.q("SELECT id FROM routines WHERE bot_id=? AND title='Steuer'", (bid,))) == 1
    assert len([m for m in db.memories(bid) if "Hafermilch" in m["text"]]) == 1
    print("  ✓ Commit: Teilfehler meldet angelegte/fehlgeschlagene Einträge, Wiederholung ohne Dubletten")


if __name__ == "__main__":
    n = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            n += 1
    print(f"Alle {n} Braindump-Tests bestanden.")
