# ADR-0001: Tech-Stack Reconciliation — Rust, Lua, Zig, C/C++, FalconJS

| Field       | Value                                                         |
| ----------- | ------------------------------------------------------------- |
| Status      | Accepted                                                      |
| Date        | 2026-06-01                                                    |
| Deciders    | Claude (proposed), user (approved)                            |
| Supersedes  | Stack section of `docs/superpowers/specs/2026-05-29-ridereserve-design.md` (Section "Technology Stack") |
| Related     | ADR-0002 (monorepo), ADR-0003 (services), ADR-0004 (data)     |

## Context

The 2026-05-29 design document specified a polyglot backend (**Go/Gin** for the API gateway and matching engine, **Elixir/Phoenix** for real-time, **PostgreSQL+PostGIS**, **Redis**, **NATS JetStream**, **React Native** for mobile) and a long external-services list (Stripe, Mapbox, Clerk, Firebase, Twilio).

The Singulio workspace where RideReserve lives has a **zero-external-crate policy** (`/opt/dev/CLAUDE.md`): every crates.io dependency we would otherwise vendor is replaced by an internal, auditable equivalent. The foundation crate registry at `/opt/dev/crates/CRATES.md` ships **~80 `fx-*` crates** covering HTTP, gRPC, TLS, Postgres, Redis, JWT, Lua, WebSocket, WebTransport, validator, error, log, config, and more. The edge/control plane at `/opt/dev/falcon/` ships **27 `falcon-*` crates** including a full HTTP server, gRPC server, mTLS mesh client, PostgreSQL driver, and a `falcon-signals` reactive frontend library.

Following the design doc literally would mean importing Go, Elixir, React Native, and ~15 npm packages — none of which the workspace owns or audits. Per the user (2026-06-01), the implementation stack pivots to **Rust + Lua + Zig + C/C++** for the backend and **TypeScript / FalconJS** for the client.

## Decision

Adopt a multi-language backend mapped to the strengths of each runtime, anchored on the workspace's `fx-*` and `falcon-*` registries. Keep external managed services (Stripe, Mapbox, Clerk, Firebase, Twilio) — there is no internal replacement and the workspace has no policy forbidding paid SaaS.

### Stack mapping (per service in the design doc)

| Design-doc service                | New stack                            | Workspace crate(s)                                               |
| --------------------------------- | ------------------------------------ | ---------------------------------------------------------------- |
| iOS + Android mobile              | TypeScript + FalconJS signals        | `falcon-signals` (in `/opt/dev/falcon/packages/falcon-signals`)  |
| API Gateway (Go/Gin)              | Rust HTTP server                     | `falcon-http` (REST north-south, :8080)                          |
| Real-time (Elixir/Phoenix)        | Rust WebSocket on `falcon-http`      | `fx-websocket`                                                    |
| User, Ride, Delivery, Carpool, Payment, Notification services | Rust services, gRPC east-west | `falcon-grpc` (mTLS, :9090) + `fx-grpc` (client) + `falcon-mesh-client` |
| Matching engine (Go)              | Rust core + Lua policy + Zig kernels | `fx-lua` (scoring policy), Zig (geospatial hot paths, see below) |
| PostgreSQL + PostGIS              | Postgres + PostGIS                   | `fx-pg`                                                           |
| Redis                             | Redis                                | `fx-redis`                                                        |
| NATS JetStream                    | **Dropped for v1** — in-process pub/sub via `tokio::mpsc`; revisit when matching shards across pods | `fx-async` (tokio runtime utilities) |
| Stripe Connect                    | Stripe Connect (unchanged)           | HTTP client in `fx-http`                                          |
| Mapbox / OSRM                     | Mapbox / OSRM (unchanged)            | HTTP client in `fx-http`                                          |
| Clerk Auth                        | Clerk (unchanged) — or self-hostable alternative if zero-PII required | HTTP client in `fx-http`                          |
| Firebase Cloud Messaging          | FCM (unchanged)                      | HTTP client in `fx-http`                                          |
| Twilio SMS                        | Twilio (unchanged)                   | `fx-twilio`                                                        |

### Language-by-language justification

#### Rust — primary

- All workspace foundation crates are Rust. Going Rust-first means every `fx-*` we touch is already audit-conformant.
- `falcon-http` is the production edge server for northriverfence.com (see `/opt/dev/varxius/`) and the Singulio infra-frontend — proven under load, with golden-tape SSG.
- `falcon-grpc` terminates the mTLS east-west plane; `falcon-pki` issues per-service certs; `falcon-mesh-client` resolves `grpc_target(service_name)` — matching the workspace's REST/gRPC architecture from `/opt/dev/CLAUDE.md`.
- Async runtime is `tokio` via `fx-async`. No Elixir BEAM-style scheduler, but our concurrency profile (I/O-bound, request/response, fan-out matching) maps cleanly to tokio's work-stealing model.

#### Lua — dynamic policy

- `fx-lua` is already vendored.
- Carpool scoring weights (40% route overlap / 30% pickup / 15% schedule / 10% detour / 5% trust — see design doc §Matching Algorithm) and surge rules are **operationally hot-tunable** and benefit from being reloadable without a service restart. Lua fits.
- Geofence definitions (airport pickup zones, hospital drop-off, school no-stop) become Lua tables editable by ops without redeploying Rust.
- Pushed to the matching engine via a `policy://*` key in `fx-redis`; on reload the service hot-swaps the Lua state.

#### Zig — hot-path kernels

- Used **only where a hot path demands it** — not as a general-purpose language.
- Candidate kernels: batch haversine (millions of pairwise distance computations per matching pass), bearing matrices, PostGIS-extension FFI bindings where the Rust binding overhead is measurable.
- Zig compiles to C-ABI, links into the Rust matching service via `extern "C"`, no runtime overhead.
- Justification gate: a Rust SIMD implementation must be measurably slower before we drop to Zig. We will not use Zig in Phase 1 unless profiling demands it.

#### C / C++ — escape hatch

- Reserved for the case that a vetted upstream library we cannot rewrite is required (e.g., an embedded OSRM router, a libpostal C port).
- The workspace policy permits vendoring C/C++ as a build-time dependency, with the source audited and pinned.
- Phase 1 has no C/C++ footprint. Revisit at Phase 2+ if a library pulls us in.

#### TypeScript + FalconJS — client

- FalconJS signals (`/opt/dev/falcon/packages/falcon-signals/`) is the workspace's reactive primitive — same ergonomics as Solid.js or Preact signals, audit-conformant.
- Mobile and web share a single TypeScript codebase. **Not** a React Native build; **not** Expo; **not** the falcon SSG/edge pipeline. Mobile is a separate surface (iOS/Android via Capacitor or a thin WebView shell + a TS core; a native shell decision is deferred — see ADR-0002 and the phased plan).
- The TS core is the same one the operator/admin web app uses, with feature flags gating mobile-only modules (push notifications, biometric prompt, deep links).

## Consequences

### Positive

- **Zero new external crates** for the backend: every Rust dependency is either an `fx-*` foundation crate or a `falcon-*` workspace crate. The auditor only needs to look at internal code.
- **Reuse**: `falcon-http` is already battle-tested; `fx-pg`, `fx-redis`, `fx-jwt`, `fx-twilio`, `fx-websocket`, `fx-grpc`, `fx-config` are all in active use elsewhere in the workspace.
- **Workspace policy compliance** maintained.
- **Hot-tunable policy** via Lua + `fx-redis` reload channel.
- **Single language for services**: a Rust engineer can rotate between any service with minimal context cost.

### Negative

- **Lose Elixir's BEAM**: no per-process GC, no built-in PubSub, no Phoenix Channels. We replace with Rust + `fx-websocket` + in-process channels. If realtime fan-out becomes a bottleneck (≥10k concurrent WebSockets per pod), we'll need a dedicated realtime tier (probably still Rust, possibly with `hyper` + a hand-rolled presence layer).
- **Lose Go's standard library ergonomics**: Go's `net/http` and goroutine-per-request are simpler to reason about. Rust + `falcon-http` requires more ceremony for handlers but gains static safety and a unified type system across all tiers.
- **No language diversity at the data plane**: every tier is Rust. If a team needs to hire, the candidate pool is smaller than Go + Elixir + Node. We trade headcount optionality for code uniformity.
- **FalconJS maturity risk**: `falcon-signals` is younger than React/Preact. Mobile-shell decision is pending.

### Neutral

- **Zig is optional**: gate on profiling. If we never measure a Rust bottleneck, we never ship Zig.
- **C/C++ is not in scope** for Phase 1. Audit overhead is deferred until we need it.

## Open questions

1. **Mobile shell**: Capacitor (webview) vs. a true native shell (Swift/Kotlin) wrapping a FalconJS web core. ADR-0002 will defer this to a separate ADR (ADR-0005) after the API surface is stable.
2. **PostGIS extension FFI**: do we use `fx-pg` with `postgis` extension via standard SQL (`ST_Distance`, `ST_DWithin`), or do we drop to a Zig kernel for the matching hot path? Default to SQL extensions; gate Zig on a profiling-driven decision.
3. **Mapbox vs OSRM**: design doc says "Mapbox / OSRM". For self-hosted cost control we should run OSRM in front of Mapbox's geocoding. See ADR-0004.
4. **Clerk vs self-hosted auth**: if zero-PII compliance is required, Clerk is out and we self-host with `fx-jwt` + a custom phone/email flow. Default to Clerk for Phase 1.

## Implementation notes

- The monorepo (ADR-0002) will have explicit `policies/lua/` and `policies/zig/` directories so the multi-language footprint is discoverable.
- `CLAUDE.md` at the repo root will reference this ADR so future agents don't re-litigate the stack.
- All Rust workspace members depend on `fx-error`, `fx-log`, `fx-config` minimum — no exceptions.
