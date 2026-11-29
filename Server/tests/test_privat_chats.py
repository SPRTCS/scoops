"""Private Gast-Chats (v1.5, `chat_mode == "private"`): echter Lauf über die API, Trennung der Gäste voneinander und
vom Inhaber (Suche, Verlauf-Ausschnitt, Bibliothek, Reaktionen/Karten/Dateien fremder Chats, Stopp, Gedächtnis),
Antwort auf Karten und bearbeitete Nachrichten sowie Push nur an den Gast.

Eigene Testinstanz (Temp-Ordner, AISBOT_OFFLINE), Fake-Engine ohne KI-Aufruf, Gäste über ein ersetztes
`principal_of` (keine Cloud). Niemals die echten Serverdaten.

    cd Server && uv run python tests/test_privat_chats.py
"""

from __future__ import annotations

import os
import sys
import tempfile
import time
from pathlib import Path
from types import SimpleNamespace

TMP = Path(tempfile.mkdtemp(prefix="aisbot-privat-"))
for k in ("AISBOT_CONFIG", "AISBOT_DATA"):
    os.environ.pop(k, None)
os.environ.update(AISBOT_HOME=str(TMP), AISBOT_OFFLINE="1", AISBOT_SECRETS_BACKEND="file",
                  AISBOT_KEYCHAIN_PREFIX="ais-scoops-privattest-" + os.urandom(3).hex(),
                  AISBOT_COMPUTER_URL="http://127.0.0.1:9")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from fastapi.testclient import TestClient  # noqa: E402

from aisbot import interactive_cards, server, sharing  # noqa: E402
from aisbot.engine import Outcome  # noqa: E402

assert str(server.db.path).startswith(str(TMP)), "Test darf nie die echte Datenbank benutzen"
db, service = server.db, server.service
passed = 0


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


# -- Fake-Engine und Push-Rekorder ------------------------------------------------------------
class FakeEngine:
    calls: list[dict] = []
    action = None

    @classmethod
    def run(cls, **kw):
        tools = {t.schema["name"]: t for t in kw.get("extra_tools") or []}
        cls.calls.append({"tools": set(tools), "messages": kw["messages"]})
        text = (cls.action(tools) if cls.action else None) or "Antwort vom Scoop"
        u = SimpleNamespace(dollars=0.001, input_tokens=1, output_tokens=1, cache_read_tokens=0, cache_write_tokens=0)
        return Outcome(text, "end_turn", SimpleNamespace(by_model={kw["model"]: u}, dollars=0.001), [], False, kw["model"], 1)


service.engine.run = FakeEngine.run
service.openai_engine.run = FakeEngine.run


class Pushes:
    owner: list[dict] = []
    users: list[dict] = []

    def notify(self, title, body, data=None, category=None, kind="message"):
        Pushes.owner.append({"title": title, "body": body, "data": data or {}, "kind": kind})

    def notify_users(self, user_ids, title, body, data=None):
        Pushes.users.append({"users": list(user_ids), "title": title, "body": body, "data": data or {}})

    def __getattr__(self, name):  # badge_changed, reload_widgets, live_start … → nichts tun
        return lambda *a, **k: None


service.pusher = Pushes()

# -- Gäste ohne Cloud: Token → Prinzipal ------------------------------------------------------
GUESTS = {"tok-anna": "u_anna", "tok-ben": "u_ben"}
_orig_principal = server.principal_of
server.principal_of = lambda given: (sharing.Principal("guest", GUESTS[given]) if given in GUESTS else _orig_principal(given))
OWNER = {"Authorization": f"Bearer {server.TOKEN}"}
ANNA = {"Authorization": "Bearer tok-anna"}
BEN = {"Authorization": "Bearer tok-ben"}

bid = db.create_bot(name="Team", label="Test", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots", "accessory": "none"},
                    character="kurz", model="claude-haiku-5-5")
service.set_guest_settings(bid, {"chat_mode": "private"})
server.shares.shares = [sharing.Share("sh_a", bid, "u_anna", "Anna", "write", "none"),
                        sharing.Share("sh_b", bid, "u_ben", "Ben", "write", "none")]
CHAT_A, CHAT_B = sharing.private_chat_id(bid, "u_anna"), sharing.private_chat_id(bid, "u_ben")
c = TestClient(server.app)


def settle(n_before: int) -> None:
    wait_for(lambda: len(FakeEngine.calls) > n_before, msg="Lauf gestartet")
    wait_for(lambda: not service.runs, msg="Lauf beendet")


def bot_texts(chat: str) -> list[str]:
    return [m["text"] for m in db.messages(chat) if m["role"] == "bot"]


print("Echter Lauf im privaten Chat")
owner_msg = service._add(bid, "user", "Geheimplan des Inhabers Zebra")
n = len(FakeEngine.calls)
Pushes.owner.clear(), Pushes.users.clear()
r = c.post(f"/api/bots/{bid}/messages", headers=ANNA, json={"text": "Hallo, ich bin Anna"})
ok(r.status_code == 200 and r.json()["bot_id"] == bid, "Gast-Nachricht angenommen, nach außen mit bot_id")
settle(n)
ok(bot_texts(CHAT_A) == ["Antwort vom Scoop"], "Scoop antwortet im privaten Chat (kein KeyError bei guest['role'])")
ok(not bot_texts(bid) and not db.messages(CHAT_B), "Hauptchat und Bens Chat bleiben unberührt")
wait_for(lambda: Pushes.users, msg="Push an Anna")
ok(any(p["users"] == ["u_anna"] and p["data"]["bot_id"] == bid for p in Pushes.users), "Push an Anna mit bot_id des Scoops")
ok(not any(sharing.parse_private_chat_id(p["data"].get("bot_id")) for p in Pushes.owner + Pushes.users),
   "keine Mitteilung nennt die interne Chat-ID")
ok(not [p for p in Pushes.owner if p["kind"] == "message"], "Inhaber bekommt keine Mitteilung aus dem privaten Chat")

print("Suche und Verlauf-Ausschnitt")
r = c.get("/api/search", headers=ANNA, params={"q": "Zebra"})
ok(r.status_code == 200 and r.json()["hits"] == [], "Gast findet keine Nachricht aus dem Hauptchat des Inhabers")
r = c.get("/api/search", headers=ANNA, params={"q": "Anna", "chat": bid})
ok(r.status_code == 200 and [h["chat_id"] for h in r.json()["hits"]] == [bid], "Gast findet die eigene Nachricht (Chat = Scoop)")
ok(c.get("/api/search", headers=BEN, params={"q": "Anna"}).json()["hits"] == [], "Ben findet Annas Nachricht nicht")
r = c.get(f"/api/chats/{bid}/messages/around/{owner_msg['id']}", headers=ANNA)
ok(r.status_code == 404, "Ausschnitt um eine Nachricht des Inhabers → 404 für den Gast")
anna_mid = next(m["id"] for m in db.messages(CHAT_A) if m["role"] == "user")
r = c.get(f"/api/chats/{bid}/messages/around/{anna_mid}", headers=ANNA)
ok(r.status_code == 200 and all(m["bot_id"] == bid for m in r.json()["messages"]), "Ausschnitt im eigenen Chat geht")

print("Bibliothek")
r = c.post(f"/api/chats/{bid}/files", headers=ANNA, params={"name": "anna.txt"}, content=b"nur Anna")
ok(r.status_code == 200 and r.json()["chat_id"] == bid, "Upload eines Gasts angenommen")
anna_fid = r.json()["id"]
ok(db.file_row(anna_fid)["chat_id"] == CHAT_A, "Upload landet im privaten Chat, nicht in der Bibliothek des Inhabers")
ok([f["id"] for f in c.get(f"/api/chats/{bid}/files", headers=ANNA).json()] == [anna_fid], "Anna sieht ihre Datei")
ok(c.get(f"/api/chats/{bid}/files", headers=BEN).json() == [], "Ben sieht Annas Datei nicht")
ok(all(f["id"] != anna_fid for f in c.get(f"/api/chats/{bid}/files", headers=OWNER).json()), "Bibliothek des Inhabers ohne Gast-Upload")
ok(c.get(f"/api/files/{anna_fid}", headers=BEN).status_code == 403, "Ben kann Annas Datei nicht laden")
ok(c.get(f"/api/files/{anna_fid}", headers=ANNA).status_code == 200, "Anna kann ihre Datei laden")
ok(c.delete(f"/api/files/{anna_fid}", headers=BEN).status_code == 403, "Ben kann Annas Datei nicht löschen")

print("Fremde Nachrichten und Karten")
ok(c.put(f"/api/messages/{anna_mid}/reaction", headers=BEN, json={"emoji": "👍"}).status_code == 403,
   "Ben kann nicht auf Annas Nachricht reagieren")
card = interactive_cards.create_card(service, CHAT_A, bid, card_type="choice", title="Wann?",
                                     raw_items=[{"label": "Montag"}, {"label": "Dienstag"}])
item = card["meta"]["card"]["items"][0]["id"]
ok(c.post(f"/api/cards/{card['id']}/interact", headers=BEN, json={"item_id": item}).status_code == 403,
   "Ben kann Annas Karte nicht beantworten")
n = len(FakeEngine.calls)
r = c.post(f"/api/cards/{card['id']}/interact", headers=ANNA, json={"item_id": item})
ok(r.status_code == 200 and r.json()["meta"]["card"]["submitted"], "Anna beantwortet ihre Karte")
settle(n)
ok(len(bot_texts(CHAT_A)) == 2 and not bot_texts(bid), "Scoop antwortet auf die Karte im privaten Chat")
ok(any("Montag" in str(m) for m in FakeEngine.calls[-1]["messages"]), "Auswahl kommt beim Scoop an")

print("Nachricht bearbeiten")
last_user = [m for m in db.messages(CHAT_A) if m["role"] == "user"][-1]
n = len(FakeEngine.calls)
r = c.patch(f"/api/messages/{last_user['id']}", headers=ANNA, json={"text": "Lieber Dienstag"})
ok(r.status_code == 200, "Anna bearbeitet ihre jüngste Nachricht")
settle(n)
ok(any("Dienstag" in str(m) for m in FakeEngine.calls[-1]["messages"]), "Scoop antwortet auf die neue Fassung")
ok(not bot_texts(bid), "keine Antwort im Hauptchat")

print("Stopp")
stopped: list[str] = []
orig_stop = service.stop
service.stop = lambda chat_id: stopped.append(chat_id)
try:
    ok(c.post(f"/api/bots/{bid}/stop", headers=ANNA).status_code == 200 and stopped == [CHAT_A],
       "Gast hält nur den eigenen Lauf an")
    c.post(f"/api/bots/{bid}/stop", headers=OWNER)
    ok(stopped[-1] == bid, "Inhaber hält den Hauptchat an")
finally:
    service.stop = orig_stop

print("Gedächtnis")
mems_before = len(db.memories(bid))
seen: list[str] = []
FakeEngine.action = lambda tools: seen.append(tools["merken"].handler({"text": "Anna mag Tee"})) or "Notiert"
n = len(FakeEngine.calls)
try:
    c.post(f"/api/bots/{bid}/messages", headers=ANNA, json={"text": "Merk dir: ich mag Tee"})
    settle(n)
finally:
    FakeEngine.action = None
ok(seen and seen[0].startswith("Nicht gespeichert"), "merken im privaten Gast-Chat lehnt ab")
ok(len(db.memories(bid)) == mems_before, "kein Gast-Eintrag im gemeinsamen Gedächtnis des Scoops")

print(f"\n{passed} Prüfungen bestanden.")
