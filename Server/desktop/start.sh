#!/bin/sh
# Start des Linux-Desktops: virtueller Bildschirm, Xfce, VNC (nur im Container) mit noVNC, Computer-Server.
set -eu
W="${SCREEN_WIDTH:-1440}"; H="${SCREEN_HEIGHT:-900}"
export DISPLAY=:1 XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
mkdir -p "$XDG_RUNTIME_DIR" "$HOME/Downloads" "$HOME/Desktop" "$HOME/Dokumente"
chmod 700 "$XDG_RUNTIME_DIR"
rm -f /tmp/.X1-lock /tmp/.X11-unix/X1

# Beim ersten Start: Bildschirmschoner und Sperre aus, Chromium als Standardbrowser
if [ ! -f "$HOME/.config/scoops-desktop" ]; then
  mkdir -p "$HOME/.config/xfce4/xfconf/xfce-perchannel-xml"
  cp -n /etc/xdg/scoops/*.xml "$HOME/.config/xfce4/xfconf/xfce-perchannel-xml/" 2>/dev/null || true
  xdg-settings set default-web-browser chromium.desktop 2>/dev/null || true
  touch "$HOME/.config/scoops-desktop"
fi

Xvfb :1 -screen 0 "${W}x${H}x24" -nolisten tcp -dpi 96 &
for _ in $(seq 100); do xdpyinfo >/dev/null 2>&1 && break; sleep 0.1; done
xset s off -dpms 2>/dev/null || true

dbus-launch --exit-with-session startxfce4 >/tmp/xfce.log 2>&1 &

# Zuschauen: VNC nur auf localhost im Container, nach außen nur über noVNC (Port 6080, in docker-compose.yml nur
# auf 127.0.0.1 des Servers). Mit VNC_PASSWORD verlangt noVNC ein Passwort.
if [ -n "${VNC_PASSWORD:-}" ]; then
  mkdir -p "$HOME/.vnc" && x11vnc -storepasswd "$VNC_PASSWORD" "$HOME/.vnc/passwd" >/dev/null 2>&1
  VNCAUTH="-rfbauth $HOME/.vnc/passwd"
else
  VNCAUTH="-nopw"
fi
# shellcheck disable=SC2086
x11vnc -display :1 -localhost -forever -shared -quiet -rfbport 5900 $VNCAUTH >/tmp/x11vnc.log 2>&1 &
websockify --web /usr/share/novnc 6080 127.0.0.1:5900 >/tmp/novnc.log 2>&1 &

exec python -m computer_server --host 0.0.0.0 --port 8000
