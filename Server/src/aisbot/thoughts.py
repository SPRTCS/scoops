"""Aktueller Gedanke des Modells in der Statuskarte (seit Server 1.42.1).

`meta.thought`: nur die neueste Denk-Zusammenfassung, jede neue ersetzt die vorige; am Ende des Laufs wird sie
entfernt (kein Verlauf). Eigenes Feld statt einer Zeile in `meta.lines`, damit sie nicht als Schritt zählt und
ältere Apps sie einfach ignorieren. Quellen: Claude (`thinking`-Blöcke mit display "summarized", API und
Claude-Abo), OpenAI (Reasoning-Zusammenfassungen, API und Codex-Abo).
"""

from __future__ import annotations

import re

THOUGHT_MAX = 600  # Zeichen; die App zeigt ohnehin nur wenige Zeilen


def clean(text) -> str:
    """Leerzeilen zusammenfassen, Markdown-Fett entfernen (OpenAI-Zusammenfassungen beginnen mit „**Titel**“)."""
    t = str(text or "").replace("\r", "")
    t = re.sub(r"\*\*(.+?)\*\*", r"\1", t)
    t = re.sub(r"\n{2,}", "\n", t).strip()
    if len(t) > THOUGHT_MAX:
        t = t[: THOUGHT_MAX - 1].rstrip() + "…"
    return t


def put(meta: dict, text) -> bool:
    """Setzt den aktuellen Gedanken (ersetzt den vorigen). False, wenn leer oder unverändert."""
    t = clean(text)
    if not t or meta.get("thought") == t:
        return False
    meta["thought"] = t
    return True


def clear(meta: dict) -> None:
    """Lauf zu Ende: Gedanken nicht aufbewahren."""
    meta.pop("thought", None)


def from_codex_item(it) -> str:
    """Reasoning-Element von Codex (`ReasoningThreadItem.summary`, Liste von Texten) als ein Gedanke."""
    parts = getattr(it, "summary", None) or []
    return "\n\n".join(str(p).strip() for p in parts if str(p).strip())
