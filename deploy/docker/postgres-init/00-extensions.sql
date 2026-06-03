-- Init script for postgres container (mounted at /docker-entrypoint-initdb.d/).
-- Runs once on first container start; idempotent so safe to leave.
-- See ADR-0004 for data-layer rationale.

-- Required extensions
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS vector;

-- Verify versions in logs
DO $$
BEGIN
    RAISE NOTICE 'PostgreSQL: %', version();
    RAISE NOTICE 'PostGIS: %', postgis_version();
    RAISE NOTICE 'pgvector: installed';
END
$$;
