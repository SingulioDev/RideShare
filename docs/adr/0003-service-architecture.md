# ADR-0003: Service Architecture — REST North-South, gRPC East-West, In-Process Pub/Sub

| Field       | Value                                                |
| ----------- | ---------------------------------------------------- |
| Status      | Accepted                                             |
| Date        | 2026-06-01                                           |
| Related     | ADR-0001 (stack), ADR-0002 (monorepo), ADR-0004 (data) |

## Context

The workspace's architectural principles (`/opt/dev/CLAUDE.md` "Architectural Principles" section) state:

- **External (north-south)** — public surface, customer integrations, webhook receivers — uses **REST/JSON**. Versioned under `/api/v1/...`. No internal-only gRPC contracts leak through this boundary.
- **Internal (east-west)** — service-to-service inside the cluster — uses **gRPC over mTLS** terminated at `falcon-mesh-agent`-issued cluster certs (Ed25519 per the `falcon-pki` PkiEngine). Plaintext internal-RPC is forbidden in production builds.
- The two surfaces never share a port: REST listens on `:8080`-class user-facing ports, gRPC listens on `:9090`-class internal ports.

The design doc's 8 services (User, Ride, Delivery, Carpool, Matching, Payment, Notification, Real-time) plus the API gateway map cleanly to this convention. The only pivot from the design doc is the **transport choice for the real-time tier** and the **replacement of NATS JetStream** with in-process pub/sub for v1.

## Decision

### Surface map

| Service          | Port  | Protocol   | Listens on        | Talks to (east-west)              | Talks to (north-south) |
| ---------------- | ----- | ---------- | ----------------- | --------------------------------- | ---------------------- |
| api-gateway      | 8080  | REST/JSON  | public            | all services via gRPC             | clients (mobile, web)  |
| api-gateway      | 9090  | gRPC       | internal          | (also serves gRPC for sidecar)    | (no external)          |
| user             | 9090  | gRPC       | internal          | api-gateway                       | (none)                 |
| ride             | 9090  | gRPC       | internal          | api-gateway, matching, payment    | (none)                 |
| delivery         | 9090  | gRPC       | internal          | api-gateway, matching, payment    | (none)                 |
| carpool          | 9090  | gRPC       | internal          | api-gateway, matching             | (none)                 |
| matching         | 9090  | gRPC       | internal          | api-gateway, all booking services | (none)                 |
| payment          | 9090  | gRPC       | internal          | api-gateway, notification         | (none, calls Stripe externally) |
| notification     | 9090  | gRPC       | internal          | api-gateway                       | (none, calls FCM/Twilio externally) |
| realtime         | 9090  | gRPC       | internal          | api-gateway, all booking services | (none, exposes WebSocket on 8081) |
| realtime         | 8081  | WebSocket  | public (origin-authenticated) | (none — clients connect here) | mobile, web (auth via short-lived JWT) |

### North-south: REST via `falcon-http`

- The api-gateway is a single `falcon-http` instance (or N replicas behind a k8s Service).
- All public routes are under `/api/v1/...` per the workspace convention.
- Auth: Bearer token (Clerk-issued JWT) verified at the gateway using `fx-jwt`; downstream services trust the gateway's gRPC metadata for `x-user-id` and `x-roles` claims.
- WebSocket upgrade happens at the **realtime** service directly on port 8081 — not through the gateway — because long-lived connections don't benefit from gateway-level routing and the gateway is the wrong place to hold driver-location streams open.

### East-west: gRPC over mTLS via `falcon-grpc`

- Every service exposes a gRPC port. Service discovery via `falcon-mesh-agent` (registers on boot, resolves via `falcon-mesh-client::grpc_target(service_name)`).
- mTLS certs issued by `falcon-pki` PkiEngine, Ed25519, 24h rotation.
- Plaintext gRPC is **forbidden in production builds**; the workspace convention. `NoopMeshClient` returns `MeshError::Disabled` loudly if mTLS is not configured.
- Each service defines its `.proto` in `services/<name>/proto/`. Generated code committed to the repo (no `build.rs` proto generation in CI to avoid protoc dependency creep — see Open Questions).

### In-process pub/sub (replacing NATS for v1)

- Services exchange events through `tokio::mpsc` channels inside their own process, plus a thin wrapper in `crates/observability` that exposes a `publish(topic, event)` / `subscribe(topic) -> Receiver` interface.
- Cross-service events go via gRPC unary calls or server-streaming RPCs (e.g., `SubscribeToDriverLocations(stream)`), not via a broker.
- This works for Phase 1 (single matching pod, low event volume). When we need to shard matching across pods (Phase 2+), we revisit: candidate brokers are **NATS JetStream** (design-doc default) or a self-hosted Kafka. Either way, the broker is behind a `crates/events` abstraction so service code is broker-agnostic.
- The `crates/events` interface:
  ```rust
  pub trait EventBus: Send + Sync {
      async fn publish(&self, topic: &Topic, event: &Event) -> Result<(), BusError>;
      async fn subscribe(&self, topic: &Topic) -> Result<BoxStream<'static, Event>, BusError>;
  }
  pub struct InProcBus { /* tokio::broadcast or mpsc fan-out */ }
  // pub struct JetStreamBus { /* Phase 2+ */ }
  ```

### Realtime tier (replacing Elixir/Phoenix)

- The `realtime` service is a `falcon-http` instance with a `WebSocket` route on port 8081.
- Internal: subscribes to driver-location events via gRPC from `ride`/`delivery`/`carpool` services, fans out to connected WebSocket clients.
- Backpressure: each connection has a bounded outbound channel (e.g., 100 messages); slow clients are dropped, not buffered.
- Presence: per-driver "last seen" timestamp in `fx-redis` (TTL 30s); a periodic `presence` sweep prunes stale connections.
- Auth: client opens WebSocket with a short-lived JWT (Clerk-issued, 60s TTL, single-use claim `sub=driver_id` or `sub=rider_id`). The realtime service validates the JWT and subscribes the connection to a topic derived from the claim.

### Cargo member dependency graph (top of iceberg)

```text
api-gateway  ──▶  all services (gRPC clients)
ride         ──▶  matching, payment, realtime (gRPC)
delivery     ──▶  matching, payment, realtime (gRPC)
carpool      ──▶  matching, realtime (gRPC)
matching     ──▶  none (calls Postgres + Redis + Mapbox)
payment      ──▶  notification (gRPC)
notification ──▶  none (calls FCM/Twilio)
user         ──▶  none
realtime     ──▶  ride, delivery, carpool (gRPC server streams)
```

No cycles. `matching` is at the bottom of the graph — it is the only service that takes a write path to spatial indexes and is the bottleneck for scaling.

### Service deployment shape (per `ridereserve-deployment.mmd`)

The design-doc deployment diagram is **kept as-is for sizing and topology**: 3+ API gateway pods, 1-2 pods per core service, 2 realtime pods, 1 primary + 1 replica Postgres, 3-node Redis, 3-node NATS.

We swap:
- 3-node NATS → in-process channels (no cluster; revisit at scale)
- Phoenix pods → realtime (Rust) pods

Replicas per service in the k8s base manifest will be:

| Service       | Replicas | CPU req | Mem req |
| ------------- | -------- | ------- | ------- |
| api-gateway   | 3        | 500m    | 256Mi   |
| user          | 2        | 500m    | 256Mi   |
| ride          | 2        | 1       | 512Mi   |
| delivery      | 1        | 500m    | 256Mi   |
| carpool       | 2        | 1       | 512Mi   |
| matching      | 2        | 1       | 512Mi   |
| payment       | 1        | 500m    | 256Mi   |
| notification  | 1        | 500m    | 256Mi   |
| realtime      | 2        | 500m    | 512Mi   |

Matches the design-doc pod sizes exactly.

## Consequences

### Positive

- **Workspace-conformant**: REST north-south + gRPC east-west with mTLS is already the varxius pattern; we adopt it unchanged.
- **No new broker to operate** for Phase 1.
- **Realtime in Rust**: one language for the whole tier; ops skills transfer.
- **Reuse**: `falcon-http` and `falcon-grpc` are battle-tested; `fx-jwt`, `fx-grpc`, `fx-websocket` are all vendored.

### Negative

- **In-process pub/sub caps scaling**: matching can only scale vertically until we shard. Acceptable for Phase 1 (single pod, ~500 daily rides in Year 1 per design-doc projections).
- **Realtime WebSocket on 8081 is a separate ingress path**: needs its own TLS cert and k8s Service. Marginal operational cost.
- **No broker = no cross-pod event replay**: if a `notification` pod crashes mid-dispatch, the event is lost. Mitigated by writing events to Postgres before publish (outbox pattern, see ADR-0004).

### Neutral

- **Per-service gRPC contracts are committed in source**: `*.proto` files live in `services/<name>/proto/` and the generated code is committed. We do not run a `build.rs` protoc step in CI (avoids a protoc dependency in the Rust toolchain). Pro: reproducible builds. Con: hand-written generated code can drift from the proto. Mitigation: `buf`-style lint scripts in `scripts/lint.sh` to catch drift.

## Open questions

1. **Proto tooling**: do we vendor `buf` (Go binary) for lint/breaking-change detection, or hand-roll a `protolock`-style JSON check? Default to a hand-rolled JSON snapshot of every `.proto` in `proto.lock.json`, checked in CI.
2. **Outbox pattern**: do all event publishers write to a `outbox` table in Postgres before calling `EventBus::publish`? Yes for `payment`, `notification`, and any service whose event loss is a money/safety issue. No for high-volume best-effort (location breadcrumbs).
3. **WebSocket auth refresh**: how does a mobile client refresh a 60s JWT without reconnecting? Option A: silent refresh on a side channel (REST ping every 30s returns a new JWT). Option B: WebSocket sub-protocol with a `REFRESH` control frame. Default to A — simpler, more debuggable.
4. **Service mesh sidecar**: workspace uses Istio. Do we need Istio sidecars on RideReserve pods, or does mTLS at the `falcon-grpc` layer suffice? Default: skip Istio sidecars for v1; mTLS at the app layer is enough. Revisit at Phase 3.
