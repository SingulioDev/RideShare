-- Init script for ClickHouse container (mounted at /docker-entrypoint-initdb.d/).
-- Runs once on first container start; idempotent.
-- See ADR-0004 for data-layer rationale.

CREATE DATABASE IF NOT EXISTS ridereserve;

CREATE TABLE IF NOT EXISTS ridereserve.trip_events_ch
(
    event_id UUID,
    booking_id UUID,
    rider_id UUID,
    driver_id UUID,
    service_type LowCardinality(String),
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
    payload String
)
ENGINE = MergeTree
PARTITION BY toYYYYMM(event_ts)
ORDER BY (service_type, event_ts, booking_id)
TTL event_ts + INTERVAL 2 YEAR;

CREATE TABLE IF NOT EXISTS ridereserve.driver_locations_ch
(
    driver_id UUID,
    booking_id Nullable(UUID),
    ts DateTime64(3),
    lat Float64,
    lng Float64,
    speed_mps Float32,
    heading_deg Float32
)
ENGINE = MergeTree
PARTITION BY toYYYYMM(ts)
ORDER BY (driver_id, ts)
TTL ts + INTERVAL 90 DAY;
