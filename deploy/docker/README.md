# Dev docker-compose for RideReserve

**Date**: 2026-06-01
**Status**: Scaffold phase; no services consume this yet.
**Stack**: Postgres 16 + PostGIS 3.4 + pgvector 0.7, Redis 7, ClickHouse 24, MinIO, Jaeger.
**Removed** (per user 2026-06-01): MailHog, Adminer.

## Usage

```bash
# One-time
cp .env.example .env       # fill in any secrets
docker compose -f deploy/docker/docker-compose.dev.yml up -d
docker compose -f deploy/docker/docker-compose.dev.yml logs -f

# Tear down (keeps volumes)
docker compose -f deploy/docker/docker-compose.dev.yml down

# Tear down (deletes volumes — destroys all data)
docker compose -f deploy/docker/docker-compose.dev.yml down -v
```

Services are bound to `127.0.0.1` only — never exposed to the LAN. Override via `docker-compose.override.yml` for shared-dev environments.

## Service map

| Service        | Port (host) | Container            | Purpose                                                    | Workspace crate / usage                    |
| -------------- | ----------- | -------------------- | ---------------------------------------------------------- | ------------------------------------------- |
| postgres       | 5432        | ridereserve-postgres | Primary store (PostGIS + pgvector)                         | `fx-pg` (connect string: `postgres://ridereserve:ridereserve@127.0.0.1:5432/ridereserve`) |
| redis          | 6379        | ridereserve-redis    | Cache + ephemeral state                                    | `fx-redis` (URL: `redis://127.0.0.1:6379/0`) |
| clickhouse     | 8123 (HTTP) / 9000 (native) | ridereserve-clickhouse | Trip-event analytics                                       | (custom client; see ADR-0004)               |
| minio          | 9000 (API) / 9001 (console) | ridereserve-minio | Object storage (proof-of-delivery, avatars)                | `fx-http` (S3-compatible client)            |
| minio-init     | —           | (one-shot)           | Creates the `ridereserve-media` bucket + access keys       | n/a                                         |
| jaeger         | 16686 (UI) / 4317 (OTLP gRPC) / 4318 (OTLP HTTP) | ridereserve-jaeger | OTel trace sink (dev only)                | `opentelemetry` + `tracing-opentelemetry`    |

## Notes

- **Postgres** uses the `postgis/postgis:16-3.4` image. pgvector is installed by an init script mounted at `/docker-entrypoint-initdb.d/`. The init script is idempotent.
- **ClickHouse** is configured with a single-node setup (no replicas). Default user `default`, no password (dev only — do not expose to LAN). For dev, the `trip_events` and `driver_locations` schemas are created by an init script in `/docker-entrypoint-initdb.d/`.
- **MinIO** uses `minioadmin` / `minioadmin` for the root account (dev only). The `minio-init` container creates a service account `ridereserve` with read-write access to the `ridereserve-media` bucket.
- **Jaeger** runs in `all-in-one` mode with in-memory storage. Suitable for dev only. For staging, use the Jaeger operator with Elasticsearch or Cassandra.
- **OTel** is configured to send traces to `http://jaeger:4318/v1/traces` (HTTP OTLP). Rust services use `tracing` + `tracing-opentelemetry` with the OTLP HTTP exporter.
- **No external network access required** for any service to start. Once a service needs to call out (Mapbox, Stripe, FCM, Twilio, Clerk), it does so at runtime via the host's network stack.

## What's NOT here

- **No MailHog** — outbound email in dev uses a logged-only transport (writes to stdout; a real SMTP backend is wired in Phase 2).
- **No Adminer** — DB access in dev uses `psql`, `redis-cli`, and the ClickHouse HTTP API directly. If a GUI is needed, run `psql -h 127.0.0.1 -U ridereserve ridereserve` and use a local GUI client.
- **No NATS / Kafka** — ADR-0003 dropped the broker for v1.
- **No Elasticsearch** — Jaeger uses in-memory storage.
- **No Consul / etcd** — service discovery is via `falcon-mesh-agent` in k8s; not needed locally.
