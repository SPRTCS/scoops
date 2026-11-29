# AIS Scoops – Linux-Desktop für Computer Use (docs/docker.md)
# Ein Xfce-Desktop mit Chromium, Dateimanager, Terminal und LibreOffice auf einem virtuellen Bildschirm (Xvfb). Die
# Scoops bedienen ihn über den Cua-Computer-Server (Port 8000, nur im Docker-Netz erreichbar), du schaust per noVNC
# im Browser zu (Port 6080).
FROM python:3.12-slim-bookworm

ARG WITH_OFFICE=1
ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1 \
    DISPLAY=:1 \
    SCREEN_WIDTH=1440 \
    SCREEN_HEIGHT=900 \
    LANG=de_DE.UTF-8 \
    LC_ALL=de_DE.UTF-8 \
    TZ=Europe/Berlin

RUN apt-get update && apt-get install -y --no-install-recommends \
        xvfb x11-utils x11-xserver-utils xdotool xclip xsel dbus-x11 at-spi2-core \
        xfce4-session xfwm4 xfdesktop4 xfce4-panel xfce4-settings xfconf thunar xfce4-terminal mousepad \
        ristretto tumbler adwaita-icon-theme elementary-xfce-icon-theme \
        x11vnc novnc websockify \
        chromium chromium-l10n xdg-utils \
        fonts-dejavu fonts-liberation fonts-noto-color-emoji fonts-noto-cjk locales tzdata \
        zsh curl ca-certificates unzip zip file procps less git jq tini \
    && if [ "$WITH_OFFICE" = "1" ]; then apt-get install -y --no-install-recommends \
        libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gtk3 libreoffice-l10n-de; fi \
    && sed -i 's/^# *de_DE.UTF-8/de_DE.UTF-8/' /etc/locale.gen && locale-gen \
    && rm -rf /var/lib/apt/lists/*

# Computer-Server (gleiche Version wie in der macOS-VM, Server/vm/setup-computer-server.sh). 0.3.46 übergibt FastAPI
# eine Option, die neuere FastAPI-Versionen nicht kennen; die Zeile wird entfernt. Ohne uvloop: Mit uvloop erben im
# Hintergrund gestartete Programme (z. B. `chromium … &`) die Ausgabe-Sockets, und `terminal` wartet, bis sie enden.
# evdev (über pynput) gibt es für ARM nur als Quellpaket: Compiler und Kernel-Header nur für den Build.
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev linux-libc-dev \
    && pip install --no-cache-dir "cua-computer-server[linux]==0.3.46" \
    && apt-get purge -y --auto-remove gcc libc6-dev linux-libc-dev && rm -rf /var/lib/apt/lists/* \
    && pip uninstall -y uvloop \
    && MAIN="$(python -c 'import importlib.util as u;print(u.find_spec("computer_server").submodule_search_locations[0])')/main.py" \
    && sed -i '/websocket_max_size=WEBSOCKET_MAX_SIZE,/d' "$MAIN"

# Chromium läuft ohne eigene Sandbox: Docker verbietet ihr die nötigen Namespaces, der Container ist die Abschirmung.
RUN printf '%s\n' 'export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --no-sandbox --test-type --disable-dev-shm-usage --password-store=basic --no-first-run --no-default-browser-check"' \
        > /etc/chromium.d/scoops \
    && mkdir -p /etc/chromium/policies/managed \
    && printf '%s\n' '{"TranslateEnabled": false, "DefaultBrowserSettingEnabled": false, "PromotionalTabsEnabled": false,' \
        ' "MetricsReportingEnabled": false, "BackgroundModeEnabled": false, "BrowserSignin": 0}' \
        > /etc/chromium/policies/managed/scoops.json \
    && useradd --create-home --uid 1000 --shell /bin/zsh scoop

COPY start.sh /usr/local/bin/desktop-start
COPY xfce/ /etc/xdg/scoops/
RUN chmod 755 /usr/local/bin/desktop-start

USER scoop
WORKDIR /home/scoop
VOLUME ["/home/scoop"]
EXPOSE 8000 6080

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8000/status >/dev/null || exit 1

ENTRYPOINT ["tini", "--", "desktop-start"]
