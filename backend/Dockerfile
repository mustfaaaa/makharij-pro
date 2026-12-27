# The backend for any Linux server, Intel/AMD or ARM. Built from the project's own
# folder, because the backend reads the app's Quran text. See deploy/README.md.
FROM python:3.13-slim

WORKDIR /srv/backend
COPY backend/requirements-server.txt .
RUN pip install --no-cache-dir -r requirements-server.txt

COPY frontend/assets/quran/quran_full.json /srv/frontend/assets/quran/quran_full.json
COPY backend/models_cache ./models_cache
COPY backend/app ./app

# Not root. It writes to two places: the recitations it fetches, and the word times it works out.
RUN useradd --uid 10001 --no-create-home api \
    && mkdir -p reference_cache /tmp/numba \
    && chown -R api models_cache reference_cache app/static /tmp/numba
USER api

# ORT_DISABLE_TELEMETRY: onnxruntime reports its use to Microsoft unless told not to.
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 NUMBA_CACHE_DIR=/tmp/numba ORT_DISABLE_TELEMETRY=1

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=10s --start-period=120s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=8)"]

# No access log: app/request_log.py writes its own lines, without addresses.
# One worker: each one loads its own copy of the models (about 1.1 GB).
# The forwarded headers are Caddy's, the only one that can reach this port. Without them
# the links to recordings are made with http://, which Android refuses to open.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--loop", "asyncio", \
     "--no-access-log", "--proxy-headers", "--forwarded-allow-ips", "*"]
