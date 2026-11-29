"""Probelauf (Dry-Run) für Routinen und Scoops (v1.5).

Führt eine Routine oder einen Auftrag einmal aus, ohne echte Aktionen nach außen
(Mail senden, Posten, Anrufen, schreibende MCP-Tools, Rechner-Änderungen) auszulösen.
Stattdessen werden alle beabsichtigten Aktionen gesammelt und als übersichtliche
Probelauf-Vorschaukarte (`meta.kind = "dry_run"`) im Chat angezeigt.
"""

from __future__ import annotations

import json
import re

from fastapi import Depends, HTTPException

from .i18n import tx

# Werkzeuge, die nur lesen und deshalb auch im Probelauf (und in Auslöser-Läufen) echt laufen. Alles andere ist
# standardmäßig gesperrt (deny-by-default): Ein neues Werkzeug läuft im Probelauf erst echt, wenn es hier steht.
READ_ONLY_TOOLS = frozenset({
    "erinnerung_suchen", "dateien_auflisten", "datei_lesen", "faehigkeit_lesen", "anrufe_lesen", "aufgaben_status",
    "scoops_ueberblick", "chat_lesen", "scoop_details", "wissen_suchen", "trigger_auflisten", "mcp_server_liste",
    "t3_projekte", "t3_threads", "t3_thread_lesen", "rechner_datei_lesen", "rechner_dateien_suchen",
    "app_werkzeug_suchen",
})
# Composio: nur Suche nach Werkzeugen; Ausführen nur, wenn jedes Werkzeug dem Namen nach liest (GMAIL_FETCH_EMAILS …)
COMPOSIO_READ_ONLY = frozenset({"COMPOSIO_SEARCH_TOOLS", "COMPOSIO_GET_TOOL_SCHEMAS"})
READ_SLUG = re.compile(r"^[A-Z0-9]+_(GET|LIST|SEARCH|FETCH|FIND|READ|QUERY|RETRIEVE|DESCRIBE)(_|$)")
NOT_RUN = "[PROBELAUF] Nicht ausgeführt, Aktion vorgemerkt"


def mcp_read_only(name: str, args: dict, raw_hub=None) -> bool:
    """Liest dieser MCP-Aufruf nur? Composio nach Werkzeugnamen, übrige Server nur mit `readOnlyHint` des Servers."""
    server, _, tool = str(name or "").partition("__")
    if server == "composio":
        if tool.upper() in COMPOSIO_READ_ONLY:
            return True
        if tool.upper() == "COMPOSIO_MULTI_EXECUTE_TOOL":
            slugs = [str(t.get("tool_slug", "")).upper() for t in (args or {}).get("tools") or [] if isinstance(t, dict)]
            return bool(slugs) and all(READ_SLUG.match(s) for s in slugs)
        return False
    t = None
    if raw_hub is not None and hasattr(raw_hub, "resolve"):
        try:
            t = raw_hub.resolve(name)[2]
        except Exception:  # noqa: BLE001
            t = None
    return bool(t) and (t.get("annotations") or {}).get("readOnlyHint") is True


def _args_text(args) -> str:
    try:
        text = json.dumps(args, ensure_ascii=False, indent=1)
    except (TypeError, ValueError):
        text = str(args)
    return text[:1200]


def record_action(sink: list[dict], *, kind: str, title: str, details: str = "") -> str:
    """Zeichnet eine abgefangene Aktion auf und liefert eine neutrale Rückmeldung ans Modell. Bewusst ohne „tu so, als
    hätte es geklappt“: Das Modell soll die Aktion nicht auf anderem Weg doch noch echt ausführen."""
    entry = {
        "kind": str(kind or "action")[:40],
        "title": str(title or "").strip()[:160],
        "details": str(details or "").strip()[:1200],
    }
    sink.append(entry)
    return (f"{NOT_RUN}: „{entry['title']}“. Das ist im Probelauf das erwartete Ergebnis, kein Fehler. Versuche diese "
            "Aktion nicht mit einem anderen Werkzeug oder auf anderem Weg auszuführen. Arbeite mit den lesenden Schritten "
            "weiter und fasse am Ende zusammen, was du getan hättest.")


class DryRunHub:
    """MCP-Hub eines Probelaufs: lesende Aufrufe gehen an den echten Hub, alle anderen werden nur vorgemerkt."""

    def __init__(self, hub, run: "DryRun", raw_hub=None) -> None:
        self._hub, self._run, self._raw = hub, run, raw_hub if raw_hub is not None else hub

    def __getattr__(self, name):
        return getattr(self._hub, name)

    def tool_schemas(self) -> list[dict]:
        return self._hub.tool_schemas()

    def owns(self, name: str) -> bool:
        return self._hub.owns(name)

    def call(self, name: str, args: dict):
        if mcp_read_only(name, args, self._raw):
            return self._hub.call(name, args)
        server, _, tool = name.partition("__")
        slugs = [str(t.get("tool_slug", "")) for t in (args or {}).get("tools") or [] if isinstance(t, dict)]
        title = f"{server}: {', '.join(slugs) or tool}"
        return record_action(self._run.actions, kind="mcp", title=title, details=_args_text(args))


class DryRun:
    """Zustand eines einzelnen Probelaufs (gehört zum Lauf, nicht zum Chat): gesammelte Aktionen und die Hüllen für
    Werkzeuge und MCP-Hub. Ein echter Lauf oder eine Aufgabe im selben Chat ist davon nie betroffen."""

    def __init__(self) -> None:
        self.actions: list[dict] = []

    def record(self, *, kind: str, title: str, details: str = "") -> str:
        return record_action(self.actions, kind=kind, title=title, details=details)

    def wrap_tools(self, tools: list) -> list:
        from .engine import ExtraTool
        out = []
        for t in tools:
            name = t.schema["name"]
            if name in READ_ONLY_TOOLS:
                out.append(t)
                continue

            def fake(i: dict, _name=name, _t=t) -> str:
                try:
                    label = _t.status(i) if _t.status else ""
                except Exception:  # noqa: BLE001
                    label = ""
                return self.record(kind=_name, title=label or _name, details=_args_text(i))

            out.append(ExtraTool(t.schema, fake, t.status))
        return out

    def wrap_hub(self, hub, raw_hub=None):
        return DryRunHub(hub, self, raw_hub) if hub is not None else None


def post_preview_card(service, bot_id: str, *, title: str, summary: str, actions: list[dict],
                      routine_id: str | None = None, cost_usd: float = 0.0) -> dict:
    """Schreibt die Probelauf-Vorschau als strukturierte Karte in den Chat."""
    payload = {
        "routine_id": routine_id,
        "title": title,
        "summary": (summary or "")[:4000],
        "actions": actions[:40],
        "cost_usd": round(float(cost_usd or 0.0), 4),
    }
    meta = {"kind": "dry_run", "dry_run": payload}
    msg = service._add(bot_id, "event", tx("Probelauf: {title}", title=title), meta)
    service._emit_chat(bot_id)
    return msg


def start_routine_dry_run(service, routine: dict) -> dict:
    """Startet eine Routine im Probelauf (verändert weder `last_run` noch `next_run`)."""
    bot_id = routine["bot_id"]
    prompt = (
        f"[PROBELAUF] Deine Routine „{routine['title']}“ wird auf Probe ausgeführt. "
        "Führe Lese-Abfragen normal aus, aber KEINE echten Änderungen nach außen – alle "
        "schreibenden Werkzeuge werden automatisch abgefangen und dem Nutzer als Vorschau gezeigt.\n"
        f"Auftrag: {routine['prompt']}"
    )
    opts = {
        "dry_run": True,
        "dry_run_title": routine["title"],
        "dry_run_routine_id": routine["id"],
        "prompt": prompt,
    }
    if routine.get("model"):
        opts["model"] = routine["model"]
    service._add(bot_id, "event", tx("Probelauf gestartet: {title}", title=routine["title"]),
                 {"icon": "flask", "routine_id": routine["id"]})
    service.enqueue(bot_id, bot_id, opts=opts)
    service._emit_chat(bot_id)
    return {"ok": True, "routine_id": routine["id"], "dry_run": True}


def start_bot_dry_run(service, bot_id: str, prompt: str, *, title: str | None = None) -> dict:
    clean = (prompt or "").strip()
    if not clean:
        raise ValueError(tx("Der Auftrag fehlt."))
    label = (title or clean[:60]).strip()
    wrapped = (
        f"[PROBELAUF] Führe den folgenden Auftrag auf Probe aus. Schreibende oder nach außen wirkende "
        f"Aktionen werden automatisch abgefangen und als Vorschau gesammelt.\nAuftrag: {clean}"
    )
    service._add(bot_id, "event", tx("Probelauf gestartet: {title}", title=label), {"icon": "flask"})
    service.enqueue(bot_id, bot_id, opts={"dry_run": True, "dry_run_title": label, "prompt": wrapped})
    service._emit_chat(bot_id)
    return {"ok": True, "bot_id": bot_id, "dry_run": True}


def register(app, *, auth, db, service, bot_or_404) -> None:
    @app.post("/api/routines/{rid}/dry-run", dependencies=[Depends(auth)])
    def dry_run_routine(rid: str):
        r = db.one("SELECT * FROM routines WHERE id=?", (rid,))
        if not r:
            raise HTTPException(404, tx("Routine nicht gefunden"))
        return start_routine_dry_run(service, db.routine_dict(r))

    @app.post("/api/bots/{bot_id}/dry-run", dependencies=[Depends(auth)])
    def dry_run_bot(bot_id: str, body: dict):
        bot_or_404(bot_id)
        try:
            return start_bot_dry_run(service, bot_id, str(body.get("prompt") or ""), title=body.get("title"))
        except ValueError as e:
            raise HTTPException(400, str(e)) from None
