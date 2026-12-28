# Web-App (PWA). Die Mac-App baut app/bauen.sh.
FROM python:3.12-slim

RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg

WORKDIR /app
COPY requirements.txt ./
COPY web/requirements.txt web/
RUN pip install --no-cache-dir -r web/requirements.txt

COPY *.py ./
COPY web web

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 HOME=/daten DATEN=/daten
RUN useradd --uid 1000 --home-dir /daten app && mkdir /daten && chown app /daten
USER app
VOLUME /daten
EXPOSE 8000

HEALTHCHECK --interval=60s --timeout=5s --start-period=30s \
  CMD ["python", "-c", "import json,urllib.request as u; assert json.load(u.urlopen('http://127.0.0.1:8000/gesund', timeout=4))['arbeitet']"]

# Hinter einem Reverse Proxy erkennt die App so, dass sie über https läuft
CMD ["uvicorn", "--factory", "web.server:aus_umgebung", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--forwarded-allow-ips", "*"]
