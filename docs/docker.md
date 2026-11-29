# AIS Scoops Server unter Linux & Docker (v1.5)

Ab Version 1.5 läuft **AIS Scoops Server** neben macOS auch per Docker auf jedem Linux-VPS, NAS oder Mini-PC.
Mit dem optionalen **Linux-Desktop** bedienen die Scoops dort auch einen Bildschirm (Computer Use): Browser,
Dateien, LibreOffice und Linux-Programme. Ein Mac ist nur noch nötig für Mac-Programme und Apple-Dienste
(Kalender, Erinnerungen, Notizen, Home, iMessage); den bindest du bei Bedarf zusätzlich über **Scoops Connect** an.

| | Docker (Linux) | Mac |
|---|---|---|
| Chats, Aufgaben mit Shell, Abläufe, Auslöser, Wissensbasis, Composio/MCP, Push | ✓ | ✓ |
| KI-Abo (Claude Pro/Max über Claude Code, ChatGPT Plus/Pro über Codex) | ✓ (`scoops abo-login`) | ✓ |
| Computer Use | ✓ Linux-Desktop (Profil `desktop`) | ✓ Mac |
| Mac-Programme, Apple-Dienste | über einen Mac mit Scoops Connect | ✓ |

## VPS einrichten (Beispiel Ubuntu/Debian)

Größe: ohne Desktop reichen 2 GB RAM, mit Desktop 4 GB RAM, 2 vCPUs und 30 GB Platte.

```bash
curl -fsSL https://get.docker.com | sh          # Docker und Compose-Plugin
git clone https://github.com/SPRTCS/scoops.git && cd scoops/Server

# Mit Linux-Desktop für Computer Use (ohne diese Datei startet nur der Server):
cat > .env <<'EOF'
COMPOSE_PROFILES=desktop
AISBOT_DESKTOP_URL=http://desktop:8000
VNC_PASSWORD=ein-eigenes-passwort
EOF

docker compose up -d --build
```

Der Server startet auf Port `8787` und ist standardmäßig **nur auf dem Docker-Rechner selbst** erreichbar
(`127.0.0.1:8787`). Für die App von unterwegs nimm Tailscale (`tailscale serve 8787`) oder einen HTTPS-Reverse-Proxy
(Caddy, Traefik, Nginx); `ports` in `docker-compose.yml` nur bewusst öffnen. Alle Daten (SQLite-Datenbank, Dateien,
Wissensbasis, Backups, `config.json`, Geheimnis-Speicher, Abo-Logins) liegen im Volume `scoops-data` unter `/data`
und überstehen Updates des Images.

Update: `git pull && docker compose up -d --build`.

## Mit der App koppeln

```bash
docker compose exec ais-scoops scoops cloud-link
```

Den angezeigten 8-stelligen Kopplungscode in der App unter **Deine Server → Server hinzufügen** eingeben.

## KI-Abo statt API-Schlüssel

Die Scoops können über dein **Claude-Abo** (Pro/Max) oder **ChatGPT-Abo** (Plus/Pro) arbeiten (docs/abos.md).
Angemeldet wird wie auf dem Mac nur im offiziellen Programm; der Server sieht keine Zugangsdaten. Da der Server
keinen Bildschirm hat, meldest du dich einmal im Terminal an:

```bash
docker compose exec -it ais-scoops scoops abo-login claude     # Claude Code
docker compose exec -it ais-scoops scoops abo-login chatgpt    # Codex
docker compose exec ais-scoops scoops abo-status
```

- **Claude:** Das Programm zeigt einen Link. Öffne ihn auf einem beliebigen Gerät (Handy, Laptop), melde dich mit
  deinem Claude-Konto an und füge den angezeigten Code im Terminal ein.
- **ChatGPT:** Codex meldet sich mit Gerätecode an (`codex login --device-auth`): Link öffnen, Code eingeben. Lehnt
  OpenAI das ab, erlaube in ChatGPT unter *Einstellungen → Sicherheit* die Gerätecode-Anmeldung für Codex.

Die Logins liegen im Volume (`/data/home/.claude`, `/data/data/abo/codex`) und gelten danach automatisch
(Abrechnung „Abo, bei Limit API“; in der App unter *Einstellungen → KI-Abos* änderbar). Tippst du in der App auf
**Anmelden**, zeigt sie dir genau diesen Befehl, statt auf dem Server ein Terminal zu öffnen.

## Computer Use mit dem Linux-Desktop

Mit dem Profil `desktop` startet ein zweiter Container (`ais-scoops-desktop`): ein Xfce-Desktop auf einem virtuellen
Bildschirm (1440×900) mit Chromium, Dateimanager, Terminal, Texteditor und LibreOffice. Er ist der eingebaute
Rechner der Scoops („Linux-Desktop“ in der App), genau wie die macOS-VM der persönlichen Edition:

- Die Scoops bedienen ihn über den Cua-Computer-Server (Port 8000, **nur im Docker-Netz** erreichbar, ohne
  Anmeldung, darum nie veröffentlichen) mit Bildschirmfotos, Maus und Tastatur, und über das Werkzeug `terminal`.
- **Zuschauen und selbst eingreifen** im Browser: `http://127.0.0.1:6080/vnc.html` auf dem Server, vom eigenen
  Rechner per SSH-Tunnel `ssh -L 6080:127.0.0.1:6080 nutzer@vps` und dann `http://localhost:6080/vnc.html`.
  Mit `VNC_PASSWORD` fragt noVNC nach einem Passwort.
- Logins im Browser, Downloads und Dateien bleiben im Volume `desktop-home` erhalten.
- Kürzel wie unter Windows/Linux (Strg statt Command); die Scoops wissen das aus ihren Arbeitsregeln.
- Kleiner ohne LibreOffice: in `docker-compose.yml` `WITH_OFFICE: "0"`.
- Der Desktop ist vom Server getrennt: Ein Scoop am Desktop kommt nicht an die Daten oder Schlüssel des Servers.
- Zusätzlich gekoppelte Macs (Scoops Connect) erscheinen daneben; welcher Rechner Standard ist, stellst du in der
  App ein.

## Sicherheit der Aufgaben (Sandbox)

Auf dem Mac laufen Shell-Befehle der Scoops in `sandbox-exec`. Unter Linux nutzen Claude Code und Codex dafür
eigentlich bubblewrap, das in einem normalen Docker-Container keine User-Namespaces anlegen darf. Der Server erkennt
das beim Start (`Linux-Sandbox: …` im Log) und nimmt dann **Landlock** (Kernel ab 5.13, ohne Sonderrechte,
`Server/src/aisbot/landlock.py`) mit denselben Regeln:

- Schreiben nur im Arbeitsordner bzw. Bereich der Aufgabe, in `/tmp` und `/dev`, Netz erlaubt.
- Nie lesbar: Geheimnis-Speicher (`secrets.enc`, `.secret-key`, `.secret-salt`), Datenbank, `config.json`, Backups,
  Abo-Logins (`~/.claude`, `/data/data/abo`) und andere Server-Daten.
- Keine Signale an Prozesse außerhalb der Sandbox (Landlock-ABI 6, Kernel ab 6.12).
- Claude Code: jeder Bash-Befehl über `CLAUDE_CODE_SHELL_PREFIX` durch die Landlock-Hülle. Codex: der ganze
  Codex-Prozess in der Hülle (schreiben zusätzlich im eigenen `CODEX_HOME`); Codex’ eigene Sandbox braucht unter
  Linux immer bubblewrap und ist darin aus.
- Fehlt Landlock (sehr alte Kernel), verweigert der Server Shell-Befehle, statt sie ungeschützt auszuführen.
- Erlaubt der Host User-Namespaces (eigenes Seccomp-Profil), bleibt es bei der Sandbox von Claude Code (bubblewrap).

## Geheimnisse unter Linux (`secrets_store.py`)

Ohne macOS-Schlüsselbund nutzt der Server `AISBOT_SECRETS_BACKEND=file`:

- Alle Schlüssel und Tokens liegen AES-verschlüsselt (Fernet) in `/data/secrets.enc` (`chmod 0600`).
- Der Schlüssel kommt aus `AISBOT_SECRET_KEY` oder wird beim ersten Start in `/data/.secret-key` (`chmod 0600`)
  erzeugt. Ist `AISBOT_SECRET_KEY` eine Passphrase, leitet der Server den Schlüssel mit scrypt und einem zufälligen
  Salz (`/data/.secret-salt`) ab; Dateien älterer Versionen werden beim ersten Lesen neu verschlüsselt.
- Alternativ `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` und `COMPOSIO_API_KEY` als Umgebungsvariablen.

## Kommandozeile im Container

`scoops` ist die Kommandozeile des Servers (`python -m aisbot`): `scoops cloud-link`, `scoops abo-login …`,
`scoops abo-status`, `scoops pair`. Selbsttest nach Änderungen am Image (ohne Modellaufrufe, ohne Zugangsdaten):

```bash
docker cp tests/docker_selftest.py ais-scoops-server:/tmp/selftest.py
docker compose exec ais-scoops python /tmp/selftest.py --desktop
```
