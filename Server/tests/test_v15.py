"""Tests für alle v1.5-Serverfunktionen (Auslöser, Braindump, interaktive Karten, Aufgaben-Ketten,
Probelauf, Datei-Diffs/Rückgängig, Wissensbasis, Vorlagen-Galerie, private Gast-Chats, Linux-Geheimnis-Speicher)."""

from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

TMP = Path(tempfile.mkdtemp(prefix="aisbot-v15-"))
os.environ["AISBOT_HOME"] = str(TMP)
os.environ["AISBOT_OFFLINE"] = "1"
os.environ["AISBOT_SECRETS_BACKEND"] = "file"

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import (  # noqa: E402
    braindump,
    dry_run,
    interactive_cards,
    knowledge,
    secrets_store,
    server,
    sharing,
    task_snapshots,
)


def auth_headers() -> dict[str, str]:
    return {"Authorization": f"Bearer {server.TOKEN}"}


def make_bot(name: str = "Mila") -> str:
    bid = server.db.create_bot(
        name=name, label="Test", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots", "accessory": "none"},
        character="kurz", model="claude-haiku-5-5",
    )
    return bid


def test_health_v15_flags() -> None:
    c = TestClient(server.app)
    r = c.get("/api/health", headers=auth_headers())
    assert r.status_code == 200, r.text
    d = r.json()
    for key in ("triggers", "braindump", "interactive_cards", "task_chains", "dry_run",
                "task_diffs", "knowledge", "template_gallery", "private_guest_chats"):
        assert d.get(key) is True, f"Fähigkeit {key} fehlt in /api/health"


def test_secrets_store_file_backend() -> None:
    secrets_store.set_secret("ais-bot-test", "api-key", "super-secret-value-123")
    assert secrets_store.get_secret("ais-bot-test", "api-key") == "super-secret-value-123"
    enc = (TMP / "secrets.enc").read_bytes()
    assert b"super-secret-value-123" not in enc, "Geheimnis darf nicht im Klartext auf der Platte liegen"
    secrets_store.delete_secret("ais-bot-test", "api-key")
    assert secrets_store.get_secret("ais-bot-test", "api-key") is None


def test_triggers_webhook_and_folder() -> None:
    c = TestClient(server.app)
    bid = make_bot("TriggerBot")
    # Webhook anlegen
    r = c.post(f"/api/bots/{bid}/triggers", headers=auth_headers(), json={
        "kind": "webhook", "title": "Stripe Zahlung", "prompt": "Fasse die Zahlung zusammen.",
    })
    assert r.status_code == 200, r.text
    tr = r.json()
    tid, secret = tr["id"], tr["secret"]
    assert secret and tr["webhook_path"] == f"/api/hooks/{tid}"

    # Falsches Secret → 401
    bad = c.post(f"/api/hooks/{tid}", headers={"X-Scoops-Secret": "wrong"}, json={"amount": 49})
    assert bad.status_code == 401

    # Richtiges Secret → 200 + fire_count == 1
    ok = c.post(f"/api/hooks/{tid}", headers={"X-Scoops-Secret": secret}, json={"amount": 49})
    assert ok.status_code == 200, ok.text
    assert ok.json()["trigger"]["fire_count"] == 1

    # Ordner-Watcher
    watch_dir = Path.home() / f".scoops-test-watch-{os.getpid()}"
    watch_dir.mkdir(exist_ok=True)
    try:
        r2 = c.post(f"/api/bots/{bid}/triggers", headers=auth_headers(), json={
            "kind": "folder", "title": "Belege", "prompt": "Prüfe neue PDFs.",
            "config": {"path": str(watch_dir), "pattern": "*.pdf"},
        })
        assert r2.status_code == 200, r2.text
        (watch_dir / "rechnung.pdf").write_bytes(b"%PDF-1.4 test")
        import time
        end = time.time() + 15  # Webhook-Lauf abwarten: solange der Scoop arbeitet, wartet der Ordner-Auslöser
        while bid in server.service.runs and time.time() < end:
            time.sleep(0.05)
        assert server.trigger_svc.poll_folders() == 1
        assert server.trigger_svc.poll_folders() == 0  # bereits gesehen
    finally:
        for f in watch_dir.glob("*"):
            f.unlink(missing_ok=True)
        watch_dir.rmdir()

    # Löschen
    assert c.delete(f"/api/triggers/{tid}", headers=auth_headers()).status_code == 200


def test_braindump_analyze_and_commit() -> None:
    c = TestClient(server.app)
    bid = make_bot("Mila")
    r = c.post("/api/braindump/analyze", headers=auth_headers(), json={
        "text": "Merk dir: ich trinke Hafermilch. Erinnere mich morgen um 9 an den Steuerberater. "
                "Schreib Jonas eine Mail wegen dem Angebot. Recherchiere drei gute Kaffeemaschinen.",
        "bot_id": bid,
    })
    assert r.status_code == 200, r.text
    data = r.json()
    kinds = {it["kind"] for it in data["items"]}
    assert {"memory", "reminder", "draft", "task"} <= kinds, f"Erwartet alle 4 Arten, erhalten: {kinds}"

    # Commit
    rc = c.post("/api/braindump/commit", headers=auth_headers(), json={"items": data["items"]})
    assert rc.status_code == 200, rc.text
    res = rc.json()
    assert res["total"] == len(data["items"])
    assert len(res["created"]["memories"]) >= 1
    assert len(res["created"]["reminders"]) >= 1
    assert len(res["created"]["drafts"]) >= 1
    assert len(res["created"]["tasks"]) >= 1


def test_interactive_cards() -> None:
    c = TestClient(server.app)
    bid = make_bot("CardBot")
    # Checkliste
    m_check = interactive_cards.create_card(
        server.service, bid, bid, card_type="checkliste", title="Packliste",
        raw_items=[{"label": "Reisepass"}, {"label": "Ladegerät"}],
    )
    r = c.post(f"/api/cards/{m_check['id']}/interact", headers=auth_headers(), json={"item_id": "opt_1"})
    assert r.status_code == 200, r.text
    assert r.json()["meta"]["card"]["items"][0]["checked"] is True

    # Auswahl-Karte
    m_choice = interactive_cards.create_card(
        server.service, bid, bid, card_type="termine", title="Call mit Jonas",
        raw_items=[{"label": "Dienstag 10:00", "subtitle": "30 Min"}, {"label": "Mittwoch 14:00"}],
    )
    r2 = c.post(f"/api/cards/{m_choice['id']}/interact", headers=auth_headers(), json={"selected_ids": ["opt_2"]})
    assert r2.status_code == 200, r2.text
    card = r2.json()["meta"]["card"]
    assert card["submitted"] is True and card["selected_ids"] == ["opt_2"]


def test_task_chains_and_snapshots() -> None:
    c = TestClient(server.app)
    b1 = make_bot("Rex")
    b2 = make_bot("Mila")
    # Aufgabe in Offen mit Kette anführen
    r = c.post("/api/tasks", headers=auth_headers(), json={
        "chat_id": b1, "actor_id": b1, "title": "Recherche", "prompt": "Finde 3 Optionen.",
        "backlog": True, "next_bot_id": b2, "next_prompt": "Schreib einen Entwurf daraus.", "next_mode": "after_accept",
    })
    assert r.status_code == 200, r.text
    t = r.json()
    assert t["next_bot_id"] == b2 and t["next_bot_name"] == "Mila"

    # Snapshot + Änderungen + Rückgängig testen
    wd = Path(server.tasks.row(t["id"])["workdir"])
    (wd / "alt.txt").write_text("zeile 1\nzeile 2\n")
    task_snapshots.capture_baseline(wd)
    (wd / "alt.txt").write_text("zeile 1\nzeile 2 geändert\n")
    (wd / "neu.md").write_text("# Bericht\n")

    rc = c.get(f"/api/tasks/{t['id']}/changes", headers=auth_headers())
    assert rc.status_code == 200, rc.text
    ch = rc.json()
    assert ch["summary"]["added"] == 1 and ch["summary"]["modified"] == 1
    assert any("zeile 2 geändert" in (x.get("diff") or "") for x in ch["changes"])

    # Aufgabe als fertig markieren und abnehmen → Folgeaufgabe für Mila entsteht
    server.tasks._set(server.tasks.row(t["id"]), state="done", review="review", result="Option A gewinnt.")
    ra = c.post(f"/api/tasks/{t['id']}/accept", headers=auth_headers())
    assert ra.status_code == 200, ra.text
    accepted = ra.json()
    assert accepted.get("child_task_id"), "Folgeaufgabe wurde bei Abnahme nicht angelegt"
    child = server.tasks.row(accepted["child_task_id"])
    assert child and child["bot_id"] == b2 and child["parent_task_id"] == t["id"]

    # Rollback
    rr = c.post(f"/api/tasks/{t['id']}/rollback", headers=auth_headers())
    assert rr.status_code == 200, rr.text
    assert not (wd / "neu.md").exists()
    assert (wd / "alt.txt").read_text() == "zeile 1\nzeile 2\n"


def test_dry_run_interception() -> None:
    bid = make_bot("DryBot")
    run = dry_run.DryRun()
    out = run.record(kind="mail", title="Mail senden", details="An: jonas@example.com")
    assert out and "PROBELAUF" in out
    assert len(run.actions) == 1
    assert run.actions[0]["title"] == "Mail senden"
    msg = dry_run.post_preview_card(server.service, bid, title="Morgenbriefing", summary="Alles bereit.",
                                    actions=run.actions)
    assert msg["meta"]["kind"] == "dry_run"
    assert len(msg["meta"]["dry_run"]["actions"]) == 1


def test_knowledge_base_hybrid_search() -> None:
    c = TestClient(server.app)
    bid = make_bot("WissenBot")
    r1 = c.post(f"/api/bots/{bid}/knowledge", headers=auth_headers(), json={
        "kind": "note", "title": "Preisliste 2026",
        "content": "Unser Beratungstagessatz beträgt 1.850 Euro netto. Workshops kosten 2.400 Euro.",
    })
    assert r1.status_code == 200, r1.text
    doc = r1.json()
    assert doc["chunk_count"] >= 1

    r2 = c.get(f"/api/bots/{bid}/knowledge/search", params={"q": "Tagessatz Workshops"}, headers=auth_headers())
    assert r2.status_code == 200, r2.text
    hits = r2.json()["hits"]
    assert hits and "1.850" in hits[0]["text"]

    assert c.post(f"/api/knowledge/{doc['id']}/reindex", headers=auth_headers()).status_code == 200
    assert c.delete(f"/api/knowledge/{doc['id']}", headers=auth_headers()).status_code == 200


def test_template_gallery() -> None:
    c = TestClient(server.app)
    r = c.get("/api/templates/gallery", headers=auth_headers())
    assert r.status_code == 200, r.text
    items = r.json()
    assert len(items) >= 7
    # Jede Galerie-Vorlage muss die strenge Import-Prüfung bestehen!
    for it in items:
        rc = c.post("/api/templates/check", headers=auth_headers(), json={"template": it["template"]})
        assert rc.status_code == 200, f"Vorlage {it['slug']} abgelehnt: {rc.text}"


def test_private_guest_chats() -> None:
    bid = make_bot("TeamScoop")
    server.service.set_guest_settings(bid, {"chat_mode": "private"})
    assert server.service.guest_settings(bid)["chat_mode"] == "private"

    sh_anna = sharing.Share("sh_1", bid, "u_anna", "Anna", "write", "none")
    sh_ben = sharing.Share("sh_2", bid, "u_ben", "Ben", "write", "none")
    server.shares.shares = [sh_anna, sh_ben]

    # Admin schreibt im Haupt-Chat
    server.service._add(bid, "user", "Admin geheim")
    # Anna schreibt → landet in ihrem privaten Chat
    chat_anna = server.service.effective_chat_id(bid, sh_anna)
    chat_ben = server.service.effective_chat_id(bid, sh_ben)
    assert chat_anna != bid and chat_anna != chat_ben
    m_anna = server.service._add(chat_anna, "user", "Annas Frage", {"author_user_id": "u_anna", "author_name": "Anna"})
    server.service._add(chat_ben, "user", "Bens Frage", {"author_user_id": "u_ben", "author_name": "Ben"})

    # Isolation prüfen
    msgs_anna = server.db.messages(chat_anna)
    msgs_ben = server.db.messages(chat_ben)
    assert [m["text"] for m in msgs_anna] == ["Annas Frage"]
    assert [m["text"] for m in msgs_ben] == ["Bens Frage"]

    # WebSocket-Gastfilter: Anna sieht nur ihre private Nachricht (umgeschrieben auf bot_id), Ben nicht!
    p_anna = sharing.Principal("guest", "u_anna")
    p_ben = sharing.Principal("guest", "u_ben")
    ev_a = server.guest_event("message.created", m_anna, p_anna)
    ev_b = server.guest_event("message.created", m_anna, p_ben)
    assert ev_a is not None and ev_a[1]["bot_id"] == bid
    assert ev_b is None


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            print(f"OK: {name}")
    print("Alle v1.5-Tests bestanden.")
