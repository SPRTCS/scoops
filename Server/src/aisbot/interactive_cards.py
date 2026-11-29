"""Interaktive Antwort-Karten im Chat (v1.5): Auswahl, Checkliste und Termin-Slots.

Ein Scoop legt über `antwort_karte_zeigen` eine strukturierte Karte in den Chatverlauf (`role="event"`,
`meta.kind="interactive_card"`). Nutzer (und Gäste mit Schreibrecht) tippen Optionen direkt an, haken
Checklisten-Punkte ab oder wählen einen Termin-Slot – ohne manuell zurücktippen zu müssen.
"""

from __future__ import annotations

import json

from fastapi import Depends, HTTPException

from . import sharing
from .db import new_id
from .i18n import tx

CARD_TYPES = ("choice", "checklist", "slots")
MAX_ITEMS = 20


def normalize_items(raw_items: list) -> list[dict]:
    out: list[dict] = []
    for idx, it in enumerate(raw_items[:MAX_ITEMS]):
        if isinstance(it, str):
            label = it.strip()[:160]
            if not label:
                continue
            out.append({"id": f"opt_{idx + 1}", "label": label, "subtitle": None, "checked": False, "value": label})
        elif isinstance(it, dict):
            label = str(it.get("label") or it.get("titel") or it.get("text") or "").strip()[:160]
            if not label:
                continue
            item_id = str(it.get("id") or f"opt_{idx + 1}")[:40]
            sub = str(it.get("subtitle") or it.get("untertitel") or it.get("zeit") or "").strip()[:160] or None
            val = str(it.get("value") or it.get("wert") or label).strip()[:300]
            out.append({"id": item_id, "label": label, "subtitle": sub,
                        "checked": bool(it.get("checked", False)), "value": val})
    return out


def create_card(service, chat_id: str, actor_id: str | None, *, card_type: str, title: str,
                raw_items: list, multi: bool = False) -> dict:
    ct = {"auswahl": "choice", "checkliste": "checklist", "termine": "slots"}.get(card_type.lower(), card_type.lower())
    if ct not in CARD_TYPES:
        raise ValueError(tx("Kartentyp: choice, checklist oder slots."))
    items = normalize_items(raw_items)
    if not items:
        raise ValueError(tx("Mindestens ein Eintrag nötig."))
    title = str(title or "").strip()[:160] or tx("Auswahl")
    card = {
        "card_id": new_id("crd"),
        "card_type": ct,
        "title": title,
        "multi": bool(multi) if ct == "choice" else False,
        "items": items,
        "selected_ids": [],
        "submitted": False,
    }
    meta = {"kind": "interactive_card", "card": card}
    if actor_id and chat_id.startswith("g_"):
        meta["author_id"] = actor_id
    msg = service._add(chat_id, "event", title, meta)
    service._emit_chat(chat_id)
    return msg


def interact(service, mid: str, body: dict, *, guest=None) -> dict:
    """Verarbeitet eine Nutzer-Interaktion auf einer interaktiven Karte."""
    db = service.db
    r = db.one("SELECT * FROM messages WHERE id=?", (mid,))
    if not r:
        raise KeyError(tx("Nachricht nicht gefunden"))
    m = db.msg_dict(r)
    meta = dict(m.get("meta") or {})
    if meta.get("kind") != "interactive_card" or not isinstance(meta.get("card"), dict):
        raise ValueError(tx("Diese Nachricht ist keine interaktive Karte."))
    priv = sharing.parse_private_chat_id(m["bot_id"])
    if priv and (guest is None or guest.user_id != priv[1]):
        # Karte im privaten Chat eines Gasts: beantworten kann sie nur dieser Gast
        raise ValueError(tx("Diese Karte gehört zum privaten Chat eines Gasts."))
    card = dict(meta["card"])
    ct = card.get("card_type")
    items = [dict(x) for x in (card.get("items") or [])]
    by_id = {x["id"]: x for x in items}

    if ct == "checklist":
        item_id = str(body.get("item_id") or "")
        if item_id not in by_id:
            raise ValueError(tx("Eintrag nicht gefunden"))
        if "checked" in body:
            by_id[item_id]["checked"] = bool(body["checked"])
        else:
            by_id[item_id]["checked"] = not bool(by_id[item_id].get("checked"))
        card["items"] = items
        meta["card"] = card
        updated = db.update_message(mid, meta=meta)
        service.publish("message.updated", updated)
        return updated

    # choice oder slots
    selected = body.get("selected_ids")
    if selected is None and body.get("item_id"):
        selected = [str(body["item_id"])]
    if not isinstance(selected, list):
        raise ValueError(tx("Bitte mindestens eine Option wählen."))
    chosen = [str(x) for x in selected if str(x) in by_id]
    if not chosen:
        raise ValueError(tx("Bitte mindestens eine Option wählen."))
    if not card.get("multi"):
        chosen = chosen[:1]
    card["selected_ids"] = chosen
    card["submitted"] = True
    meta["card"] = card
    updated = db.update_message(mid, meta=meta)
    service.publish("message.updated", updated)

    # Auswahl direkt an den Scoop zurückspielen, damit er sofort weitermachen kann
    labels = [by_id[i]["label"] + (f" ({by_id[i]['subtitle']})" if by_id[i].get("subtitle") else "") for i in chosen]
    reply = tx("Ausgewählt für „{title}“: {selection}", title=card.get("title") or "", selection=", ".join(labels))
    chat_id = m["bot_id"]
    priv = sharing.parse_private_chat_id(chat_id)
    if priv:
        # Privater Gast-Chat (v1.5): über den Scoop senden, post_user_message leitet in den Chat dieses Gasts
        chat_id = priv[0]
    service.post_user_message(chat_id, reply, guest=guest)
    return updated


def register(app, *, shared, service, guest_msg) -> None:
    @app.post("/api/cards/{mid}/interact")
    def interact_card(mid: str, body: dict, p=Depends(shared("write", via="mid"))):
        try:
            m = interact(service, mid, body, guest=p.share)
        except KeyError as e:
            raise HTTPException(404, str(e.args[0])) from None
        except ValueError as e:
            raise HTTPException(400, str(e)) from None
        return m if p.is_owner else guest_msg(m, p.share)
