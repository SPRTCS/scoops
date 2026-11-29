"""Braindump → strukturierte Aktionskarten (v1.5).

Zerlegt einen frei eingesprochenen oder eingefügten Gedankenstrom in konkrete, einzeln bestätigbare
Aktionen: Aufgaben fürs Board, Entwürfe/Freigabe-Karten, Erinnerungen und Gedächtnis-Einträge.
"""

from __future__ import annotations

import json
import re
from datetime import datetime, timedelta

from fastapi import Depends, HTTPException

from .db import TZ, new_id, now, now_iso
from .i18n import tx

MAX_TEXT = 20_000
MAX_ITEMS = 20
KINDS = ("task", "draft", "reminder", "memory")

_SYSTEM = (
    "Du zerlegst einen frei gesprochenen oder geschriebenen Braindump des Nutzers in konkrete, "
    "ausführbare Aktionen für seine Scoops (Assistenten). Antworte AUSSCHLIESSLICH mit gültigem JSON "
    "im Format:\n"
    '{"summary": "Kurze Zusammenfassung (1 Satz)", "items": ['
    '{"kind": "task|draft|reminder|memory", "title": "Kurzer Titel", "details": "Genauer Auftrag / Text", '
    '"bot_id": "<passende Scoop-ID>", "start_mode": "open|now|scheduled", '
    '"when": "optional ISO-Zeitpunkt oder Uhrzeit", "shared_memory": false}]}\n'
    "Regeln:\n"
    "- task: konkrete Aufgabe für das Aufgaben-Board (Standard start_mode='open', 'now' wenn sofort gewünscht).\n"
    "- draft: Mail, Nachricht oder Post nach außen (wird als Freigabe-Karte im Chat angelegt, nie direkt gesendet).\n"
    "- reminder: zeitliche Erinnerung (mit when als ISO-Zeitpunkt, falls genannt).\n"
    "- memory: dauerhafter Fakt, Vorliebe oder Entscheidung fürs Gedächtnis.\n"
    "- Höchstens 12 klare Einträge, nichts doppeln, nichts erfinden."
)


def _fallback_extract(text: str, default_bot_id: str, bots: list[dict]) -> dict:
    """Deterministischer Extraktor für Offline-/Testmodus oder wenn kein Modell-Schlüssel verfügbar ist."""
    raw = text.strip()
    parts = [p.strip(" -•*0123456789.)\t") for p in re.split(r"[\n;]+|(?<=[.!?])\s+(?=[A-ZÄÖÜ])", raw) if p.strip()]
    parts = [p for p in parts if len(p) >= 4][:MAX_ITEMS]
    if not parts:
        parts = [raw[:200]]

    bot_by_name = {b["name"].lower(): b["id"] for b in bots if b.get("name")}
    items: list[dict] = []
    for idx, chunk in enumerate(parts[:10]):
        low = chunk.lower()
        target = default_bot_id
        for bname, bid in bot_by_name.items():
            if re.search(rf"\b{re.escape(bname)}\b", low):
                target = bid
                break
        if any(w in low for w in ("merk dir", "merken", "merke", "remember", "ich mag", "ab jetzt", "wichtig:")):
            kind = "memory"
            title = chunk[:60]
        elif any(w in low for w in ("erinner", "remind", "morgen um", "heute um", "termin", "wecker")):
            kind = "reminder"
            title = chunk[:60]
        elif any(w in low for w in ("mail ", "e-mail", "email", "schreib ", "nachricht an", "post auf", "tweet")):
            kind = "draft"
            title = chunk[:60]
        else:
            kind = "task"
            title = chunk[:60]
        items.append({
            "id": f"bd_{idx + 1}",
            "kind": kind,
            "title": title,
            "details": chunk,
            "bot_id": target,
            "start_mode": "open" if kind == "task" else None,
            "when": None,
            "shared_memory": False,
        })
    summary = tx("{n} Vorschläge aus deinem Braindump erkannt.", n=len(items))
    return {"summary": summary, "items": items}


def _parse_json_response(raw: str) -> dict | None:
    s = (raw or "").strip()
    m = re.search(r"\{[\s\S]*\}", s)
    if not m:
        return None
    try:
        d = json.loads(m.group(0))
        return d if isinstance(d, dict) and isinstance(d.get("items"), list) else None
    except ValueError:
        return None


def analyze(service, text: str, *, bot_id: str | None = None, offline: bool = False) -> dict:
    """Analysiert einen Braindump-Text und liefert strukturierte Aktionsvorschläge."""
    clean = (text or "").strip()
    if not clean:
        raise ValueError(tx("Der Braindump ist leer."))
    if len(clean) > MAX_TEXT:
        clean = clean[:MAX_TEXT]
    bots = [service.bot_json(b["id"]) for b in service.db.bots()]
    bots = [b for b in bots if b]
    if not bots:
        raise ValueError(tx("Lege zuerst mindestens einen Scoop an."))
    valid_ids = {b["id"] for b in bots}
    primary = next((b["id"] for b in bots if b.get("primary")), bots[0]["id"])
    default_bot = bot_id if bot_id in valid_ids else primary

    parsed = None
    if not offline:
        try:
            from .config import anthropic_api_key
            key = anthropic_api_key()
            if key:
                import anthropic
                client = anthropic.Anthropic(api_key=key)
                bot_desc = "\n".join(f"- {b['id']}: {b['name']} ({b.get('label') or 'Scoop'})" for b in bots)
                prompt = (
                    f"Aktuelle Zeit: {now_iso()}\nStandard-Scoop: {default_bot}\nVerfügbare Scoops:\n{bot_desc}\n\n"
                    f"Braindump:\n{clean}"
                )
                resp = client.messages.create(
                    model="claude-haiku-5-5",
                    max_tokens=1600,
                    system=_SYSTEM,
                    messages=[{"role": "user", "content": prompt}],
                )
                txt = "".join(getattr(b, "text", "") for b in resp.content if getattr(b, "type", "") == "text")
                parsed = _parse_json_response(txt)
        except Exception as e:  # noqa: BLE001 – sauberer Rückfall auf Regel-Extraktor
            print("Braindump-KI-Rückfall:", e, flush=True)

    if not parsed:
        return _fallback_extract(clean, default_bot, bots)

    items = []
    for idx, raw_item in enumerate(parsed.get("items", [])[:MAX_ITEMS]):
        if not isinstance(raw_item, dict):
            continue
        kind = str(raw_item.get("kind") or "task").lower()
        if kind not in KINDS:
            kind = "task"
        bid = str(raw_item.get("bot_id") or default_bot)
        if bid not in valid_ids:
            bid = default_bot
        title = str(raw_item.get("title") or "").strip()[:120]
        details = str(raw_item.get("details") or title).strip()[:4000]
        if not title and not details:
            continue
        items.append({
            "id": f"bd_{idx + 1}",
            "kind": kind,
            "title": title or details[:60],
            "details": details,
            "bot_id": bid,
            "start_mode": str(raw_item.get("start_mode") or "open") if kind == "task" else None,
            "when": str(raw_item.get("when")).strip()[:40] if raw_item.get("when") else None,
            "shared_memory": bool(raw_item.get("shared_memory", False)),
        })
    if not items:
        return _fallback_extract(clean, default_bot, bots)
    summary = str(parsed.get("summary") or tx("{n} Vorschläge aus deinem Braindump erkannt.", n=len(items)))[:300]
    return {"summary": summary, "items": items}


def _next_reminder_iso(when: str | None) -> str:
    """Zeitpunkt einer Erinnerung in Serverzeit (Europe/Berlin, wie `now_iso`): Der Planer vergleicht `next_run` als
    Text, eine UTC-Zeit vom Modell („…Z“ oder „+00:00“) liefe sonst eine bis zwei Stunden falsch."""
    if when:
        try:
            dt = datetime.fromisoformat(str(when).strip().replace("Z", "+00:00"))
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=TZ)
            return dt.astimezone(TZ).isoformat(timespec="seconds")
        except ValueError:
            pass
    return (now() + timedelta(hours=1)).isoformat(timespec="seconds")


COMMITS_SCHEMA = """
CREATE TABLE IF NOT EXISTS braindump_commits (
  client_key TEXT NOT NULL, item_id TEXT NOT NULL, kind TEXT, ref_id TEXT, created_at TEXT NOT NULL,
  PRIMARY KEY (client_key, item_id)
);
"""


def _ensure_commits(db) -> None:
    with db.lock:
        db.conn.executescript(COMMITS_SCHEMA)
        db.conn.commit()


def commit(service, items: list[dict], *, tasks=None, client_key: str | None = None) -> dict:
    """Legt alle bestätigten Braindump-Aktionen an. Ein Fehler bei einem Eintrag bricht nicht ab und hinterlässt keine
    halbe Antwort: Die Antwort nennt angelegte (`created_item_ids`) und fehlgeschlagene Einträge (`failed`).
    Mit `client_key` ist das Anlegen wiederholbar: Schon angelegte Einträge werden übersprungen (`skipped_item_ids`)."""
    if not isinstance(items, list) or not items:
        raise ValueError(tx("Keine Aktionen ausgewählt."))
    db = service.db
    bots = {b["id"] for b in db.bots()}
    if not bots:
        raise ValueError(tx("Kein Scoop vorhanden."))
    fallback_bot = next((b["id"] for b in db.bots() if b["is_primary"]), next(iter(bots)))
    created = {"tasks": [], "drafts": [], "reminders": [], "memories": []}
    key = str(client_key or "").strip()[:100] or None
    done: set[str] = set()
    if key:
        _ensure_commits(db)
        done = {r["item_id"] for r in db.q("SELECT item_id FROM braindump_commits WHERE client_key=?", (key,))}
    created_ids, skipped_ids, failed = [], [], []

    for n, item in enumerate(items[:MAX_ITEMS]):
        if not isinstance(item, dict):
            continue
        item_id = str(item.get("id") or f"#{n}")[:80]
        if item_id in done:
            skipped_ids.append(item_id)
            continue
        kind = str(item.get("kind") or "task").lower()
        bid = str(item.get("bot_id") or fallback_bot)
        if bid not in bots:
            bid = fallback_bot
        title = str(item.get("title") or "").strip()[:120]
        details = str(item.get("details") or title).strip()[:4000]
        if not title and not details:
            continue
        title = title or details[:60]
        try:
            ref = _create_item(service, db, kind, bid, title, details, item, tasks, created)
        except Exception as e:  # noqa: BLE001
            failed.append({"id": item_id, "kind": kind, "title": title, "error": str(e)[:300]})
            continue
        if ref is None:
            continue
        created_ids.append(item_id)
        if key:
            db.q("INSERT OR IGNORE INTO braindump_commits(client_key,item_id,kind,ref_id,created_at) VALUES(?,?,?,?,?)",
                 (key, item_id, kind, ref, now_iso()))

    total = sum(len(v) for v in created.values())
    return {"ok": not failed, "total": total, "created": created, "created_item_ids": created_ids,
            "skipped_item_ids": skipped_ids, "failed": failed}


def _create_item(service, db, kind: str, bid: str, title: str, details: str, item: dict, tasks, created: dict) -> str | None:
    """Einen Braindump-Eintrag anlegen; gibt die ID des angelegten Objekts zurück (None = nichts angelegt)."""
    if kind == "task" and tasks is not None:
        mode = str(item.get("start_mode") or "open").lower()
        backlog = mode == "open"
        scheduled_at = item.get("when") if mode == "scheduled" else None
        t = tasks.start(bid, bid, title, details, origin="braindump", backlog=backlog, scheduled_at=scheduled_at)
        created["tasks"].append(t)
        return t["id"]
    if kind == "memory":
        shared = bool(item.get("shared_memory", False))
        m = db.add_memory(None if shared else bid, "fakt" if shared else "profil", details)
        created["memories"].append(m)
        return m["id"]
    if kind == "reminder":
        rid = new_id("rt")
        nxt = _next_reminder_iso(item.get("when"))
        db.q(
            "INSERT INTO routines(id,bot_id,kind,title,schedule,schedule_text,prompt,enabled,next_run,created_at) "
            "VALUES(?,?,?,?,?,?,?,?,?,?)",
            (rid, bid, "erinnerung", title, nxt, nxt[:16].replace("T", " "), details, 1, nxt, now_iso()),
        )
        row = db.one("SELECT * FROM routines WHERE id=?", (rid,))
        if row:
            rd = db.routine_dict(row)
            service.publish("routine.updated", rd)
            created["reminders"].append(rd)
        return rid
    if kind == "draft":
        aid = new_id("a")
        meta = {"approval_id": aid, "title": title, "details": details, "state": "pending", "kind": "braindump_draft"}
        msg = service._add(bid, "approval", title, meta)
        db.q(
            "INSERT INTO approvals(id,bot_id,chat_id,message_id,title,details,action,state,created_at) "
            "VALUES(?,?,?,?,?,?,?,?,?)",
            (aid, bid, bid, msg["id"], title, details,
             json.dumps({"kind": "braindump_draft", "prompt": details}, ensure_ascii=False), "pending", now_iso()),
        )
        service._emit_chat(bid)
        created["drafts"].append(msg)
        return aid
    return None


def register(app, *, auth, service, tasks, offline: bool = False) -> None:
    @app.post("/api/braindump/analyze", dependencies=[Depends(auth)])
    def analyze_braindump(body: dict):
        try:
            return analyze(service, str(body.get("text") or ""), bot_id=body.get("bot_id"), offline=offline)
        except ValueError as e:
            raise HTTPException(400, str(e)) from None

    @app.post("/api/braindump/commit", dependencies=[Depends(auth)])
    def commit_braindump(body: dict):
        try:
            return commit(service, body.get("items") or [], tasks=tasks, client_key=body.get("client_key"))
        except ValueError as e:
            raise HTTPException(400, str(e)) from None
