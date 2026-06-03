# RideReserve — Phased Build Plan

**Companion to**: `docs/superpowers/specs/2026-05-29-ridereserve-design.md` and the four ADRs in `docs/adr/`.
**Date**: 2026-06-01
**Status**: Scaffold phase; no code yet.

This plan re-cuts the design doc's four phases into **shippable vertical slices** for the Rust+FalconJS stack. Each phase is a working end-to-end thin slice (data + API + client + deploy) — not a horizontal layer.

## Phase 1 — Scheduled Rides ("Reserve") — months 1-4

**Goal**: A user can book a scheduled ride, a driver can accept it, both can see live trip status. Single service slice.

### Scope

| Feature                                       | Priority | Effort | Service(s)          |
| --------------------------------------------- | -------- | ------ | ------------------- |
| Workspace bootstrap (Cargo workspace, CI)     | P0       | 1 wk   | all                 |
| Postgres+PostGIS+pgvector + ClickHouse + Redis dev docker-compose | P0 | 1 wk | all |
| Schema migrations (users, driver_profiles, bookings, outbox, idempotency, trip_events) | P0 | 2 wk | all |
| User service (Clerk JWT verify, profile CRUD) | P0       | 2 wk   | user                |
| Ride service (booking creation, status FSM)   | P0       | 3 wk   | ride                |
| API gateway (REST → gRPC fan-out)             | P0       | 2 wk   | api-gateway         |
| Matching engine v1 (Reserve only: simple nearest-driver within time window) | P0 | 3 wk | matching |
| Realtime service (WebSocket on 8081)          | P0       | 2 wk   | realtime            |
| Notification service (SMS via Twilio, push via FCM) | P0  | 2 wk   | notification        |
| Payment service (Stripe Connect, hold+capture) | P0      | 3 wk   | payment             |
| Mobile app shell (TypeScript + FalconJS)      | P0       | 4 wk   | apps/mobile         |
| Mobile: booking flow, trip status screen      | P0       | 3 wk   | apps/mobile         |
| Web: rider booking, driver dispatch console (basic) | P0  | 3 wk   | apps/web            |
| k8s base manifests (per-service Deployment + Service + ConfigMap) | P0 | 2 wk | deploy/k8s |
| Observability: OTel → Jaeger (dev), structured logs, basic Prometheus metrics | P0 | 1 wk | all |
| End-to-end test harness (Playwright + mobile-driver) | P0 | 2 wk | tests/e2e |
| Safety: SOS button, trip sharing via SMS link | P0       | 1 wk   | mobile + notification |
| Ratings + reviews                            | P1       | 1 wk   | ride + user         |
| Favorite/rebook drivers                      | P1       | 1 wk   | ride                |
| Trip history                                 | P2       | 1 wk   | ride                |

**Total estimated effort**: ~38 person-weeks. With a team of 4 (1 backend lead, 2 backend, 1 mobile+web) this is roughly **4 months** as the design doc states. With a team of 2, **6-7 months**.

### Definition of "Phase 1 done"

A rider can:
1. Sign up (Clerk) and create a profile
2. Book a ride 2 hours from now from address A to address B
3. See a list of available drivers
4. Pick a driver, see the fare, confirm with payment held
5. Get a push notification when the driver accepts
6. Watch the driver's live location on a map (WebSocket)
7. Get an SMS reminder 15 min before pickup
8. Mark the trip complete, rate the driver
9. Driver can do the inverse flow: see incoming requests, accept, navigate, mark picked up / dropped off

If a real rider and a real driver can do this end-to-end on the dev cluster, Phase 1 is done.

### Tech introduced in Phase 1

- All foundation crates (`fx-pg`, `fx-redis`, `fx-grpc`, `fx-websocket`, `fx-jwt`, `fx-lua`, `fx-config`, `fx-log`, `fx-error`, `fx-time`, `fx-id`, `fx-validator`, `fx-serde`, `fx-twilio`)
- `falcon-http` + `falcon-grpc` + `falcon-mesh-client` + `falcon-pki`
- `crates/domain`, `crates/errors`, `crates/observability`, `crates/policy` (Lua stub)
- `services/api-gateway`, `services/user`, `services/ride`, `services/matching`, `services/payment`, `services/notification`, `services/realtime`
- 1 Lua policy file (`policies/lua/matching_weights.lua`)
- k8s base for the 7 services above

### Explicitly NOT in Phase 1

- Delivery (Phase 2)
- Carpool (Phase 3)
- Recurring bookings (Phase 2)
- Multi-city / multi-region (Phase 4)
- Employer dashboard (Phase 4)
- ClickHouse-backed analytics dashboards (just write the data; the dashboards come in Phase 2)

---

## Phase 2 — Courier Delivery ("Deliver") — months 5-7

**Goal**: Same drivers can fulfill local deliveries in gaps between scheduled rides.

### Scope (additions to Phase 1)

| Feature                                       | Priority | Effort | Service(s)          |
| --------------------------------------------- | -------- | ------ | ------------------- |
| Delivery service (package creation, size, photo) | P0    | 2 wk   | delivery            |
| Proof of delivery (photo + signature upload to MinIO) | P0 | 2 wk | delivery |
| Insurance add-on ($2.99, $500 coverage)       | P1       | 1 wk   | delivery + payment  |
| Real-time package tracking (reuses realtime tier) | P0    | 1 wk   | delivery            |
| Multi-stop delivery routing (1 driver, N stops) | P1     | 2 wk   | delivery + matching |
| Business accounts (bulk delivery, invoiced billing) | P2 | 2 wk | payment + user |
| Delivery history + reporting (ClickHouse-backed) | P2    | 1 wk   | analytics tier (new) |
| Recurring bookings (RRULE-based, design doc §bookings) | P0 | 2 wk | ride + delivery |
| ClickHouse analytics dashboards (Grafana)    | P1       | 2 wk   | ops                 |

**Total estimated effort**: ~13 person-weeks (incremental).

### Definition of "Phase 2 done"

A user can:
1. Create a delivery (small/medium/large, optional insurance, optional signature required)
2. Pay (with insurance add-on if selected)
3. Watch the driver pick up, drive to drop-off, and capture a proof-of-delivery photo
4. Get an SMS notification at each state transition

---

## Phase 3 — Carpool ("Commute") — months 8-10

**Goal**: Recurring commute matching. First niche: airport employees at a single hub.

### Scope (additions to Phases 1+2)

| Feature                                       | Priority | Effort | Service(s)          |
| --------------------------------------------- | -------- | ------ | ------------------- |
| Carpool service (commute profiles, route geometry) | P0   | 2 wk   | carpool             |
| Carpool matching v2 (design-doc scoring algorithm: route overlap, pickup distance, schedule fit, detour, trust) | P0 | 3 wk | matching + matching-core |
| Embedding-based similarity fallback (pgvector) | P1     | 1 wk   | matching            |
| Recurring booking engine (RRULE, RRULE exceptions) | P0  | 2 wk   | carpool + ride      |
| Weekly commuter pass ($45-65/wk)              | P1       | 1 wk   | payment             |
| Carpool group chat (text, in-app)            | P1       | 1 wk   | realtime + carpool  |
| Schedule change handling (driver sick day, rider out) | P0 | 1 wk | carpool |
| Trust/safety features (women-only groups, gender preference where legal) | P0 | 2 wk | carpool + user |
| Lua policy: live-tunable matching weights     | P1       | 1 wk   | policy              |
| Employer dashboard (beta, single employer)   | P2       | 3 wk   | apps/web            |

**Total estimated effort**: ~17 person-weeks (incremental).

### Definition of "Phase 3 done"

A rideshare driver at the target airport can:
1. Create a recurring commute profile (home → airport, Mon-Fri 6am)
2. Set available seats (e.g., 3) and price per seat ($8)
3. Get matched to airport employees whose commute overlaps
4. Confirm recurring bookings
5. Each weekday at pickup, the driver sees the day's riders, picks them up in order
6. Riders pay per-seat or with a weekly pass

---

## Phase 4 — Scale — months 11-14

**Goal**: Multi-city, employer-sponsored, accessibility.

### Scope (additions to Phases 1+2+3)

| Feature                                       | Priority | Effort | Service(s)          |
| --------------------------------------------- | -------- | ------ | ------------------- |
| Employer-sponsored carpool platform ($299/mo) | P2      | 4 wk   | payment + carpool + user |
| Multi-city expansion (per-city config, regulatory hooks) | P1 | 4 wk | all |
| Corporate accounts (business travel)          | P2       | 3 wk   | payment + user      |
| Insurance partnerships (rideshare insurer integration) | P1 | 2 wk | payment |
| Accessibility features (wheelchair WAV drivers, accessibility filter) | P1 | 2 wk | user + ride |
| Analytics: driver optimization (matching yield, deadhead miles) | P2 | 2 wk | analytics |
| Broker decision (NATS vs Kafka, when sharding matters) | P1 | 1 wk | platform |
| ClickHouse → OLAP cube (if dashboards need a semantic layer) | P2 | 2 wk | analytics |

**Total estimated effort**: ~20 person-weeks (incremental).

---

## Team shape per phase

| Phase | Team (typical)                                          |
| ----- | ------------------------------------------------------- |
| 1     | 1 backend lead + 2 backend + 1 mobile/web + 1 SRE/DevOps (4-5 people, 4 months) |
| 2     | +1 backend (delivery specialist) + 0.5 mobile (delivery UX) |
| 3     | +1 backend (matching/ML) + 0.5 web (employer dashboard) |
| 4     | +1 backend (platform/multi-city) + 0.5 SRE              |

**Total to launch + 6 months scale**: 7-8 people for 14 months.

---

## Risks driving phase ordering

1. **Driver supply** is the binding constraint (design doc §Risk Assessment). We build Reserve first because the per-ride pricing model is the most attractive to drivers (highest per-trip earnings).
2. **Carpool density** is a cold-start problem (design doc flags this as High/Medium). We start it in Phase 3 with a single hub (airport employees) so density is achievable before the matching engine is asked to scale.
3. **Regulatory** is state-by-state. Each phase's launch city is one we can credibly TNC-permit in the available time.
4. **Insurance** is the largest non-engineering cost. Phase 1 partners with a rideshare insurer (Buckle) for $1M commercial auto liability; Phase 2 adds goods-in-transit; Phase 3 needs advice on carpool cost-sharing coverage.

---

## What ships at the end of each phase (go-live criteria)

| Phase | Go-live gate                                                                                   |
| ----- | ---------------------------------------------------------------------------------------------- |
| 1     | 5 paying riders + 5 active drivers in one city complete a real ride end-to-end                |
| 2     | 10 deliveries completed with proof-of-delivery captured and verified                          |
| 3     | 3+ recurring carpools running 5 days/week with ≥2 riders per group                            |
| 4     | 2nd city launched + 1 employer-sponsored program signed                                       |
