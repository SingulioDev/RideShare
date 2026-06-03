# ADR-0004: Data Layer — Postgres+PostGIS+pgvector, Redis, ClickHouse, In-Process Events

| Field       | Value                                                |
| ----------- | ---------------------------------------------------- |
| Status      | Accepted                                             |
| Date        | 2026-06-01                                           |
| Related     | ADR-0001 (stack), ADR-0002 (monorepo), ADR-0003 (services) |

## Context

The design doc's data layer is **PostgreSQL + PostGIS** (spatial) + **Redis** (real-time driver locations, session state) + **NATS JetStream** (event streaming). The replaced transport is in-process pub/sub (ADR-0003). The data stores themselves remain — with two additions per user (2026-06-01):

1. **pgvector** — for embedding-based similarity search (commute profile embeddings, fraud-signal similarity, semantic search over pickup/dropoff history)
2. **ClickHouse** — for trip-event analytics (rides, deliveries, location breadcrumbs, ratings, fare adjustments) at column-store scale

We are not adding MailHog or Adminer (removed per user direction 2026-06-01). The dev `docker-compose` provides Postgres+PostGIS+pgvector, Redis, ClickHouse, MinIO (media), and Jaeger (OTel).

## Decision

### Data stores

| Store       | Image / source                | Purpose                                                                 | Workspace crate |
| ----------- | ----------------------------- | ----------------------------------------------------------------------- | --------------- |
| PostgreSQL 16 + PostGIS 3.4 + pgvector 0.7 | `postgis/postgis:16-3.4` with `pgvector` installed via init script | Authoritative store: users, driver profiles, commute profiles, bookings, carpool groups, ratings, outbox | `fx-pg` |
| Redis 7     | `redis:7-alpine`              | Driver-location cache, session state, rate-limit counters, Lua policy hot-reload channel | `fx-redis` |
| ClickHouse 24.x | `clickhouse/clickhouse-server:24-alpine` | Trip-event analytics, location breadcrumbs, fare adjustments, ratings over time | none (use `clickhouse-rs` style HTTP API or vendor a thin client into `crates/clickhouse`) |
| MinIO (dev only) | `minio/minio:latest`     | Object storage for proof-of-delivery photos, signatures, avatar uploads | `fx-http` (S3 client) or `s3` crate |
| Jaeger (dev only) | `jaegertracing/all-in-one:latest` | OTel trace sink (replace with prod backend later) | `opentelemetry` + `tracing-opentelemetry` |

### Schema — Postgres (extends design doc with embeddings + outbox)

We reuse the design-doc tables (`users`, `driver_profiles`, `commute_profiles`, `bookings`, `carpool_groups`, `carpool_group_members`) unchanged. We add:

```sql
-- Embedding for commute profile (used by matching semantic-similarity layer)
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE commute_embeddings (
    commute_profile_id UUID PRIMARY KEY REFERENCES commute_profiles(id),
    embedding vector(768) NOT NULL,  -- matches our embedding model dimension
    model_version TEXT NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX commute_embeddings_ivf ON commute_embeddings USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);

-- Outbox for guaranteed event delivery (see ADR-0003)
CREATE TABLE event_outbox (
    id UUID PRIMARY KEY,
    topic TEXT NOT NULL,
    payload JSONB NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    published_at TIMESTAMPTZ,
    attempts INT DEFAULT 0,
    last_error TEXT
);
CREATE INDEX event_outbox_pending ON event_outbox (created_at) WHERE published_at IS NULL;

-- Trip-event log (also written to ClickHouse; this is the durable truth)
CREATE TABLE trip_events (
    id UUID PRIMARY KEY,
    booking_id UUID REFERENCES bookings(id),
    event_type TEXT NOT NULL,  -- 'started', 'pickup_arrived', 'picked_up', 'dropped_off', 'cancelled', 'rated'
    actor_id UUID REFERENCES users(id),
    payload JSONB,
    created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX trip_events_booking ON trip_events (booking_id, created_at);

-- Idempotency keys (for retry-safe booking creation, payment capture, etc.)
CREATE TABLE idempotency_keys (
    key TEXT PRIMARY KEY,
    request_hash TEXT NOT NULL,
    response JSONB,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX idempotency_keys_expires ON idempotency_keys (expires_at);
```

### Schema — ClickHouse

```sql
-- Trip events (denormalized for analytics; this is the read path)
CREATE TABLE trip_events_ch (
    event_id UUID,
    booking_id UUID,
    rider_id UUID,
    driver_id UUID,
    service_type LowCardinality(String),  -- 'reserve' | 'deliver' | 'carpool'
    event_type LowCardinality(String),
    event_ts DateTime64(3),
    pickup_lat Float64,
    pickup_lng Float64,
    dropoff_lat Float64,
    dropoff_lng Float64,
    fare_cents Int32,
    platform_fee_cents Int32,
    duration_seconds Int32,
    distance_meters Int32,
    rating Nullable(UInt8),
    payload String  -- JSON-as-string for forward-compat
) ENGINE = MergeTree
PARTITION BY toYYYYMM(event_ts)
ORDER BY (service_type, event_ts, booking_id)
TTL event_ts + INTERVAL 2 YEAR;

-- Driver location breadcrumbs (for replay, ETA model training, anomaly detection)
CREATE TABLE driver_locations_ch (
    driver_id UUID,
    booking_id Nullable(UUID),
    ts DateTime64(3),
    lat Float64,
    lng Float64,
    speed_mps Float32,
    heading_deg Float32
) ENGINE = MergeTree
PARTITION BY toYYYYMM(ts)
ORDER BY (driver_id, ts)
TTL ts + INTERVAL 90 DAY;
```

We write to **both** Postgres (durable truth, transactional with the booking) and ClickHouse (denormalized analytics, eventual). A background worker in `services/notification` (or a new `services/analytics` if volume justifies) tails the Postgres `trip_events` table and bulk-inserts to ClickHouse. This gives us:

- Strong consistency for the booking itself (Postgres is the system of record)
- Cheap column-store scans for analytics (ClickHouse)
- Zero coupling between the booking write path and the analytics pipeline

### Schema — Redis usage

| Key pattern                          | Purpose                          | TTL                |
| ------------------------------------ | -------------------------------- | ------------------ |
| `driver:loc:{driver_id}`             | Last known location (lat,lng,ts)  | 60s (refreshed by client heartbeat) |
| `driver:status:{driver_id}`          | `available` / `on_trip` / `offline` | 5min (heartbeat)  |
| `session:{session_id}`               | Auth session metadata            | 30min sliding      |
| `ratelimit:{user_id}:{bucket}`       | Token-bucket rate limit          | 1h                 |
| `policy:lua:matching_weights`        | Hot-reload channel for Lua       | none (overwritten) |
| `policy:lua:geofences`              | Hot-reload channel for Lua       | none (overwritten) |
| `presence:driver:{driver_id}`        | Realtime tier presence           | 30s sliding        |
| `idempotency:{key}`                  | Idempotency dedup                 | 24h                |

### Embedding model

- We will use a 768-dim embedding model — default candidate is `nomic-embed-text` (already in the workspace per `/opt/dev/CLAUDE.md` "Nova LLM Infrastructure" section: "Ollama local embeddings: `nomic-embed-text` model, 768 dimensions, API at `http://localhost:11434/api/embed`").
- Embeddings are generated by the `matching` service on commute-profile creation, stored in `commute_embeddings`, and used as a **secondary** signal in carpool matching (after the primary route-overlap / pickup-distance scoring).
- The matching algorithm (design doc §Matching Algorithm) stays the primary signal; embeddings are a fallback when route overlap is ambiguous (e.g., suburban-to-downtown routes that all parallel a highway).

### Migration tool

- **`golang-migrate`** as a single binary downloaded in `scripts/bootstrap.sh`. No Go service in the stack — it's just a CLI.
- Migrations live in `migrations/postgres/` (one folder) and `migrations/clickhouse/` (separate). Both `up` and `down` SQL files committed.
- Naming: `NNNN_description.up.sql` / `NNNN_description.down.sql` (e.g., `0015_create_commute_embeddings.up.sql`).

### Backup and retention

- **Postgres**: `wal-g` to S3-compatible storage (MinIO in dev). Base backup nightly, WAL archive continuous. PITR window 7 days.
- **ClickHouse**: `BACKUP ... TO S3` nightly. Retention 2 years per `TTL` clause on `trip_events_ch`; 90 days for `driver_locations_ch`.
- **Redis**: not backed up. Cache + ephemeral state only; loss is acceptable.

## Consequences

### Positive

- **Postgres+PostGIS+pgvector is one image** (`postgis/postgis:16-3.4` with the `pgvector` extension installed in an init script). Single connection pool, single backup story.
- **ClickHouse from day 1** means we don't have to retrofit analytics later when the design-doc "Year 2: 5,000 daily rides" arrives.
- **Embeddings** unlock semantic-similarity matching and fraud-signal similarity without a second service.
- **Outbox pattern** bridges the in-process event bus to durable delivery without re-engineering.
- **Idempotency keys** are first-class — retry-safe booking creation, payment capture, and webhook handlers.

### Negative

- **Two databases to operate** (Postgres + ClickHouse). Mitigated by: dev docker-compose makes both one-command; k8s StatefulSets for prod.
- **Embedding generation is an extra dependency** on the local Ollama (or hosted equivalent). Mitigated by: an `embedding-service` trait in `crates/embeddings` so we can swap to a different model without touching call sites.
- **pgvector IVFFlat index needs a training pass** after bulk loads. Mitigated by: initial index build at 100 lists, rebuild at 1000+ rows.
- **ClickHouse is not transactional with Postgres**. The dual-write is eventual — the Postgres outbox worker is the single source of truth for replay.

### Neutral

- **No Kafka, no NATS, no RabbitMQ** in v1. The `crates/events::EventBus` trait leaves the door open.
- **No data warehouse** — ClickHouse is the warehouse. If we need a separate OLAP cube later (Looker, Cube.js), ClickHouse is the source.

## Open questions

1. **Embedding refresh cadence**: do we re-embed commute profiles on every update, or batch nightly? Default: on-write (single document, fast).
2. **ClickHouse → Postgres reconciliation**: if ClickHouse has a row but Postgres doesn't (worker crash mid-replay), do we backfill from Postgres or just trust the partition TTL? Default: trust Postgres as truth, ClickHouse as cache. A `num_rows` reconciliation cron confirms.
3. **MinIO in dev vs prod**: dev uses the `minio/minio` image. Prod should use the workspace's existing MinIO setup at `cdn.varxius.com` (per `/opt/dev/CLAUDE.md` workspace notes). Or, if compliance requires, AWS S3.
4. **OSRM self-host vs Mapbox API**: design doc says "Mapbox / OSRM". For Phase 1, we will use **Mapbox Directions API** (pay-per-request) to avoid OSRM ops. At Phase 3, we self-host OSRM with a `tile-server` StatefulSet if unit economics demand it.
5. **PostGIS extension FFI (Zig kernel)**: deferred. The Rust + `fx-pg` + PostGIS SQL path (`ST_DWithin`, `ST_Distance`, `ST_DumpPoints`) covers the design-doc matching algorithm at our scale. We revisit if profiling shows the matching pass is bound by the SQL layer.
