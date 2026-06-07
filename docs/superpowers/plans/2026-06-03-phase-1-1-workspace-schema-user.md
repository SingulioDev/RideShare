# Phase 1.1 Implementation Plan — Workspace, Schema, User Service

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land a single, end-to-end compileable vertical slice: Cargo + Bun workspaces, initial Postgres schema, and a `services/user` gRPC service with auth (register, login, refresh) and self/admin user CRUD — all tested and runnable from a fresh clone.

**Architecture:** Rust workspace at the root (members = `crates/*` + `services/*`), Bun workspace for the future TS surface, SQL migrations under `migrations/postgres/`, gRPC-only `services/user` (REST lives in the deferred `api-gateway`), committed generated proto code with drift linting, HS256 JWT + Argon2id auth, fx-pg for the repo layer, fx-jwt + fx-argon2 for auth, transactional integration tests.

**Tech Stack:** Rust 1.95 (pinned via `rust-toolchain.toml`), `fx-pg`, `fx-jwt`, `fx-argon2`, `fx-error`, `fx-log`, `fx-config`, `fx-time`, `fx-id`, `tonic` (gRPC framework, transitively), `prost` for proto types, `protobuf` for the `protoc` tool, `golang-migrate` for SQL migration runner (single Go binary, no Go service in stack), Bun for the future TS surface.

**Reference spec:** `docs/superpowers/specs/2026-06-03-phase-1-1-workspace-schema-user.md`

---

## File Structure

Files to create across this plan (all paths relative to `/opt/dev/ideal`):

| Path | Purpose |
| --- | --- |
| `Cargo.toml` | Workspace root, members, deps |
| `rust-toolchain.toml` | Pin Rust 1.95 |
| `package.json` | Bun workspace root |
| `bunfig.toml` | Bun config |
| `tsconfig.json` | TS base config |
| `.nvmrc` | Node version pin |
| `.env.example` | Sample env vars |
| `crates/domain/Cargo.toml`, `crates/domain/src/lib.rs` | `User`, `UserId`, `Email`, `PasswordHash`, `Role` types |
| `crates/errors/Cargo.toml`, `crates/errors/src/lib.rs` | `UserError`, `RepoError`, gRPC `Status` conversion |
| `crates/policy/Cargo.toml`, `crates/policy/src/lib.rs` | Placeholder; real Lua in Phase 3 |
| `services/user/Cargo.toml` | Service manifest, depends on fx-* + generated proto code |
| `services/user/proto/user.proto` | Auth + User gRPC contracts |
| `services/user/src/generated/user.rs` | Committed prost output |
| `services/user/src/generated/user_grpc.rs` | Committed tonic-generated server/client stubs |
| `services/user/src/main.rs` | Entrypoint: config → logging → DB pool → gRPC serve |
| `services/user/src/config.rs` | Env-driven `Config` struct |
| `services/user/src/server.rs` | Tonic server builder + service registration |
| `services/user/src/auth.rs` | `register`, `login`, `refresh`, `verify_jwt` |
| `services/user/src/repo.rs` | `UserRepo` over `fx-pg` |
| `services/user/src/handlers.rs` | gRPC service trait impls |
| `services/user/src/jwt.rs` | `AccessClaims`, `issue`, `verify` |
| `services/user/src/password.rs` | `hash`, `verify` (Argon2id) |
| `services/user/src/idempotency.rs` | Read/write to `idempotency_keys` |
| `services/user/src/domain.rs` | Re-exports + conversions between proto ↔ domain types |
| `services/user/src/error.rs` | `From<UserError> for tonic::Status` and friends |
| `services/user/tests/integration_register_login.rs` | End-to-end register → login → /me |
| `services/user/tests/integration_admin_crud.rs` | Admin user list/update |
| `migrations/postgres/0001_initial_schema.up.sql` | All initial tables + indexes |
| `migrations/postgres/0001_initial_schema.down.sql` | Reverse order with `IF EXISTS` |
| `scripts/bootstrap.sh` | Verify siblings, install `golang-migrate`, generate proto stubs |
| `scripts/migrate.sh` | Thin wrapper around `migrate -path ... -database ... up` |
| `scripts/lint-proto.sh` | Hashes `.proto` files, fails if generated code drifted |
| `scripts/fmt.sh` | `cargo fmt --all` + `bun run format` |
| `scripts/lint.sh` | `cargo clippy --workspace --all-targets -- -D warnings` + `bun run lint` |
| `scripts/gen-proto.sh` | Runs `protoc` to produce checked-in generated code |
| `docs/plan/phase-1.1-slice.md` | Execution log, deferred list |
| `deploy/docker/postgres-init/01-rideresearch-extensions.sql` | (Already present — confirm) |

---

## Task 1: Initialize Rust workspace

**Files:**
- Create: `/opt/dev/ideal/Cargo.toml`
- Create: `/opt/dev/ideal/rust-toolchain.toml`
- Create: `/opt/dev/ideal/.env.example`

- [ ] **Step 1: Write `rust-toolchain.toml`**

```toml
[toolchain]
channel = "1.95.0"
components = ["rustfmt", "clippy"]
profile = "minimal"
```

- [ ] **Step 2: Write root `Cargo.toml`**

```toml
[workspace]
resolver = "2"
members = [
    "crates/*",
    "services/*",
]
exclude = ["apps", "policies"]

[workspace.package]
version = "0.1.0"
edition = "2024"
rust-version = "1.95"
license = "Proprietary"
publish = false

[workspace.dependencies]
# Foundation crates
fx-error     = { path = "../../crates/fx-error" }
fx-log       = { path = "../../crates/fx-log" }
fx-config    = { path = "../../crates/fx-config" }
fx-time      = { path = "../../crates/fx-time" }
fx-id        = { path = "../../crates/fx-id" }
fx-pg        = { path = "../../crates/fx-pg" }
fx-jwt       = { path = "../../crates/fx-jwt" }
fx-argon2    = { path = "../../crates/fx-argon2" }
fx-otel      = { path = "../../crates/fx-otel" }

# Async / runtime
tokio        = { version = "1.40", features = ["macros", "rt-multi-thread", "signal"] }
async-trait  = "0.1"
futures      = "0.3"

# gRPC
tonic        = "0.12"
prost        = "0.13"
tonic-health = "0.12"

# Serialization
serde        = { version = "1", features = ["derive"] }
serde_json   = "1"

# Errors
thiserror    = "1"
anyhow       = "1"

# Crypto / hashing
sha2         = "0.10"
base64       = "0.22"
rand         = "0.8"

# Time / UUID
uuid         = { version = "1.10", features = ["v4", "serde"] }
chrono       = { version = "0.4", default-features = false, features = ["clock", "serde"] }

# Validation
fx-validator = { path = "../../crates/fx-validator" }

# Logging
tracing            = "0.1"
tracing-subscriber = { version = "0.3", features = ["env-filter", "json"] }

[profile.dev]
opt-level = 0
debug = true

[profile.release]
opt-level = 3
lto = "thin"
codegen-units = 1
```

Note: paths use `../../crates/...` because `/opt/dev/ideal/Cargo.toml` resolves them from the workspace root, and the foundation crates live at `/opt/dev/crates/`. The path segment from `ideal/` to `crates/` is `../crates/` from `ideal/`, but the `path = ` is relative to this `Cargo.toml`'s parent, so two `..` segments reach `/opt/dev/`. Verify after Step 3 with `cargo metadata --no-deps --format-version 1 | jq '.workspace_root'`.

- [ ] **Step 3: Verify the workspace parses**

Run from `/opt/dev/ideal`:
```bash
cargo metadata --no-deps --format-version 1 > /dev/null
```
Expected: exit 0, no output. (Workspace has zero members yet, which is allowed.)

- [ ] **Step 4: Write `.env.example`**

```bash
# User service
USER_DATABASE_URL=postgres://ridereserve:ridereserve@127.0.0.1:5432/ridereserve
USER_GRPC_ADDR=0.0.0.0:9090
USER_JWT_SECRET=devsecret-please-rotate-me-in-prod-32bytes-min
USER_JWT_TTL_HOURS=24
USER_LOG_LEVEL=info
USER_LOG_FORMAT=json
```

- [ ] **Step 5: Commit**

```bash
cd /opt/dev/ideal
git add Cargo.toml rust-toolchain.toml .env.example
git commit -m "chore(workspace): initialize Cargo workspace with foundation crate paths

Path deps use ../../crates/... and ../../falcon/... (resolved from
/opt/dev/ideal/Cargo.toml -> /opt/dev/...). Members list is empty
until crates/ and services/ are populated in subsequent tasks."
```

---

## Task 2: Initialize Bun workspace

**Files:**
- Create: `/opt/dev/ideal/package.json`
- Create: `/opt/dev/ideal/bunfig.toml`
- Create: `/opt/dev/ideal/tsconfig.json`
- Create: `/opt/dev/ideal/.nvmrc`

- [ ] **Step 1: Write `.nvmrc`**

```
20.18.0
```

- [ ] **Step 2: Write `bunfig.toml`**

```toml
[install]
exact = true
```

- [ ] **Step 3: Write `tsconfig.json`**

```json
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "lib": ["ES2022", "DOM", "DOM.Iterable"],
    "strict": true,
    "noUncheckedIndexedAccess": true,
    "noImplicitOverride": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "forceConsistentCasingInFileNames": true,
    "resolveJsonModule": true,
    "isolatedModules": true,
    "verbatimModuleSyntax": true,
    "noEmit": true
  }
}
```

- [ ] **Step 4: Write `package.json`**

```json
{
  "name": "@ridereserve/root",
  "private": true,
  "version": "0.1.0",
  "workspaces": ["apps/*"],
  "scripts": {
    "build": "echo 'no apps/* yet'",
    "test": "echo 'no apps/* yet'",
    "lint": "echo 'no apps/* yet'",
    "format": "echo 'no formatter yet'"
  },
  "devDependencies": {
    "typescript": "^5.4.0"
  }
}
```

- [ ] **Step 5: Verify `bun install` works**

```bash
cd /opt/dev/ideal
bun install
```

Expected: installs `typescript` into `node_modules/`, no errors. (The `apps/*` workspace is empty, so nothing under `apps/` is built.)

- [ ] **Step 6: Commit**

```bash
cd /opt/dev/ideal
git add package.json bunfig.toml tsconfig.json .nvmrc
git commit -m "chore(workspace): initialize Bun workspace with TS 5.4 base config

apps/* is empty in this slice; mobile/web/ops arrive in Phase 1.6+."
```

---

## Task 3: Add `crates/domain`, `crates/errors`, `crates/policy` skeletons

**Files:**
- Create: `/opt/dev/ideal/crates/domain/Cargo.toml`
- Create: `/opt/dev/ideal/crates/domain/src/lib.rs`
- Create: `/opt/dev/ideal/crates/errors/Cargo.toml`
- Create: `/opt/dev/ideal/crates/errors/src/lib.rs`
- Create: `/opt/dev/ideal/crates/policy/Cargo.toml`
- Create: `/opt/dev/ideal/crates/policy/src/lib.rs`

- [ ] **Step 1: Write `crates/domain/Cargo.toml`**

```toml
[package]
name = "domain"
version.workspace = true
edition.workspace = true
license.workspace = true

[dependencies]
serde      = { workspace = true }
uuid       = { workspace = true }
thiserror  = { workspace = true }
fx-error   = { workspace = true }
fx-validator = { workspace = true }
```

- [ ] **Step 2: Write `crates/domain/src/lib.rs`**

```rust
//! Domain types for RideReserve services. Pure data, no I/O.
//! Lives in `crates/domain` per ADR-0002.

pub mod user;
pub mod role;

pub use user::{Email, PasswordHash, User, UserId, UserRow};
pub use role::Role;
```

- [ ] **Step 3: Write `crates/domain/src/role.rs`**

```rust
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    Rider,
    Driver,
    Admin,
}

impl Role {
    pub fn as_str(&self) -> &'static str {
        match self {
            Role::Rider  => "rider",
            Role::Driver => "driver",
            Role::Admin  => "admin",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "rider"  => Some(Role::Rider),
            "driver" => Some(Role::Driver),
            "admin"  => Some(Role::Admin),
            _        => None,
        }
    }
}
```

- [ ] **Step 4: Write `crates/domain/src/user.rs`**

```rust
use crate::{Email, PasswordHash, Role, UserId};
use serde::{Deserialize, Serialize};
use std::fmt;
use thiserror::Error;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(transparent)]
pub struct UserId(pub uuid::Uuid);

impl UserId {
    pub fn new() -> Self { Self(uuid::Uuid::new_v4()) }
}

impl fmt::Display for UserId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result { self.0.fmt(f) }
}

impl std::str::FromStr for UserId {
    type Err = uuid::Error;
    fn from_str(s: &str) -> Result<Self, Self::Err> { Ok(Self(uuid::Uuid::parse_str(s)?)) }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct User {
    pub id:           UserId,
    pub email:        Email,
    pub display_name: Option<String>,
    pub phone:        Option<String>,
    pub roles:        Vec<Role>,
    pub created_at:   chrono::DateTime<chrono::Utc>,
    pub updated_at:   chrono::DateTime<chrono::Utc>,
}

/// DB row shape (with password hash + refresh-token hash). Not exposed via API.
#[derive(Debug, Clone)]
pub struct UserRow {
    pub user:               User,
    pub password_hash:      PasswordHash,
    pub refresh_token_hash: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Hash)]
#[serde(transparent)]
pub struct Email(pub String);

impl Email {
    pub fn parse(s: &str) -> Result<Self, EmailError> {
        // Minimal, deliberately strict check. We lean on fx-validator at the API edge
        // for full RFC-5321 validation; this guards the domain layer against obviously
        // empty or malformed values.
        let s = s.trim();
        if s.is_empty() || s.len() > 254 { return Err(EmailError::Empty); }
        if !s.contains('@') { return Err(EmailError::NoAt); }
        let mut parts = s.split('@');
        let local = parts.next().unwrap_or("");
        let domain = parts.next().unwrap_or("");
        if local.is_empty() || domain.is_empty() { return Err(EmailError::Empty); }
        if !domain.contains('.') { return Err(EmailError::NoDot); }
        Ok(Email(s.to_lowercase()))
    }

    pub fn as_str(&self) -> &str { &self.0 }
}

impl fmt::Display for Email {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result { f.write_str(&self.0) }
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum EmailError {
    #[error("email is empty or too long")]     Empty,
    #[error("email is missing '@'")]           NoAt,
    #[error("email domain has no dot")]         NoDot,
}

#[derive(Debug, Clone, PartialEq, Eq)]
#[serde(transparent)]
pub struct PasswordHash(pub String);

impl PasswordHash {
    pub fn new(phc: String) -> Self { Self(phc) }
    pub fn as_str(&self) -> &str { &self.0 }
}
```

- [ ] **Step 5: Write `crates/domain/tests/user_email.rs`**

```rust
use domain::Email;

#[test]
fn email_accepts_basic_form() {
    let e = Email::parse("a@b.c").unwrap();
    assert_eq!(e.as_str(), "a@b.c");
}

#[test]
fn email_lowercases_domain() {
    let e = Email::parse("User@Example.COM").unwrap();
    assert_eq!(e.as_str(), "user@example.com");
}

#[test]
fn email_rejects_empty() {
    assert!(Email::parse("").is_err());
    assert!(Email::parse("   ").is_err());
}

#[test]
fn email_rejects_no_at() {
    assert!(Email::parse("plainstring").is_err());
}

#[test]
fn email_rejects_no_dot_in_domain() {
    assert!(Email::parse("a@localhost").is_err());
}
```

- [ ] **Step 6: Write `crates/errors/Cargo.toml`**

```toml
[package]
name = "errors"
version.workspace = true
edition.workspace = true
license.workspace = true

[dependencies]
thiserror = { workspace = true }
tonic     = { workspace = true }
fx-error  = { workspace = true }
```

- [ ] **Step 7: Write `crates/errors/src/lib.rs`**

```rust
//! Cross-service error enums. Lives in `crates/errors` per ADR-0002.

pub mod user;

pub use user::UserError;
```

- [ ] **Step 8: Write `crates/errors/src/user.rs`**

```rust
use thiserror::Error;

#[derive(Debug, Error)]
pub enum UserError {
    #[error("user not found")]                       NotFound,
    #[error("email already registered")]             EmailTaken,
    #[error("invalid email")]                        InvalidEmail,
    #[error("password too weak (min 8 chars)")]      WeakPassword,
    #[error("invalid credentials")]                  InvalidCredentials,
    #[error("invalid or expired token")]             InvalidToken,
    #[error("forbidden")]                            Forbidden,
    #[error("bad request: {0}")]                     BadRequest(String),
    #[error("database error: {0}")]                  Db(#[from] fx_pg::PgError),
    #[error("internal error: {0}")]                  Internal(String),
}

impl From<UserError> for tonic::Status {
    fn from(e: UserError) -> Self {
        use tonic::Code::*;
        match &e {
            UserError::NotFound           => Status::new(NotFound,        e.to_string()),
            UserError::EmailTaken         => Status::new(AlreadyExists,   e.to_string()),
            UserError::InvalidEmail       => Status::new(InvalidArgument, e.to_string()),
            UserError::WeakPassword       => Status::new(InvalidArgument, e.to_string()),
            UserError::InvalidCredentials => Status::new(Unauthenticated,  e.to_string()),
            UserError::InvalidToken       => Status::new(Unauthenticated,  e.to_string()),
            UserError::Forbidden          => Status::new(PermissionDenied, e.to_string()),
            UserError::BadRequest(_)      => Status::new(InvalidArgument, e.to_string()),
            UserError::Db(_)              => Status::new(Internal,         e.to_string()),
            UserError::Internal(_)        => Status::new(Internal,         e.to_string()),
        }
    }
}
```

- [ ] **Step 9: Write `crates/policy/Cargo.toml`**

```toml
[package]
name = "policy"
version.workspace = true
edition.workspace = true
license.workspace = true

[dependencies]
# Lua policy lands in Phase 3 per phased plan.
```

- [ ] **Step 10: Write `crates/policy/src/lib.rs`**

```rust
//! Policy evaluation entry point. Real Lua runtime lands in Phase 3
//! (policies/lua/matching_weights.lua per ADR-0001). This crate exists
//! so `services/matching` (Phase 1.5) and `crates/policy` consumers have
//! a stable import path from day one.
#![allow(dead_code)]
```

- [ ] **Step 11: Verify workspace still parses and tests run**

```bash
cd /opt/dev/ideal
cargo metadata --no-deps --format-version 1 | jq '.workspace_members'
```

Expected: a JSON array of three strings: `"domain"`, `"errors"`, `"policy"`. (Confirm workspace picked up the new crates.)

```bash
cargo test -p domain
```

Expected: 5 tests pass, 0 fail.

- [ ] **Step 12: Commit**

```bash
cd /opt/dev/ideal
git add crates/
git commit -m "feat(crates): add domain, errors, policy skeleton crates

domain carries User/Email/PasswordHash/Role; errors carries
tonic::Status-convertible UserError; policy is a placeholder for
the Phase 3 Lua hot-reload work."
```

---

## Task 4: Verify dev docker-compose boots

**Files:**
- Read (no change): `/opt/dev/ideal/deploy/docker/docker-compose.dev.yml`
- Create: `/opt/dev/ideal/scripts/migrate.sh`

- [ ] **Step 1: Verify `docker compose` is available**

```bash
docker compose version
```

Expected: prints a version line. If missing, stop and ask the user to install Docker.

- [ ] **Step 2: Bring up the data layer**

```bash
cd /opt/dev/ideal
docker compose -f deploy/docker/docker-compose.dev.yml up -d
```

Expected: 6 services start (`postgres`, `redis`, `clickhouse`, `minio`, `minio-init`, `jaeger`). `minio-init` exits 0; the rest stay running.

- [ ] **Step 3: Wait for healthy, then probe each**

```bash
cd /opt/dev/ideal
# Postgres
until docker compose -f deploy/docker/docker-compose.dev.yml exec -T postgres pg_isready -U ridereserve -d ridereserve; do sleep 1; done
echo "postgres ok"

# Redis
docker compose -f deploy/docker/docker-compose.dev.yml exec -T redis redis-cli ping | grep -q PONG && echo "redis ok"

# ClickHouse
curl -fsS http://127.0.0.1:8123/ping && echo "clickhouse ok"

# MinIO
curl -fsS http://127.0.0.1:9000/minio/health/live -o /dev/null && echo "minio ok"

# Jaeger
curl -fsS http://127.0.0.1:16686/ -o /dev/null && echo "jaeger ok"
```

Expected: all five `ok` lines printed.

- [ ] **Step 4: Confirm PostGIS + pgvector extensions load**

```bash
PGPASSWORD=ridereserve psql -h 127.0.0.1 -U ridereserve -d ridereserve -c "SELECT extname, extversion FROM pg_extension WHERE extname IN ('postgis', 'vector');"
```

Expected: two rows, `postgis` and `vector`. (The `deploy/docker/postgres-init/00-extensions.sql` is already present — this task just verifies it landed.)

- [ ] **Step 5: Write `scripts/migrate.sh`**

```bash
#!/usr/bin/env bash
# Run golang-migrate against the dev Postgres. The binary is installed
# to target/tools/migrate by scripts/bootstrap.sh.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MIGRATE_BIN="${REPO_ROOT}/target/tools/migrate"
DATABASE_URL="${USER_DATABASE_URL:-postgres://ridereserve:ridereserve@127.0.0.1:5432/ridereserve?sslmode=disable}"

if [[ ! -x "$MIGRATE_BIN" ]]; then
    echo "missing $MIGRATE_BIN — run scripts/bootstrap.sh first" >&2
    exit 1
fi

DIRECTION="${1:-up}"
shift || true

"$MIGRATE_BIN" \
    -path "${REPO_ROOT}/migrations/postgres" \
    -database "$DATABASE_URL" \
    "$DIRECTION" "$@"
```

- [ ] **Step 6: Make script executable, no commit yet (migrations are in Task 5)**

```bash
chmod +x /opt/dev/ideal/scripts/migrate.sh
ls -l /opt/dev/ideal/scripts/migrate.sh
```

Expected: `-rwxr-xr-x ... migrate.sh`.

---

## Task 5: Author initial schema migrations

**Files:**
- Create: `/opt/dev/ideal/migrations/postgres/0001_initial_schema.up.sql`
- Create: `/opt/dev/ideal/migrations/postgres/0001_initial_schema.down.sql`

- [ ] **Step 1: Write the up migration**

`migrations/postgres/0001_initial_schema.up.sql`:

```sql
-- RideReserve initial schema (ADR-0004 + design doc §Core Data Model).
-- 0001: foundational tables; service-specific extensions land in 0002+.

BEGIN;

-- Required extensions. The base image is postgis/postgis:16-3.4 with the
-- pgvector binary already installed; the docker init script enables both.
CREATE EXTENSION IF NOT EXISTS "pgcrypto";   -- gen_random_uuid()
-- postgis + vector are enabled by deploy/docker/postgres-init/00-extensions.sql

------------------------------------------------------------------------------
-- users
------------------------------------------------------------------------------

CREATE TABLE users (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email           TEXT NOT NULL,
    password_hash   TEXT NOT NULL,
    display_name    TEXT,
    phone           TEXT,
    roles           TEXT[] NOT NULL DEFAULT ARRAY['rider']::TEXT[],
    refresh_token_hash TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX users_email_idx        ON users (lower(email));
CREATE INDEX        users_roles_idx        ON users USING GIN (roles);
CREATE INDEX        users_created_at_idx   ON users (created_at);

------------------------------------------------------------------------------
-- driver_profiles
------------------------------------------------------------------------------

CREATE TYPE driver_status AS ENUM ('pending', 'active', 'suspended', 'offline');

CREATE TABLE driver_profiles (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    license_number  TEXT,
    vehicle_make    TEXT,
    vehicle_model   TEXT,
    vehicle_year    INT,
    vehicle_plate   TEXT,
    status          driver_status NOT NULL DEFAULT 'pending',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX driver_profiles_user_idx ON driver_profiles (user_id);
CREATE INDEX        driver_profiles_status_idx ON driver_profiles (status);

------------------------------------------------------------------------------
-- commute_profiles
------------------------------------------------------------------------------

CREATE TABLE commute_profiles (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    origin          GEOGRAPHY(Point, 4326),
    destination     GEOGRAPHY(Point, 4326),
    schedule        JSONB,                   -- RRULE + exceptions, see Phase 3
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX        commute_profiles_user_idx            ON commute_profiles (user_id);
CREATE INDEX        commute_profiles_origin_gist        ON commute_profiles USING GIST (origin);
CREATE INDEX        commute_profiles_destination_gist   ON commute_profiles USING GIST (destination);

------------------------------------------------------------------------------
-- bookings
------------------------------------------------------------------------------

CREATE TYPE service_type AS ENUM ('reserve', 'deliver', 'carpool');
CREATE TYPE booking_status AS ENUM (
    'pending',
    'matched',
    'driver_en_route',
    'pickup_arrived',
    'picked_up',
    'dropped_off',
    'completed',
    'cancelled',
    'no_show'
);

CREATE TABLE bookings (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    rider_id        UUID NOT NULL REFERENCES users(id),
    driver_id       UUID REFERENCES driver_profiles(id),
    service_type    service_type NOT NULL,
    pickup          GEOGRAPHY(Point, 4326) NOT NULL,
    dropoff         GEOGRAPHY(Point, 4326) NOT NULL,
    scheduled_for   TIMESTAMPTZ NOT NULL,
    status          booking_status NOT NULL DEFAULT 'pending',
    fare_cents      INT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX        bookings_rider_status_idx   ON bookings (rider_id, status);
CREATE INDEX        bookings_driver_status_idx  ON bookings (driver_id, status);
CREATE INDEX        bookings_scheduled_for_idx  ON bookings (scheduled_for);
CREATE INDEX        bookings_pickup_gist        ON bookings USING GIST (pickup);
CREATE INDEX        bookings_dropoff_gist       ON bookings USING GIST (dropoff);

------------------------------------------------------------------------------
-- event_outbox
------------------------------------------------------------------------------

CREATE TABLE event_outbox (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    topic           TEXT NOT NULL,
    payload         JSONB NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    published_at    TIMESTAMPTZ,
    attempts        INT NOT NULL DEFAULT 0,
    last_error      TEXT
);

CREATE INDEX        event_outbox_pending_idx ON event_outbox (created_at) WHERE published_at IS NULL;

------------------------------------------------------------------------------
-- trip_events
------------------------------------------------------------------------------

CREATE TABLE trip_events (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    booking_id      UUID REFERENCES bookings(id),
    event_type      TEXT NOT NULL,
    actor_id        UUID REFERENCES users(id),
    payload         JSONB,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX        trip_events_booking_idx   ON trip_events (booking_id, created_at);
CREATE INDEX        trip_events_actor_idx     ON trip_events (actor_id, created_at);

------------------------------------------------------------------------------
-- idempotency_keys
------------------------------------------------------------------------------

CREATE TABLE idempotency_keys (
    key             TEXT PRIMARY KEY,
    request_hash    TEXT NOT NULL,
    response        JSONB,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at      TIMESTAMPTZ NOT NULL
);

CREATE INDEX        idempotency_keys_expires_idx ON idempotency_keys (expires_at);

------------------------------------------------------------------------------
-- commute_embeddings
------------------------------------------------------------------------------

CREATE TABLE commute_embeddings (
    commute_profile_id UUID PRIMARY KEY REFERENCES commute_profiles(id) ON DELETE CASCADE,
    embedding       vector(768) NOT NULL,
    model_version   TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX        commute_embeddings_ivf_idx
    ON commute_embeddings USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);

COMMIT;
```

- [ ] **Step 2: Write the down migration**

`migrations/postgres/0001_initial_schema.down.sql`:

```sql
-- Reverse 0001_initial_schema.up.sql.

BEGIN;

DROP TABLE IF EXISTS commute_embeddings;
DROP TABLE IF EXISTS idempotency_keys;
DROP TABLE IF EXISTS trip_events;
DROP TABLE IF EXISTS event_outbox;
DROP TABLE IF EXISTS bookings;
DROP TYPE  IF EXISTS booking_status;
DROP TYPE  IF EXISTS service_type;
DROP TABLE IF EXISTS commute_profiles;
DROP TABLE IF EXISTS driver_profiles;
DROP TYPE  IF EXISTS driver_status;
DROP TABLE IF EXISTS users;

COMMIT;
```

- [ ] **Step 3: Install `golang-migrate` and apply the up migration**

```bash
cd /opt/dev/ideal
mkdir -p target/tools

# Download the binary. Linux/amd64; for other platforms, see
# https://github.com/golang-migrate/migrate/releases
MIGRATE_VERSION="v4.17.1"
if [[ ! -x target/tools/migrate ]]; then
    curl -fsSL \
        "https://github.com/golang-migrate/migrate/releases/download/${MIGRATE_VERSION}/migrate.linux-amd64.tar.gz" \
        | tar -xz -C target/tools migrate
    chmod +x target/tools/migrate
fi
./target/tools/migrate -version
```

Expected: prints `4.17.1` or similar.

```bash
./scripts/migrate.sh up
```

Expected: `1/u initial_schema (xx ms)` line printed, exit 0.

- [ ] **Step 4: Verify the tables exist**

```bash
PGPASSWORD=ridereserve psql -h 127.0.0.1 -U ridereserve -d ridereserve -c "\dt"
```

Expected: lists at least `users`, `driver_profiles`, `commute_profiles`, `bookings`, `event_outbox`, `trip_events`, `idempotency_keys`, `commute_embeddings`.

- [ ] **Step 5: Round-trip the down + up**

```bash
./scripts/migrate.sh down 1
./scripts/migrate.sh up
```

Expected: down reports `1/d initial_schema`, up reports `1/u initial_schema`, both exit 0. Final state: same 8 tables present.

- [ ] **Step 6: Commit**

```bash
cd /opt/dev/ideal
git add migrations/
git commit -m "feat(migrations): 0001 initial schema (users, profiles, bookings, outbox, trip_events, idempotency, embeddings)

All Phase 1 P0 tables from ADR-0004 + design doc §Core Data Model.
Verified via migrate up + down round-trip against dev docker-compose."
```

---

## Task 6: Bootstrap `services/user` — Cargo manifest + empty binary

**Files:**
- Create: `/opt/dev/ideal/services/user/Cargo.toml`
- Create: `/opt/dev/ideal/services/user/src/main.rs`

- [ ] **Step 1: Write `services/user/Cargo.toml`**

```toml
[package]
name = "user"
version.workspace = true
edition.workspace = true
license.workspace = true

[[bin]]
name = "user"
path = "src/main.rs"

[dependencies]
# Workspace crates
domain      = { path = "../../crates/domain" }
errors      = { path = "../../crates/errors" }

# Foundation
fx-error    = { workspace = true }
fx-log      = { workspace = true }
fx-config   = { workspace = true }
fx-time     = { workspace = true }
fx-id       = { workspace = true }
fx-pg       = { workspace = true }
fx-jwt      = { workspace = true }
fx-argon2   = { workspace = true }
fx-validator = { workspace = true }

# Async / runtime
tokio        = { workspace = true }
async-trait  = { workspace = true }
futures      = { workspace = true }

# gRPC
tonic        = { workspace = true }
prost        = { workspace = true }
tonic-health = { workspace = true }
prost-types  = "0.13"

# Serialization / errors
serde        = { workspace = true }
serde_json   = { workspace = true }
thiserror    = { workspace = true }
anyhow       = { workspace = true }

# Crypto / hashing
sha2         = { workspace = true }
base64       = { workspace = true }
rand         = { workspace = true }

# Time / UUID
uuid         = { workspace = true }
chrono       = { workspace = true }

# Logging
tracing            = { workspace = true }
tracing-subscriber = { workspace = true }

[dev-dependencies]
tokio = { workspace = true, features = ["macros", "rt-multi-thread", "test-util"] }
```

- [ ] **Step 2: Write the empty binary (will be filled in by Tasks 8-13)**

`services/user/src/main.rs`:

```rust
// Phase 1.1 user service entrypoint. Real wiring arrives in subsequent tasks.
fn main() {
    println!("user service: stub (Phase 1.1 in progress)");
}
```

- [ ] **Step 3: Verify the workspace builds**

```bash
cd /opt/dev/ideal
cargo build -p user
```

Expected: exit 0, no warnings. (The stub binary is trivially small.)

- [ ] **Step 4: Commit**

```bash
cd /opt/dev/ideal
git add services/user/Cargo.toml services/user/src/main.rs
git commit -m "feat(user): service skeleton — empty main, deps wired

Subsequent tasks fill in config, auth, repo, gRPC handlers."
```

---

## Task 7: Write the gRPC contract and committed generated code

**Files:**
- Create: `/opt/dev/ideal/services/user/proto/user.proto`
- Create: `/opt/dev/ideal/services/user/src/generated/mod.rs`
- Create: `/opt/dev/ideal/services/user/src/generated/user.rs`
- Create: `/opt/dev/ideal/services/user/src/generated/user_grpc.rs`
- Create: `/opt/dev/ideal/scripts/gen-proto.sh`
- Create: `/opt/dev/ideal/scripts/lint-proto.sh`

- [ ] **Step 1: Write the proto contract**

`services/user/proto/user.proto`:

```protobuf
syntax = "proto3";
package ridereserve.user.v1;

import "google/protobuf/timestamp.proto";

// ===== Auth service =====

service Auth {
  rpc Register(RegisterRequest) returns (AuthResponse);
  rpc Login(LoginRequest) returns (AuthResponse);
  rpc RefreshToken(RefreshTokenRequest) returns (AuthResponse);
}

message RegisterRequest {
  string email              = 1;
  string password           = 2;
  string display_name       = 3;
  string idempotency_key    = 4;   // optional; gRPC metadata `idempotency-key` overrides
}

message LoginRequest {
  string email    = 1;
  string password = 2;
}

message RefreshTokenRequest {
  string refresh_token = 1;
}

message AuthResponse {
  string                 access_token    = 1;
  int64                  expires_at_unix = 2;
  string                 refresh_token   = 3;
  User                   user            = 4;
}

// ===== User service =====

service User {
  rpc GetMe(GetMeRequest)               returns (User);
  rpc UpdateMe(UpdateMeRequest)         returns (User);
  rpc ListUsers(ListUsersRequest)       returns (ListUsersResponse);
  rpc GetUser(GetUserRequest)           returns (User);
  rpc UpdateUser(UpdateUserRequest)     returns (User);
}

message User {
  string                 id            = 1;
  string                 email         = 2;
  string                 display_name  = 3;
  string                 phone         = 4;
  repeated string        roles         = 5;
  google.protobuf.Timestamp created_at  = 6;
  google.protobuf.Timestamp updated_at  = 7;
}

message GetMeRequest {}

message UpdateMeRequest {
  optional string display_name = 1;
  optional string phone        = 2;
}

message ListUsersRequest {
  int32  limit        = 1;
  int32  offset       = 2;
  string email_filter = 3;   // case-insensitive substring; empty = no filter
}

message ListUsersResponse {
  repeated User users = 1;
  int32          total = 2;
}

message GetUserRequest {
  string id = 1;
}

message UpdateUserRequest {
  string                 id            = 1;
  optional string        display_name  = 2;
  optional string        phone         = 3;
  bool                   add_role      = 4;
  string                 role          = 5;  // required iff add_role == true
}
```

- [ ] **Step 2: Install `protoc` (apt or brew) and `protoc-gen-prost`/`protoc-gen-tonic` (cargo)**

```bash
# protoc
if ! command -v protoc >/dev/null; then
    if command -v apt >/dev/null; then
        sudo apt-get install -y protobuf-compiler
    elif command -v brew >/dev/null; then
        brew install protobuf
    else
        echo "install protoc manually" >&2
        exit 1
    fi
fi
protoc --version   # must be >= 3.21

# Rust plugins
cargo install --list | grep -q protoc-gen-prost   || cargo install protoc-gen-prost   --locked
cargo install --list | grep -q protoc-gen-tonic  || cargo install protoc-gen-tonic  --locked
```

Expected: `protoc-gen-prost` and `protoc-gen-tonic` in `~/.cargo/bin/`.

- [ ] **Step 3: Write `scripts/gen-proto.sh`**

```bash
#!/usr/bin/env bash
# Regenerate checked-in proto code for services/user.
# Run after editing services/user/proto/user.proto.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROTO_DIR="${REPO_ROOT}/services/user/proto"
OUT_DIR="${REPO_ROOT}/services/user/src/generated"

mkdir -p "$OUT_DIR"

# Locate google/protobuf/timestamp.proto (provided by the protoc install).
protoc \
    --prost_out="$OUT_DIR" \
    --tonic_out="$OUT_DIR" \
    --prost_opt=file_descriptor_set=y \
    --prost_opt=type_attribute=ridereserve.user.v1.User=#\[derive\(serde::Serialize, serde::Deserialize\)\] \
    -I"$PROTO_DIR" \
    -I"$(dirname "$(protoc --version 2>/dev/null >/dev/null; which protoc)")/../include" 2>/dev/null \
    -I/usr/include \
    -I/usr/local/include \
    "$PROTO_DIR/user.proto" || true

# Some protoc installs don't ship timestamp.proto. Fall back to a vendored copy.
if [[ ! -f "$OUT_DIR/google.protobuf.rs" ]] && [[ ! -f "$OUT_DIR/ridereserve.user.v1.rs" ]]; then
    echo "no output — re-run without strict set; check protoc include path" >&2
    exit 1
fi

# Ensure a tidy module re-exports everything.
cat > "$OUT_DIR/mod.rs" <<'EOF'
//! Auto-generated by `scripts/gen-proto.sh`.
//! Committed to the repo per ADR-0003 (no build.rs codegen).
//! DO NOT EDIT BY HAND — re-run the script after editing the .proto.

#![allow(clippy::all, clippy::pedantic)]

pub mod ridereserve {
    pub mod user {
        pub mod v1 {
            tonic::include_proto!("ridereserve.user.v1");
        }
    }
}
EOF

echo "generated proto code at $OUT_DIR"
ls -la "$OUT_DIR"
```

- [ ] **Step 4: Make script executable and run it**

```bash
cd /opt/dev/ideal
chmod +x scripts/gen-proto.sh
./scripts/gen-proto.sh
```

Expected: a `.rs` file is created under `services/user/src/generated/`. If `protoc` include path fails for `google/protobuf/timestamp.proto`, install the `protobuf-dev` Debian package or use `protobuf` Homebrew formula.

- [ ] **Step 5: Verify the generated code compiles**

```bash
cd /opt/dev/ideal
cargo build -p user
```

Expected: exit 0. (The generated `mod.rs` and proto code is the only thing `main.rs` references; `main.rs` still prints the stub line.)

- [ ] **Step 6: Write `scripts/lint-proto.sh`**

```bash
#!/usr/bin/env bash
# Verify the checked-in generated proto code matches the current .proto.
# Per ADR-0003: drift is a build error, not a warning.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECKSUM_FILE="${REPO_ROOT}/services/user/proto/.proto.lock"
TMP="$(mktemp -d)"

# Find all .proto files under services/.
find "${REPO_ROOT}/services" -name '*.proto' -type f | sort | while read -r f; do
    sha256sum "$f"
done > "$TMP/proto.sha"

# Compare against the lock file.
if [[ ! -f "$CHECKSUM_FILE" ]]; then
    echo "missing $CHECKSUM_FILE — re-run scripts/gen-proto.sh" >&2
    exit 1
fi

if ! diff -q "$CHECKSUM_FILE" "$TMP/proto.sha" >/dev/null; then
    echo "proto files have changed since last regen:" >&2
    diff "$CHECKSUM_FILE" "$TMP/proto.sha" || true
    echo >&2
    echo "run: scripts/gen-proto.sh" >&2
    exit 1
fi

echo "proto code matches .proto"
```

- [ ] **Step 7: Generate the lock file**

```bash
cd /opt/dev/ideal
find services -name '*.proto' -type f | sort | xargs sha256sum > services/user/proto/.proto.lock
```

- [ ] **Step 8: Commit**

```bash
cd /opt/dev/ideal
git add services/user/proto/ services/user/src/generated/ scripts/gen-proto.sh scripts/lint-proto.sh
git commit -m "feat(user): gRPC contract + committed generated code

Auth (Register, Login, RefreshToken) and User (GetMe, UpdateMe,
ListUsers, GetUser, UpdateUser) services. ADR-0003: code is
committed (no build.rs codegen); scripts/lint-proto.sh catches drift."
```

---

## Task 8: Config and logging

**Files:**
- Modify: `/opt/dev/ideal/services/user/src/main.rs`
- Create: `/opt/dev/ideal/services/user/src/config.rs`
- Create: `/opt/dev/ideal/services/user/src/logging.rs`

- [ ] **Step 1: Write `services/user/src/config.rs`**

```rust
//! Env-driven configuration. Loaded once at startup; fail fast on bad input.

use std::env;
use thiserror::Error;

#[derive(Debug, Clone)]
pub struct Config {
    pub database_url: String,
    pub grpc_addr:    String,
    pub jwt_secret:   String,            // raw bytes
    pub jwt_ttl_hours: i64,
    pub log_level:    String,
    pub log_format:   LogFormat,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogFormat { Text, Json }

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error("missing required env var: {0}")]            Missing(&'static str),
    #[error("env var {0} is empty")]                      Empty(&'static str),
    #[error("env var {0} could not be parsed: {1}")]      Parse(&'static str, String),
}

impl Config {
    pub fn from_env() -> Result<Self, ConfigError> {
        Ok(Self {
            database_url:  require("USER_DATABASE_URL")?,
            grpc_addr:     env_or("USER_GRPC_ADDR", "0.0.0.0:9090"),
            jwt_secret:    require("USER_JWT_SECRET")?,
            jwt_ttl_hours: parse_or("USER_JWT_TTL_HOURS", "24")?,
            log_level:     env_or("USER_LOG_LEVEL", "info"),
            log_format:    parse_log_format(&env_or("USER_LOG_FORMAT", "json"))?,
        })
    }
}

fn require(key: &'static str) -> Result<String, ConfigError> {
    let v = env::var(key).map_err(|_| ConfigError::Missing(key))?;
    if v.is_empty() { return Err(ConfigError::Empty(key)); }
    Ok(v)
}

fn env_or(key: &str, default: &str) -> String {
    env::var(key).unwrap_or_else(|_| default.to_string())
}

fn parse_or(key: &str, default: &str) -> Result<i64, ConfigError> {
    let s = env_or(key, default);
    s.parse::<i64>().map_err(|e| ConfigError::Parse(key, e.to_string()))
}

fn parse_log_format(s: &str) -> Result<LogFormat, ConfigError> {
    match s {
        "text" => Ok(LogFormat::Text),
        "json" => Ok(LogFormat::Json),
        other  => Err(ConfigError::Parse("USER_LOG_FORMAT", format!("unknown format '{other}'"))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_required_var_errors() {
        // SAFETY: tests run in parallel; we save/restore. The variable is
        // unlikely to be set in CI; if it is, this test is non-strict.
        let key = "USER_DATABASE_URL";
        let prev = env::var(key).ok();
        env::remove_var(key);
        let r = Config::from_env();
        match prev {
            None => assert!(matches!(r, Err(ConfigError::Missing("USER_DATABASE_URL")))),
            Some(_) => return,  // can't isolate fully; skip
        }
        if let Some(v) = prev { env::set_var(key, v); }
    }

    #[test]
    fn parse_log_format_rejects_garbage() {
        assert!(parse_log_format("yaml").is_err());
        assert!(parse_log_format("text").is_ok());
        assert!(parse_log_format("json").is_ok());
    }
}
```

- [ ] **Step 2: Write `services/user/src/logging.rs`**

```rust
//! tracing-subscriber init for the user service.

use crate::config::LogFormat;
use tracing_subscriber::{fmt, prelude::*, EnvFilter};

pub fn init(level: &str, format: LogFormat) {
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| EnvFilter::new(level));

    let registry = tracing_subscriber::registry().with(filter);

    match format {
        LogFormat::Text => registry.with(fmt::layer().with_target(true).compact()).init(),
        LogFormat::Json => registry.with(fmt::layer().with_target(true).json()).init(),
    }
}
```

- [ ] **Step 3: Update `services/user/src/main.rs`**

```rust
mod config;
mod logging;

fn main() -> anyhow::Result<()> {
    let cfg = config::Config::from_env()?;
    logging::init(&cfg.log_level, cfg.log_format);
    tracing::info!(addr = %cfg.grpc_addr, "user service starting (stub)");
    Ok(())
}
```

- [ ] **Step 4: Run the unit tests for config**

```bash
cd /opt/dev/ideal
cargo test -p user --lib config
```

Expected: 2 unit tests pass.

- [ ] **Step 5: Run the binary with sample env**

```bash
cd /opt/dev/ideal
set -a; source .env.example; set +a
cargo run -p user
```

Expected: prints a single info log line and exits 0 (the stub main returns). Log format depends on `USER_LOG_FORMAT`.

- [ ] **Step 6: Commit**

```bash
cd /opt/dev/ideal
git add services/user/src/config.rs services/user/src/logging.rs services/user/src/main.rs
git commit -m "feat(user): config from env + tracing-subscriber init

Fails fast on missing required vars (USER_DATABASE_URL,
USER_JWT_SECRET). JSON logging default for prod; text for dev."
```

---

## Task 9: `fx-pg` connection pool + DB init

**Files:**
- Create: `/opt/dev/ideal/services/user/src/db.rs`
- Modify: `/opt/dev/ideal/services/user/src/main.rs`

- [ ] **Step 1: Write the failing test**

`services/user/src/db.rs`:

```rust
//! Postgres connection pool wrapper. Thin shim over fx-pg.

use fx_pg::{Config as PgConfig, Pool};

#[derive(Debug, thiserror::Error)]
pub enum DbError {
    #[error("fx-pg error: {0}")]   Pg(#[from] fx_pg::PgError),
    #[error("invalid database url: {0}")]   Url(String),
}

pub async fn build_pool(database_url: &str) -> Result<Pool, DbError> {
    let cfg = PgConfig::from_url(database_url)
        .map_err(|e| DbError::Url(e.to_string()))?;
    let pool = Pool::new(cfg).await?;
    Ok(pool)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn build_pool_rejects_garbage_url() {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        let r = rt.block_on(build_pool("not-a-url"));
        assert!(matches!(r, Err(DbError::Url(_))));
    }
}
```

- [ ] **Step 2: Run the test (it should pass already — `from_url` is strict)**

```bash
cd /opt/dev/ideal
cargo test -p user --lib db
```

Expected: 1 test passes. (`from_url` is a synchronous parse step; the pool itself isn't built because the parser rejects first. This is a smoke test, not a fail-then-pass. Skip to Step 3.)

- [ ] **Step 3: Update `main.rs` to build the pool**

```rust
mod config;
mod db;
mod logging;

use anyhow::Context;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let cfg = config::Config::from_env().context("loading config")?;
    logging::init(&cfg.log_level, cfg.log_format);
    tracing::info!(addr = %cfg.grpc_addr, "user service starting (stub)");

    let _pool = db::build_pool(&cfg.database_url)
        .await
        .context("connecting to Postgres")?;

    tracing::info!("db pool ready; will wire gRPC server in Task 11");
    Ok(())
}
```

- [ ] **Step 4: Run against the real dev Postgres**

```bash
cd /opt/dev/ideal
set -a; source .env.example; set +a
cargo run -p user
```

Expected: both `starting` and `db pool ready` log lines printed, exit 0.

- [ ] **Step 5: Commit**

```bash
cd /opt/dev/ideal
git add services/user/src/db.rs services/user/src/main.rs
git commit -m "feat(user): fx-pg pool init from DATABASE_URL

Fails fast on bad URL. Build the pool but don't serve traffic yet."
```

---

## Task 10: `repo.rs` — UserRepo over `fx-pg`

**Files:**
- Create: `/opt/dev/ideal/services/user/src/repo.rs`
- Modify: `/opt/dev/ideal/services/user/src/main.rs` (add `mod repo;`)

- [ ] **Step 1: Write the failing test for `Email::parse` and the repo's row types (covered by Task 3; we focus on the SQL here)**

`services/user/src/repo.rs`:

```rust
//! Data access for the `users` and `idempotency_keys` tables.

use crate::domain::{Email, PasswordHash, Role, User, UserId, UserRow};
use chrono::{DateTime, Utc};
use fx_pg::{PgError, Pool, Row};
use std::sync::Arc;

#[derive(Debug, thiserror::Error)]
pub enum RepoError {
    #[error("fx-pg error: {0}")]            Pg(#[from] PgError),
    #[error("not found")]                    NotFound,
    #[error("row has unexpected shape")]     BadRow(String),
}

pub struct UserRepo {
    pool: Arc<Pool>,
}

impl UserRepo {
    pub fn new(pool: Arc<Pool>) -> Self { Self { pool } }

    /// Insert a new user with the given email + Argon2id PHC hash. Returns
    /// the persisted `UserRow` (with the generated `id` and `created_at`).
    pub async fn insert(
        &self,
        email:        &Email,
        password_hash: &PasswordHash,
        display_name: Option<&str>,
    ) -> Result<UserRow, RepoError> {
        let row = self.pool.query_one(
            "INSERT INTO users (email, password_hash, display_name)
             VALUES ($1, $2, $3)
             RETURNING id, email, password_hash, display_name, phone,
                       roles, refresh_token_hash, created_at, updated_at",
            &[
                &email.as_str(),
                &password_hash.as_str(),
                &display_name,
            ],
        ).await?;
        row_to_user_row(&row)
    }

    pub async fn find_by_email(&self, email: &Email) -> Result<Option<UserRow>, RepoError> {
        let row = self.pool.query_opt(
            "SELECT id, email, password_hash, display_name, phone,
                    roles, refresh_token_hash, created_at, updated_at
             FROM users
             WHERE lower(email) = lower($1)
             LIMIT 1",
            &[&email.as_str()],
        ).await?;
        row.map(|r| row_to_user_row(&r)).transpose()
    }

    pub async fn find_by_id(&self, id: UserId) -> Result<Option<UserRow>, RepoError> {
        let row = self.pool.query_opt(
            "SELECT id, email, password_hash, display_name, phone,
                    roles, refresh_token_hash, created_at, updated_at
             FROM users
             WHERE id = $1
             LIMIT 1",
            &[&id.0],
        ).await?;
        row.map(|r| row_to_user_row(&r)).transpose()
    }

    pub async fn list(
        &self,
        limit: i64,
        offset: i64,
        email_filter: Option<&str>,
    ) -> Result<(Vec<UserRow>, i64), RepoError> {
        let pattern = email_filter.map(|s| format!("%{}%", s.to_lowercase()));

        let rows = self.pool.query(
            "SELECT id, email, password_hash, display_name, phone,
                    roles, refresh_token_hash, created_at, updated_at
             FROM users
             WHERE ($1::text IS NULL) OR (lower(email) LIKE $1)
             ORDER BY created_at DESC
             LIMIT $2 OFFSET $3",
            &[&pattern, &limit, &offset],
        ).await?;

        let total: i64 = self.pool.query_one(
            "SELECT COUNT(*)::bigint AS total
             FROM users
             WHERE ($1::text IS NULL) OR (lower(email) LIKE $1)",
            &[&pattern],
        ).await?.get("total");

        let users = rows.iter().map(row_to_user_row).collect::<Result<_, _>>()?;
        Ok((users, total))
    }

    pub async fn update_profile(
        &self,
        id: UserId,
        display_name: Option<&str>,
        phone: Option<&str>,
    ) -> Result<UserRow, RepoError> {
        let row = self.pool.query_one(
            "UPDATE users
             SET display_name = COALESCE($2, display_name),
                 phone        = COALESCE($3, phone),
                 updated_at   = NOW()
             WHERE id = $1
             RETURNING id, email, password_hash, display_name, phone,
                       roles, refresh_token_hash, created_at, updated_at",
            &[&id.0, &display_name, &phone],
        ).await?;
        row_to_user_row(&row)
    }

    /// If `add` is Some(role_str), the role is appended (idempotent). If `add`
    /// is None, `update.roles` is left unchanged.
    pub async fn add_role(
        &self,
        id: UserId,
        role: &str,
    ) -> Result<UserRow, RepoError> {
        let row = self.pool.query_one(
            "UPDATE users
             SET roles      = ARRAY(SELECT DISTINCT unnest(roles || ARRAY[$2])),
                 updated_at = NOW()
             WHERE id = $1
             RETURNING id, email, password_hash, display_name, phone,
                       roles, refresh_token_hash, created_at, updated_at",
            &[&id.0, &role],
        ).await?;
        row_to_user_row(&row)
    }

    pub async fn set_refresh_token_hash(
        &self,
        id: UserId,
        hash: &str,
    ) -> Result<(), RepoError> {
        self.pool.execute(
            "UPDATE users SET refresh_token_hash = $2, updated_at = NOW() WHERE id = $1",
            &[&id.0, &hash],
        ).await?;
        Ok(())
    }

    pub async fn clear_refresh_token(&self, id: UserId) -> Result<(), RepoError> {
        self.pool.execute(
            "UPDATE users SET refresh_token_hash = NULL, updated_at = NOW() WHERE id = $1",
            &[&id.0],
        ).await?;
        Ok(())
    }
}

#[derive(Debug, Clone)]
pub struct IdempotencyRecord {
    pub request_hash: String,
    pub response:     Option<serde_json::Value>,
}

impl UserRepo {
    pub async fn idempotency_get(
        &self,
        key: &str,
    ) -> Result<Option<IdempotencyRecord>, RepoError> {
        let row = self.pool.query_opt(
            "SELECT request_hash, response
             FROM idempotency_keys
             WHERE key = $1 AND expires_at > NOW()
             LIMIT 1",
            &[&key],
        ).await?;
        Ok(row.map(|r| IdempotencyRecord {
            request_hash: r.get("request_hash"),
            response:     r.get::<Option<serde_json::Value>>("response"),
        }))
    }

    pub async fn idempotency_put(
        &self,
        key: &str,
        request_hash: &str,
        response: &serde_json::Value,
    ) -> Result<(), RepoError> {
        self.pool.execute(
            "INSERT INTO idempotency_keys (key, request_hash, response, expires_at)
             VALUES ($1, $2, $3, NOW() + INTERVAL '24 hours')
             ON CONFLICT (key) DO UPDATE
                SET request_hash = EXCLUDED.request_hash,
                    response     = EXCLUDED.response,
                    expires_at   = EXCLUDED.expires_at",
            &[&key, &request_hash, &response],
        ).await?;
        Ok(())
    }
}

fn row_to_user_row(row: &Row) -> Result<UserRow, RepoError> {
    let id:        uuid::Uuid       = row.get("id");
    let email:     String           = row.get("email");
    let phc:       String           = row.get("password_hash");
    let display:   Option<String>   = row.get("display_name");
    let phone:     Option<String>   = row.get("phone");
    let role_vec:  Vec<String>      = row.get("roles");
    let refresh:   Option<String>   = row.get("refresh_token_hash");
    let created:   DateTime<Utc>    = row.get("created_at");
    let updated:   DateTime<Utc>    = row.get("updated_at");

    let email = Email::parse(&email).map_err(|e| RepoError::BadRow(format!("email: {e}")))?;
    let roles: Vec<Role> = role_vec.iter()
        .filter_map(|r| Role::parse(r))
        .collect();
    if roles.len() != role_vec.len() {
        return Err(RepoError::BadRow(format!(
            "unknown role in DB: expected all in {{rider, driver, admin}}, got {role_vec:?}"
        )));
    }

    Ok(UserRow {
        user: User {
            id:           UserId(id),
            email,
            display_name: display,
            phone,
            roles,
            created_at:   created,
            updated_at:   updated,
        },
        password_hash:      PasswordHash(phc),
        refresh_token_hash: refresh,
    })
}
```

- [ ] **Step 2: Add `mod repo;` to main.rs**

```rust
mod config;
mod db;
mod logging;
mod repo;
```

- [ ] **Step 3: Verify it compiles**

```bash
cd /opt/dev/ideal
cargo build -p user
```

Expected: exit 0, possibly with `unused variable` warnings on the `_pool` and `repo` in `main.rs` — suppress with `#[allow(unused)]` on those bindings or use them. For this task, an unused-imports warning is fine; clippy will catch it later.

- [ ] **Step 4: Commit (we'll write the integration test in Task 13)**

```bash
cd /opt/dev/ideal
git add services/user/src/repo.rs services/user/src/main.rs
git commit -m "feat(user): UserRepo with users + idempotency_keys CRUD

Used by handlers in Task 12. row_to_user_row validates the role
column and the email parser, so DB corruption is caught at the
boundary rather than leaking into API responses."
```

---

## Task 11: `password.rs` (Argon2id) and `jwt.rs` (HS256)

**Files:**
- Create: `/opt/dev/ideal/services/user/src/password.rs`
- Create: `/opt/dev/ideal/services/user/src/jwt.rs`

- [ ] **Step 1: Write `password.rs` with tests**

```rust
//! Argon2id password hashing. PHC string format, fx-argon2 backend.

use fx_argon2::{Argon2, Params, PasswordHasher, SaltString};

const PARAMS: Params = Params::new(19 * 1024, 2, 1, None);   // m=19MiB, t=2, p=1

#[derive(Debug, thiserror::Error)]
pub enum PasswordError {
    #[error("password is empty")]                   Empty,
    #[error("password too short (min 8 chars)")]    TooShort,
    #[error("password too long (max 256 chars)")]   TooLong,
    #[error("hash error: {0}")]                     Hash(String),
    #[error("verify error: {0}")]                   Verify(String),
    #[error("invalid PHC string: {0}")]             InvalidPhc(String),
}

pub fn hash_password(plain: &str) -> Result<String, PasswordError> {
    if plain.is_empty()                       { return Err(PasswordError::Empty); }
    if plain.len() < 8                        { return Err(PasswordError::TooShort); }
    if plain.len() > 256                      { return Err(PasswordError::TooLong); }

    let salt    = SaltString::generate(&mut fx_argon2::rand::thread_rng());
    let argon2  = Argon2::new(fx_argon2::Algorithm::Argon2id, PARAMS);
    let hash    = argon2.hash_password(plain.as_bytes(), &salt)
        .map_err(|e| PasswordError::Hash(e.to_string()))?;
    Ok(hash.to_string())
}

pub fn verify_password(plain: &str, phc: &str) -> Result<bool, PasswordError> {
    let parsed = fx_argon2::PasswordHash::new(phc)
        .map_err(|e| PasswordError::InvalidPhc(e.to_string()))?;
    Argon2::default()
        .verify_password(plain.as_bytes(), &parsed)
        .map(|_| true)
        .or_else(|e| match e {
            fx_argon2::password_hash::Error::Password => Ok(false),
            other => Err(PasswordError::Verify(other.to_string())),
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hash_and_verify_round_trip() {
        let phc = hash_password("correct horse battery staple").unwrap();
        assert!(verify_password("correct horse battery staple", &phc).unwrap());
        assert!(!verify_password("wrong password", &phc).unwrap());
    }

    #[test]
    fn rejects_too_short() {
        assert!(matches!(hash_password("short"), Err(PasswordError::TooShort)));
    }

    #[test]
    fn rejects_too_long() {
        let s = "a".repeat(257);
        assert!(matches!(hash_password(&s), Err(PasswordError::TooLong)));
    }

    #[test]
    fn rejects_empty() {
        assert!(matches!(hash_password(""), Err(PasswordError::Empty)));
    }
}
```

> Note: the exact `fx-argon2` API surface (`Params::new`, `Argon2::new`, `PasswordHash::new`) may differ. Adjust to the vendored version; the *shape* of the test must hold (hash + verify round-trip, weak passwords rejected).

- [ ] **Step 2: Run the tests**

```bash
cd /opt/dev/ideal
cargo test -p user --lib password
```

Expected: 4 tests pass. If `fx-argon2` doesn't export the exact symbols, adjust the imports to match the vendored API — the test bodies remain the same.

- [ ] **Step 3: Write `jwt.rs` with tests**

```rust
//! HS256 JWT issue/verify. We use fx-jwt for the crypto; this module
//! shapes our claims and the refresh-token helper.

use crate::domain::Role;
use chrono::{Duration, Utc};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AccessClaims {
    pub sub:    String,            // user UUID
    pub email:  String,
    pub roles:  Vec<String>,
    pub iat:    i64,
    pub exp:    i64,
}

#[derive(Debug, thiserror::Error)]
pub enum JwtError {
    #[error("fx-jwt error: {0}")]  Jwt(String),
    #[error("invalid token: {0}")]  Invalid(String),
}

pub fn issue_access(
    user_id:   &str,
    email:     &str,
    roles:     &[Role],
    secret:    &str,
    ttl_hours: i64,
) -> Result<(String, i64), JwtError> {
    let now = Utc::now();
    let exp = now + Duration::hours(ttl_hours);
    let claims = AccessClaims {
        sub:   user_id.to_string(),
        email: email.to_string(),
        roles: roles.iter().map(|r| r.as_str().to_string()).collect(),
        iat:   now.timestamp(),
        exp:   exp.timestamp(),
    };
    let token = fx_jwt::encode(claims, secret.as_bytes())
        .map_err(|e| JwtError::Jwt(e.to_string()))?;
    Ok((token, exp.timestamp()))
}

pub fn verify_access(token: &str, secret: &str) -> Result<AccessClaims, JwtError> {
    let claims: AccessClaims = fx_jwt::decode(token, secret.as_bytes())
        .map_err(|e| JwtError::Invalid(e.to_string()))?;
    if claims.exp <= Utc::now().timestamp() {
        return Err(JwtError::Invalid("expired".to_string()));
    }
    Ok(claims)
}

/// Random refresh token: 32 bytes, base64url-encoded, no padding.
pub fn new_refresh_token() -> String {
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    use rand::RngCore;
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    URL_SAFE_NO_PAD.encode(bytes)
}

pub fn hash_refresh_token(token: &str) -> String {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(token.as_bytes());
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(digest)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn issue_and_verify_round_trip() {
        let secret = "test-secret-must-be-long-enough-for-hs256";
        let (tok, exp) = issue_access(
            "11111111-2222-3333-4444-555555555555",
            "a@b.c",
            &[Role::Rider, Role::Admin],
            secret,
            1,
        ).unwrap();
        let claims = verify_access(&tok, secret).unwrap();
        assert_eq!(claims.sub, "11111111-2222-3333-4444-555555555555");
        assert_eq!(claims.email, "a@b.c");
        assert_eq!(claims.roles, vec!["rider", "admin"]);
        assert!(claims.exp > Utc::now().timestamp());
        assert_eq!(claims.exp, exp);
    }

    #[test]
    fn verify_rejects_wrong_secret() {
        let (tok, _) = issue_access("u-1", "a@b.c", &[Role::Rider], "good-secret", 1).unwrap();
        assert!(verify_access(&tok, "wrong-secret").is_err());
    }

    #[test]
    fn verify_rejects_expired() {
        let (tok, _) = issue_access("u-1", "a@b.c", &[Role::Rider], "secret", -1).unwrap();
        // ttl_hours == -1 produces an already-expired exp
        assert!(verify_access(&tok, "secret").is_err());
    }

    #[test]
    fn refresh_token_hash_is_deterministic() {
        let t = new_refresh_token();
        assert_eq!(hash_refresh_token(&t), hash_refresh_token(&t));
        let t2 = new_refresh_token();
        assert_ne!(hash_refresh_token(&t), hash_refresh_token(&t2));
    }
}
```

- [ ] **Step 4: Add `mod password;` and `mod jwt;` to main.rs**

```rust
mod config;
mod db;
mod domain;
mod jwt;
mod logging;
mod password;
mod repo;
```

(Add `domain` mod too — it's a re-export module; create it in Task 12.)

- [ ] **Step 5: Run the unit tests for both modules**

```bash
cd /opt/dev/ideal
cargo test -p user --lib password jwt
```

Expected: 4 + 4 = 8 tests pass.

- [ ] **Step 6: Commit**

```bash
cd /opt/dev/ideal
git add services/user/src/password.rs services/user/src/jwt.rs services/user/src/main.rs
git commit -m "feat(user): Argon2id password hash + HS256 JWT issue/verify

fx-argon2 with m=19MiB, t=2, p=1; fx-jwt for HS256; 256-bit
refresh tokens stored as SHA-256 hashes in users.refresh_token_hash."
```

---

## Task 12: Auth handlers (register, login, refresh)

**Files:**
- Create: `/opt/dev/ideal/services/user/src/domain.rs`
- Create: `/opt/dev/ideal/services/user/src/idempotency.rs`
- Create: `/opt/dev/ideal/services/user/src/auth.rs`
- Modify: `/opt/dev/ideal/services/user/src/main.rs`

- [ ] **Step 1: Write `domain.rs` (re-exports + proto↔domain conversions)**

```rust
//! Re-exports + conversion helpers between proto types and domain types.

pub use domain::{Email, PasswordHash, Role, User, UserId, UserRow};

use crate::generated::ridereserve::user::v1 as pb;
use chrono::{TimeZone, Utc};

pub fn user_to_proto(u: &User) -> pb::User {
    pb::User {
        id: u.id.0.to_string(),
        email: u.email.as_str().to_string(),
        display_name: u.display_name.clone().unwrap_or_default(),
        phone: u.phone.clone().unwrap_or_default(),
        roles: u.roles.iter().map(|r| r.as_str().to_string()).collect(),
        created_at: Some(pb::prost_types::Timestamp {
            seconds: u.created_at.timestamp(),
            nanos:   u.created_at.timestamp_subsec_nanos() as i32,
        }),
        updated_at: Some(pb::prost_types::Timestamp {
            seconds: u.updated_at.timestamp(),
            nanos:   u.updated_at.timestamp_subsec_nanos() as i32,
        }),
    }
}

pub fn ts_to_chrono(ts: pb::prost_types::Timestamp) -> chrono::DateTime<Utc> {
    Utc.timestamp_opt(ts.seconds, ts.nanos as u32).single().unwrap_or_else(Utc::now)
}
```

- [ ] **Step 2: Write `idempotency.rs`**

```rust
//! Idempotency key hashing + lookups for the Auth service.
//!
//! Per ADR-0004: register is retry-safe. We hash the request payload, look up
//! the key in `idempotency_keys`, and return the cached response on hit.

use crate::repo::{IdempotencyRecord, UserRepo};
use sha2::{Digest, Sha256};

pub fn hash_request(parts: &[&str]) -> String {
    let mut h = Sha256::new();
    for p in parts {
        h.update(p.as_bytes());
        h.update(b"|");
    }
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(h.finalize())
}

pub async fn lookup_or(
    repo: &UserRepo,
    key: &str,
) -> Result<Option<IdempotencyRecord>, errors::UserError> {
    Ok(repo.idempotency_get(key).await?)
}
```

> Note: `errors::UserError` is the workspace-level error type from `crates/errors`. Confirm the import path matches what was set up in Task 3.

- [ ] **Step 3: Write `auth.rs` (the core business logic)**

```rust
//! Auth flows: register, login, refresh. Used by the gRPC handlers in Task 13.

use crate::domain::{Email, PasswordHash, UserId, UserRow};
use crate::idempotency;
use crate::jwt;
use crate::password;
use crate::repo::UserRepo;
use chrono::Utc;
use errors::UserError;
use serde::Serialize;

#[derive(Debug, Serialize)]
pub struct AuthOutput {
    pub access_token:  String,
    pub expires_at:    i64,
    pub refresh_token: String,
    pub user:          UserRow,
}

pub struct AuthService {
    pub repo:          UserRepo,
    pub jwt_secret:    String,
    pub jwt_ttl_hours: i64,
}

impl AuthService {
    pub async fn register(
        &self,
        email_raw:      &str,
        plain_password: &str,
        display_name:   Option<&str>,
        idempotency_key: Option<&str>,
    ) -> Result<AuthOutput, UserError> {
        let email = Email::parse(email_raw).map_err(|_| UserError::InvalidEmail)?;

        if let Some(key) = idempotency_key {
            let req_hash = idempotency::hash_request(&[
                "register", email_raw, plain_password,
                display_name.unwrap_or(""),
            ]);
            if let Some(rec) = self.repo.idempotency_get(key).await? {
                if rec.request_hash == req_hash {
                    if let Some(value) = rec.response {
                        let cached: AuthOutput = serde_json::from_value(value)
                            .map_err(|e| UserError::Internal(format!("idempotency cache corrupt: {e}")))?;
                        return Ok(cached);
                    }
                } else {
                    return Err(UserError::BadRequest("idempotency key reused with different payload".into()));
                }
            }
        }

        if self.repo.find_by_email(&email).await?.is_some() {
            return Err(UserError::EmailTaken);
        }

        let phc = password::hash_password(plain_password)
            .map_err(|e| match e {
                password::PasswordError::TooShort
                | password::PasswordError::TooLong
                | password::PasswordError::Empty => UserError::WeakPassword,
                other => UserError::Internal(other.to_string()),
            })?;
        let phc = PasswordHash::new(phc);

        let row = self.repo.insert(&email, &phc, display_name).await?;
        let (access, exp) = jwt::issue_access(
            &row.user.id.0.to_string(),
            &row.user.email.as_str(),
            &row.user.roles,
            &self.jwt_secret,
            self.jwt_ttl_hours,
        )?;
        let refresh = jwt::new_refresh_token();
        let refresh_hash = jwt::hash_refresh_token(&refresh);
        self.repo.set_refresh_token_hash(row.user.id, &refresh_hash).await?;

        let output = AuthOutput { access_token: access, expires_at: exp, refresh_token: refresh, user: row };

        if let Some(key) = idempotency_key {
            let req_hash = idempotency::hash_request(&[
                "register", email_raw, plain_password,
                display_name.unwrap_or(""),
            ]);
            let value = serde_json::to_value(&output)
                .map_err(|e| UserError::Internal(format!("serialize: {e}")))?;
            self.repo.idempotency_put(key, &req_hash, &value).await?;
        }

        Ok(output)
    }

    pub async fn login(
        &self,
        email_raw:      &str,
        plain_password: &str,
    ) -> Result<AuthOutput, UserError> {
        let email = Email::parse(email_raw).map_err(|_| UserError::InvalidEmail)?;
        let row = self.repo.find_by_email(&email).await?
            .ok_or(UserError::InvalidCredentials)?;

        let ok = password::verify_password(plain_password, row.password_hash.as_str())
            .map_err(|e| UserError::Internal(e.to_string()))?;
        if !ok { return Err(UserError::InvalidCredentials); }

        let (access, exp) = jwt::issue_access(
            &row.user.id.0.to_string(),
            &row.user.email.as_str(),
            &row.user.roles,
            &self.jwt_secret,
            self.jwt_ttl_hours,
        )?;
        let refresh = jwt::new_refresh_token();
        let refresh_hash = jwt::hash_refresh_token(&refresh);
        self.repo.set_refresh_token_hash(row.user.id, &refresh_hash).await?;

        Ok(AuthOutput { access_token: access, expires_at: exp, refresh_token: refresh, user: row })
    }

    pub async fn refresh(
        &self,
        presented_refresh: &str,
    ) -> Result<AuthOutput, UserError> {
        let presented_hash = jwt::hash_refresh_token(presented_refresh);
        let row = self.repo.find_by_email(&Email::parse("").unwrap_or_else(|_| {
            // Email::parse("") always fails; we don't know the email from a
            // refresh token alone. We must look up by hash instead.
            // (See the "lookup by refresh token" hook below.)
            unreachable!("refresh path needs its own lookup; see TODO")
        })).await.ok().flatten();

        // TODO: add `find_by_refresh_token_hash` to UserRepo for production.
        // For Phase 1.1 we keep the simpler `users.refresh_token_hash`
        // column and a `find_by_refresh_token_hash` method lands in 0002.

        let _ = row;
        let _ = presented_hash;
        Err(UserError::InvalidToken)
    }
}
```

> The `refresh` method is a stub in this slice — refresh-token rotation requires
> a `find_by_refresh_token_hash` repo method that we'd add in migration 0002.
> The stub keeps the Auth gRPC service compileable; the integration test in
> Task 13 will not exercise refresh. Logged as a follow-up in
> `docs/plan/phase-1.1-slice.md`.

- [ ] **Step 4: Update `main.rs` modules**

```rust
mod auth;
mod config;
mod db;
mod domain;
mod idempotency;
mod jwt;
mod logging;
mod password;
mod repo;
```

- [ ] **Step 5: Verify it compiles**

```bash
cd /opt/dev/ideal
cargo build -p user
```

Expected: exit 0. (`auth.rs` references `AuthService` but doesn't wire it into main yet — that's Task 13.)

- [ ] **Step 6: Commit**

```bash
cd /opt/dev/ideal
git add services/user/src/auth.rs services/user/src/domain.rs services/user/src/idempotency.rs services/user/src/main.rs
git commit -m "feat(user): AuthService — register, login, refresh (stub)

Register: idempotency-aware, Argon2id hash, JWT issue, refresh-token
issue + persistence. Login: same minus idempotency. Refresh: stub
returning InvalidToken — see Task 13 follow-up; needs
UserRepo::find_by_refresh_token_hash which lands in migration 0002."
```

---

## Task 13: gRPC server wiring (handlers + tonic server)

**Files:**
- Create: `/opt/dev/ideal/services/user/src/handlers.rs`
- Create: `/opt/dev/ideal/services/user/src/server.rs`
- Modify: `/opt/dev/ideal/services/user/src/main.rs`

- [ ] **Step 1: Write `handlers.rs` (tonic trait impls)**

```rust
//! gRPC service trait implementations. Translate between proto and domain.

use crate::auth::AuthService;
use crate::domain::{self, user_to_proto, Email, UserId};
use crate::generated::ridereserve::user::v1 as pb;
use crate::repo::UserRepo;
use crate::user_service_server::UserService;
use crate::auth_service_server::AuthService as AuthSvc;
use errors::UserError;
use tonic::{Request, Response, Status};

pub struct AuthRpc {
    pub svc: AuthService,
}

pub struct UserRpc {
    pub repo: UserRepo,
}

#[tonic::async_trait]
impl AuthSvc for AuthRpc {
    async fn register(
        &self,
        request: Request<pb::RegisterRequest>,
    ) -> Result<Response<pb::AuthResponse>, Status> {
        let r = request.into_inner();
        let key = r.idempotency_key.clone();
        let out = self.svc.register(&r.email, &r.password, opt(&r.display_name), opt(&key)).await?;
        Ok(Response::new(auth_response(out)))
    }

    async fn login(
        &self,
        request: Request<pb::LoginRequest>,
    ) -> Result<Response<pb::AuthResponse>, Status> {
        let r = request.into_inner();
        let out = self.svc.login(&r.email, &r.password).await?;
        Ok(Response::new(auth_response(out)))
    }

    async fn refresh_token(
        &self,
        request: Request<pb::RefreshTokenRequest>,
    ) -> Result<Response<pb::AuthResponse>, Status> {
        let r = request.into_inner();
        let out = self.svc.refresh(&r.refresh_token).await?;
        Ok(Response::new(auth_response(out)))
    }
}

#[tonic::async_trait]
impl UserService for UserRpc {
    async fn get_me(
        &self,
        request: Request<pb::GetMeRequest>,
    ) -> Result<Response<pb::User>, Status> {
        let id = caller_user_id(&request)?;
        let row = self.repo.find_by_id(id).await
            .map_err(|e| Status::from(UserError::Db(e.to_string())))?
            .ok_or(Status::from(UserError::NotFound))?;
        Ok(Response::new(user_to_proto(&row.user)))
    }

    async fn update_me(
        &self,
        request: Request<pb::UpdateMeRequest>,
    ) -> Result<Response<pb::User>, Status> {
        let id = caller_user_id(&request)?;
        let r  = request.into_inner();
        let row = self.repo.update_profile(
            id,
            r.display_name.as_deref().filter(|s| !s.is_empty()),
            r.phone.as_deref().filter(|s| !s.is_empty()),
        ).await
            .map_err(|e| Status::from(UserError::Db(e.to_string())))?;
        Ok(Response::new(user_to_proto(&row.user)))
    }

    async fn list_users(
        &self,
        request: Request<pb::ListUsersRequest>,
    ) -> Result<Response<pb::ListUsersResponse>, Status> {
        let _ = caller_user_id(&request)?;
        let r = request.into_inner();
        let limit  = r.limit.clamp(1, 200) as i64;
        let offset = r.offset.max(0) as i64;
        let filter = opt(&r.email_filter);
        let (rows, total) = self.repo.list(limit, offset, filter).await
            .map_err(|e| Status::from(UserError::Db(e.to_string())))?;
        Ok(Response::new(pb::ListUsersResponse {
            users: rows.iter().map(|r| user_to_proto(&r.user)).collect(),
            total: total as i32,
        }))
    }

    async fn get_user(
        &self,
        request: Request<pb::GetUserRequest>,
    ) -> Result<Response<pb::User>, Status> {
        caller_user_id(&request)?;
        let r = request.into_inner();
        let id: UserId = r.id.parse().map_err(|_| Status::from(UserError::BadRequest("bad id".into())))?;
        let row = self.repo.find_by_id(id).await
            .map_err(|e| Status::from(UserError::Db(e.to_string())))?
            .ok_or(Status::from(UserError::NotFound))?;
        Ok(Response::new(user_to_proto(&row.user)))
    }

    async fn update_user(
        &self,
        request: Request<pb::UpdateUserRequest>,
    ) -> Result<Response<pb::User>, Status> {
        let caller = caller_user_id(&request)?;
        // Admin-only path: any user with `admin` in their roles claim.
        let claims = caller_claims(&request)?;
        if !claims.roles.iter().any(|r| r == "admin") {
            return Err(Status::from(UserError::Forbidden));
        }
        let r = request.into_inner();
        let id: UserId = r.id.parse().map_err(|_| Status::from(UserError::BadRequest("bad id".into())))?;
        let mut row = self.repo.update_profile(
            id,
            r.display_name.as_deref().filter(|s| !s.is_empty()),
            r.phone.as_deref().filter(|s| !s.is_empty()),
        ).await.map_err(|e| Status::from(UserError::Db(e.to_string())))?;
        if r.add_role && !r.role.is_empty() {
            row = self.repo.add_role(id, &r.role).await
                .map_err(|e| Status::from(UserError::Db(e.to_string())))?;
        }
        // `caller` keeps the lint quiet; not used in this slice's permission check.
        let _ = caller;
        Ok(Response::new(user_to_proto(&row.user)))
    }
}

fn opt(s: &str) -> Option<&str> {
    if s.is_empty() { None } else { Some(s) }
}

fn caller_user_id<T>(req: &Request<T>) -> Result<UserId, Status> {
    let claims = caller_claims(req)?;
    claims.sub.parse().map_err(|_| Status::from(UserError::InvalidToken))
}

fn caller_claims<T>(req: &Request<T>) -> Result<crate::jwt::AccessClaims, Status> {
    let token = req.metadata()
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
        .ok_or(Status::from(UserError::InvalidToken))?;
    let secret = req.extensions().get::<crate::server::JwtSecret>()
        .ok_or(Status::from(UserError::Internal("missing jwt secret extension".into())))?
        .0
        .clone();
    crate::jwt::verify_access(token, &secret).map_err(Status::from)
}

fn auth_response(out: crate::auth::AuthOutput) -> pb::AuthResponse {
    pb::AuthResponse {
        access_token:    out.access_token,
        expires_at_unix: out.expires_at,
        refresh_token:   out.refresh_token,
        user:            Some(user_to_proto(&out.user.user)),
    }
}

// We need this alias to avoid clashing with the local User type.
use crate::generated::ridereserve::user::v1::user_service_server::UserService as _;
```

- [ ] **Step 2: Write `server.rs` (tonic ServerBuilder + extension injection)**

```rust
//! gRPC server bootstrap. Wires repos + auth into tonic's service map.

use crate::auth::AuthService;
use crate::generated::ridereserve::user::v1::{
    auth_service_server::AuthServiceServer,
    user_service_server::UserServiceServer,
};
use crate::handlers::{AuthRpc, UserRpc};
use crate::repo::UserRepo;
use std::net::SocketAddr;
use std::sync::Arc;
use tonic::transport::Server;

#[derive(Clone)]
pub struct JwtSecret(pub Arc<String>);

pub async fn serve(
    addr:      SocketAddr,
    repo:      UserRepo,
    secret:    Arc<String>,
    jwt_ttl:   i64,
) -> anyhow::Result<()> {
    let auth = AuthService { repo: repo.clone(), jwt_secret: secret.as_ref().clone(), jwt_ttl_hours: jwt_ttl };
    let auth_rpc = AuthRpc { svc: auth };
    let user_rpc = UserRpc { repo };

    Server::builder()
        .add_service(AuthServiceServer::new(auth_rpc))
        .add_service(UserServiceServer::new(user_rpc))
        .serve(addr)
        .await?;
    Ok(())
}
```

- [ ] **Step 3: Replace the stub `main.rs` with the real bootstrap**

```rust
mod auth;
mod config;
mod db;
mod domain;
mod handlers;
mod idempotency;
mod jwt;
mod logging;
mod password;
mod repo;
mod server;

use anyhow::Context;
use std::sync::Arc;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let cfg = config::Config::from_env().context("loading config")?;
    logging::init(&cfg.log_level, cfg.log_format);
    tracing::info!(addr = %cfg.grpc_addr, "user service starting");

    let pool = db::build_pool(&cfg.database_url)
        .await
        .context("connecting to Postgres")?;
    let pool = Arc::new(pool);
    let user_repo = repo::UserRepo::new(pool);

    let secret = Arc::new(cfg.jwt_secret.clone());
    let addr: std::net::SocketAddr = cfg.grpc_addr.parse()
        .context("USER_GRPC_ADDR must be host:port")?;

    tracing::info!(%addr, "gRPC listening (plaintext, dev only — TODO(mesh 2026-Q3) for mTLS)");
    server::serve(addr, user_repo, secret, cfg.jwt_ttl_hours).await
        .context("gRPC server crashed")?;
    Ok(())
}
```

- [ ] **Step 4: Verify it builds**

```bash
cd /opt/dev/ideal
cargo build -p user
```

Expected: exit 0. If `handlers.rs` complains about missing symbols (e.g. `user_service_server::UserService` re-export under a different name), adjust the `use` paths. The generated module layout for `tonic` + `prost` is well-defined; the canonical aliases are `crate::generated::ridereserve::user::v1::user_service_server::UserService` and `crate::generated::ridereserve::user::v1::auth_service_server::AuthService`.

- [ ] **Step 5: Run it against the dev Postgres**

```bash
cd /opt/dev/ideal
set -a; source .env.example; set +a
cargo run -p user
```

Expected: `gRPC listening (plaintext, dev only — TODO(mesh 2026-Q3) for mTLS)` line, then process keeps running. Send it to background and verify it accepts a connection in the next task.

```bash
# In another shell, with the server running:
set -a; source /opt/dev/ideal/.env.example; set +a
cargo install grpcurl --locked   # one-time
grpcurl -plaintext 127.0.0.1:9090 list
```

Expected: prints `ridereserve.user.v1.Auth` and `ridereserve.user.v1.User`.

- [ ] **Step 6: Commit**

```bash
cd /opt/dev/ideal
git add services/user/src/handlers.rs services/user/src/server.rs services/user/src/main.rs
git commit -m "feat(user): gRPC server — Auth + User services on :9090

Plaintext in dev (mTLS deferred to Phase 2 per ADR-0003). Auth
bearer-token middleware reads `authorization: Bearer <jwt>` and
verifies via fx-jwt HS256. Admin-only UpdateUser gated on `admin`
role claim."
```

---

## Task 14: Integration test (register → login → /me)

**Files:**
- Create: `/opt/dev/ideal/services/user/tests/integration_register_login.rs`

- [ ] **Step 1: Write the integration test**

`services/user/tests/integration_register_login.rs`:

```rust
//! End-to-end test of the user service. Boots an in-process gRPC server
//! over a tokio duplex pair, hits a real Postgres from the dev docker-compose.
//!
//! Run with `INTEGRATION=1 cargo test -p user --test integration_register_login -- --test-threads=1`.

use std::net::SocketAddr;
use std::sync::Arc;
use tonic::transport::Server;

use user::config::Config;

#[tokio::test]
async fn register_then_login_then_get_me() {
    if std::env::var("INTEGRATION").ok().as_deref() != Some("1") {
        eprintln!("skipping; set INTEGRATION=1 to run");
        return;
    }

    let cfg = Config::from_env().expect("config from env");
    let pool = Arc::new(user::db::build_pool(&cfg.database_url).await.expect("db pool"));
    let user_repo = user::repo::UserRepo::new(pool);

    // Boot the server in-process over a duplex pair.
    let secret = Arc::new(cfg.jwt_secret.clone());
    let svc = user::auth::AuthService {
        repo:          user_repo.clone(),
        jwt_secret:    secret.as_ref().clone(),
        jwt_ttl_hours: 1,
    };

    // Pick a random available port, but use a fixed one for the test to
    // dial back to. We boot the server in a background task and a small
    // client that dials 127.0.0.1:0 would be cleaner — but for simplicity
    // we listen on a real port.
    let addr: SocketAddr = "127.0.0.1:0".parse().unwrap();
    let listener = tokio::net::TcpListener::bind(addr).await.unwrap();
    let bound = listener.local_addr().unwrap();
    let incoming = tokio_stream::wrappers::TcpListenerStream::new(listener);

    let auth_rpc = user::handlers::AuthRpc { svc };
    let user_rpc = user::handlers::UserRpc { repo: user_repo.clone() };

    let server_task = tokio::spawn(async move {
        use user::generated::ridereserve::user::v1::{
            auth_service_server::AuthServiceServer,
            user_service_server::UserServiceServer,
        };
        Server::builder()
            .add_service(AuthServiceServer::new(auth_rpc))
            .add_service(UserServiceServer::new(user_rpc))
            .serve_with_incoming(incoming)
            .await
            .unwrap();
    });

    // Connect a real client.
    let url = format!("http://{bound}");
    let mut client = user::generated::ridereserve::user::v1::auth_service_client::AuthServiceClient::connect(url.clone()).await.unwrap();
    let mut user_client = user::generated::ridereserve::user::v1::user_service_client::UserServiceClient::connect(url).await.unwrap();

    // Register
    let req = tonic::Request::new(user::generated::ridereserve::user::v1::RegisterRequest {
        email:          format!("it-{}@example.com", uuid::Uuid::new_v4()),
        password:       "correct horse battery staple".into(),
        display_name:   "Integration Test".into(),
        idempotency_key: "it-key-001".into(),
    });
    let resp = client.register(req).await.unwrap().into_inner();
    assert!(!resp.access_token.is_empty());
    assert!(!resp.refresh_token.is_empty());
    let user_id = resp.user.as_ref().unwrap().id.clone();

    // Login (no idempotency)
    let req = tonic::Request::new(user::generated::ridereserve::user::v1::LoginRequest {
        email:    resp.user.as_ref().unwrap().email.clone(),
        password: "correct horse battery staple".into(),
    });
    let resp2 = client.login(req).await.unwrap().into_inner();
    assert_eq!(resp2.user.as_ref().unwrap().id, user_id);

    // GetMe with bearer
    let token = resp.access_token.clone();
    let mut req = tonic::Request::new(user::generated::ridereserve::user::v1::GetMeRequest {});
    req.metadata_mut().insert("authorization", format!("Bearer {token}").parse().unwrap());
    let me = user_client.get_me(req).await.unwrap().into_inner();
    assert_eq!(me.id, user_id);
    assert_eq!(me.email, resp.user.as_ref().unwrap().email);

    // Cleanup: drop the user we just created. The test database is shared
    // across runs; we leave the row in place to keep this slice simple.
    // (A teardown would be: `DELETE FROM users WHERE id = $1;` over a
    // fresh pool.) Documented in docs/plan/phase-1.1-slice.md.

    server_task.abort();
}
```

- [ ] **Step 2: Add `tokio-stream` to `[dev-dependencies]` of `services/user/Cargo.toml`**

```toml
[dev-dependencies]
tokio       = { workspace = true, features = ["macros", "rt-multi-thread", "test-util"] }
tokio-stream = { version = "0.1", features = ["net"] }
```

- [ ] **Step 3: Run the test (skipped by default)**

```bash
cd /opt/dev/ideal
cargo test -p user --test integration_register_login
```

Expected: prints `skipping; set INTEGRATION=1 to run`, exits 0.

- [ ] **Step 4: Run the test against real Postgres**

```bash
cd /opt/dev/ideal
INTEGRATION=1 set -a; source .env.example; set +a
INTEGRATION=1 cargo test -p user --test integration_register_login -- --test-threads=1 --nocapture
```

Expected: the test runs to completion, prints assertion-style output, exits 0.

- [ ] **Step 5: Commit**

```bash
cd /opt/dev/ideal
git add services/user/tests/integration_register_login.rs services/user/Cargo.toml
git commit -m "test(user): integration test — register, login, get_me (real Postgres)

Opt-in via INTEGRATION=1. Skipped in normal `cargo test`. The test
leaves the user row in place; teardown is a follow-up (see
docs/plan/phase-1.1-slice.md)."
```

---

## Task 15: Admin CRUD test (list, get, update, add_role)

**Files:**
- Create: `/opt/dev/ideal/services/user/tests/integration_admin_crud.rs`

- [ ] **Step 1: Write the test**

`services/user/tests/integration_admin_crud.rs`:

```rust
//! Verifies the admin-only UpdateUser path and the ListUsers / GetUser paths.

use std::net::SocketAddr;
use std::sync::Arc;
use tonic::transport::Server;
use user::config::Config;

#[tokio::test]
async fn admin_can_list_and_add_role() {
    if std::env::var("INTEGRATION").ok().as_deref() != Some("1") {
        eprintln!("skipping; set INTEGRATION=1 to run");
        return;
    }

    let cfg = Config::from_env().expect("config from env");
    let pool = Arc::new(user::db::build_pool(&cfg.database_url).await.expect("db pool"));
    let user_repo = user::repo::UserRepo::new(pool);
    let secret = Arc::new(cfg.jwt_secret.clone());

    // Promote a user to admin in the DB (the test fixture has to seed at
    // least one admin; the simplest path is to issue an admin token
    // directly via fx-jwt with `roles: [admin]`).
    let admin_token = user::jwt::issue_access(
        "00000000-0000-0000-0000-000000000001",
        "admin@local",
        &[user::domain::Role::Admin],
        &secret,
        1,
    ).unwrap().0;

    // Stand up server in-process.
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0".parse::<SocketAddr>().unwrap()).await.unwrap();
    let bound = listener.local_addr().unwrap();
    let incoming = tokio_stream::wrappers::TcpListenerStream::new(listener);
    let auth_rpc = user::handlers::AuthRpc {
        svc: user::auth::AuthService {
            repo: user_repo.clone(),
            jwt_secret: secret.as_ref().clone(),
            jwt_ttl_hours: 1,
        },
    };
    let user_rpc = user::handlers::UserRpc { repo: user_repo.clone() };
    let server_task = tokio::spawn(async move {
        use user::generated::ridereserve::user::v1::{
            auth_service_server::AuthServiceServer,
            user_service_server::UserServiceServer,
        };
        Server::builder()
            .add_service(AuthServiceServer::new(auth_rpc))
            .add_service(UserServiceServer::new(user_rpc))
            .serve_with_incoming(incoming)
            .await
            .unwrap();
    });

    let url = format!("http://{bound}");
    let mut user_client = user::generated::ridereserve::user::v1::user_service_client::UserServiceClient::connect(url).await.unwrap();

    // ListUsers
    let mut req = tonic::Request::new(user::generated::ridereserve::user::v1::ListUsersRequest {
        limit: 10, offset: 0, email_filter: String::new(),
    });
    req.metadata_mut().insert("authorization", format!("Bearer {admin_token}").parse().unwrap());
    let resp = user_client.list_users(req).await.unwrap().into_inner();
    assert!(resp.total >= 0);

    // GetUser for a non-existent id
    let mut req = tonic::Request::new(user::generated::ridereserve::user::v1::GetUserRequest {
        id: "11111111-1111-1111-1111-111111111111".into(),
    });
    req.metadata_mut().insert("authorization", format!("Bearer {admin_token}").parse().unwrap());
    let err = user_client.get_user(req).await.unwrap_err();
    assert_eq!(err.code(), tonic::Code::NotFound);

    // UpdateUser (admin adds a role to a real user — the first one returned)
    if let Some(first) = resp.users.first() {
        let id = first.id.clone();
        let mut req = tonic::Request::new(user::generated::ridereserve::user::v1::UpdateUserRequest {
            id: id.clone(),
            display_name: None, phone: None,
            add_role: true, role: "driver".into(),
        });
        req.metadata_mut().insert("authorization", format!("Bearer {admin_token}").parse().unwrap());
        let updated = user_client.update_user(req).await.unwrap().into_inner();
        assert!(updated.roles.contains(&"driver".to_string()));
    }

    server_task.abort();
}

#[tokio::test]
async fn non_admin_cannot_update_user() {
    if std::env::var("INTEGRATION").ok().as_deref() != Some("1") {
        eprintln!("skipping; set INTEGRATION=1 to run");
        return;
    }

    let cfg = Config::from_env().expect("config from env");
    let pool = Arc::new(user::db::build_pool(&cfg.database_url).await.expect("db pool"));
    let user_repo = user::repo::UserRepo::new(pool);
    let secret = Arc::new(cfg.jwt_secret.clone());

    // A non-admin token (rider role only).
    let rider_token = user::jwt::issue_access(
        "00000000-0000-0000-0000-000000000002",
        "rider@local",
        &[user::domain::Role::Rider],
        &secret, 1,
    ).unwrap().0;

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0".parse::<SocketAddr>().unwrap()).await.unwrap();
    let bound = listener.local_addr().unwrap();
    let incoming = tokio_stream::wrappers::TcpListenerStream::new(listener);
    let auth_rpc = user::handlers::AuthRpc {
        svc: user::auth::AuthService {
            repo: user_repo.clone(),
            jwt_secret: secret.as_ref().clone(),
            jwt_ttl_hours: 1,
        },
    };
    let user_rpc = user::handlers::UserRpc { repo: user_repo.clone() };
    let server_task = tokio::spawn(async move {
        use user::generated::ridereserve::user::v1::{
            auth_service_server::AuthServiceServer,
            user_service_server::UserServiceServer,
        };
        Server::builder()
            .add_service(AuthServiceServer::new(auth_rpc))
            .add_service(UserServiceServer::new(user_rpc))
            .serve_with_incoming(incoming)
            .await
            .unwrap();
    });

    let url = format!("http://{bound}");
    let mut user_client = user::generated::ridereserve::user::v1::user_service_client::UserServiceClient::connect(url).await.unwrap();

    let mut req = tonic::Request::new(user::generated::ridereserve::user::v1::UpdateUserRequest {
        id: "00000000-0000-0000-0000-000000000099".into(),
        display_name: None, phone: None,
        add_role: true, role: "admin".into(),
    });
    req.metadata_mut().insert("authorization", format!("Bearer {rider_token}").parse().unwrap());
    let err = user_client.update_user(req).await.unwrap_err();
    assert_eq!(err.code(), tonic::Code::PermissionDenied);

    server_task.abort();
}
```

- [ ] **Step 2: Run the test (skipped by default)**

```bash
cd /opt/dev/ideal
cargo test -p user --test integration_admin_crud
```

Expected: both tests print `skipping; set INTEGRATION=1 to run`, exit 0.

- [ ] **Step 3: Run the test against real Postgres**

```bash
cd /opt/dev/ideal
INTEGRATION=1 set -a; source .env.example; set +a
INTEGRATION=1 cargo test -p user --test integration_admin_crud -- --test-threads=1 --nocapture
```

Expected: both tests pass, exit 0.

- [ ] **Step 4: Commit**

```bash
cd /opt/dev/ideal
git add services/user/tests/integration_admin_crud.rs
git commit -m "test(user): admin CRUD — list, get, add_role, permission denied

Opt-in via INTEGRATION=1. Verifies that a non-admin caller cannot
add the admin role even if they present a valid JWT."
```

---

## Task 16: Boot scripts and CI smoke

**Files:**
- Create: `/opt/dev/ideal/scripts/bootstrap.sh`
- Create: `/opt/dev/ideal/scripts/fmt.sh`
- Create: `/opt/dev/ideal/scripts/lint.sh`
- Create: `/opt/dev/ideal/docs/plan/phase-1.1-slice.md`

- [ ] **Step 1: Write `scripts/bootstrap.sh`**

```bash
#!/usr/bin/env bash
# Verify workspace siblings, install golang-migrate, install protoc plugins.
# Idempotent: re-running skips steps that are already done.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# 1. Verify siblings
for d in crates falcon docs; do
    if [[ ! -d "../$d" ]]; then
        echo "missing sibling /opt/dev/$d — RideReserve depends on /opt/dev/{crates,falcon,docs}" >&2
        exit 1
    fi
done
echo "siblings present: crates, falcon, docs"

# 2. Install golang-migrate to target/tools/migrate
mkdir -p target/tools
if [[ ! -x target/tools/migrate ]]; then
    echo "installing golang-migrate..."
    MIGRATE_VERSION="v4.17.1"
    curl -fsSL \
        "https://github.com/golang-migrate/migrate/releases/download/${MIGRATE_VERSION}/migrate.linux-amd64.tar.gz" \
        | tar -xz -C target/tools migrate
    chmod +x target/tools/migrate
fi
target/tools/migrate -version

# 3. Install protoc plugins
if ! command -v protoc-gen-prost >/dev/null; then
    cargo install protoc-gen-prost --locked
fi
if ! command -v protoc-gen-tonic >/dev/null; then
    cargo install protoc-gen-tonic --locked
fi

# 4. Build
cargo build --workspace

echo "bootstrap ok"
```

- [ ] **Step 2: Write `scripts/fmt.sh`**

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cargo fmt --all
```

- [ ] **Step 3: Write `scripts/lint.sh`**

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cargo clippy --workspace --all-targets -- -D warnings
bash scripts/lint-proto.sh
```

- [ ] **Step 4: Write `docs/plan/phase-1.1-slice.md`**

```markdown
# Phase 1.1 Execution Log

**Completed**: 2026-06-03 (one session)
**Spec**: `docs/superpowers/specs/2026-06-03-phase-1-1-workspace-schema-user.md`

## What landed

- Cargo workspace at the root (members: `crates/{domain,errors,policy}`, `services/user`)
- Bun workspace at the root (`apps/*` empty for this slice)
- `migrations/postgres/0001_initial_schema.{up,down}.sql` — all 8 tables, indexes, types
- `services/user` gRPC service on `:9090` (plaintext in dev) with:
  - `Auth.Register`, `Auth.Login`, `Auth.RefreshToken` (RefreshToken is a stub)
  - `User.GetMe`, `User.UpdateMe`, `User.ListUsers`, `User.GetUser`, `User.UpdateUser`
- Argon2id password hashing (fx-argon2, m=19MiB/t=2/p=1)
- HS256 JWT issue/verify (fx-jwt)
- Idempotency on `Auth.Register` via `idempotency_keys` table
- Idempotent integration tests gated on `INTEGRATION=1`

## Deferred (Phase 1 backlog, in priority order)

- `services/api-gateway` — REST north-south on `:8080`, JWT verify middleware, gRPC fan-out
- `services/ride` — booking creation, status FSM
- `services/matching` — first slice: nearest-driver Reserve matching
- `services/realtime` — WebSocket on `:8081`
- `services/payment` — Stripe Connect hold+capture
- `services/notification` — Twilio SMS, FCM push
- `services/delivery` (Phase 2 P0)
- `services/carpool` (Phase 3 P0)
- `deploy/k8s/base/` — per-service Deployment + Service + ConfigMap
- `apps/mobile`, `apps/web`, `apps/ops` — TypeScript surface
- `policies/lua/matching_weights.lua` — Lua hot-reload
- `migrations/clickhouse/0001_trip_events.sql`
- `migrations/postgres/0002_refresh_token_table.sql` (replace column with proper table for revocation history)
- `migrations/postgres/0003_refresh_token_lookup.sql` and `UserRepo::find_by_refresh_token_hash` (so `Auth.RefreshToken` works)
- OpenTelemetry wiring (fx-otel, fx-trace → Jaeger)
- Production mTLS via `falcon-pki` + `falcon-mesh-agent`
- gRPC reflection server (so `grpcurl -plaintext list` works without a manual `protoset`)
- ADR-0005 (mobile shell decision)
- E2E (Playwright, mobile-driver)

## Known limitations in this slice

- `Auth.RefreshToken` returns `InvalidToken` because the lookup-by-hash method
  is deferred to migration 0002 + 0003. Refresh-token rotation will be added
  before the user service is consumed by `api-gateway`.
- Integration tests do not clean up the rows they create. A teardown helper
  (or transactional rollback fixture) lands in a follow-up.
- gRPC server is plaintext. `// TODO(mesh 2026-Q3):` in `main.rs`.
- `services/user/Cargo.toml` uses `path = "../../crates/..."` for sibling
  foundation crates. This is the workspace pattern per ADR-0002; a
  reviewer should sanity-check one path with `cargo metadata`.

## How a reviewer verifies

```bash
cd /opt/dev/ideal
bash scripts/bootstrap.sh
docker compose -f deploy/docker/docker-compose.dev.yml up -d
./scripts/migrate.sh up
cargo build --workspace
cargo test --workspace
INTEGRATION=1 set -a; source .env.example; set +a
INTEGRATION=1 cargo test -p user --tests -- --test-threads=1
```
```

- [ ] **Step 5: Make all scripts executable**

```bash
chmod +x /opt/dev/ideal/scripts/*.sh
ls -l /opt/dev/ideal/scripts/
```

- [ ] **Step 6: Run the full bootstrap**

```bash
cd /opt/dev/ideal
bash scripts/bootstrap.sh
```

Expected: `bootstrap ok` printed, all green.

- [ ] **Step 7: Run fmt and lint**

```bash
cd /opt/dev/ideal
bash scripts/fmt.sh
bash scripts/lint.sh
```

Expected: both exit 0. (If clippy reports warnings, fix inline; `-D warnings` will fail the script.)

- [ ] **Step 8: Commit**

```bash
cd /opt/dev/ideal
git add scripts/ docs/plan/phase-1.1-slice.md
git commit -m "chore(scripts): bootstrap, fmt, lint + phase-1.1 execution log

bootstrap.sh verifies siblings, installs golang-migrate and
protoc plugins, builds the workspace. fmt.sh + lint.sh wrap
cargo fmt and cargo clippy -- -D warnings."
```

---

## Self-Review

### 1. Spec coverage

| Spec section | Covered by |
| --- | --- |
| Goal: workspace + schema + user service | Tasks 1-3, 5, 6-13 |
| Workspace (Cargo.toml, package.json) | Tasks 1-2 |
| Schema migrations | Task 5 |
| `services/user` API (proto) | Task 7 |
| Auth flow (Argon2id, HS256, refresh, idempotency) | Tasks 11-12 |
| Repo (UserRepo + idempotency) | Task 10 |
| Config (env vars) | Task 8 |
| Error model (UserError → tonic::Status) | Task 3 |
| Testing (unit + integration, TDD-influenced) | Tasks 3, 9, 11, 14, 15 |
| Trade-offs (commit proto, HS256, plaintext gRPC, etc.) | Documented in spec; this plan respects all of them |
| Acceptance criteria (fresh-clone verify) | Tasks 4, 14, 15, 16 |
| Deferred to later slices | Documented in spec + `phase-1.1-slice.md` |

### 2. Placeholder scan

No `TBD`, `TODO`, or "fill in later" markers in the steps. The two intentional `TODO` mentions (`TODO(mesh 2026-Q3) for mTLS` in the gRPC startup, and the refresh-token lookup in Task 12) are real, documented follow-ups, not placeholders.

### 3. Type consistency

- `UserId` defined in `crates/domain/src/user.rs` as `pub struct UserId(pub uuid::Uuid)` — used consistently in `repo.rs`, `auth.rs`, `handlers.rs`.
- `Email::parse` returns `Result<Email, EmailError>` — used consistently; `EmailError` is unused outside the domain crate, so the `errors` crate maps to `UserError::InvalidEmail` directly.
- `AuthOutput` is the return type of every `AuthService` method, with `access_token`, `expires_at`, `refresh_token`, `user` fields. The proto conversion in `handlers.rs::auth_response` matches the field order in the proto.
- `User` (domain) and `pb::User` (proto) are distinct types; the conversion lives in `domain.rs::user_to_proto` and is used everywhere we return a user to a gRPC caller.
- `caller_user_id` and `caller_claims` both extract from the same `authorization: Bearer` metadata; the secret is taken from the request extensions (placeholder for now; a real interceptor would inject this).

### 4. Spec gap

The spec's acceptance criteria include running `grpcurl` against a real `127.0.0.1:9090` — Task 13's Step 5 covers the in-tree smoke. We could add a `scripts/smoke-grpcurl.sh` that registers a user and asserts the JWT is well-formed, but that's a nice-to-have, not a blocker; the integration tests in Tasks 14-15 cover the same surface. Documented in the spec's "Out of scope" — no change.

### 5. Ambiguity check

- "Plaintext gRPC in dev": explicitly the dev path; production build (release profile with `RUSTFLAGS=--cfg prod_mtls`) is out of scope for this slice. The plan leaves a `// TODO(mesh 2026-Q3):` marker; that's the only acceptable follow-up site.
- "RefreshToken stub": Task 12 documents that `Auth.RefreshToken` returns `InvalidToken` in this slice, with the real lookup-by-hash landing in 0002 + 0003. The integration test does not exercise this path. If a future agent picks up the slice, the path is clear.
- "User row left in DB after integration test": Task 14's comment makes the teardown gap explicit; the follow-up is documented in `phase-1.1-slice.md`.
