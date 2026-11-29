"""Wissensbasis („Aktenordner“) pro Scoop (v1.5).

Speichert dauerhafte Referenz-Dokumente (Markdown-Notizen, Dateien/PDFs, Web-URLs) pro Scoop,
zerlegt sie in Abschnitte (Chunks) und durchsucht sie hybrid über SQLite-FTS5 (BM25) kombiniert
mit leichtgewichtigem TF-IDF-Kosinus-Scoring in reinem Python (läuft identisch auf macOS & Linux/Docker).

Synergie mit Geteilten Scoops: Gäste können über das Scoop-Werkzeug `wissen_suchen` auf die
Wissensbasis des Scoops zugreifen – ganz ohne Zugriff auf Rechner oder Mails des Admins.
"""

from __future__ import annotations

import html
import ipaddress
import json
import math
import re
import sqlite3
import socket
import zlib
from collections import Counter
from pathlib import Path
from urllib.parse import urljoin, urlparse

import httpx
from fastapi import Depends, HTTPException, Query, Request
from starlette.concurrency import run_in_threadpool

from .db import DATA_DIR, new_id, now_iso
from .i18n import tx

KINDS = ("note", "file", "url")
MAX_DOCS_PER_BOT = 100
MAX_UPLOAD_BYTES = 10 * 1024 * 1024
MAX_TEXT_CHARS = 500_000
CHUNK_SIZE = 900
CHUNK_OVERLAP = 150
KNOWLEDGE_DIR = DATA_DIR / "knowledge"
MAX_FETCH_BYTES = 5 * 1024 * 1024  # Webseiten: höchstens so viel herunterladen
MAX_REDIRECTS = 5
FETCH_TIMEOUT = 15
PDF_STREAM_MAX = 8 * 1024 * 1024  # entpackte Bytes je PDF-Stream (Schutz vor Dekompressionsbomben)
PDF_TOTAL_MAX = 40 * 1024 * 1024  # entpackte Bytes je PDF insgesamt

_WORD_RE = re.compile(r"[A-Za-zÄÖÜäöüß0-9]{2,}")

SCHEMA = """
CREATE TABLE IF NOT EXISTS knowledge_docs (
  id TEXT PRIMARY KEY,
  bot_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  title TEXT NOT NULL,
  source TEXT DEFAULT '',
  mime TEXT DEFAULT 'text/plain',
  size INTEGER DEFAULT 0,
  chunk_count INTEGER DEFAULT 0,
  content_path TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_kdocs_bot ON knowledge_docs(bot_id, updated_at);
CREATE TABLE IF NOT EXISTS knowledge_chunks (
  id TEXT PRIMARY KEY,
  doc_id TEXT NOT NULL,
  bot_id TEXT NOT NULL,
  idx INTEGER NOT NULL,
  text TEXT NOT NULL,
  terms TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_kchunks_doc ON knowledge_chunks(doc_id);
CREATE INDEX IF NOT EXISTS idx_kchunks_bot ON knowledge_chunks(bot_id);
"""
FTS_SCHEMA = ("CREATE VIRTUAL TABLE IF NOT EXISTS knowledge_fts USING fts5(chunk_id UNINDEXED, doc_id UNINDEXED, "
              "bot_id UNINDEXED, title, text)")


def ensure(db) -> bool:
    """Tabellen anlegen. Rückgabe: ob der FTS5-Index da ist. Ohne FTS5 (manche SQLite-Builds, z. B. auf Linux)
    bleibt die Wissensbasis nutzbar: Die Suche nimmt dann nur das TF-IDF-Scoring (wie suche.py ohne FTS5)."""
    with db.lock:
        db.conn.executescript(SCHEMA)
        try:
            db.conn.execute(FTS_SCHEMA)
            fts = True
        except sqlite3.Error as e:
            print("Wissensbasis ohne FTS5-Index (nur TF-IDF-Suche):", e, flush=True)
            fts = False
        db.conn.commit()
    KNOWLEDGE_DIR.mkdir(parents=True, exist_ok=True)
    return fts


def _tokenize(text: str) -> Counter:
    return Counter(w.lower() for w in _WORD_RE.findall(text or ""))


def _chunk_text(text: str) -> list[str]:
    clean = re.sub(r"\r\n?", "\n", text or "").strip()
    if not clean:
        return []
    clean = clean[:MAX_TEXT_CHARS]
    chunks: list[str] = []
    start = 0
    n = len(clean)
    while start < n:
        end = min(n, start + CHUNK_SIZE)
        if end < n:
            cut = clean.rfind("\n\n", start + CHUNK_SIZE // 2, end)
            if cut == -1:
                cut = clean.rfind(" ", start + CHUNK_SIZE // 2, end)
            if cut > start:
                end = cut
        piece = clean[start:end].strip()
        if piece:
            chunks.append(piece)
        if end >= n:
            break
        start = max(end - CHUNK_OVERLAP, start + 1)
    return chunks


def _inflate(raw: bytes, limit: int) -> bytes:
    """FlateDecode mit Obergrenze: entpackt höchstens `limit` Bytes (Dekompressionsbombe → abgeschnitten)."""
    try:
        d = zlib.decompressobj()
        return d.decompress(raw, max(0, limit))
    except zlib.error:
        return raw[:limit]


def _extract_pdf_text(data: bytes) -> str:
    """Leichtgewichtige PDF-Textextraktion ohne Zusatzpakete (Klartext- & FlateDecode-Streams). Entpackte Bytes und
    extrahierter Text sind begrenzt (PDF_STREAM_MAX, PDF_TOTAL_MAX, MAX_TEXT_CHARS)."""
    texts: list[str] = []
    budget, chars = PDF_TOTAL_MAX, 0
    for m in re.finditer(rb"stream\r?\n(.*?)\r?\nendstream", data, re.S):
        if budget <= 0 or chars >= MAX_TEXT_CHARS:
            break
        raw = _inflate(m.group(1), min(PDF_STREAM_MAX, budget))
        budget -= len(raw)
        # Text-Operatoren (...) Tj / [...] TJ grob extrahieren
        for tm in re.finditer(rb"\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj", raw):
            try:
                s = tm.group(1).decode("latin-1")
                s = s.replace(r"\(", "(").replace(r"\)", ")").replace(r"\\", "\\")
                if s.strip():
                    texts.append(s)
                    chars += len(s) + 1
                    if chars >= MAX_TEXT_CHARS:
                        break
            except Exception:  # noqa: BLE001
                continue
    return " ".join(texts)[:MAX_TEXT_CHARS]


def _strip_html(raw: str) -> str:
    s = re.sub(r"<(script|style|noscript)[^>]*>[\s\S]*?</\1>", " ", raw, flags=re.I)
    s = re.sub(r"<[^>]+>", " ", s)
    s = html.unescape(s)
    return re.sub(r"\s+", " ", s).strip()


def extract_text(data: bytes, *, mime: str = "", filename: str = "") -> str:
    low_mime = (mime or "").lower()
    low_name = (filename or "").lower()
    if "pdf" in low_mime or low_name.endswith(".pdf"):
        return _extract_pdf_text(data)
    text = data.decode("utf-8", errors="replace")
    if "html" in low_mime or low_name.endswith((".html", ".htm")):
        return _strip_html(text)[:MAX_TEXT_CHARS]
    return text[:MAX_TEXT_CHARS]


# -- Webseiten sicher laden (SSRF-Schutz) ----------------------------------------------------------------------------
def _resolve(host: str) -> list[str]:
    return [ai[4][0] for ai in socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)]


def _public_ip(addr: str) -> bool:
    try:
        ip = ipaddress.ip_address(addr.split("%")[0])
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    return ip.is_global and not (ip.is_multicast or ip.is_reserved or ip.is_loopback or ip.is_link_local
                                 or ip.is_private or ip.is_unspecified)


def _check_url(url: str) -> None:
    """Nur http/https zu öffentlichen Adressen: private, Loopback-, Link-Local- und Metadaten-Adressen (169.254.169.254)
    sind gesperrt, geprüft nach der Namensauflösung (alle Adressen des Namens)."""
    u = urlparse(url)
    if u.scheme not in ("http", "https") or not u.hostname:
        raise ValueError(tx("Bitte eine gültige Webadresse (http:// oder https://) eingeben."))
    try:
        addrs = _resolve(u.hostname)
    except (OSError, UnicodeError):
        raise ValueError(tx("Webseite konnte nicht geladen werden: {error}", error=tx("Adresse nicht gefunden"))) from None
    if not addrs or not all(_public_ip(a) for a in addrs):
        raise ValueError(tx("Diese Adresse zeigt ins lokale Netz und ist für die Wissensbasis gesperrt."))


def fetch_url(url: str, *, transport=None) -> tuple[bytes, str]:
    """Lädt eine Webseite mit SSRF-Schutz: jede Weiterleitung wird neu geprüft, höchstens MAX_FETCH_BYTES, Zeitlimit.
    Gibt (Bytes, Content-Type) zurück. `transport` nur für Tests (httpx.MockTransport)."""
    with httpx.Client(timeout=FETCH_TIMEOUT, follow_redirects=False, transport=transport,
                      headers={"User-Agent": "AIS-Scoops/1.5"}) as client:
        for _ in range(MAX_REDIRECTS + 1):
            _check_url(url)
            with client.stream("GET", url) as r:
                stream = r.extensions.get("network_stream")
                peer = stream.get_extra_info("server_addr") if stream is not None else None
                if peer and not _public_ip(str(peer[0])):  # DNS-Rebinding: tatsächlich verbundene Adresse prüfen
                    raise ValueError(tx("Diese Adresse zeigt ins lokale Netz und ist für die Wissensbasis gesperrt."))
                if r.is_redirect:
                    url = urljoin(url, r.headers.get("location") or "")
                    continue
                r.raise_for_status()
                if int(r.headers.get("content-length") or 0) > MAX_FETCH_BYTES:
                    raise ValueError(tx("Webseite ist zu groß (höchstens 5 MB)."))
                buf = bytearray()
                for chunk in r.iter_bytes():
                    buf += chunk
                    if len(buf) > MAX_FETCH_BYTES:
                        raise ValueError(tx("Webseite ist zu groß (höchstens 5 MB)."))
                return bytes(buf), r.headers.get("content-type", "text/html")
    raise ValueError(tx("Zu viele Weiterleitungen."))


def _cosine(a: Counter, b: Counter) -> float:
    if not a or not b:
        return 0.0
    common = set(a) & set(b)
    if not common:
        return 0.0
    dot = sum(a[k] * b[k] for k in common)
    na = math.sqrt(sum(v * v for v in a.values()))
    nb = math.sqrt(sum(v * v for v in b.values()))
    return dot / (na * nb) if na and nb else 0.0


class KnowledgeService:
    def __init__(self, db) -> None:
        self.db = db
        self.fts = ensure(db)

    def _doc_dict(self, r) -> dict:
        return {
            "id": r["id"],
            "bot_id": r["bot_id"],
            "kind": r["kind"],
            "title": r["title"],
            "source": r["source"] or "",
            "mime": r["mime"] or "text/plain",
            "size": int(r["size"] or 0),
            "chunk_count": int(r["chunk_count"] or 0),
            "created_at": r["created_at"],
            "updated_at": r["updated_at"],
        }

    def list_docs(self, bot_id: str) -> list[dict]:
        rows = self.db.q("SELECT * FROM knowledge_docs WHERE bot_id=? ORDER BY updated_at DESC", (bot_id,))
        return [self._doc_dict(r) for r in rows]

    def summary_for_prompt(self, bot_id: str) -> str | None:
        docs = self.list_docs(bot_id)
        if not docs:
            return None
        titles = ", ".join(d["title"] for d in docs[:10])
        more = f" (+{len(docs) - 10} weitere)" if len(docs) > 10 else ""
        return (f"Du hast eine Wissensbasis mit {len(docs)} Dokument(en): {titles}{more}. "
                "Nutze das Werkzeug `wissen_suchen`, bevor du Fragen dazu beantwortest.")

    def _store_chunks(self, doc_id: str, bot_id: str, title: str, text: str) -> int:
        self.db.q("DELETE FROM knowledge_chunks WHERE doc_id=?", (doc_id,))
        if self.fts:
            self.db.q("DELETE FROM knowledge_fts WHERE doc_id=?", (doc_id,))
        chunks = _chunk_text(text)
        for idx, chunk in enumerate(chunks):
            cid = new_id("kc")
            terms = dict(_tokenize(f"{title} {chunk}").most_common(60))
            self.db.q(
                "INSERT INTO knowledge_chunks(id,doc_id,bot_id,idx,text,terms) VALUES(?,?,?,?,?,?)",
                (cid, doc_id, bot_id, idx, chunk, json.dumps(terms, ensure_ascii=False)),
            )
            if self.fts:
                self.db.q(
                    "INSERT INTO knowledge_fts(chunk_id,doc_id,bot_id,title,text) VALUES(?,?,?,?,?)",
                    (cid, doc_id, bot_id, title, chunk),
                )
        return len(chunks)

    def add_note(self, bot_id: str, title: str, content: str) -> dict:
        title = str(title or "").strip()[:120]
        content = str(content or "").strip()
        if not title or not content:
            raise ValueError(tx("Titel und Inhalt sind erforderlich."))
        self._check_limit(bot_id)
        kid = new_id("kn")
        path = KNOWLEDGE_DIR / f"{kid}.md"
        path.write_text(content, encoding="utf-8")
        ts = now_iso()
        count = self._store_chunks(kid, bot_id, title, content)
        self.db.q(
            "INSERT INTO knowledge_docs(id,bot_id,kind,title,source,mime,size,chunk_count,content_path,created_at,updated_at) "
            "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            (kid, bot_id, "note", title, "", "text/markdown", len(content.encode("utf-8")), count, str(path), ts, ts),
        )
        return self._doc_dict(self.db.one("SELECT * FROM knowledge_docs WHERE id=?", (kid,)))

    def add_file(self, bot_id: str, filename: str, data: bytes, mime: str = "text/plain", *, title: str | None = None) -> dict:
        if not data:
            raise ValueError(tx("Leere Datei"))
        if len(data) > MAX_UPLOAD_BYTES:
            raise ValueError(tx("Datei ist zu groß (höchstens 10 MB)."))
        self._check_limit(bot_id)
        safe = re.sub(r"[^A-Za-z0-9._ -]", "_", filename or "dokument.txt")[:100]
        doc_title = (title or safe).strip()[:120]
        text = extract_text(data, mime=mime, filename=safe)
        if not text.strip():
            raise ValueError(tx("Aus dieser Datei konnte kein Text gelesen werden."))
        kid = new_id("kn")
        path = KNOWLEDGE_DIR / f"{kid}_{safe}"
        path.write_bytes(data)
        ts = now_iso()
        count = self._store_chunks(kid, bot_id, doc_title, text)
        self.db.q(
            "INSERT INTO knowledge_docs(id,bot_id,kind,title,source,mime,size,chunk_count,content_path,created_at,updated_at) "
            "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            (kid, bot_id, "file", doc_title, safe, mime or "application/octet-stream", len(data), count, str(path), ts, ts),
        )
        return self._doc_dict(self.db.one("SELECT * FROM knowledge_docs WHERE id=?", (kid,)))

    def add_url(self, bot_id: str, url: str, *, title: str | None = None, content: str | None = None) -> dict:
        url = str(url or "").strip()
        u = urlparse(url)
        if u.scheme not in ("http", "https") or not u.netloc:
            raise ValueError(tx("Bitte eine gültige Webadresse (http:// oder https://) eingeben."))
        self._check_limit(bot_id)
        if content is None:
            try:
                raw, ctype = fetch_url(url)
                text = extract_text(raw, mime=ctype, filename=u.path)
            except httpx.HTTPError as e:
                raise ValueError(tx("Webseite konnte nicht geladen werden: {error}", error=str(e)[:160])) from None
        else:
            text = content
        if not text.strip():
            raise ValueError(tx("Die Webseite enthält keinen lesbaren Text."))
        doc_title = (title or u.netloc).strip()[:120]
        kid = new_id("kn")
        path = KNOWLEDGE_DIR / f"{kid}.txt"
        path.write_text(text, encoding="utf-8")
        ts = now_iso()
        count = self._store_chunks(kid, bot_id, doc_title, text)
        self.db.q(
            "INSERT INTO knowledge_docs(id,bot_id,kind,title,source,mime,size,chunk_count,content_path,created_at,updated_at) "
            "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            (kid, bot_id, "url", doc_title, url, "text/plain", len(text.encode("utf-8")), count, str(path), ts, ts),
        )
        return self._doc_dict(self.db.one("SELECT * FROM knowledge_docs WHERE id=?", (kid,)))

    def reindex(self, kid: str) -> dict:
        r = self.db.one("SELECT * FROM knowledge_docs WHERE id=?", (kid,))
        if not r:
            raise KeyError(tx("Dokument nicht gefunden"))
        if r["kind"] == "url" and r["source"]:
            try:
                raw, ctype = fetch_url(r["source"])
                text = extract_text(raw, mime=ctype)
                if r["content_path"]:
                    Path(r["content_path"]).write_text(text, encoding="utf-8")
            except httpx.HTTPError as e:
                raise ValueError(tx("Webseite konnte nicht geladen werden: {error}", error=str(e)[:160])) from None
        else:
            p = Path(r["content_path"]) if r["content_path"] else None
            if not p or not p.exists():
                raise ValueError(tx("Quelldatei fehlt"))
            text = extract_text(p.read_bytes(), mime=r["mime"] or "", filename=p.name)
        count = self._store_chunks(kid, r["bot_id"], r["title"], text)
        self.db.q("UPDATE knowledge_docs SET chunk_count=?, updated_at=? WHERE id=?", (count, now_iso(), kid))
        return self._doc_dict(self.db.one("SELECT * FROM knowledge_docs WHERE id=?", (kid,)))

    def delete_for_bot(self, bot_id: str) -> int:
        """Scoop gelöscht: alle Dokumente samt Abschnitten, Index und gespeichertem Inhalt entfernen."""
        ids = [r["id"] for r in self.db.q("SELECT id FROM knowledge_docs WHERE bot_id=?", (bot_id,))]
        for kid in ids:
            self.delete(kid)
        self.db.q("DELETE FROM knowledge_chunks WHERE bot_id=?", (bot_id,))  # verwaiste Abschnitte
        if self.fts:
            self.db.q("DELETE FROM knowledge_fts WHERE bot_id=?", (bot_id,))
        return len(ids)

    def delete(self, kid: str) -> bool:
        r = self.db.one("SELECT * FROM knowledge_docs WHERE id=?", (kid,))
        if not r:
            return False
        if r["content_path"]:
            try:
                Path(r["content_path"]).unlink(missing_ok=True)
            except OSError:
                pass
        self.db.q("DELETE FROM knowledge_chunks WHERE doc_id=?", (kid,))
        if self.fts:
            self.db.q("DELETE FROM knowledge_fts WHERE doc_id=?", (kid,))
        self.db.q("DELETE FROM knowledge_docs WHERE id=?", (kid,))
        return True

    def search(self, bot_id: str, query: str, limit: int = 5) -> list[dict]:
        """Hybride Suche: FTS5 (BM25) + TF-IDF-Kosinus-Ähnlichkeit über alle Chunks des Scoops."""
        q_tokens = _tokenize(query)
        if not q_tokens:
            return []
        doc_titles = {r["id"]: r["title"] for r in self.db.q("SELECT id, title FROM knowledge_docs WHERE bot_id=?", (bot_id,))}
        if not doc_titles:
            return []

        fts_scores: dict[str, float] = {}
        terms = " OR ".join(f'"{t}"' for t in list(q_tokens)[:12])
        try:
            for idx, r in enumerate([] if not self.fts else self.db.q(
                "SELECT chunk_id, doc_id, text FROM knowledge_fts WHERE knowledge_fts MATCH ? AND bot_id=? "
                "ORDER BY rank LIMIT ?",
                (terms, bot_id, limit * 4),
            )):
                fts_scores[r["chunk_id"]] = 1.0 / (idx + 1)
        except Exception:  # noqa: BLE001
            pass

        scored: list[tuple[float, dict]] = []
        for r in self.db.q("SELECT id, doc_id, idx, text, terms FROM knowledge_chunks WHERE bot_id=?", (bot_id,)):
            try:
                c_terms = Counter(json.loads(r["terms"] or "{}"))
            except ValueError:
                c_terms = Counter()
            cos = _cosine(q_tokens, c_terms)
            fts = fts_scores.get(r["id"], 0.0)
            score = 0.65 * cos + 0.35 * fts
            if score > 0.01:
                scored.append((score, {
                    "chunk_id": r["id"],
                    "doc_id": r["doc_id"],
                    "title": doc_titles.get(r["doc_id"], ""),
                    "score": round(score, 4),
                    "text": r["text"],
                }))
        scored.sort(key=lambda x: x[0], reverse=True)
        return [item for _, item in scored[:limit]]

    def _check_limit(self, bot_id: str) -> None:
        n = self.db.one("SELECT COUNT(*) n FROM knowledge_docs WHERE bot_id=?", (bot_id,))
        if n and int(n["n"]) >= MAX_DOCS_PER_BOT:
            raise ValueError(tx("Höchstens {max} Dokumente pro Scoop.", max=MAX_DOCS_PER_BOT))


def register(app, *, auth, shared, knowledge: KnowledgeService, bot_or_404) -> None:
    @app.get("/api/bots/{bot_id}/knowledge")
    def list_knowledge(bot_id: str, p=Depends(shared("read"))):
        bot_or_404(bot_id)
        return knowledge.list_docs(bot_id)

    @app.post("/api/bots/{bot_id}/knowledge", dependencies=[Depends(auth)])
    async def add_knowledge(bot_id: str, request: Request, name: str | None = Query(default=None)):
        bot_or_404(bot_id)
        ct = (request.headers.get("content-type") or "").lower()
        try:
            # Laden, Extrahieren und Zerlegen blockieren: im Thread-Pool statt auf der Ereignisschleife
            if name or ("application/json" not in ct and ct):
                raw = await request.body()
                return await run_in_threadpool(knowledge.add_file, bot_id, name or "dokument.txt", raw,
                                               mime=ct.split(";")[0] or "text/plain")
            body = await request.json()
            kind = str(body.get("kind") or "note").lower()
            if kind == "url":
                return await run_in_threadpool(knowledge.add_url, bot_id, str(body.get("url") or ""),
                                               title=body.get("title"), content=body.get("content"))
            return await run_in_threadpool(knowledge.add_note, bot_id, str(body.get("title") or ""),
                                           str(body.get("content") or ""))
        except ValueError as e:
            raise HTTPException(400, str(e)) from None

    @app.get("/api/bots/{bot_id}/knowledge/search")
    def search_knowledge(bot_id: str, q: str = "", limit: int = 5, p=Depends(shared("read"))):
        bot_or_404(bot_id)
        return {"query": q, "hits": knowledge.search(bot_id, q, limit=max(1, min(limit, 20)))}

    @app.post("/api/knowledge/{kid}/reindex", dependencies=[Depends(auth)])
    def reindex_knowledge(kid: str):
        try:
            return knowledge.reindex(kid)
        except KeyError as e:
            raise HTTPException(404, str(e.args[0])) from None
        except ValueError as e:
            raise HTTPException(400, str(e)) from None

    @app.delete("/api/knowledge/{kid}", dependencies=[Depends(auth)])
    def delete_knowledge(kid: str):
        if not knowledge.delete(kid):
            raise HTTPException(404, tx("Dokument nicht gefunden"))
        return {"ok": True}
