# AIS Scoops – Plan für Version 1.5

Stand: 28.11.2026 · Ziel: **App 1.5.0** (iPhone, iPad, Mac, Watch), **Server 1.5.0**, **AIS Scoops Server (Mac) 2.1**, **Docker/Linux-Server** · Branch: `feat/v1.5`

Dieser Plan beschreibt alle 11 Funktionen für Version 1.5 von AIS Scoops inklusive Datenmodell, API-Vertrag (`GET /api/health`-Fähigkeiten für Abwärtskompatibilität), Benutzeroberfläche, Sicherheit, Lokalisierung (DE/EN) und Tests.

---

## Überblick & Feature-Flags (`/api/health`)

Ältere Server und ältere Apps bleiben vollständig kompatibel. Der Server meldet die neuen 1.5-Fähigkeiten in `GET /api/health`:

| Fähigkeit | Bedeutung |
|---|---|
| `triggers` | Ereignis-Trigger (Webhooks, Ordner-Watcher, Termin-Regeln) |
| `braindump` | Sprachnotiz & Braindump → strukturierte Aktionskarten |
| `interactive_cards` | Interaktive Antwort-Karten (Auswahl, Checkliste, Termin-Slots) |
| `task_chains` | Aufgaben-Ketten („Danach weitergeben an …“) |
| `dry_run` | Probelauf (Dry-Run) für Routinen & Scoops |
| `task_diffs` | Datei-Diffs & Rückgängig im Aufgaben-Detail |
| `knowledge` | Wissensbasis („Wissen“-Tab pro Scoop) |
| `template_gallery` | Kuratierte Vorlagen-Galerie vom Server |
| `private_guest_chats` | Geteilte Scoops mit eigenem Chat pro Person |

---

## 1. Ereignis-Trigger (Webhooks, Ordner-Watcher & Termin-Auslöser)

**Ziel:** Scoops reagieren ereignisgesteuert statt nur nach Cron-Zeitplan.

- **Datenbank (`Server/src/aisbot/db.py`):**
  - Neue Tabelle `triggers`: `id`, `bot_id`, `kind` (`webhook` | `folder` | `event`), `title`, `config` (JSON), `prompt`, `secret_hash`, `enabled`, `last_fired`, `fire_count`, `state` (JSON, z. B. gesehene Dateien), `created_at`.
- **Server (`Server/src/aisbot/triggers.py`):**
  - Endpunkte (nur Inhaber, außer Webhook-Ingest):
    - `GET /api/bots/{bot_id}/triggers`
    - `POST /api/bots/{bot_id}/triggers` (liefert bei `webhook` einmalig das `secret` + vollständige `webhook_url`)
    - `PATCH /api/triggers/{tid}`, `DELETE /api/triggers/{tid}`
    - `POST /api/triggers/{tid}/test` (löst mit Beispiel-Payload aus)
    - `POST /api/hooks/{tid}` (öffentlich, Auth per `X-Scoops-Secret` oder `Authorization: Bearer <secret>`, Payload max. 16 KB, Rate-Limit pro Trigger)
  - Ordner-Watcher: läuft im `scheduler_loop`, prüft lokale Ordner (validiert über `access.clean_folders`), filtert per Glob (z. B. `*.pdf`), erkennt neue/geänderte Dateien und startet den Scoop mit Dateipfad im Auftrag.
  - Termin-/Event-Regel: **zurückgestellt** – es gibt noch keine Ereignisquelle. Neue `event`-Auslöser werden abgelehnt; `/api/health` meldet `trigger_kinds: ["webhook", "folder"]`.
  - Sicherheit: Auslöser-Läufe nur mit lesenden Werkzeugen und Freigabe-Karten (Daten von außen gelten als nicht vertrauenswürdig), Aufgaben aus Auslösern warten in „Offen“, Tageslimit je Auslöser (`daily_limit`, Standard 50). Ordner-Auslöser ignorieren eigene Änderungen des Scoops, warten 60 s zwischen Läufen (höchstens 12 pro Stunde) und setzen bei Pfadwechsel die bekannten Dateien neu.
  - Scoop-Werkzeuge: `trigger_anlegen`, `trigger_auflisten`.
- **App (`App/AISBot/Triggers/`):**
  - Neue Profilseite `ProfilePage.triggers` („Auslöser“) unter „Verwalten“ sowie Shortcut auf der Routinen-Seite.
  - Liste aller Trigger mit Ein-/Ausschalter, Zähler, letztem Lauf, Test-Knopf, Löschen.
  - Erstellen-Sheet mit Typ-Auswahl (Webhook mit URL & einmaligem Geheimnis zum Kopieren, Ordner-Watcher mit Pfad + Datei-Muster, Ereignis-Regel).

---

## 2. Sprachnotiz & Braindump → direkt zu Taten (+ Heute-/Braindump-Kachel)

**Ziel:** Gedanken, Sprachnotizen oder Meeting-Zusammenfassungen in Sekunden einsprechen/einfügen und mit einem Tipp in Aufgaben, Entwürfe, Erinnerungen und Gedächtnis-Einträge verwandeln.

- **Seitenleisten-Layout (explizite Vorgabe):**
  - Über der Chatliste (wo bisher `TodaySidebarRow` die volle Breite einnimmt) entsteht ein gemeinsamer `HStack(spacing: 8)` mit `.padding(.horizontal, 12)`:
    - **Links (flexibel, schmaler als bisher):** Die **Heute-Kachel** (`TodaySidebarRow`), gleiche Höhe und abgerundete Form (`cornerRadius: 18`, `theme.pinnedTile`).
    - **Rechts daneben (kompakt, gleiche Form & Höhe):** Ein eigener **Braindump-Button** (`BraindumpSidebarTile`) in passender Kachel-Optik (`RoundedRectangle(cornerRadius: 18)`, `theme.pinnedTile` mit Akzent-Symbol `waveform.badge.plus` / `sparkles`, kurzem Titel „Braindump“ und Hover-/Tap-Feedback; Tastaturkürzel `⇧⌘B`).
  - Auch sichtbar, wenn `today` nicht verfügbar ist (dann kompakt oder allein im Header erreichbar).
- **Server (`Server/src/aisbot/braindump.py`):**
  - `POST /api/braindump/analyze`: nimmt `{text, bot_id?}` entgegen und zerlegt den Text in strukturierte Vorschläge:
    - `task` (Titel, Auftrag, Ziel-Scoop, Start: `open` | `now` | `scheduled`)
    - `approval` / `draft` (Entwurf/Nachricht/Mail als Freigabe-Karte im Chat)
    - `reminder` (Erinnerung / Routine mit Zeitplan)
    - `memory` (dauerhafter Fakt / Profil-Regel, pro Scoop oder für alle)
  - Nutzt das konfigurierte schnelle Modell mit strukturiertem JSON-Output; im Offline-/Test-Modus ein deterministischer Regel-Parser, sodass Tests und Demo-Modus vollständig funktionieren.
  - `POST /api/braindump/commit`: legt alle bestätigten Vorschläge gebündelt an (Board-Aufgaben, Freigabe-Karten, Routinen/Erinnerungen, Gedächtnis) und sendet die passenden WebSocket-Events.
- **App (`App/AISBot/Braindump/`):**
  - `BraindumpSheet`:
    - **Aufnahme- & Eingabebereich:** Live-Diktat über das bestehende `Dictation`-Modul (`Speech.swift`) mit Pegel-Anzeige, Dauer, Live-Transkription, zusätzlich freies Textfeld und optionaler Audio-Datei-Import.
    - **Standard-Scoop-Auswahl** (oder „Automatisch zuordnen“).
    - **Aktionskarten-Prüfung:** Extrahierte Aufgaben, Entwürfe, Erinnerungen und Gedächtnis-Einträge als übersichtliche Karten mit Häkchen, Scoop-Auswahl und Bearbeitungsmöglichkeit.
    - **Ein-Klick-Bestätigung:** „Ausgewählte anlegen (N)“ + Rückmeldung als Toast.

---

## 3. Interaktive Antwort-Karten im Chat (Optionen, Checklisten, Termin-Slots)

**Ziel:** Strukturierte Rückfragen direkt antippbar im Chat beantworten statt Text zu tippen.

- **Server (`Server/src/aisbot/interactive_cards.py`):**
  - Scoop-Werkzeug `antwort_karte_zeigen(typ, titel, eintraege, mehrfach?)`:
    - `choice`: Einfach- oder Mehrfachauswahl
    - `checklist`: dauerhaft abhakbare Liste im Chat
    - `slots`: auswählbare Termin-Slots (Datum/Uhrzeit + Titel)
  - Speicherung als Nachricht (`role="event"`, `meta.kind="interactive_card"`, `meta.card={card_id, card_type, title, multi, items, selected_ids, submitted}`).
  - Endpunkt `POST /api/cards/{mid}/interact` (auch für Gäste mit Rolle `write` erlaubt):
    - Bei `checklist`: schaltet `checked` eines Eintrags um und sendet `message.updated`.
    - Bei `choice` / `slots`: speichert `selected_ids`, setzt `submitted=true`, sendet `message.updated` und leitet die Auswahl als Antwort an den Scoop weiter, damit er sofort weitermachen kann.
- **App (`App/AISBot/InteractiveCards/`):**
  - `InteractiveCardView` eingebunden in `MessageRow` (`MessageViews.swift`).
  - Einheitliche Gestaltung passend zu `ApprovalCard` & `MailCard`: tippbare Optionen, Checklisten mit Fortschrittsanzeige (`2/5`), Termin-Slots mit Kalender-Badge.

---

## 4. Aufgaben-Ketten („Danach weitergeben an …“)

**Ziel:** Einfache mehrstufige Zusammenarbeit zwischen Scoops auf dem Board ohne komplizierten Flow-Editor.

- **Datenbank & Server (`db.py`, `tasks.py`, `server.py`):**
  - Neue Spalten an `tasks`: `next_bot_id`, `next_prompt`, `next_mode` (`after_accept` | `immediate`), `parent_task_id`, `child_task_id`.
  - Unterstützung in `POST /api/tasks`, `PATCH /api/tasks/{id}` und Werkzeug `aufgabe_starten`.
  - Beim Abhaken (`accept`) – bzw. sofort nach Abschluss bei `next_mode == "immediate"` – startet `TaskService` automatisch die Folgeaufgabe für `next_bot_id` mit dem Bericht und den Ergebnisdateien der Vorgänger-Aufgabe im Kontext und verknüpft beide Aufgaben bidirektional.
- **App (`TaskModels.swift`, `TaskFormView.swift`, `TaskDetailView.swift`, `TaskBoardView.swift`):**
  - Neuer optionaler Abschnitt „Danach weitergeben“ in `TaskFormView` (Ziel-Scoop, optionaler Folgeauftrag, Auslöser „Nach Abnahme“ vs. „Sofort wenn fertig“).
  - Ketten-Anzeige auf Board-Karten (`→ Mila`) und direkte Sprunglinks zwischen Vorgänger- und Folgeaufgabe in `TaskDetailView`.

---

## 5. Offline-Cache & Sende-Warteschlange im Chat

**Ziel:** Chats bleiben im Flugmodus / bei schlafendem Heim-Mac lesbar und neue Nachrichten gehen nicht verloren.

- **App (`App/AISBot/Offline/`):**
  - `OfflineCache.swift`: speichert atomar und geschützt (`Application Support/.../OfflineCache/<server-hash>/`) Bots, Gruppen, die letzten 50 Nachrichten je geöffnetem Chat und Bibliotheks-Metadaten.
  - Beim App-Start oder Verbindungsverlust lädt `AppStore` den gespeicherten Stand sofort in die Oberfläche und zeigt ein ruhiges Offline-Banner.
  - `ChatOutbox.swift`: schlägt das Senden wegen fehlender Verbindung fehl (oder ist die App offline), wird die Nachricht in einer persistenten Outbox abgelegt, im Chat mit Status „Wartet auf Verbindung“ (inkl. „Erneut senden“ / „Verwerfen“) angezeigt und automatisch in Reihenfolge nachgesendet, sobald die Verbindung wieder steht.

---

## 6. „Probe-Lauf“ (Dry-Run) für Routinen & Scoops

**Ziel:** Neue Routinen und Aufträge risikofrei prüfen, bevor sie echte Mails/Posts/Aktionen auslösen.

- **Server (`Server/src/aisbot/dry_run.py`, `bots.py`, `server.py`):**
  - `POST /api/routines/{rid}/dry-run` und `POST /api/bots/{bot_id}/dry-run`.
  - Im Modus `dry_run=True` gilt deny-by-default: Nur ausdrücklich lesende Werkzeuge (`dry_run.READ_ONLY_TOOLS`, lesende Composio-/MCP-Aufrufe) laufen echt; alle anderen Werkzeugaufrufe (Mail, Anruf, Post, Gedächtnis, Routinen, Aufgaben, `scoop_schreiben`, Dateien, Auslöser, schreibende MCP-Tools) werden nicht ausgeführt und als strukturierte Liste `actions` protokolliert. Kein Rechner. Der Zustand gehört zum Lauf (`dry_run.DryRun`), nicht zum Chat.
  - Ergebnis erscheint als eigene `dry_run`-Karte im Chat (`meta.kind="dry_run"`, `meta.dry_run={routine_id, title, summary, actions, cost_usd}`) mit Ein-Tipp-Aktionen „Routine aktivieren“ und „Jetzt echt ausführen“.
- **App (`App/AISBot/Views/Chat/MessageViews.swift`, `ProfilePages.swift`):**
  - Knopf „Probelauf“ bei Routinen (Profil & Kontextmenü).
  - `DryRunCard` im Chatverlauf mit aufklappbarer Liste der simulierten Aktionen und direkter Aktivierung.

---

## 7. Datei-Diff & „Rückgängig“ im Aufgaben-Detail

**Ziel:** Volle Transparenz und Sicherheit bei Dateiänderungen durch Hintergrund-Aufgaben.

- **Server (`Server/src/aisbot/task_snapshots.py`, `tasks.py`, `server.py`):**
  - Vor dem Start einer Aufgabe sichert `TaskSnapshots` einen kompakten Ausgangszustand der vorhandenen Dateien im Aufgaben-/Arbeitsordner (Hash-Manifest + Sicherungskopie im Datenordner des Servers unter `data/task-snapshots/<Schlüssel>/`, bewusst außerhalb des von der Aufgabe beschreibbaren Arbeitsordners; Rückgängig schreibt nur auf geprüfte Pfade innerhalb des Arbeitsordners und folgt keinen Symlinks).
  - `GET /api/tasks/{task_id}/changes`: liefert erstellte (`added`), geänderte (`modified`) und gelöschte (`deleted`) Dateien samt Unified-Diff für Textdateien (sauber gekürzt, Binärdateien markiert).
  - `POST /api/tasks/{task_id}/rollback`: stellt geänderte/gelöschte Dateien aus dem Snapshot wieder her, entfernt neu angelegte Dateien der Aufgabe und protokolliert `rolled_back_at`.
- **App (`App/AISBot/Views/Tasks/TaskChangesView.swift`, `TaskDetailView.swift`):**
  - Abschnitt „Dateiänderungen“ in `TaskDetailView` mit Farbcodierung (`+` / `~` / `−`), aufklappbarer Diff-Ansicht (Zeilen grün/rot hervorgehoben) und Bestätigungsdialog für „Änderungen rückgängig machen“.

---

## 8. Wissensbasis / „Aktenordner“ pro Scoop („Wissen“-Tab)

**Ziel:** Dauerhafte Referenz-Dokumente (PDFs, Markdown, Notizen, URLs, Ordner) pro Scoop – lokal durchsuchbar ohne Context-Überflutung und ideal für geteilte Scoops.

- **Datenbank & Server (`Server/src/aisbot/knowledge.py`, `db.py`, `bots.py`):**
  - Tabellen `knowledge_docs` (`id`, `bot_id`, `kind`, `title`, `source`, `mime`, `size`, `chunk_count`, `content_path`, `updated_at`, `created_at`), `knowledge_chunks` (`id`, `doc_id`, `bot_id`, `idx`, `text`, `terms_json`) und FTS5-Index `knowledge_fts`.
  - Hybrid-Suche aus SQLite-FTS5 (BM25) + leichtgewichtigem TF-IDF-Kosinus-Scoring in reinem Python (keine schweren nativen Abhängigkeiten, läuft auf macOS und Linux/Docker).
  - Text-Extraktion für Markdown/Text/JSON/CSV, HTML (URL-Abruf mit Größen- & Timeout-Grenze) und PDF.
  - Endpunkte: `GET/POST /api/bots/{bot_id}/knowledge`, `DELETE /api/knowledge/{kid}`, `POST /api/knowledge/{kid}/reindex`, `GET /api/bots/{bot_id}/knowledge/search?q=`.
  - Scoop-Werkzeug `wissen_suchen` (auch für Gäste geteilter Scoops nutzbar, ohne Zugriff auf Rechner/Mails des Admins) + automatischer kompakter Wissens-Hinweis im Systemprompt.
- **App (`App/AISBot/Knowledge/`, `ProfilePages.swift`, `ProfileView.swift`):**
  - Neuer Tab `ProfilePage.knowledge` („Wissen“) im Scoop-Profil.
  - Notiz anlegen, Datei/PDF hochladen, URL hinzufügen, Suche testen, neu indexieren und löschen.

---

## 9. Kuratierte Vorlagen-Galerie in der App + QR-Kopplung

**Ziel:** Leere-Seite-Hürde im Onboarding beseitigen und Server-Kopplung per QR-Scan beschleunigen.

- **Vorlagen-Galerie:**
  - **Server (`Server/src/aisbot/vorlagen.py` + `Server/src/aisbot/gallery/*.scoop`):**
    - 7 kuratierte Vorlagen (DE/EN-Beschreibung, geprüfte `.scoop`-Dateien): *Morgenbriefing*, *Recherche*, *Lernbegleiter*, *Beleg-Sortierer*, *Meeting-Briefing*, *Schreib-Lektor*, *Code-Reviewer*.
    - `GET /api/templates/gallery` liefert Metadaten + vollständiges `.scoop`-JSON, sodass die App direkt `TemplateImportView` mit allen bestehenden Sicherheitsprüfungen öffnet.
  - **App (`App/AISBot/Templates/TemplateGalleryView.swift`):**
    - Über `+` → „Aus Vorlage …“ öffnet sich die Galerie mit Kategorie-Filter, Maskottchen-Vorschau, benötigten Verbindungen, 1-Tipp-Import und dem Knopf „Eigene .scoop-Datei wählen“.
- **QR-Kopplung:**
  - **Mac-App (`App/ScoopsConnect/Server/ServerSetupView.swift`):**
    - In `AccountStep.codeBox` wird neben dem 8-stelligen Kopplungscode per `CoreImage` (`CIQRCodeGenerator`) ein scharfer QR-Code für `aisscoops://link?code=<CODE>` gerendert.
  - **iOS/iPadOS-App (`OnboardingServerStep.swift`):**
    - Hinweis & QR-Scan-Aktion (öffnet den bestehenden `aisscoops://link?code=…`-Flow via `AppStore.openPairingLink`).

---

## 10. Geteilte Scoops mit privaten Gast-Chats („Eigener Chat pro Person“)

**Ziel:** Einen Scoop (z. B. Kunden-, Team- oder Wissens-Scoop) mit mehreren Personen teilen, ohne dass sie gegenseitig ihre Verläufe sehen.

- **Server (`Server/src/aisbot/sharing.py`, `bots.py`, `server.py`, `db.py`):**
  - Neues Feld in `bots.sharing`: `chat_mode`: `"shared"` (Standard, bisheriges Verhalten) | `"private"`.
  - Bei `chat_mode == "private"` erhält jeder Gast die isolierte interne Chat-ID `p_<bot_id>__<user_id>` für Nachrichten, Dateien, Lesestatus (`guest_reads`) und WebSocket-Events.
  - Die App des Gasts adressiert weiterhin transparent `/api/bots/{bot_id}/…` – der Server löst die private Chat-ID anhand des `Principal` automatisch auf. Charakter, Fähigkeiten und Wissensbasis des Scoops bleiben gemeinsam; der Verlauf ist strikt pro Person getrennt.
- **App (`App/AISBot/Sharing/SharingModels.swift`, `SharingViews.swift`):**
  - Auswahl „Chat-Modus“ („Gemeinsamer Chat“ vs. „Eigener Chat pro Person“) in den Teilen-Einstellungen eines Scoops.

---

## 11. Linux-/Docker-Fähigkeit des Servers

**Ziel:** AIS Scoops Server läuft neben macOS auch schlank per Docker auf jedem Linux-VPS, NAS oder Raspberry Pi.

- **Geheimnis-Speicher (`Server/src/aisbot/secrets_store.py`):**
  - Einheitliche Schnittstelle `get_secret / set_secret / delete_secret`:
    - **macOS:** nutzt wie bisher den Schlüsselbund, aber durchgängig sicher via `security -i` über `stdin` (schließt auch das `-w`-CLI-Argument-Leak in `vault.py` und `cloud.py`).
    - **Linux / Docker (`AISBOT_SECRETS_BACKEND=file` oder `sys.platform != "darwin"`):** speichert Geheimnisse in `<HOME>/secrets.enc` (`0600`), verschlüsselt mit `cryptography.fernet` (Schlüssel aus `AISBOT_SECRET_KEY` oder automatisch generierter `<HOME>/.secret-key` mit `0600`), plus optionaler Fallback auf Umgebungsvariablen (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `COMPOSIO_API_KEY`).
- **Plattform-Guards:**
  - macOS-spezifische Aufrufe (`scutil`, `launchctl`, `osascript`) werden auf Nicht-macOS sauber abgefangen.
- **Deployment-Dateien:**
  - `Server/Dockerfile` (Python 3.12-slim + `uv`, Non-Root-Nutzer, Healthcheck auf `/api/health`)
  - `Server/docker-compose.yml` (persistentes Volume `/data`, Port `8787`, `AISBOT_HOST=0.0.0.0`, `AISBOT_EDITION=standard`)
  - `Server/.dockerignore` und Anleitung `docs/docker.md`.

---

## Lokalisierung, Qualitätssicherung & Abnahme

1. **Server-Tests:** `Server/bin/test` (alle bestehenden + neue Tests für `triggers`, `braindump`, `interactive_cards`, `task_chains`, `dry_run`, `task_snapshots`, `knowledge`, `gallery`, `private_guest_chats`, `secrets_store` sowie `test_i18n.py` und `test_englisch.py`).
2. **App-Prüfungen:**
   - `xcodegen generate` in `App/`
   - `App/scripts/strings.py check` (DE/EN vollständig)
   - `App/scripts/check-fonts.sh` (Dynamic Type)
   - `xcodebuild` für `AISBot` (macOS & iOS Simulator), `ScoopsConnect` und `WatchLogicTests`.
3. **Dokumentation & PR:**
   - `docs/plan-1.5.md`, `docs/neu-in-1.5.md`, `docs/docker.md`, `docs/API.md` aktualisieren.
   - Saubere Commits auf `feat/v1.5`, Push nach `origin`, Pull Request erstellen und verlinken.
