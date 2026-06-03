# ADR-0002: Monorepo Layout

| Field       | Value                                                |
| ----------- | ---------------------------------------------------- |
| Status      | Accepted                                             |
| Date        | 2026-06-01                                           |
| Related     | ADR-0001 (stack), ADR-0003 (services), ADR-0004 (data) |

## Context

RideReserve lives at `/opt/dev/ideal/` inside the Singulio workspace. Two adjacent monorepos already establish patterns:

- `/opt/dev/falcon/` — 27 Rust crates in a Cargo workspace (`falcon-core`, `falcon-http`, `falcon-grpc`, `falcon-pki`, `falcon-mesh-agent`, `falcon-mesh-client`, `falcon-vhost`, `falcon-cluster`, `falcon-orchestrator`, per-DB drivers, CLI)
- `/opt/dev/varxius/` — Elixir umbrella + Bun/TS workspace polyglot monorepo
- `/opt/dev/@singuliodev/` — Bun/npm workspace monorepo, ~40 packages

We want a layout that:

1. Is discoverable for a new agent or engineer (top-level `ls` answers "where does X live?")
2. Aligns with `falcon`'s workspace convention (top-level `Cargo.toml` workspace + per-crate `Cargo.toml` + `crates/<name>/` or `services/<name>/`)
3. Carves out a clear non-Rust surface (TypeScript mobile/web, Lua policies, Zig kernels) without polluting the Rust workspace
4. Supports CI fan-out (each tier builds/test/lints independently)

## Decision

Top-level layout under `/opt/dev/ideal/`:

```
ideal/
├── Cargo.toml                      # Rust workspace (services/ + libs/)
├── Cargo.lock
├── rust-toolchain.toml             # pin 1.95 (matches falcon-mesh-client)
├── package.json                    # Bun workspace (mobile/ + web/ + ops/)
├── bun.lockb
├── tsconfig.json                   # base TS config for the workspace
├── .nvmrc                          # node version pin
├── README.md
├── CLAUDE.md                       # project-local Claude instructions
│
├── crates/                         # Rust libraries (consumed by services/, no main.rs)
│   ├── geo/                        # haversine, bearing, route geometry helpers
│   ├── routing/                    # OSRM/Mapbox client + route caching
│   ├── matching-core/              # scoring engine (calls into geo/, policy/)
│   ├── policy/                     # fx-lua wrapper, hot-reload from fx-redis
│   ├── domain/                     # User, Booking, CommuteProfile, DriverProfile types
│   ├── errors/                     # thiserror-style error enums
│   └── observability/              # OpenTelemetry init, metrics, traces
│
├── services/                       # Rust services (each has main.rs)
│   ├── api-gateway/                # falcon-http REST north-south
│   ├── user/                       # profiles, verification, ratings
│   ├── ride/                       # bookings, scheduling
│   ├── delivery/                   # courier packages
│   ├── carpool/                    # commute profiles, groups
│   ├── matching/                   # matching engine (uses matching-core + policy)
│   ├── payment/                    # Stripe Connect
│   ├── notification/               # FCM, Twilio, email
│   └── realtime/                   # WebSocket fan-out for driver location (in-process v1)
│
├── policies/                       # non-Rust, loaded at runtime
│   ├── lua/                        # scoring weights, surge rules, geofences
│   │   ├── matching_weights.lua
│   │   ├── surge_rules.lua
│   │   └── geofences/
│   └── zig/                        # optional hot-path kernels (gated; empty in Phase 1)
│       └── BUILD.md                # instructions if/when we add a kernel
│
├── apps/                           # TypeScript surface (Bun workspace)
│   ├── mobile/                     # FalconJS iOS/Android shell (Capacitor or native — see ADR-0005)
│   ├── web/                        # operator/admin web (FalconJS SPA)
│   └── ops/                        # internal tools: Lua policy editor, k8s dashboard
│
├── deploy/
│   ├── docker/
│   │   └── docker-compose.dev.yml  # Postgres+PostGIS+pgvector, Redis, ClickHouse, MinIO, Jaeger
│   ├── k8s/
│   │   ├── base/                   # kustomize base (per-service Deployment + Service)
│   │   ├── overlays/               # dev, staging, prod
│   │   └── istio/                  # VirtualService, DestinationRule, peer-authentication
│   └── terraform/                  # cloud-agnostic IaC (deferred — note in phased plan)
│
├── migrations/                     # SQL migrations (golang-migrate or refinery)
│   ├── postgres/                   # *.up.sql / *.down.sql
│   └── clickhouse/                 # *.sql for trip_events schema
│
├── docs/
│   ├── adr/                        # this file's siblings
│   ├── plan/                       # phased build plan, risk register
│   ├── diagrams/                   # Mermaid source (.mmd)
│   ├── superpowers/                # existing design doc, feature requests
│   └── runbooks/                   # incident response, on-call
│
├── scripts/                        # repo-level dev scripts
│   ├── bootstrap.sh
│   ├── fmt.sh
│   ├── lint.sh
│   └── seed.sh                     # dev DB seed
│
└── tests/                          # cross-service integration tests
    ├── e2e/                        # Playwright + mobile-driver
    └── load/                       # k6 scenarios
```

## Rationale for the multi-tier split

### Why `crates/` separate from `services/`

Falcon uses the same convention (`/opt/dev/falcon/crates/*` and `/opt/dev/falcon/falconctl` for the binary). Libraries go in `crates/`; binaries in `services/`. This makes the `cargo build --workspace` test surface explicit and lets `cargo test -p matching-core` work without spinning services.

### Why a top-level `policies/` and `apps/`

The Cargo workspace should not try to compile Lua or TypeScript. A separate top-level `policies/` and `apps/` directory (each with their own build/test tooling — `luac` and `bun` respectively) keeps the boundaries clean. CI runs `cargo build` for the Rust side and `bun install && bun test` for the TS side independently.

### Why `migrations/` at the top level, not under each service

Migrations touch multiple services (a `commute_profiles` table is read by `carpool`, `matching`, and `ride`). Keeping a single migrations directory avoids the Elixir-umbrella trap of `apps/X/priv/repo/migrations` per-app.

### Why `deploy/k8s/base/`, not per-service `k8s/`

The design doc shows 8+ services. Per-service k8s manifests lead to N×copies of the same boilerplate. We use Kustomize with a base + per-environment overlays. The k8s manifests under `services/<name>/k8s/` would only be for service-specific CRDs or operators (none expected).

## Cargo workspace shape

`Cargo.toml` at the repo root:

```toml
[workspace]
resolver = "2"
members = [
    "crates/*",
    "services/*",
]
exclude = [
    "policies",  # not Rust
    "apps",      # not Rust
]

[workspace.package]
version = "0.1.0"
edition = "2024"
rust-version = "1.95"
license = "Proprietary"

[workspace.dependencies]
# Foundation crates — every member depends on these
fx-error        = { path = "../crates/fx-error" }       # if we vendor; otherwise path = "../fx-error" via [patch]
fx-log          = { path = "../crates/fx-log" }
fx-config       = { path = "../crates/fx-config" }
fx-serde        = { path = "../crates/fx-serde" }
fx-time         = { path = "../crates/fx-time" }
fx-id           = { path = "../crates/fx-id" }
fx-pg           = { path = "../crates/fx-pg" }
fx-redis        = { path = "../crates/fx-redis" }
fx-grpc         = { path = "../crates/fx-grpc" }
fx-websocket    = { path = "../crates/fx-websocket" }
fx-lua          = { path = "../crates/fx-lua" }
fx-jwt          = { path = "../crates/fx-jwt" }
fx-twilio       = { path = "../crates/fx-twilio" }
fx-validator    = { path = "../crates/fx-validator" }

# Falcon crates
falcon-http     = { path = "../falcon/falcon-http" }
falcon-grpc     = { path = "../falcon/falcon-grpc" }
falcon-mesh-client = { path = "../falcon/falcon-mesh-client" }
falcon-pki      = { path = "../falcon/falcon-pki" }
```

The path-based dependencies use `../crates/` and `../falcon/` to refer to the workspace siblings. This is the same pattern Falcon uses internally and lets us add/remove a service without touching the foundation crates.

## Bun workspace shape

`package.json` at the repo root:

```json
{
  "name": "@ridereserve/root",
  "private": true,
  "workspaces": ["apps/*"],
  "scripts": {
    "build": "bun run --filter='*' build",
    "test": "bun run --filter='*' test",
    "lint": "bun run --filter='*' lint",
    "dev:mobile": "bun --filter='@ridereserve/mobile' dev",
    "dev:web": "bun --filter='@ridereserve/web' dev"
  },
  "devDependencies": {
    "typescript": "^5.4.0",
    "prettier": "^3.2.0",
    "eslint": "^9.0.0"
  }
}
```

Each `apps/<name>/` has its own `package.json` with a name like `@ridereserve/mobile` and a dependency on `falcon-signals` (sourced from `/opt/dev/falcon/packages/falcon-signals/` — same pattern the varxius infra-frontend uses, per `/opt/dev/CLAUDE.md` workspace notes).

## Consequences

### Positive

- **Discoverable**: `ls /opt/dev/ideal/` answers the "where does this live?" question immediately.
- **Workspace-conformant**: mirrors `/opt/dev/falcon/` for Rust and `/opt/dev/@singuliodev/` for TS.
- **CI-friendly**: each tier has its own lint/test/build pipeline; matrix builds are trivial.
- **Auditable**: every `crates/*` member is an internal package; no hidden external deps.

### Negative

- **Cross-workspace path deps**: `Cargo.toml` uses `../falcon/falcon-http` paths, which means cloning `ideal/` without its siblings breaks the build. The `scripts/bootstrap.sh` will document this and verify the siblings are present.
- **Cargo workspace churn**: adding a new service requires editing the root `Cargo.toml`. Low frequency (8 services) — not a real cost.

### Neutral

- **`deploy/terraform/` is empty for Phase 1**. We will defer cloud provisioning until Phase 2. k8s manifests are sufficient for the local cluster per the workspace's varxius k8s setup.

## Open questions

1. **Migration tool**: `golang-migrate` (Go binary, no Go service needed), `refinery` (Rust), or a custom migrator. Default to `golang-migrate` since it is the most boring option and Go is not in our stack so it remains a single binary with no transitive impact.
2. **iOS/Android shell**: Capacitor vs. native. Tracked as ADR-0005 (deferred).
3. **Workspace Cargo path references**: should we use `[patch.crates-io]` in a workspace-level config to override crates.io with our internal versions, or rely on path-only deps? The workspace convention is path-only; we will not introduce a registry.
