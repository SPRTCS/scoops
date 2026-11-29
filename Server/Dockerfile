# AIS Scoops Server – Linux/Docker-Image (docs/docker.md)
FROM python:3.12-slim

# HOME liegt im Volume: Dort speichern Claude Code (~/.claude) und Codex ihre Abo-Logins, damit sie ein neues Image
# überstehen. AISBOT_IN_DOCKER: Der Server zeigt Login-Befehle für `docker compose exec` statt für ein Terminal-Fenster.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    LANG=C.UTF-8 \
    HOME=/data/home \
    PATH=/app/.venv/bin:$PATH \
    AISBOT_IN_DOCKER=1 \
    AISBOT_HOME=/data \
    AISBOT_HOST=0.0.0.0 \
    AISBOT_PORT=8787 \
    AISBOT_EDITION=standard \
    AISBOT_SECRETS_BACKEND=file

WORKDIR /app

# zsh: Shell-Befehle der Scoops (wie auf dem Mac). bubblewrap + socat: Sandbox von Claude Code unter Linux.
# git, ripgrep, jq, unzip, file, procps, less: Werkzeuge, die Scoops in Aufgaben ständig brauchen. tini: sauberer PID 1.
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl ca-certificates zsh bubblewrap socat git ripgrep jq unzip file procps less tini \
    && rm -rf /var/lib/apt/lists/* \
    && pip install --no-cache-dir uv

COPY pyproject.toml uv.lock README.md ./
COPY src ./src

RUN uv sync --frozen --no-dev --no-cache

COPY docker/scoops /usr/local/bin/scoops
COPY docker/entrypoint.sh /usr/local/bin/scoops-entrypoint

RUN useradd --uid 1000 --home-dir /data/home --no-create-home --shell /bin/zsh scoops \
    && mkdir -p /data/home && chown -R scoops:scoops /data /app
USER scoops

VOLUME ["/data"]
EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD curl -fsS http://127.0.0.1:8787/api/setup >/dev/null || exit 1

ENTRYPOINT ["tini", "--", "scoops-entrypoint"]
CMD ["python", "-m", "aisbot.server"]
