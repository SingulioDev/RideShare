# RideReserve — Risk Register & Open Questions

**Date**: 2026-06-01
**Status**: Scaffold phase; no mitigations implemented yet.
**Supersedes / extends**: §Risk Assessment and §Next Steps of `docs/superpowers/specs/2026-05-29-ridereserve-design.md`.

Risks are scored as **P(probability) × I(impact)** = **Risk score (1-25)**. Mitigations are the design-doc defaults unless noted, plus additions from the stack pivot (ADR-0001).

## Risk register

| ID  | Risk                                                    | P | I  | Score | Mitigation                                                                                                                                                                                                                       |
| --- | ------------------------------------------------------- | - | -- | ----- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R1  | Regulatory / TNC licensing per state                    | 4 | 5  | 20    | Engage transportation counsel before Phase 1 launch. Default launch state: one with permissive TNC framework (e.g., AZ, CO, FL). Carpool structured as cost-sharing where possible.                                                   |
| R2  | Driver supply shortage                                  | 3 | 5  | 15    | Phase 1 targets drivers with **supplemental income** as the value prop (per design doc: "Driver incentive: Full-time gig work → Supplemental income on existing routes"). Incentive program in Phase 2+ once matching improves. |
| R3  | Safety incident (assault, accident)                     | 2 | 5  | 10    | Comprehensive verification (Clerk Identity + Stripe Identity or Onfido selfie match). Background checks via Checkr before activation. SOS button + trip sharing + 24/7 safety team response. Insurance: $1M commercial auto.  |
| R4  | Uber / Lyft adds scheduling + carpool                   | 2 | 3  | 6     | Focus on trust + rebook + recurring (carpool is the moat). Uber's carpool (Uber Pool) failed; their scheduling is rumored but not productized. Watch quarterly.                                                                  |
| R5  | Insurance costs too high                                | 3 | 4  | 12    | Partner with rideshare insurer (Buckle, Slice). Phase 1 cost built into platform fee. Phase 3+ need carpool cost-sharing policy — legal review per state.                                                                          |
| R6  | Low carpool density at launch                           | 4 | 3  | 12    | Phase 3 niche launch at single airport hub (airport employees, predictable schedules). Expand to second hub only after ≥3 recurring groups at first hub.                                                                          |
| R7  | **Stack pivot risk** — Rust/Lua/Zig/FalconJS instead of Go/Elixir/RN | 3 | 3 | 9 | Conformance with workspace zero-external-crate policy reduces vendor risk. Mitigated by reusing battle-tested `falcon-http` and `falcon-grpc`. Risk increases if we discover we need Phoenix-grade real-time fan-out; revisit broker decision at Phase 3. |
| R8  | **FalconJS mobile-shell immaturity** — Capacitor vs. native iOS/Android | 2 | 4 | 8 | Defer mobile-shell decision to ADR-0005 (post-scaffold). Default: Capacitor + native shell wrapping the TS core. If shell performance or push-notification reliability is unacceptable, fall back to Swift + Kotlin. |
| R9  | **PostGIS performance** at scale                        | 2 | 4  | 8     | Match design-doc algorithm with SQL extensions (`ST_DWithin`, `ST_Distance`) for Phase 1. If profiling shows the matching pass is SQL-bound at Year 2 volumes (5K daily rides), drop to Zig kernel via FFI per ADR-0001.              |
| R10 | **Embedding model drift** — `nomic-embed-text` version changes | 2 | 2 | 4 | Store `model_version` in `commute_embeddings` (ADR-0004). On model upgrade, dual-write old + new for 30 days, then a migration script re-embeds.                                                  |
| R11 | **ClickHouse ↔ Postgres drift**                          | 2 | 3  | 6     | Postgres is the system of record. ClickHouse is fed by a tail worker on the `trip_events` table. Reconciliation cron checks row counts per partition. TTL on ClickHouse matches the design-doc retention (2 years events, 90 days locations). |
| R12 | **WebSocket scale** on the realtime tier                | 3 | 4  | 12    | Phase 1: ≤500 daily rides → ≤1k concurrent WebSockets per pod → manageable. Phase 3: 25K daily → 50k+ concurrent → may need sharding. Monitor connection count per pod; alert at 5k/pod. Backpressure: drop slow clients, do not buffer. |
| R13 | **Clerk lock-in** (PII in a third-party auth)           | 2 | 3  | 6     | Clerk is the v1 default. If a state regulator requires zero-PII or self-hosted auth, swap to `fx-jwt` + a custom phone/email flow. Decision deferred to Phase 4 (compliance-driven).                                                    |
| R14 | **Stripe Connect account-onboarding friction** for drivers | 3 | 3 | 9 | Driver onboarding flow is its own P0 in Phase 1. Use Stripe Connect Express for fastest KYC. Fall back to Custom if regulators require.                                                                                              |
| R15 | **Mapbox API cost**                                     | 2 | 3  | 6     | Phase 1-2 use Mapbox Directions API. At Phase 3, evaluate self-hosted OSRM (free, but ops cost). Cache routes in `fx-redis` keyed by `(origin, destination, traffic_bucket)` for 5 min. |
| R16 | **No-code-yet gap** — design doc & ADRs exist, but no implementation, so we can't validate assumptions | 4 | 3 | 12 | Phase 1 starts immediately after this scaffold lands. First two weeks: spike the matching algorithm against synthetic commute data; spike the booking FSM; spike the realtime WebSocket. These spikes de-risk before committing to the full phase. |

## Open questions

These need answers (or explicit deferrals) before or during Phase 1.

### Architecture

1. **Mobile shell** — Capacitor (webview) or native Swift/Kotlin wrapping the FalconJS core? Tracked as ADR-0005. **Defer to Phase 1 week 2** (after the TS core is stable enough to wrap).
2. **Broker decision** — when do we need NATS or Kafka? Default: in-process for v1, revisit at Phase 3 when matching sharding matters. **Defer to Phase 3 design checkpoint.**
3. **Service mesh sidecars** — do we run Istio sidecars on RideReserve pods or rely on mTLS at the `falcon-grpc` layer? Default: skip sidecars for v1, app-layer mTLS only. **Defer to Phase 2.**
4. **Embedding model** — `nomic-embed-text` (workspace default) or a hosted equivalent? Default: local Ollama for dev, hosted for prod. **Answer in Phase 1 week 1.**

### Data

5. **Schema migration tool** — `golang-migrate` (Go binary, single-shot) or a Rust-native migrator like `refinery`? Default: `golang-migrate`. **Answer in Phase 1 week 1.**
6. **PostGIS extension FFI** — Zig kernels if profiling demands. **Defer to post-Phase 1 spike.**
7. **OSRM self-host** — when? **Defer to Phase 3 economics review.**

### Product / regulatory

8. **Carpool legal structure** — cost-sharing vs. commercial? Varies by state. **Engage counsel in Phase 1 week 1.**
9. **First launch state** — which state for Phase 1? Default: AZ (permissive TNC, large airport, predictable carpool density at Sky Harbor). **Answer in Phase 1 week 1.**
10. **Insurance partner** — Buckle, Slice, or other? **Engage in Phase 1 week 1.**
11. **First launch employer** — for Phase 3 carpool. Airport shuttle company or airport itself? **Engage in Phase 2.**
12. **Senior accessibility (WAV drivers)** — required by ADA? Build in Phase 1 (basic) or Phase 4? **Defer to Phase 4 unless regulator demands earlier.**

### Engineering

13. **`proto` lint/breaking-change tool** — hand-rolled JSON snapshot vs. `buf`? Default: hand-rolled. **Answer in Phase 1 week 1.**
14. **Outbox worker runtime** — embedded in `notification` service, or a separate `services/outbox`? Default: separate. **Defer to Phase 2.**
15. **OTel collector sink** — Jaeger (dev) → what in prod? Tempo, Honeycomb, Datadog? **Defer to Phase 2.**

## Things that are NOT risks (we explicitly accept)

- **We are not building a game** — this is a regulated, real-money, real-safety product. The bar is high; we accept that.
- **We are not a marketplace for strangers meeting for the first time without verification** — every driver is background-checked; every rider is phone-verified. This is a hard requirement, not a risk to mitigate.
- **We are not chasing Uber's TAM** — we are a scheduled + recurring service for niches Uber doesn't serve well. The narrower positioning reduces a dozen risks simultaneously.
