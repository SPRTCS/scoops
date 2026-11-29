"""Wissensbasis (v1.5, knowledge.py): SSRF-Schutz beim Laden von Webseiten, Größengrenze, Schutz vor PDF-
Dekompressionsbomben und Hinzufügen ohne Blockieren der Ereignisschleife. Ohne Netz (Namensauflösung und HTTP
werden ersetzt), eigene Testdaten (Temp-Ordner)."""

from __future__ import annotations

import os
import sys
import tempfile
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

TMP = Path(tempfile.mkdtemp(prefix="aisbot-wissen-"))
os.environ["AISBOT_HOME"] = str(TMP)
os.environ["AISBOT_OFFLINE"] = "1"
os.environ["AISBOT_SECRETS_BACKEND"] = "file"

import httpx  # noqa: E402

from aisbot import knowledge  # noqa: E402

DNS = {"example.org": ["93.184.216.34"], "evil.test": ["10.0.0.5"], "meta.test": ["169.254.169.254"],
       "mixed.test": ["93.184.216.34", "127.0.0.1"], "v6.test": ["::1"], "cgnat.test": ["100.100.1.1"]}


def fake_resolve(host: str) -> list[str]:
    if host in DNS:
        return DNS[host]
    try:
        import ipaddress
        ipaddress.ip_address(host)
        return [host]
    except ValueError:
        raise OSError("unbekannt") from None


knowledge._resolve = fake_resolve
REQUESTS: list[str] = []


def handler(request: httpx.Request) -> httpx.Response:
    REQUESTS.append(str(request.url))
    host, path = request.url.host, request.url.path
    if path == "/redirect-private":
        return httpx.Response(302, headers={"location": "http://169.254.169.254/latest/meta-data/"})
    if path == "/redirect-ok":
        return httpx.Response(302, headers={"location": "/seite"})
    if path == "/gross":
        return httpx.Response(200, content=b"x" * (knowledge.MAX_FETCH_BYTES + 10), headers={"content-type": "text/plain"})
    return httpx.Response(200, content=f"<html><body>Hallo von {host}</body></html>".encode(),
                          headers={"content-type": "text/html"})


T = httpx.MockTransport(handler)


def blocked(url: str) -> bool:
    try:
        knowledge.fetch_url(url, transport=T)
    except ValueError:
        return True
    return False


def test_ssrf_schutz() -> None:
    REQUESTS.clear()
    for url in ("http://127.0.0.1/", "http://localhost.invalid/", "http://evil.test/", "http://meta.test/",
                "http://169.254.169.254/latest/meta-data/", "http://[::1]/", "http://v6.test/", "http://mixed.test/",
                "http://cgnat.test/", "file:///etc/passwd", "ftp://example.org/", "gopher://example.org/"):
        assert blocked(url), f"{url} muss gesperrt sein"
    assert not REQUESTS, f"keine Verbindung zu gesperrten Adressen: {REQUESTS}"
    assert blocked("http://example.org/redirect-private"), "Weiterleitung ins lokale Netz gesperrt"
    assert REQUESTS == ["http://example.org/redirect-private"], REQUESTS
    data, ctype = knowledge.fetch_url("http://example.org/redirect-ok", transport=T)
    assert b"Hallo von example.org" in data and "html" in ctype
    assert blocked("http://example.org/gross"), "zu große Seiten werden abgebrochen"
    print("  ✓ SSRF-Schutz: private/Loopback/Link-Local/Metadaten gesperrt, Weiterleitungen geprüft, Größengrenze")


def test_pdf_bombe() -> None:
    bomb = zlib.compress(b"0" * (60 * 1024 * 1024), 9)  # ~60 MB entpackt, wenige KB gepackt
    text_stream = zlib.compress(b"BT (Hallo PDF) Tj ET")
    pdf = (b"%PDF-1.4\n1 0 obj\n<< >>\nstream\n" + bomb + b"\nendstream\n"
           + b"2 0 obj\n<< >>\nstream\n" + text_stream + b"\nendstream\n%%EOF")
    assert len(knowledge._inflate(bomb, knowledge.PDF_STREAM_MAX)) <= knowledge.PDF_STREAM_MAX
    out = knowledge.extract_text(pdf, mime="application/pdf")
    assert "Hallo PDF" in out
    many = b"%PDF-1.4\n" + b"".join(b"stream\n" + zlib.compress(b"(" + b"a" * 1000 + b") Tj " * 1) + b"\nendstream\n"
                                     for _ in range(2000))
    assert len(knowledge.extract_text(many, mime="application/pdf")) <= knowledge.MAX_TEXT_CHARS
    print("  ✓ PDF: entpackte Bytes und Text begrenzt")


def test_hinzufuegen_im_thread() -> None:
    from fastapi.testclient import TestClient

    import asyncio

    from aisbot import server
    bid = server.db.create_bot(name="Wissen", label="T", mascot={"shape": "bean", "color": "#7C5CFF", "eyes": "dots",
                                                                  "accessory": "none"}, character="k", model="claude-haiku-5-5")
    svc, seen = server.knowledge_svc, {}
    real = svc.add_note

    def spy(*a, **kw):
        try:
            asyncio.get_running_loop()
            seen["on_loop"] = True  # liefe auf der Ereignisschleife
        except RuntimeError:
            seen["on_loop"] = False
        return real(*a, **kw)

    svc.add_note = spy
    try:
        r = TestClient(server.app).post(f"/api/bots/{bid}/knowledge", headers={"Authorization": f"Bearer {server.TOKEN}"},
                                        json={"kind": "note", "title": "Notiz", "content": "Kaffee am Morgen"})
        assert r.status_code == 200, r.text
    finally:
        svc.add_note = real
    assert seen.get("on_loop") is False, "Hinzufügen darf die Ereignisschleife nicht blockieren"
    r = TestClient(server.app).post(f"/api/bots/{bid}/knowledge", headers={"Authorization": f"Bearer {server.TOKEN}"},
                                    json={"kind": "url", "url": "http://127.0.0.1:8787/api/health"})
    assert r.status_code == 400 and "lokale Netz" in r.text, r.text
    print("  ✓ Hinzufügen läuft im Thread-Pool; lokale URLs → 400")


if __name__ == "__main__":
    n = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            n += 1
    print(f"Alle {n} Wissens-Tests bestanden.")
