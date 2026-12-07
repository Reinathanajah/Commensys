<div align="center">
  <img src="assets/commensys_stack_banner.png" width="840" alt="Commensys and Technology Stack" />

  # Commensys

  Community Incident Reporting, AI Triage, and Dispatch Coordination Platform (v1.0)
</div>

Commensys is a multi-surface community incident reporting and volunteer coordination platform uniting a Flutter mobile application, an administrative Computer-Aided Dispatch (CAD) console, and a modular FastAPI backend. The system coordinates SOS intake, non-blocking bilingual AI triage, spatio-temporal incident clustering, and radius-scoped responder dispatch.

> Commensys is an academic community-reporting and coordination system, not an official emergency dispatch service, and does not replace official emergency numbers (`110`, `112`, `113`, `118`, `119`).

## Technical Stack

### Mobile Client and Home Widget

- Framework: Flutter and Dart (`lib/`, supporting Android, iOS, macOS, and web preview)
- Mapping and Navigation: OpenStreetMap client viewport with OSRM post-accept route and ETA guidance
- Device Capabilities: Hardware camera capture, voice-note recording, real-time WebSocket alert feeds, and Android Home Widget integration (`lib/widgets/home_widget/`)

### Admin CAD Dispatch Console

- Frontend: Modular ES Modules JavaScript interface (`web/`) mounted directly by the runtime shell
- Operator CLI: `@commensys/admin-cli` (`tools/`) running on loopback `:1880` with AES-256-GCM credential vaulting and single-use JIT token elevation

### Backend and Persistence Layer

- Core API and Realtime: Python 3.11+ with FastAPI (`backend/app/main.py`), REST routers (`accounts`, `incidents`, `ops`), and WebSocket streams (`/ws/alerts`, `/ws/cad`)
- Persistence and Cache: PostgreSQL 16 + PostGIS (`STATE_BACKEND=postgres`) or WAL SQLite (`STATE_BACKEND=sqlite`), paired with Upstash Redis Pub/Sub and bounded local fallback caches
- Triage and Clustering: Non-blocking background AI triage pipeline, spatio-temporal DBSCAN incident clustering (150 m, 30 min) with reversible ticket splits, and Cloudflare R2 / local blob media storage

## Platform Capabilities

### Incident Reporting and Monotonic Tracking

Reporters submit structured incidents, photos, and voice notes with instant HTTP 201 acknowledgement and idempotent SOS protection. Active tickets expose a live monotonic pipeline tracker from intake through dispatch and resolution.

### Radius-Scoped Volunteer Dispatch

Volunteers receive `5 km` radius-scoped alerts via WebSocket with exact reporter coordinates masked until assignment acceptance, followed by OSRM routing and ETA calculation.

### Human-in-the-Loop CAD Console

Dispatchers review incoming queues on the CAD console, inspect or split DBSCAN incident clusters, override AI triage severities, moderate reports, and monitor system topology in real time.

## Local Development Setup

### System Prerequisites

- Python 3.11+
- Flutter SDK (for Mobile App and Home Widget builds)
- Node.js 20.x+ (for Admin CAD CLI tooling)

### Repository Installation

```bash
git clone https://github.com/Reinathanajah/Commensys.git
cd Commensys
```

### Environment Configuration

Configure your local `.env` in the repository root (ignored by Git) for database, Redis, JWT secret, and optional media/SMTP adapters.

### Launching Services

Start the backend API (`:8000`), Admin CAD console (`:1880`), and Flutter client:

```bash
# Backend API (port 8000)
cd backend
pip install -r requirements.txt
uvicorn app.main:app --reload --port 8000

# Flutter Mobile Client (from repository root)
flutter pub get
flutter run
```

Windows and Unix convenience launchers are also provided via `start_all_three_ports.bat` and `start_all_three_ports.sh`.
