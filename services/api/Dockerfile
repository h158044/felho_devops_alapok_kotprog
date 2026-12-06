FROM python:3.12.7-slim AS build

WORKDIR /src

COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12.7-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

RUN useradd -u 10001 -m app

COPY --from=build /install /usr/local

WORKDIR /app

COPY --chown=10001:10001 services/api/watchdog ./watchdog
COPY --chown=10001:10001 services/api/migrations ./migrations
COPY --chown=10001:10001 services/api/watchdog/alembic.ini ./alembic.ini

USER 10001

EXPOSE 8000

CMD ["uvicorn", "watchdog.api:app", "--host", "0.0.0.0", "--port", "8000"]
