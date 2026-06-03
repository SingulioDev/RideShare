# Phase 1.1 — Workspace, Schema, User Service

**Date**: 2026-06-03
**Status**: Approved
**Author**: Claude
**Parent**: `docs/plan/phased-build.md` (Phase 1, P0 features)
**Companion**: ADR-0001 (stack), ADR-0002 (monorepo), ADR-0003 (services), ADR-0004 (data)

## Goal

Land a single, end-to-end compileable vertical slice in one session:

1. Cargo + Bun workspaces wired per ADR-0002
2. Initial Postgres schema per ADR-0004
3. `services/user` — gRPC server with auth (register, login, refresh) and self/admin user CRUD

Everything else from Phase 1 (delivery, ride, carpool, matching, payment, notification, realtime, api-gateway, k8s manifests, TS surface) is **deferred** to subsequent slices.

## Architecture

### Workspace

```
ideal/
├── Cargo.toml                      # workspace root, members = crates/* + services/*
├── rust-toolchain.toml             # 1.95
├── package.json                    # Bun workspace
├── .nvmrc                          # node 20.x
├── tsconfig.json
├── bunfig.toml
│
├── crates/
│   ├── domain/                     # User, Email, PasswordHash, RoleId, UserId
│   ├── errors/                     # thiserror enums (AuthError, UserError, RepoError)
│   └── policy/                     # placeholder; real Lua work in Phase 3
│
├── services/
│   └── user/                       # gRPC service on :9090
│       ├── Cargo.toml
│       ├── proto/user.proto        # Auth + User services
│       ├── src/
│       │   ├── main.rs             # config → log → pool → grpc serve
│       │   ├── config.rs           # env parsing
│       │   ├── server.rs           # tonic ServerBuilder wiring
│       │   ├── auth.rs             # register, login, refresh, verify_jwt
│       │   ├── repo.rs             # UserRepo over fx-pg
│       │   ├── handlers.rs         # tonic-generated server trait impls
│       │   ├── domain.rs           # re-exports from crates/domain
│       │   └── generated/          # committed proto code (user.rs, user_grpc.rs)
│       └── tests/
│           ├── register_login.rs
│           └── admin_crud.rs
│
├── migrations/
│   └── postgres/
│       ├── 0001_initial_schema.up.sql
│       └── 0001_initial_schema.down.sql
│
├── scripts/
│   ├── bootstrap.sh                # installs golang-migrate, verifies siblings
│   ├── fmt.sh
│   ├── lint.sh                     # cargo clippy + bun tsc + proto drift check
│   └── lint-proto.sh               # hashes .proto, fails if generated code drifted
│
└── docs/
    └── plan/
        └── phase-1.1-slice.md      # execution log, deferred list
```

### Schema (migrations/postgres/0001_initial_schema.up.sql)

Tables from ADR-0004 + design doc §Core Data Model:

- `users` (id UUID PK, email TEXT UNIQUE NOT NULL, password_hash TEXT NOT NULL, display_name TEXT, phone TEXT, roles TEXT[] DEFAULT '{rider}', created_at, updated_at)
- `driver_profiles` (id UUID PK, user_id UUID FK, license_number, vehicle_make, vehicle_model, vehicle_year, vehicle_plate, status enum, created_at) — empty in this slice; columns only
- `commute_profiles` (id UUID PK, user_id UUID FK, origin GEOGRAPHY(Point,4326), destination GEOGRAPHY(Point,4326), schedule JSONB, created_at) — empty in this slice
- `bookings` (id UUID PK, rider_id UUID FK users, driver_id UUID FK driver_profiles NULL, service_type enum, pickup GEOGRAPHY, dropoff GEOGRAPHY, scheduled_for TIMESTAMPTZ, status enum, fare_cents INT, created_at, updated_at)
- `event_outbox` (id UUID PK, topic TEXT, payload JSONB, created_at, published_at, attempts INT, last_error TEXT)
- `trip_events` (id UUID PK, booking_id UUID FK, event_type TEXT, actor_id UUID FK users, payload JSONB, created_at)
- `idempotency_keys` (key TEXT PK, request_hash TEXT, response JSONB, created_at, expires_at)
- `commute_embeddings` (commute_profile_id UUID PK FK, embedding vector(768), model_version TEXT, created_at)

Indexes per ADR-0004:
- `users_email_idx` UNIQUE on lower(email)
- `event_outbox_pending` partial on `created_at` WHERE `published_at IS NULL`
- `trip_events_booking` on (booking_id, created_at)
- `idempotency_keys_expires` on (expires_at)
- `commute_embeddings_ivf` IVFFlat on embedding (lists=100)
- `bookings_rider_status` on (rider_id, status)
- `bookings_pickup_gist` GIST on pickup
- `bookings_dropoff_gist` GIST on dropoff
- `commute_profiles_origin_gist` GIST on origin
- `commute_profiles_destination_gist` GIST on destination

Down migration drops in reverse order with `IF EXISTS`.

### `services/user` API

gRPC service definition (in `services/user/proto/user.proto`):

```protobuf
syntax = "proto3";
package ridereserve.user.v1;

service Auth {
  rpc Register(RegisterRequest) returns (AuthResponse);
  rpc Login(LoginRequest) returns (AuthResponse);
  rpc RefreshToken(RefreshTokenRequest) returns (AuthResponse);
}

service User {
  rpc GetMe(GetMeRequest) returns (User);
  rpc UpdateMe(UpdateMeRequest) returns (User);
  rpc ListUsers(ListUsersRequest) returns (ListUsersResponse);
  rpc GetUser(GetUserRequest) returns (User);
  rpc UpdateUser(UpdateUserRequest) returns (User);
}

message User {
  string id = 1;
  string email = 2;
  string display_name = 3;
  string phone = 4;
  repeated string roles = 5;
  int64 created_at_unix = 6;
  int64 updated_at_unix = 7;
}

message RegisterRequest { string email = 1; string password = 2; string display_name = 3; string idempotency_key = 4; }
message LoginRequest { string email = 1; string password = 2; }
message RefreshTokenRequest { string refresh_token = 1; }
message AuthResponse { string access_token = 1; int64 expires_at_unix = 2; string refresh_token = 3; User user = 4; }

message GetMeRequest {}
message UpdateMeRequest { optional string display_name = 1; optional string phone = 2; }

message ListUsersRequest { int32 limit = 1; int32 offset = 2; string email_filter = 3; }
message ListUsersResponse { repeated User users = 1; int32 total = 2; }
message GetUserRequest { string id = 1; }
message UpdateUserRequest { string id = 1; optional string display_name = 2; optional string phone = 3; optional bool add_role = 4; optional string role = 5; }
```

Generated Rust code **committed** under `services/user/src/generated/` (per ADR-0003 §Open Questions default — no `build.rs` protoc, reproducible builds, drift caught by `scripts/lint-proto.sh`).

### Auth flow

- Password hashing: `fx-argon2` Argon2id (m=19MiB, t=2, p=1). PHC string in `users.password_hash`.
- JWT: `fx-jwt` HS256. Claims: `sub` (user UUID), `email`, `roles` (CSV), `iat`, `exp` (24h). Secret from `USER_JWT_SECRET` env var.
- Refresh: opaque random 256-bit token (base64url) stored in `refresh_tokens` table — added to migration `0002` if needed; for **this slice** we issue an access token and a refresh token but persist the refresh token in a single column on `users.refresh_token_hash` (SHA-256 of the token), revocable by overwriting.
- Idempotency: `Register` checks `idempotency_keys` first; if `request_hash` matches, returns the cached response. Hash is SHA-256 of `(email, password, display_name)`. TTL 24h.

### Repo

`UserRepo` over `fx-pg` with:
- `insert(user, password_hash) -> UserId` (returns the row)
- `find_by_email(email) -> Option<UserRow>`
- `find_by_id(id) -> Option<UserRow>`
- `list(limit, offset, email_filter) -> (Vec<UserRow>, i32)`
- `update_profile(id, display_name, phone) -> UserRow`
- `update_roles(id, add: Option<&str>, remove: Option<&str>) -> UserRow`
- `set_refresh_token_hash(id, hash)`
- `clear_refresh_token(id)`
- `idempotency_get(key) -> Option<IdempotencyRecord>`
- `idempotency_put(key, request_hash, response_json)`

All writes wrap a transaction. Reads use a single connection from the pool.

### Config

Env vars (parsed with `fx-config`):
- `USER_DATABASE_URL` (e.g. `postgres://ridereserve:ridereserve@127.0.0.1:5432/ridereserve`)
- `USER_GRPC_ADDR` (e.g. `0.0.0.0:9090`)
- `USER_JWT_SECRET` (≥32 bytes, base64 or raw)
- `USER_JWT_TTL_HOURS` (default 24)
- `USER_LOG_LEVEL` (default `info`)
- `USER_LOG_FORMAT` (`text` | `json`, default `json`)

Defaults loaded from `.env.example` (not committed); real `.env` gitignored.

### Error model

`crates/errors`:
- `UserError` (thiserror) — `NotFound`, `EmailTaken`, `InvalidEmail`, `WeakPassword`, `InvalidCredentials`, `InvalidToken`, `Forbidden`, `BadRequest`
- `RepoError` — wraps `fx-pg::PgError`; converts to `UserError` at the handler boundary
- All variants implement `tonic::Status::from` → appropriate gRPC code (NotFound → NOT_FOUND, EmailTaken → ALREADY_EXISTS, Forbidden → PERMISSION_DENIED, etc.)

### Testing

Unit tests (in-module `#[cfg(test)]`):
- `auth::register_then_login` — happy path, wrong password rejected
- `auth::verify_jwt_round_trip`
- `auth::weak_password_rejected`
- `auth::invalid_email_rejected`
- `repo::idempotency_dedup`
- `repo::list_with_email_filter`

Integration test (`services/user/tests/integration.rs`):
- Spins up a transactional fixture (BEGIN; ... ROLLBACK) by default; with `INTEGRATION=1` env var, hits a real Postgres from the docker-compose
- Hits the gRPC server in-process via `tonic::transport::Server` over a `tokio::io::duplex` pair — no real network

E2E / Playwright is **out of scope** for this slice.

## Trade-offs

| Decision | Alternative | Why this way |
|----------|-------------|--------------|
| Commit generated proto code | `build.rs` codegen with protoc | ADR-0003 default; reproducible, no protoc in CI; drift risk mitigated by `scripts/lint-proto.sh` |
| HS256 JWT (single secret) | RS256, JWKS rotation | Phase 1 dev; swap to RS256 in Phase 2 when we add `api-gateway` and need cross-service verify |
| `users.refresh_token_hash` column | Separate `refresh_tokens` table | Smaller surface for this slice; replace with `0002` migration if rotation history is needed |
| Plaintext gRPC in dev (`NoopMeshClient` returns Disabled) | Stand up `falcon-pki` for mTLS now | Out of scope; production build will fail loudly. `// TODO(mesh 2026-Q3):` marker on the dev startup path |
| Argon2id with m=19MiB | bcrypt cost 12 | ADR-0001 says use `fx-argon2`; modern, memory-hard |
| In-process integration test (no docker) | Spin up real Postgres for every `cargo test` | Faster CI; real-Postgres test gated on `INTEGRATION=1` so devs can opt in |
| gRPC-only (no REST) for user | Expose REST in user too | ADR-0003: REST is the gateway's job; user is a pure east-west service |

## Deferred to later slices

- `api-gateway` — REST north-south surface, JWT verify middleware, routing to all services
- `ride` — booking creation, status FSM
- `delivery`, `carpool`, `matching`, `payment`, `notification`, `realtime`
- k8s manifests (`deploy/k8s/base/`, `overlays/`)
- TypeScript surface (`apps/mobile`, `apps/web`, `apps/ops`)
- Lua policies (`policies/lua/matching_weights.lua`, etc.)
- ClickHouse schema (`migrations/clickhouse/`)
- `golang-migrate` CI integration
- Production mTLS via `falcon-pki` + `falcon-mesh-agent`
- ADR-0005 (mobile shell decision)
- E2E (Playwright, mobile-driver harness)
- OpenTelemetry wiring (fx-otel, fx-trace) — listed in ADR-0003 but not blocking the user service

## Acceptance criteria

A reviewer can, from a fresh clone:

```bash
cd /opt/dev/ideal
bash scripts/bootstrap.sh                  # installs golang-migrate, verifies siblings
docker compose -f deploy/docker/docker-compose.dev.yml up -d
bash scripts/migrate.sh up                 # applies migrations
cargo build --workspace
cargo test --workspace
cargo run -p user                          # service starts on :9090
grpcurl -plaintext -d '{"email":"a@b.c","password":"correcthorse"}' 127.0.0.1:9090 ridereserve.user.v1.Auth/Login
```

…and get a JWT back. Then:

```bash
TOKEN=...
grpcurl -plaintext -H "authorization: Bearer $TOKEN" -d '{}' 127.0.0.1:9090 ridereserve.user.v1.User/GetMe
```

…and see the user's own profile.

## Out of scope (explicit)

- Any service other than `user`
- Production hardening (rate limits beyond per-IP, secrets management, RBAC beyond the roles column, audit logs)
- Performance benchmarks
- gRPC reflection server (defer to Phase 2; needed for `grpcurl` to list services)
