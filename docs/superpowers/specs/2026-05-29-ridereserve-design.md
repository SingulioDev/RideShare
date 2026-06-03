# RideReserve — Design Document

**Date**: 2026-05-29
**Status**: Draft (Ralph Loop — Updated from user input)
**Author**: Claude Opus 4.8

---

## Executive Summary

**RideReserve** is a scheduled transportation app for iOS and Android that combines three services into one platform: scheduled private rides, local courier delivery, and recurring commuter carpooling. Unlike Uber/Lyft (on-demand), RideReserve focuses on **scheduled, trusted relationships** between riders and drivers.

**One-sentence pitch**: RideReserve lets people schedule rides, send local deliveries, and find trusted drivers or carpool partners heading the same direction.

---

## Product Definition

### The Three Services

| Service | Use Case | Pricing Model |
|---------|----------|---------------|
| **Reserve** — Scheduled private rides | Airport, medical appointments, events, seniors, custom rides | Per-ride pricing with booking fee (15-25% platform fee) |
| **Deliver** — Courier/package delivery | Documents, keys, small packages, business deliveries, forgotten items | Per-delivery fee (20% platform fee) |
| **Commute** — Recurring carpool matching | Work commutes, hospital shifts, warehouse workers, office parks | Small per-seat fee ($1.50) or weekly pass ($45) |

### Key Differentiator vs Uber/Lyft

| Factor | Uber/Lyft | RideReserve |
|--------|-----------|-------------|
| Model | On-demand ("come get me now") | Scheduled + recurring |
| Driver relationship | Anonymous, one-time | Trusted, rebookable, favorite |
| Pricing | Surge pricing | Predictable, scheduled pricing |
| Driver incentive | Full-time gig work | Supplemental income on existing routes |
| Carpool | Uber Pool (on-demand sharing) | Recurring commute matching |

---

## Target Market

| Segment | Size | Need |
|---------|------|------|
| **Airport travelers** | 2.9M daily US air passengers | Reliable scheduled rides, no surge pricing |
| **Medical patients** | 35M annual medical transport trips | Scheduled, trusted drivers for appointments |
| **Commuters** | 128M daily US commuters, 76% drive alone | Cheaper than solo driving, cheaper than Uber |
| **Small businesses** | 33M US small businesses | Local courier delivery without dedicated fleet |
| **Seniors** | 56M Americans 65+ | Reliable, trusted transportation |
| **Airport/hospital employees** | 2M+ workers | Recurring shift commutes, expensive parking |
| **College students** | 19M US students | Price-sensitive, recurring campus routes |

---

## Pricing & Revenue Model

### Reserve (Scheduled Rides)

| Item | Pricing |
|------|---------|
| Base fare | Driver sets rate (per mile or flat) |
| Platform fee | 15-25% of fare |
| Booking fee | $1.99 per reservation |
| Cancellation fee | $5-10 (split: 70% driver, 30% platform) |

### Deliver (Courier)

| Item | Pricing |
|------|---------|
| Base delivery fee | Driver sets rate (by distance/package size) |
| Platform fee | 20% of delivery fee |
| Insurance add-on | $2.99 for high-value items ($500 coverage) |
| Proof of delivery | Included (photo + signature) |

### Commute (Carpool)

| Model | Pricing |
|-------|---------|
| **Per-seat fee** | Rider pays $6-12/commute, driver gets 80%, platform keeps 20% |
| **Weekly commuter pass** | $45-65/week unlimited commutes, platform keeps 20% |
| **Employer-sponsored (future)** | $299/month per company, employees ride free, platform takes transaction fee |

### Revenue Projections

| Year | Users | Daily Rides | Monthly Revenue | ARR |
|------|-------|------------|-----------------|-----|
| Year 1 | 10K | 500 | $45K | $540K |
| Year 2 | 100K | 5,000 | $450K | $5.4M |
| Year 3 | 500K | 25,000 | $2.25M | $27M |

---

## Technology Stack

| Layer | Technology | Rationale |
|-------|-----------|-----------|
| **Mobile** | React Native (Expo) | Cross-platform, fast development, real-time features |
| **Backend API** | Go (Gin) | High throughput for ride matching, low latency |
| **Real-time** | Elixir/Phoenix + WebSockets | Driver location tracking, live trip updates |
| **Matching Engine** | Go service | Route matching, schedule optimization |
| **Database** | PostgreSQL + PostGIS | Spatial queries for route matching |
| **Cache** | Redis | Real-time driver locations, session state |
| **Message Queue** | NATS | Booking confirmations, notifications, payment processing |
| **Payments** | Stripe Connect | Marketplace payments (rider → platform → driver) |
| **Maps/Routing** | Mapbox / OSRM | Route calculation, ETA, distance |
| **Auth** | Clerk | Phone + email auth, identity verification |
| **Push Notifications** | Firebase Cloud Messaging | Ride reminders, driver alerts |
| **SMS** | Twilio | Booking confirmations, driver communication |
| **Infrastructure** | Kubernetes (EKS/GKE) | Scalable, multi-region |

---

## System Architecture

### Service Diagram

```
┌─────────────────────────────────────────────────────────────────────┐
│                        CLIENT LAYER                                  │
│  ┌──────────────────────────┐    ┌──────────────────────────────┐   │
│  │   iOS App (React Native) │    │  Android App (React Native)  │   │
│  └──────────┬───────────────┘    └──────────────┬────────────────┘   │
└─────────────┼──────────────────────────────────┼─────────────────────┘
              │           HTTPS/TLS 1.3           │
              └───────────────┬───────────────────┘
                              │
┌─────────────────────────────┼───────────────────────────────────────┐
│                     API GATEWAY (Go/Gin)                             │
│  Auth · Rate Limiting · Request Validation · WebSocket Upgrade      │
└─────────────────────────────┬───────────────────────────────────────┘
                              │
┌─────────────────────────────┼───────────────────────────────────────┐
│                       CORE SERVICES                                  │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────────────┐   │
│  │ User Service  │  │ Ride Service  │  │ Delivery Service         │   │
│  │ • Profiles    │  │ • Booking     │  │ • Package creation       │   │
│  │ • Verification│  │ • Scheduling  │  │ • Driver matching        │   │
│  │ • Ratings     │  │ • Status      │  │ • Proof of delivery      │   │
│  │ • Favorites   │  │ • History     │  │ • Insurance              │   │
│  └──────┬───────┘  └──────┬───────┘  └──────────┬───────────────┘   │
│         │                 │                      │                   │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │                    Carpool Service                             │   │
│  │  • Commute profiles    • Route matching    • Recurring booking │   │
│  │  • Schedule sync       • Seat management   • Group messaging   │   │
│  └──────────────────────────┬───────────────────────────────────┘   │
│                             │                                        │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │                Matching Engine (Go)                            │   │
│  │  • Spatial route matching    • Schedule overlap detection     │   │
│  │  • Detour calculation        • Multi-rider optimization       │   │
│  │  • Rating/trust scoring      • Driver availability matching   │   │
│  └──────────────────────────────────────────────────────────────┘   │
│                                                                      │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────────────┐   │
│  │ Payment Svc   │  │ Notification │  │  Real-time Service        │   │
│  │ • Stripe      │  │ • Push/Email │  │  • Phoenix Channels       │   │
│  │ • Payouts     │  │ • SMS        │  │  • Driver location        │   │
│  │ • Invoicing   │  │ • Templates  │  │  • Trip status updates    │   │
│  └──────────────┘  └──────────────┘  └──────────────────────────┘   │
└──────────────────────────────────────────────────────────────────────┘
                              │
┌─────────────────────────────┼───────────────────────────────────────┐
│                       DATA LAYER                                     │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────────────┐   │
│  │ PostgreSQL   │  │ Redis         │  │ NATS JetStream            │   │
│  │ + PostGIS    │  │ • Driver loc  │  │ • Booking events          │   │
│  │ • Spatial    │  │ • Sessions    │  │ • Payment processing      │   │
│  │ • Users      │  │ • Rate limit  │  │ • Notifications           │   │
│  │ • Bookings   │  │ • Ride cache  │  │                          │   │
│  └──────────────┘  └──────────────┘  └──────────────────────────┘   │
└──────────────────────────────────────────────────────────────────────┘
                              │
┌─────────────────────────────┼───────────────────────────────────────┐
│                     EXTERNAL SERVICES                                │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────────────┐     │
│  │ Mapbox / │  │ Stripe   │  │ Twilio   │  │  Clerk           │     │
│  │ OSRM     │  │ Connect  │  │ SMS/Verify│  │  Auth            │     │
│  └──────────┘  └──────────┘  └──────────┘  └──────────────────┘     │
└──────────────────────────────────────────────────────────────────────┘
```

### Core Data Model

```sql
-- Users
CREATE TABLE users (
    id UUID PRIMARY KEY,
    phone VARCHAR(20) UNIQUE NOT NULL,
    email VARCHAR(255),
    name VARCHAR(255) NOT NULL,
    avatar_url TEXT,
    role TEXT NOT NULL CHECK (role IN ('rider', 'driver', 'both')),
    verification_status TEXT DEFAULT 'unverified',
    rating_avg DECIMAL(3,2) DEFAULT 0,
    rating_count INT DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE driver_profiles (
    id UUID PRIMARY KEY REFERENCES users(id),
    license_number VARCHAR(50),
    license_state VARCHAR(2),
    vehicle_make VARCHAR(100),
    vehicle_model VARCHAR(100),
    vehicle_year INT,
    vehicle_color VARCHAR(50),
    vehicle_plate VARCHAR(20),
    insurance_provider VARCHAR(100),
    insurance_policy_number VARCHAR(100),
    insurance_expiry DATE,
    background_check_status TEXT DEFAULT 'pending',
    background_check_date DATE,
    max_passengers INT DEFAULT 4,
    wheelchair_accessible BOOLEAN DEFAULT false,
    service_types TEXT[] DEFAULT ARRAY['reserve'],  -- reserve, deliver, carpool
    is_active BOOLEAN DEFAULT false
);

-- Commute Profiles (Carpool)
CREATE TABLE commute_profiles (
    id UUID PRIMARY KEY,
    user_id UUID REFERENCES users(id),
    role TEXT NOT NULL CHECK (role IN ('rider', 'driver')),
    
    -- Location
    home_lat DECIMAL(10,7) NOT NULL,
    home_lng DECIMAL(10,7) NOT NULL,
    home_address TEXT NOT NULL,
    work_lat DECIMAL(10,7) NOT NULL,
    work_lng DECIMAL(10,7) NOT NULL,
    work_address TEXT NOT NULL,
    
    -- Schedule
    days_of_week INTEGER[] NOT NULL,  -- [1,2,3,4,5] for Mon-Fri
    arrival_time TIME NOT NULL,
    departure_time TIME NOT NULL,
    flexibility_minutes INT DEFAULT 15,
    
    -- Rider-specific
    max_price_per_ride DECIMAL(6,2),
    willing_to_walk_meters INT DEFAULT 500,
    max_detour_minutes INT DEFAULT 10,
    seat_preference TEXT,  -- window, aisle, no preference
    gender_preference TEXT,  -- only if legally allowed
    
    -- Driver-specific
    seats_available INT,
    acceptable_detour_km DECIMAL(5,2),
    price_per_seat DECIMAL(6,2),
    
    -- Preferences
    smoking_allowed BOOLEAN DEFAULT false,
    pets_allowed BOOLEAN DEFAULT false,
    music_preference TEXT,
    conversation_preference TEXT,  -- chatty, quiet, no preference
    
    is_active BOOLEAN DEFAULT true,
    is_recurring BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Bookings (Rides)
CREATE TABLE bookings (
    id UUID PRIMARY KEY,
    rider_id UUID REFERENCES users(id),
    driver_id UUID REFERENCES users(id),
    service_type TEXT NOT NULL CHECK (service_type IN ('reserve', 'deliver', 'carpool')),
    status TEXT DEFAULT 'pending',
    -- pending → accepted → in_progress → completed
    -- pending → cancelled
    -- pending → expired
    
    -- Route
    pickup_lat DECIMAL(10,7) NOT NULL,
    pickup_lng DECIMAL(10,7) NOT NULL,
    pickup_address TEXT NOT NULL,
    dropoff_lat DECIMAL(10,7) NOT NULL,
    dropoff_lng DECIMAL(10,7) NOT NULL,
    dropoff_address TEXT NOT NULL,
    
    -- Timing
    scheduled_pickup_at TIMESTAMPTZ NOT NULL,
    estimated_dropoff_at TIMESTAMPTZ,
    actual_pickup_at TIMESTAMPTZ,
    actual_dropoff_at TIMESTAMPTZ,
    
    -- Pricing
    fare_cents INT NOT NULL,
    platform_fee_cents INT NOT NULL,
    driver_earnings_cents INT NOT NULL,
    payment_status TEXT DEFAULT 'pending',
    
    -- Carpool-specific
    carpool_group_id UUID REFERENCES carpool_groups(id),
    is_recurring BOOLEAN DEFAULT false,
    recurrence_pattern TEXT,  -- JSON for RRULE
    
    -- Delivery-specific
    package_description TEXT,
    package_size TEXT CHECK (package_size IN ('small', 'medium', 'large')),
    requires_signature BOOLEAN DEFAULT false,
    insured BOOLEAN DEFAULT false,
    insurance_amount_cents INT,
    proof_of_delivery_photo TEXT,
    proof_of_delivery_signature TEXT,
    
    -- Safety
    emergency_contacts JSONB,
    trip_sharing_enabled BOOLEAN DEFAULT false,
    trip_sharing_contacts TEXT[],
    
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Carpool Groups
CREATE TABLE carpool_groups (
    id UUID PRIMARY KEY,
    driver_id UUID REFERENCES users(id),
    route_name TEXT,
    is_recurring BOOLEAN DEFAULT true,
    max_riders INT DEFAULT 4,
    status TEXT DEFAULT 'active',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE carpool_group_members (
    group_id UUID REFERENCES carpool_groups(id),
    rider_id UUID REFERENCES users(id),
    status TEXT DEFAULT 'pending',
    joined_at TIMESTAMPTZ DEFAULT NOW(),
    PRIMARY KEY (group_id, rider_id)
);
```

---

## Matching Algorithm

### Carpool Matching Engine

```python
def match_carpool_commutes(rider_profile: CommuteProfile) -> list[DriverMatch]:
    """
    Find drivers whose commute route overlaps with the rider's commute.
    Returns ranked matches.
    """
    candidates = query_drivers(
        # Same general direction (broad spatial filter first)
        home_within_km=rider_profile.home_lat, rider_profile.home_lng, 10,
        work_within_km=rider_profile.work_lat, rider_profile.work_lng, 10,
        days_overlap=rider_profile.days_of_week,
        active=True,
        has_seats=True,
    )
    
    matches = []
    for driver in candidates:
        # Score: how good is this match?
        score = 0.0
        
        # 1. Pickup distance (closer = better, max 40% of score)
        pickup_dist = haversine(
            rider_profile.home_lat, rider_profile.home_lng,
            driver.home_lat, driver.home_lng
        )
        if pickup_dist > rider_profile.willing_to_walk_meters / 1000:
            continue  # Too far to walk to pickup
        
        pickup_score = max(0, 1 - (pickup_dist / 5))  # 0 km = 1.0, 5 km = 0.0
        score += pickup_score * 0.40
        
        # 2. Route overlap (more overlap = better, max 30% of score)
        route_overlap = calculate_route_overlap(
            driver_route=(driver.home_lat, driver.home_lng, 
                         driver.work_lat, driver.work_lng),
            rider_route=(rider_profile.home_lat, rider_profile.home_lng,
                        rider_profile.work_lat, rider_profile.work_lng)
        )
        score += route_overlap * 0.30
        
        # 3. Schedule fit (closer times = better, max 15% of score)
        time_diff = abs(
            (driver.arrival_time_minutes - rider_profile.arrival_time_minutes)
        )
        schedule_score = max(0, 1 - (time_diff / rider_profile.flexibility_minutes))
        score += schedule_score * 0.15
        
        # 4. Detour impact (less detour = better, max 10% of score)
        detour_ratio = calculate_detour_ratio(driver, rider_profile)
        if detour_ratio > driver.acceptable_detour_km / 10:
            continue  # Too much detour for driver
        
        detour_score = max(0, 1 - detour_ratio)
        score += detour_score * 0.10
        
        # 5. Trust score (ratings + history, max 5% of score)
        trust_score = calculate_trust_score(rider_profile.user_id, driver.user_id)
        score += trust_score * 0.05
        
        matches.append(DriverMatch(
            driver=driver,
            score=score,
            pickup_distance_km=pickup_dist,
            estimated_pickup_time=calculate_pickup_time(driver, rider_profile),
            price_per_ride=driver.price_per_seat,
            detour_minutes=calculate_detour_time(driver, rider_profile),
        ))
    
    # Sort by score descending
    matches.sort(key=lambda m: m.score, reverse=True)
    return matches[:20]  # Top 20 matches


def calculate_route_overlap(driver_route, rider_route) -> float:
    """
    Calculate how much of the rider's route overlaps with the driver's.
    Uses OSRM/Mapbox matrix API for accurate routing.
    Returns 0.0-1.0 where 1.0 = perfect overlap (same route).
    """
    # Simplified: compare the directional vectors
    driver_direction = bearing(driver_route[0], driver_route[1], 
                               driver_route[2], driver_route[3])
    rider_direction = bearing(rider_route[0], rider_route[1],
                              rider_route[2], rider_route[3])
    
    # Angle difference (0 = same direction, 180 = opposite)
    angle_diff = abs(driver_direction - rider_direction)
    if angle_diff > 180:
        angle_diff = 360 - angle_diff
    
    # 0° diff = perfect, 90°+ diff = no overlap
    if angle_diff > 90:
        return 0.0
    return 1.0 - (angle_diff / 90.0)
```

### Scheduled Ride Matching

```
Driver availability model:
┌────────────────────────────────────────────────────────────┐
│              SCHEDULED RIDE MATCHING                        │
│                                                            │
│  1. Rider requests ride: pickup, dropoff, date/time        │
│  2. System queries available drivers within time window:   │
│     - Drivers marked as "available" for that time slot     │
│     - Within X km of pickup location                       │
│     - Service type matches (reserve/deliver/carpool)       │
│     - Rating above minimum threshold                        │
│  3. Driver notification: push + SMS                        │
│     - "New ride request: Airport pickup, $45, 25 min"      │
│  4. First driver to accept gets the ride                   │
│  5. If no driver accepts within 15 min:                    │
│     - Expand search radius                                 │
│     - Increase suggested fare                              │
│     - Notify rider of delay                                │
│  6. Rider can also:                                        │
│     - Rebook a favorite driver (direct request)            │
│     - Set driver preferences (rating, vehicle type)        │
│     - Book recurring rides (same time weekly)              │
└────────────────────────────────────────────────────────────┘
```

---

## Roadmap

### Phase 1: Scheduled Rides (Months 1-3)

**Goal**: Build core ride booking infrastructure and driver network.

| Feature | Priority | Effort |
|---------|----------|--------|
| User registration (phone + email) | P0 | 2 weeks |
| Driver onboarding + verification | P0 | 2 weeks |
| Ride booking (pickup, dropoff, date/time) | P0 | 3 weeks |
| Driver availability calendar | P0 | 2 weeks |
| Ride matching + notifications | P0 | 2 weeks |
| In-app chat (rider ↔ driver) | P1 | 2 weeks |
| Live trip tracking (Mapbox) | P0 | 2 weeks |
| Stripe Connect payments | P0 | 2 weeks |
| Ratings + reviews | P1 | 1 week |
| Favorite/rebook drivers | P1 | 1 week |
| Trip history | P2 | 1 week |
| Emergency/SOS button | P0 | 1 week |

**Deliverable**: Working scheduled ride app. iOS + Android. Airport and medical appointment rides as initial wedge.

---

### Phase 2: Courier Delivery (Months 4-6)

**Goal**: Add package delivery using existing drivers.

| Feature | Priority | Effort |
|---------|----------|--------|
| Package creation flow (size, description, photo) | P0 | 2 weeks |
| Proof of delivery (photo + signature) | P0 | 2 weeks |
| Insurance add-on for high-value items | P1 | 1 week |
| Real-time package tracking | P0 | 1 week |
| Multi-stop delivery routing | P1 | 2 weeks |
| Business accounts (bulk delivery) | P2 | 2 weeks |
| Delivery history + reporting | P2 | 1 week |

**Deliverable**: Courier delivery service. Drivers can earn during gaps between scheduled rides.

---

### Phase 3: Carpool (Months 7-9)

**Goal**: Launch recurring commute matching, starting with airport employees.

| Feature | Priority | Effort |
|---------|----------|--------|
| Commute profile creation | P0 | 2 weeks |
| Route matching algorithm | P0 | 3 weeks |
| Recurring booking engine | P0 | 2 weeks |
| Weekly commuter pass | P1 | 1 week |
| Carpool group chat | P1 | 1 week |
| Schedule change handling | P0 | 1 week |
| Trust/safety enhanced features | P0 | 2 weeks |
| Employer dashboard (beta) | P2 | 3 weeks |

**Deliverable**: Carpool matching for recurring commutes. First niche: airport employee commutes.

---

### Phase 4: Scale (Months 10-12)

| Feature | Priority | Effort |
|---------|----------|--------|
| Employer-sponsored carpool platform | P2 | 4 weeks |
| Multi-city expansion | P1 | 4 weeks |
| Corporate accounts (business travel) | P2 | 3 weeks |
| Insurance partnerships | P1 | 2 weeks |
| Accessibility features (wheelchair, senior) | P1 | 2 weeks |
| Analytics + driver optimization | P2 | 2 weeks |

---

## Architecture Diagrams

### System Architecture

```mermaid
graph TB
    subgraph "Client"
        IOS["iOS App"]
        AND["Android App"]
    end

    subgraph "API Gateway"
        GW["API Gateway<br/>Go/Gin<br/>WebSocket upgrade"]
    end

    subgraph "Core Services"
        US["User Service"]
        RS["Ride Service"]
        DS["Delivery Service"]
        CS["Carpool Service"]
        ME["Matching Engine"]
        PS["Payment Service"]
        NS["Notification Service"]
        RT["Real-time Service<br/>Elixir/Phoenix"]
    end

    subgraph "Data"
        PG["PostgreSQL<br/>+ PostGIS"]
        RD["Redis<br/>Driver locations"]
        NQ["NATS<br/>Events"]
    end

    subgraph "External"
        MB["Mapbox/OSRM"]
        SC["Stripe Connect"]
        TW["Twilio SMS"]
        CK["Clerk Auth"]
        FC["Firebase Cloud Msg"]
    end

    IOS --> GW
    AND --> GW
    GW --> US
    GW --> RS
    GW --> DS
    GW --> CS
    RS --> ME
    DS --> ME
    CS --> ME
    RS --> PS
    DS --> PS
    CS --> PS
    RS --> RT
    DS --> RT
    CS --> RT
    ME --> PG
    ME --> RD
    US --> PG
    RS --> PG
    RT --> RD
    NS --> NQ
    PS --> NQ
    GW --> MB
    ME --> MB
    PS --> SC
    NS --> TW
    NS --> FC
    GW --> CK
```

### Carpool Matching Flow

```mermaid
sequenceDiagram
    actor Rider
    actor Driver
    participant App
    participant API
    participant Matching
    participant PostGIS
    participant Notify

    Rider->>App: Create commute profile
    App->>API: POST /carpool/profiles
    API->>PostGIS: Store rider route + schedule

    Driver->>App: Create driver route
    App->>API: POST /carpool/driver-routes
    API->>PostGIS: Store driver route + schedule

    Rider->>App: "Find carpool matches"
    App->>API: GET /carpool/matches

    API->>Matching: MatchRequest(rider_id)
    Matching->>PostGIS: Spatial query — drivers near route
    PostGIS-->>Matching: Nearby drivers (10km radius)
    Matching->>Matching: Score: route overlap, schedule, detour, trust
    Matching-->>API: Top 20 ranked matches

    API-->>App: Display matches with scores + prices
    Rider->>App: Select driver + request to join

    App->>API: POST /carpool/requests
    API->>Notify: Push: "New carpool request for your commute"
    Notify->>Driver: Push notification + SMS

    Driver->>App: Review request → Accept
    App->>API: PUT /carpool/requests/{id}/accept
    API->>Notify: Push: "Driver accepted! See you Monday 8am"

    Notify->>Rider: Booking confirmed
    API->>PostGIS: Create recurring booking (Mon-Fri)

    Note over Rider,Driver: First commute day

    Driver->>App: "Starting route"
    App->>API: PUT /trips/{id}/start
    API->>Notify: Push: "Your driver is on the way"
    
    App->>App: Live location sharing (WebSocket)
    Rider->>App: See driver approaching

    Driver->>App: "Rider picked up"
    Driver->>App: "Rider dropped off"
    App->>API: Complete trip
    API->>PS: Process payment ($8 fare, $1.50 platform fee)
    PS-->>API: Payment processed
```

### Deployment Architecture

```mermaid
graph TB
    subgraph "Kubernetes"
        subgraph "Ingress"
            ING["Traefik Ingress<br/>TLS + WAF"]
        end
        subgraph "API Pods (3+)"
            API1["API Gateway #1"]
            API2["API Gateway #2"]
            API3["API Gateway #3"]
        end
        subgraph "Service Pods"
            US1["User Svc ×2"]
            RS1["Ride Svc ×2"]
            DS1["Delivery Svc ×1"]
            CS1["Carpool Svc ×2"]
            ME1["Matching Engine ×2"]
            PS1["Payment Svc ×1"]
            NS1["Notification Svc ×1"]
        end
        subgraph "Real-time"
            RT1["Phoenix #1<br/>WebSocket"]
            RT2["Phoenix #2<br/>WebSocket"]
        end
        subgraph "Data"
            PG["PostgreSQL<br/>Primary + Replica"]
            RD["Redis Cluster<br/>Driver locations"]
            NQ["NATS ×3"]
        end
    end

    subgraph "External"
        MB["Mapbox API"]
        SC["Stripe"]
        TW["Twilio"]
        FC["Firebase"]
    end

    ING --> API1
    ING --> API2
    ING --> API3
    API1 --> US1
    API1 --> RS1
    API1 --> CS1
    API1 --> ME1
    API1 --> RT1
    API2 --> DS1
    API2 --> PS1
    API2 --> NS1
    API2 --> RT2
    RS1 --> ME1
    CS1 --> ME1
    DS1 --> ME1
    ME1 --> PG
    RT1 --> RD
    RT2 --> RD
    PS1 --> SC
    NS1 --> TW
    NS1 --> FC
    API1 --> MB
    ME1 --> MB
```

---

## Safety & Trust Architecture

| Feature | Implementation |
|---------|---------------|
| **Identity verification** | Phone + government ID + selfie match (Stripe Identity / Onfido) |
| **Background checks** | Third-party provider (Checkr), required for all drivers |
| **Ratings** | 5-star bidirectional (rider rates driver, driver rates rider) |
| **Trip sharing** | Share live trip with emergency contacts via SMS link |
| **SOS button** | In-app emergency → dials 911 + shares GPS + alerts RideReserve safety team |
| **Driver verification** | License, insurance, vehicle registration validated before first ride |
| **Women's safety** | Optional gender preference for carpool (where legally allowed), women-only carpool groups |
| **Block/report** | One-tap block prevents future matches; reports reviewed within 4 hours |
| **Insurance** | Commercial auto insurance policy for rides; goods-in-transit insurance for deliveries |

---

## Regulatory Considerations

| Area | Requirement | Action |
|------|------------|--------|
| **TNC licensing** | State-level Transportation Network Company permits | Apply in each launch state |
| **Driver classification** | AB5 (CA) and similar laws | Drivers are independent contractors (platform model) |
| **Background checks** | Required in most states | Integrate Checkr; run before driver activation |
| **Insurance** | Commercial auto liability ($1M+ while on-trip) | Partner with rideshare insurer (e.g., Buckle) |
| **Carpool regulation** | Varies by state — cost-sharing vs commercial | Structure as cost-sharing where possible; legal review per state |
| **Airport permits** | Most airports require TNC permits | Apply for airport permits in launch cities |
| **Data privacy** | GDPR, CCPA | Data encryption, right to deletion, privacy policy |
| **ADA compliance** | Wheelchair-accessible vehicles | Track WAV drivers; accessibility filter in app |

---

## Competitive Landscape

| Competitor | Strengths | Weaknesses | RideReserve Advantage |
|-----------|-----------|-----------|----------------------|
| **Uber/Lyft** | Massive user base, brand recognition | On-demand only (no scheduling focus), surge pricing, anonymous drivers | Scheduled, trusted drivers, predictable pricing |
| **Waze Carpool** | Google backing, large user base | Shut down in 2022 — market gap exists | Focus on recurring commutes, not one-off |
| **BlaBlaCar** | Strong in Europe, intercity focus | Not in US, long-distance only | Local/commute focus, US market |
| **Scoop (shut down)** | Was enterprise carpool leader | Shut down — another gap | Same playbook, better timing |
| **TaskRabbit** | Delivery + tasks | Not transportation-focused | Integrated ride + delivery + carpool |
| **Traditional taxis** | Licensed, regulated | Poor UX, no app, no scheduling | Modern app with scheduling + trust |

---

## Risk Assessment

| Risk | Probability | Impact | Mitigation |
|------|-----------|--------|------------|
| Regulatory/legal challenges | High | High | Legal counsel per state, cost-sharing model for carpool |
| Driver supply shortage | Medium | High | Incentive program, flexible earning across 3 services |
| Safety incident | Low | Critical | Comprehensive verification, SOS, insurance, rapid response |
| Uber/Lyft adds scheduling | Medium | Medium | Focus on trust + rebooking + carpool (not just scheduling) |
| Insurance costs too high | Medium | High | Partner with rideshare insurers; cost built into platform fee |
| Low carpool density at launch | High | Medium | Niche launch (airport employees first), then expand |

---

## Next Steps

1. **Legal review** — Engage transportation attorney for TNC licensing and insurance requirements
2. **Market validation** — Interview 20 airport travelers and 10 airport employees about transportation pain points
3. **Technical spike** — Prototype route matching algorithm with PostGIS + Mapbox
4. **Insurance partnership** — Get quotes from rideshare insurance providers
5. **MVP build** — Phase 1: Scheduled rides (3 months to launch)
6. **Driver recruitment** — Target airport shuttle drivers, retired drivers, part-time gig workers
7. **Airport partnerships** — Initiate conversations with airport authorities about TNC permits

---

*This document was created based on user input refining the RideReserve concept — a scheduled transportation app combining rides, delivery, and carpooling.*
