# Neu in 1.5

Stand: 28.11.2026 · **App 1.5** (iPhone, iPad, Mac, Watch) · **Server 1.5.0** · Mac-App **AIS Scoops Server** · Zweig `feat/v1.5`.

Kurzer Überblick; Details und Spezifikation stehen in [plan-1.5.md](plan-1.5.md), die Schnittstelle in [API.md](API.md#app-15-server-ab-143).

| Bereich | Was neu ist | Doku |
|---|---|---|
| Ereignis-Auslöser | Webhooks (`POST /api/hooks/{tid}`) und Ordner-Überwachung pro Scoop (Profil → Verwalten → Auslöser); Läufe nur mit lesenden Werkzeugen und Freigabe-Karten, Tageslimit je Auslöser. Ereignis-Regeln (Kalender/Mail) folgen später | [plan-1.5.md](plan-1.5.md#1-ereignis-trigger) |
| Braindump | Eigener Braindump-Button direkt neben der schmaleren „Heute“-Kachel: Gedanken einsprechen oder tippen und automatisch in Aufgaben, Routinen und Notizen zerlegen | [plan-1.5.md](plan-1.5.md#2-sprachnotiz--braindump--direkt-zu-taten) |
| Interaktive Antwort-Karten | Auswahl-Buttons, abhakbare Checklisten und Termin-Slots direkt im Chat (`antwort_karte_zeigen`) | [plan-1.5.md](plan-1.5.md#3-interaktive-antwort-karten-im-chat) |
| Aufgaben-Ketten | „Danach weitergeben an …“ (nach Abnahme oder sofort) mit automatischer Übergabe von Bericht und Ergebnisdateien an den nächsten Scoop | [plan-1.5.md](plan-1.5.md#4-aufgaben-ketten) |
| Offline-Cache & Sende-Warteschlange | Lokaler Lese-Cache pro Server (Scoops, Gruppen, letzte 50 Nachrichten je Chat) + persistente Sende-Warteschlange mit automatischem Nachsenden bei Wiederverbindung | [plan-1.5.md](plan-1.5.md#5-offline-cache--sende-warteschlange-im-chat) |
| Probelauf (Dry-Run) | Routinen und Scoops gefahrlos auf Probe ausführen; Außenaktionen werden abgefangen und in einer Vorschaukarte im Chat protokolliert | [plan-1.5.md](plan-1.5.md#6-probelauf-dry-run-für-routinen--scoops) |
| Datei-Diff & Rückgängig | Vorher/Nachher-Vergleich geänderter Dateien im Aufgaben-Detail inkl. gezieltem Rückgängig-Machen aus der Basis-Sicherung | [plan-1.5.md](plan-1.5.md#7-datei-diff--rückgängig-im-aufgaben-detail) |
| Wissensbasis („Wissen“-Tab) | Persistente Dokumenten- und Notizensammlung pro Scoop (Dateien, PDFs, URLs, Notizen) mit FTS5 + TF-IDF Hybrid-Suche (`wissen_suchen`), auch für geteilte Gäste nutzbar | [plan-1.5.md](plan-1.5.md#8-wissensbasis-aktenordner--wissen-tab) |
| Vorlagen-Galerie & QR-Kopplung | Kuratierte Galerie mit 7 sofort nutzbaren `.scoop`-Vorlagen in der App + QR-Code (`aisscoops://link?code=…`) im Mac-Einrichtungsassistenten | [plan-1.5.md](plan-1.5.md#9-kuratierte-vorlagen-galerie--qr-kopplung) |
| Private Gast-Chats | Geteilte Scoops wahlweise im gemeinsamen Verlauf (`shared`) oder mit eigenem privaten Chat pro Gast (`private`) bei geteiltem Wissen | [plan-1.5.md](plan-1.5.md#10-geteilte-scoops-mit-privaten-gast-chats) |
| Linux- & Docker-Server | Plattformübergreifender `secrets_store` (macOS-Keychain via `security -i` + Linux/Docker Fernet-Datei), `Dockerfile`, `docker-compose.yml` und Anleitung | [docker.md](docker.md) |

## Zusammenspiel der Versionen

- **App 1.5 mit älterem Server:** `GET /api/health` meldet alle neuen Fähigkeiten einzeln (`triggers`, `braindump`, `interactive_cards`, `task_chains`, `dry_run`, `task_diffs`, `knowledge`, `template_gallery`, `private_guest_chats`). Fehlt ein Feld, blendet die App die jeweilige Funktion sauber aus.
- **Ältere App mit Server 1.5:** Alle bestehenden Endpunkte bleiben abwärtskompatibel; neue Felder sind optional.

## Prüfen

- Server: `Server/bin/test` (inkl. `test_v15.py`, `test_i18n.py`, `test_sharing.py`, `test_tasks.py`, `test_task_board.py`, `test_vorlagen.py`).
- App: `xcodebuild` (macOS, iOS Simulator, ScoopsConnect, `WatchLogicTests`), `App/scripts/check-fonts.sh`, `App/scripts/strings.py check`.
