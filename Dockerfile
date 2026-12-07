# Multi-stage reproducible Python 3.11 runtime for Commensys FastAPI core
FROM python:3.15-slim AS builder

ENV PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1

WORKDIR /build
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY backend/requirements.lock ./backend/requirements.lock
RUN pip install --no-cache-dir -r backend/requirements.lock

FROM python:3.15-slim AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPYCACHEPREFIX=/tmp/commencys-pycache \
    PATH="/opt/venv/bin:$PATH"

WORKDIR /app
RUN addgroup --system commencys && adduser --system --ingroup commencys commencys

COPY --from=builder /opt/venv /opt/venv
COPY backend ./backend
COPY dummy/backend ./dummy/backend
COPY dummy/__init__.py ./dummy/__init__.py
COPY config ./config
COPY web ./web
COPY tokens.json ./tokens.json
COPY pytest.ini ./pytest.ini

RUN mkdir -p /app/.local/media /app/.local/audit_archive /tmp/commencys-pycache \
    && chown -R commencys:commencys /app /tmp/commencys-pycache

USER commencys
EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=4 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)" || exit 1

CMD ["uvicorn", "backend.app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
