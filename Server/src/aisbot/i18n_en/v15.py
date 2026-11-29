"""Englische Texte für Server-Funktionen ab v1.5 (Auslöser, Braindump, Karten, Ketten, Probelauf, Diffs, Wissen, Galerie)."""

TEXTS = {
    # Auslöser (triggers.py)
    "Auslöser-Art: webhook oder folder.": "Trigger kind: webhook or folder.",
    "Ereignis-Regeln (Kalender/Mail) gibt es noch nicht. Nimm einen Webhook oder einen Ordner.":
        "Event rules (calendar/mail) aren't available yet. Use a webhook or a folder.",
    "Auslöser: {title} – Aufgabe wartet unter „Offen“ auf deinen Start":
        "Trigger: {title} – task is waiting under “Open” for you to start it",
    "Auslöser „{title}“: Tageslimit von {limit} Läufen erreicht. Weitere Ereignisse heute werden ignoriert; morgen geht "
    "es weiter (Limit in den Einstellungen des Auslösers).":
        "Trigger “{title}”: daily limit of {limit} runs reached. Further events today are ignored; it continues "
        "tomorrow (limit in the trigger's settings).",
    "Angefragt in einem Auslöser-Lauf (Daten von außen).": "Requested in a trigger run (external data).",
    # Wissensbasis: Webseiten laden (knowledge.py)
    "Zu viele Weiterleitungen.": "Too many redirects.",
    "Diese Adresse zeigt ins lokale Netz und ist für die Wissensbasis gesperrt.":
        "This address points to the local network and is blocked for the knowledge base.",
    "Adresse nicht gefunden": "Address not found",
    "Webseite ist zu groß (höchstens 5 MB).": "Web page is too large (at most 5 MB).",
    "Titel und Auftrag sind erforderlich.": "Title and prompt are required.",
    "Höchstens {max} Auslöser pro Scoop.": "At most {max} triggers per Scoop.",
    "Auslöser nicht gefunden": "Trigger not found",
    "Bitte einen Ordnerpfad angeben.": "Please enter a folder path.",
    "Ungültiger Ordnerpfad.": "Invalid folder path.",
    "Auslöser: {title}": "Trigger: {title}",
    "Auslöser ist pausiert.": "Trigger is paused.",
    "Ungültiges Webhook-Geheimnis": "Invalid webhook secret",
    "Zu viele Webhook-Aufrufe. Bitte kurz warten.": "Too many webhook requests. Please wait a moment.",
    "Webhook-Daten sind zu groß (höchstens 16 KB).": "Webhook payload is too large (max 16 KB).",
    "Ungültige Content-Length": "Invalid Content-Length",
    "Diese Karte gehört zum privaten Chat eines Gasts.": "This card belongs to a guest's private chat.",
    "Der Aufgabenmodus ist für den Folge-Scoop nicht freigeschaltet.": "Task mode is not enabled for the follow-up Scoop.",
    "Legt einen Auslöser an": "Creating a trigger",
    "Prüft die Auslöser": "Checking triggers",
    # Braindump (braindump.py)
    "{n} Vorschläge aus deinem Braindump erkannt.": "{n} suggestions extracted from your braindump.",
    "Der Braindump ist leer.": "The braindump is empty.",
    "Lege zuerst mindestens einen Scoop an.": "Create at least one Scoop first.",
    "Keine Aktionen ausgewählt.": "No actions selected.",
    "Kein Scoop vorhanden.": "No Scoop available.",
    # Interaktive Karten (interactive_cards.py)
    "Kartentyp: choice, checklist oder slots.": "Card type: choice, checklist, or slots.",
    "Mindestens ein Eintrag nötig.": "At least one item is required.",
    "Auswahl": "Choice",
    "Diese Nachricht ist keine interaktive Karte.": "This message is not an interactive card.",
    "Bitte mindestens eine Option wählen.": "Please choose at least one option.",
    "Ausgewählt für „{title}“: {selection}": "Selected for “{title}”: {selection}",
    "Erstellt eine interaktive Karte": "Creating an interactive card",
    # Aufgaben-Ketten (tasks.py)
    "Folge-Scoop nicht gefunden": "Follow-up Scoop not found",
    "Folge: {title}": "Follow-up: {title}",
    # Probelauf (dry_run.py)
    "Probelauf": "Dry run",
    "Probelauf: {title}": "Dry run: {title}",
    "Probelauf gestartet: {title}": "Dry run started: {title}",
    # Datei-Diffs & Rückgängig (task_snapshots.py)
    "Für diese Aufgabe liegt kein Ausgangsstand vor.": "No baseline snapshot exists for this task.",
    "Bitte die laufende Aufgabe zuerst anhalten.": "Please stop the running task first.",
    # Wissensbasis (knowledge.py)
    "Titel und Inhalt sind erforderlich.": "Title and content are required.",
    "Datei ist zu groß (höchstens 10 MB).": "File is too large (max 10 MB).",
    "Aus dieser Datei konnte kein Text gelesen werden.": "No readable text could be extracted from this file.",
    "Bitte eine gültige Webadresse (http:// oder https://) eingeben.": "Please enter a valid web address (http:// or https://).",
    "Webseite konnte nicht geladen werden: {error}": "Could not load webpage: {error}",
    "Die Webseite enthält keinen lesbaren Text.": "The webpage contains no readable text.",
    "Dokument nicht gefunden": "Document not found",
    "Quelldatei fehlt": "Source file missing",
    "Höchstens {max} Dokumente pro Scoop.": "At most {max} documents per Scoop.",
    "Schlägt in der Wissensbasis nach": "Searching knowledge base",
    # Vorlagen-Galerie (gallery.py)
    "Alltag": "Everyday",
    "Arbeit": "Work",
    "Finanzen": "Finance",
    "Kreativ": "Creative",
    "Lernen": "Learning",
    "Termine, Mails und Top-3-Prioritäten jeden Morgen": "Events, emails, and top 3 priorities every morning",
    "Quellenbasierte Analysen mit klarem Vergleich & Fazit": "Source-backed research with clear comparisons and conclusions",
    "Benennt Rechnungen um, prüft Beträge und bereitet Übergaben vor": "Renames invoices, checks amounts, and prepares handoffs",
    "Vorbereitung auf Gespräche und Nachbereitung mit Action Items": "Preps for meetings and turns notes into action items",
    "Schleift Texte, Mails und Posts klar, knapp und treffsicher": "Polishes drafts, emails, and posts into crisp writing",
    "Erklärt komplexe Themen verständlich und fragt aktiv ab": "Explains complex topics clearly and quizzes you actively",
    "Prüft Architektur, Sicherheit und Edge Cases im Code": "Reviews code for architecture, security, and edge cases",
    # Linux/Docker: Abo-Anmeldung im Terminal des Servers (abos.py, docs/docker.md)
    "Dieser Server läuft ohne Mac-Oberfläche. Melde dich in einem Terminal auf dem Server an: {command} – das Programm zeigt einen Link, den du auf einem beliebigen Gerät öffnest.":
        "This server runs without a Mac desktop. Sign in from a terminal on the server: {command} – the program shows a link you can open on any device.",
    "Mit einem KI-Abo anmelden (Claude oder ChatGPT)": "Sign in with an AI subscription (Claude or ChatGPT)",
    "ChatGPT: Rückruf an localhost:1455 statt Gerätecode (nur mit Browser auf diesem Rechner oder per SSH-Portweiterleitung)":
        "ChatGPT: use the localhost:1455 callback instead of a device code (only with a browser on this machine or via SSH port forwarding)",
    "Claude: Öffne den Link unten auf einem beliebigen Gerät, melde dich mit deinem Claude-Abo an und füge den angezeigten Code hier ein.":
        "Claude: Open the link below on any device, sign in with your Claude subscription, and paste the code shown here.",
    "ChatGPT: Öffne den Link unten auf einem beliebigen Gerät und gib dort den Code ein. Falls OpenAI den Gerätecode ablehnt: in ChatGPT unter Einstellungen → Sicherheit die Gerätecode-Anmeldung für Codex erlauben.":
        "ChatGPT: Open the link below on any device and enter the code there. If OpenAI rejects the device code, allow device code sign-in for Codex in ChatGPT under Settings → Security.",
    "Programm fehlt": "Program missing",
    "angemeldet mit Abo": "signed in with a subscription",
    "angemeldet, aber ohne Abo": "signed in, but without a subscription",
    "nicht angemeldet": "not signed in",
    "Linux-Desktop": "Linux desktop",
}
