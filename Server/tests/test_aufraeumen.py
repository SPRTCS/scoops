"""v1.5-Aufräumen und Robustheit: Wissensbasis ohne FTS5 (Start stürzt nicht ab, Suche per TF-IDF) und Scoop
löschen entfernt Auslöser, Wissensbasis und private Gast-Chats mit.

Eigene Testinstanz (Temp-Ordner, AISBOT_OFFLINE), nie echte Serverdaten.

    cd Server && uv run python tests/test_aufraeumen.py
"""

from __future__ import annotations

import os
import sqlite3
import sys
import tempfile
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="aisbot-aufraeumen-"))
for k in ("AISBOT_CONFIG", "AISBOT_DATA"):
    os.environ.pop(k, None)
os.environ.update(AISBOT_HOME=str(TMP), AISBOT_OFFLINE="1", AISBOT_SECRETS_BACKEND="file")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import knowledge, server, sharing  # noqa: E402
from aisbot.db import DB  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
db = server.db
OWNER = {"Authorization": f"Bearer {server.TOKEN}"}
c = TestClient(server.app)
passed = 0


def ok(cond, msg: str) -> None:
    global passed
    if not cond:
        raise AssertionError(msg)
    passed += 1
    print(f"  ✓ {msg}")


print("Wissensbasis ohne FTS5")


class NoFtsConn:
    """Verbindung wie eine SQLite ohne FTS5-Modul: jedes `fts5` schlägt fehl."""

    def __init__(self, conn):
        self._c = conn

    def execute(self, sql, *a):
        if "fts5" in sql.lower():
            raise sqlite3.OperationalError("no such module: fts5")
        return self._c.execute(sql, *a)

    def __getattr__(self, name):
        return getattr(self._c, name)


plain = DB(TMP / "ohne-fts.db")
plain.conn = NoFtsConn(plain.conn)
svc = knowledge.KnowledgeService(plain)
ok(svc.fts is False, "Start ohne FTS5 stürzt nicht ab, Index als fehlend gemerkt")
doc = svc.add_note("b_x", "Rezepte", "Omas Apfelkuchen braucht Zimt und viel Butter.")
hits = svc.search("b_x", "Apfelkuchen Zimt")
ok(hits and hits[0]["doc_id"] == doc["id"], "Suche findet per TF-IDF")
ok(svc.delete(doc["id"]), "Löschen ohne FTS5-Index geht")
ok(server.knowledge_svc.fts is True, "normaler Server hat den FTS5-Index")

print("Scoop löschen räumt mit auf")
bid = db.create_bot(name="Weg", label="Test", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots",
                                                      "accessory": "none"}, character="kurz", model="claude-haiku-5-5")
keep = db.create_bot(name="Bleibt", label="Test", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots",
                                                          "accessory": "none"}, character="kurz", model="claude-haiku-5-5")
r = c.post(f"/api/bots/{bid}/triggers", headers=OWNER, json={"kind": "webhook", "title": "Hook", "prompt": "Tu was."})
tid, secret = r.json()["id"], r.json()["secret"]
c.post(f"/api/bots/{keep}/triggers", headers=OWNER, json={"kind": "webhook", "title": "Hook", "prompt": "Tu was."})
kdoc = server.knowledge_svc.add_note(bid, "Notiz", "Geheimes Wissen über Pinguine")
server.knowledge_svc.add_note(keep, "Notiz", "Wissen über Pinguine, das bleibt")
priv = sharing.private_chat_id(bid, "u_anna")
db.add_message(priv, "user", "Annas privater Text", {"author_user_id": "u_anna"})
pf = db.add_file(priv, None, "anna.txt", b"anna", "text/plain")
other_priv = sharing.private_chat_id(keep, "u_anna")
db.add_message(other_priv, "user", "bleibt")

ok(c.delete(f"/api/bots/{bid}", headers=OWNER).status_code == 200, "Scoop gelöscht")
ok(not db.q("SELECT 1 FROM triggers WHERE bot_id=?", (bid,)), "Auslöser des Scoops entfernt")
ok(c.post(f"/api/hooks/{tid}", headers={"X-Scoops-Secret": secret}, json={}).status_code == 401, "Webhook danach 401")
ok(not db.q("SELECT 1 FROM knowledge_docs WHERE bot_id=?", (bid,))
   and not db.q("SELECT 1 FROM knowledge_chunks WHERE bot_id=?", (bid,))
   and not db.q("SELECT 1 FROM knowledge_fts WHERE bot_id=?", (bid,)), "Wissensbasis samt Index entfernt")
ok(not kdoc.get("content_path") or not Path(kdoc["content_path"]).exists(), "gespeicherter Inhalt entfernt")
ok(not db.messages(priv) and db.file_row(pf["id"]) is None, "private Gast-Chats samt Dateien entfernt")
ok(db.q("SELECT 1 FROM triggers WHERE bot_id=?", (keep,)) and db.q("SELECT 1 FROM knowledge_docs WHERE bot_id=?", (keep,))
   and db.messages(other_priv), "andere Scoops bleiben unberührt")

print(f"\n{passed} Prüfungen bestanden.")
