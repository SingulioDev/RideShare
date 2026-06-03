# RideReserve

Scheduled transportation platform for iOS and Android — three services in one app:
**Reserve** (scheduled private rides), **Deliver** (courier delivery), **Commute** (recurring carpool matching).

> **Status**: Scaffold phase (2026-06-01). No source code yet. See `docs/adr/` and `docs/plan/`.

## One-sentence pitch

RideReserve lets people **schedule** rides, **send** local deliveries, and **find** trusted drivers or carpool partners heading the same direction.

## Documentation map

| Path                                      | What                                                                                          |
| ----------------------------------------- | --------------------------------------------------------------------------------------------- |
| `docs/superpowers/specs/2026-05-29-ridereserve-design.md` | Original design doc (product, pricing, market, roadmap, full SQL schema, matching algorithm)  |
| `docs/adr/0001-tech-stack-reconciliation.md`             | Why Rust + Lua + Zig + C/C++ + FalconJS instead of the design doc's Go + Elixir + RN          |
| `docs/adr/0002-monorepo-layout.md`                       | Top-level repo layout (services/, crates/, policies/, apps/, deploy/)                         |
| `docs/adr/0003-service-architecture.md`                  | REST north-south on `falcon-http` (8080), gRPC east-west on `falcon-grpc` (9090, mTLS), in-process events, Rust WebSocket for realtime |
| `docs/adr/0004-data-layer.md`                            | Postgres + PostGIS + pgvector (truth), Redis (cache, hot-reload), ClickHouse (analytics), MinIO (media), Jaeger (OTel) |
| `docs/plan/phased-build.md`                              | 4 phases, shippable vertical slices, team shape, go-live gates                                |
| `docs/plan/risk-register.md`                             | 16 risks scored P×I, mitigations, 15 open questions                                          |
| `deploy/docker/docker-compose.dev.yml`                   | Postgres+PostGIS+pgvector, Redis, ClickHouse, MinIO, Jaeger — all on 127.0.0.1                 |
| `docs/diagrams/ridereserve-system-architecture.mmd`      | System architecture (Mermaid)                                                                  |
| `docs/diagrams/ridereserve-deployment.mmd`               | Deployment topology (Mermaid)                                                                 |
| `docs/diagrams/ridereserve-carpool-matching.mmd`         | Carpool matching sequence (Mermaid)                                                          |

## Stack at a glance

| Layer            | Choice                                                                       |
| ---------------- | ---------------------------------------------------------------------------- |
| Service runtime  | **Rust** (edition 2024, 1.95) — primary, all backend services                 |
| HTTP server      | **`falcon-http`** on `:8080` (REST north-south)                              |
| RPC              | **`falcon-grpc`** on `:9090` (mTLS east-west), `fx-grpc` for clients         |
| Service discovery| `falcon-mesh-agent` + `falcon-mesh-client::grpc_target(service_name)`        |
| Postgres driver  | **`fx-pg`**                                                                   |
| Redis client     | **`fx-redis`**                                                                |
| WebSocket        | **`fx-websocket`** (Rust realtime tier — replaces Elixir/Phoenix)            |
| Auth             | **Clerk** (JWT via `fx-jwt`)                                                  |
| Payments         | **Stripe Connect** (Express for drivers)                                      |
| Maps             | **Mapbox Directions API** (OSRM self-host deferred to Phase 3)                |
| Push             | **Firebase Cloud Messaging**                                                  |
| SMS              | **Twilio** (via `fx-twilio`)                                                  |
| Dynamic policy   | **Lua** via `fx-lua` — matching weights, surge rules, geofences              |
| Hot-path kernels | **Zig** (optional, FFI; not used in Phase 1)                                  |
| Mobile + web     | **TypeScript + FalconJS signals** (`/opt/dev/falcon/packages/falcon-signals`) |
| Container        | **Docker** (per-service images) + **Kubernetes** + **Istio** (no sidecars in v1) |
| Tracing          | **OpenTelemetry** → Jaeger (dev) → prod backend TBD                           |
| DB migrations    | `golang-migrate` (single binary, no Go service in stack)                      |

## Quick start (dev environment)

```bash
# 1. Bring up the data layer
docker compose -f deploy/docker/docker-compose.dev.yml up -d

# 2. Verify
docker compose -f deploy/docker/docker-compose.dev.yml ps
curl http://127.0.0.1:16686/        # Jaeger UI
psql -h 127.0.0.1 -U ridereserve -d ridereserve -c "SELECT postgis_version(), extversion FROM pg_extension WHERE extname = 'vector';"
redis-cli -h 127.0.0.1 ping
curl http://127.0.0.1:8123/ping     # ClickHouse

# 3. (Future) Build the Rust workspace
cargo build --workspace
cargo test --workspace

# 4. (Future) Build the TS surface
bun install
bun run --filter='*' test
```

## How this fits in the workspace

RideReserve lives at `/opt/dev/ideal/` alongside the Singulio projects. The repo depends on its siblings via path-based Cargo references:

- `../crates/*` → the `fx-*` foundation crate registry
- `../falcon/*` → the `falcon-*` edge and control-plane crates
- `../falcon/packages/falcon-signals` → the FalconJS reactive primitive

If you clone `ideal/` without its siblings, the build will fail. `scripts/bootstrap.sh` (TODO in Phase 1) will verify the siblings are present and refuse to build otherwise.

## Status snapshot

- ✅ ADRs: 4/4 (stack, monorepo, services, data)
- ✅ Phased plan: 4 phases, shippable slices
- ✅ Risk register: 16 risks, 15 open questions
- ✅ Dev docker-compose: 5 services (Postgres+PostGIS+pgvector, Redis, ClickHouse, MinIO, Jaeger)
- ⏳ Schema migrations: not written (Phase 1)
- ⏳ Rust services: not started (Phase 1)
- ⏳ Mobile/web app: not started (Phase 1)
- ⏳ k8s manifests: not started (Phase 1)
- ⏳ ADR-0005 (mobile shell decision): deferred to Phase 1 week 2

## Contributing

This project follows the workspace conventions:

- `/opt/dev/CLAUDE.md` — workspace-wide rules (zero-external-crate, REST/gRPC split, SSG+islands, etc.)
- `/opt/dev/varxius/CLAUDE.md` index — for k8s and tenant patterns
- `/opt/dev/falcon/CLAUDE.md` index — for Rust crate layout and HTTP/gRPC server patterns
- `/opt/dev/.claude/indices/` — codebase indices for all workspace projects

When adding a new external dependency, **first check `/opt/dev/crates/CRATES.md`** for an existing `fx-*` replacement.
