<div align="center">

# Lorx

Modular home climate monitoring & control platform (Elixir / Phoenix / OTP).

</div>

<img width="884" height="1175" alt="Screenshot 2025-12-04 at 21 03 29" src="https://github.com/user-attachments/assets/d524abdb-11e8-4109-9c83-0d99660ca157" />




---

## 1. Overview

Lorx manages thermostatic devices, applies schedule‑based temperature control with hysteresis, supports manual override modes (auto / on / off), streams real‑time updates to a Phoenix LiveView dashboard, and periodically persists historical temperature data.

Current capabilities:

- Device polling (temperature + hardware status)
- Schedule-driven auto mode with hysteresis threshold
- Manual override modes (`:on` forces heating, `:off` forces idle)
- PubSub event fan‑out for UI + persistence decoupling
- Historical temperature storage & retrieval
- Live dashboard with per‑device mode switching

Planned (see Roadmap): authentication, multi‑tenant isolation, external weather integration, richer analytics.

---

## 2. Supervision & Runtime Topology

Application tree (`Lorx.Application`):

```
Lorx.Supervisor (one_for_one)
├─ LorxWeb.Telemetry
├─ Lorx.Repo
├─ DNSCluster (optional / clustering)
├─ Phoenix.PubSub (Lorx.PubSub)
├─ Finch (HTTP client)
├─ Lorx.Collector.Monitor (GenServer)
├─ Lorx.DevicesSupervisor (rest_for_one)
│  ├─ Registry (Lorx.Device.Registry)  # device id -> process and last snapshot
│  ├─ Lorx.DeviceSupervisor (DynamicSupervisor)
│  └─ device loader                    # starts one Lorx.Device per enabled device
├─ Lorx.MetersSupervisor (one_for_one)
│  ├─ Lorx.PowerMeter.Server
│  └─ Lorx.ExternalMeter.Server
└─ LorxWeb.Endpoint (HTTP + WebSocket)
```

The loader runs at startup and again whenever `Lorx.DeviceSupervisor` restarts, so
devices do not disappear after a crash. The meters have their own supervisor because
they must not affect the heating control.

### Failure handling

- Device requests go through `Lorx.JsonClient`. It returns `{:ok, map}` or
  `{:error, reason}` for network errors, timeouts, HTTP errors and invalid payloads.
- A failed poll sets `error` in the snapshot and keeps the last known values. The
  dashboard shows the device as not reachable, `/api/current` reports the status
  `error`, and nothing is written to the history.
- If only the temperature is unreadable, the manual modes still drive the relay. In
  auto mode the relay is left as it is.

---

## 3. Core Processes

### 3.1 Lorx.DeviceSupervisor

DynamicSupervisor managing a fleet of per‑device GenServers. Loads devices from the database and starts children `{Lorx.Device, [device.id]}`.

### 3.2 Lorx.Device (GenServer)

Represents one physical thermostat‑capable unit.

Responsibilities:

- Periodically poll hardware (temperature + current status)
- Delegate decision logic to `Lorx.DeviceState`
- Broadcast state changes efficiently
- Accept manual mode changes (`set_mode/2`)

Internal cycle:

1. `init/1` creates an empty `DeviceState`
2. `handle_continue(:setup)` loads the device from the database, publishes a first snapshot and triggers a poll
3. `handle_info(:check_temp)` every poll interval:
   - Recompute the state via `DeviceState.update_state/1`
   - Store the snapshot in the registry
   - Broadcast it to `temperature_notification` (always) and to `status_updated` (only if it changed)

Public API:

- `list_snapshots()` – last snapshot of every device, read from the registry without waiting for the processes
- `set_mode(id, mode)` – asynchronous override (`:auto | :on | :off`)

### 3.3 Lorx.DeviceState (Pure Logic Module)

Holds and transforms device state.

Fields: `:id, :device, :temp, :status, :target_temp, :mode, :error`.

Mode branches:

- `:on` – force switch on (idempotent if already heating)
- `:off` – force switch off
- `:auto` – schedule + hysteresis logic

Hysteresis rule (with threshold T = 0.5):

```
if target > current + T and status == :idle    -> switch_on
if target < current - T and status == :heating -> switch_off
else keep
```

Scheduling:
`Lorx.Management.Schedule.active_at?/2` compares the schedule with the server's local
time and weekday. The production compose file sets `TZ=Europe/Rome`. An overnight
window belongs to the day it starts on: Monday 22:00–06:00 ends on Tuesday morning.
If windows overlap, the schedule created first wins.

### 3.4 Lorx.Collector.Monitor (GenServer)

Subscribes to `"temperature_notification"` and periodically persists snapshots to `temperature_history` respecting `saving_interval` (ms). Throttles writes: only inserts when the interval has elapsed since the last save of the same device.

### 3.5 LiveView Layer

**LorxWeb.LiveDashboard** – On mount: fetches all devices, reads the device snapshots, subscribes to `"status_updated"`, and updates each `DeviceComponent` via `send_update/2` upon new broadcasts.

**LorxWeb.DeviceComponent** – Renders a device card with temperature, target, status badge, and three mode buttons. On button click:

- Sends `phx-click` event `set_mode`
- Calls `Device.set_mode/2`
- Optimistically updates local `@mode`; reconciled by broadcast.

---

## 4. PubSub Channels & Events

| Topic                      | Producer                                 | Consumers                | Payload                                          |
| -------------------------- | ---------------------------------------- | ------------------------ | ------------------------------------------------ |
| `temperature_notification` | Each `Lorx.Device` on every poll         | `Lorx.Collector.Monitor` | `%Lorx.NotifyTemp{}`                             |
| `status_updated`           | Each `Lorx.Device` when something changed | LiveDashboard (UI)       | `%Lorx.NotifyTemp{}`                             |
| `power_consumption`        | `Lorx.PowerMeter.Server` on every poll   | LiveDashboard (UI)       | `{:power_consumption, {:ok, map} \| {:error, reason}}` |
| `external_temperature`     | `Lorx.ExternalMeter.Server` on every poll | LiveDashboard (UI)      | `{:external_temperature, number \| :error}`      |

Reasoning: decouple high-frequency polling from UI refresh (UI only when state materially changes) while still capturing regular telemetry for history.

---

## 5. Data Model (Ecto Schemas)

### devices

Fields: `name`, `ip`, timestamps.
Used for process identity and hardware network targeting.

### schedules

Fields: `temp`, `start_time`, `end_time`, `device_id`, `days` (array of strings). Drives auto mode target temperature selection.

### temperature_history

Fields: `device_id`, `timestamp`, `temp`, `device_status`, `target_temp` (+ row timestamps). Populated throttled by Collector.

### Derived / In-Memory Only

`mode` (currently not persisted; defaults to `:auto` on restart).

---

## 6. State vs Persistence

| Concern             | Database                         | Process State                  | Notes                              |
| ------------------- | -------------------------------- | ------------------------------ | ---------------------------------- |
| Device identity     | ✔                                | Cached in `DeviceState.device` | Reloaded at load only              |
| Schedules           | ✔                                | ✖                              | Fetched at each poll in auto mode  |
| Current temperature | ✖                                | `DeviceState.temp`             | From `DeviceClient`                |
| Device status       | History in `temperature_history` | `DeviceState.status`           | Live vs historical                 |
| Target temperature  | Derived (from schedule)          | `DeviceState.target_temp`      | 0 if none active                   |
| Mode                | ✖                                | `DeviceState.mode`             | Reset to `:auto` after restart     |

---

## 7. Data & Control Flow (End-to-End)

1. User opens dashboard → LiveView mounts → loads DB devices → reads the device snapshots → initial render.
2. Each `Lorx.Device` polls: reads hardware → computes new state → stores the snapshot → broadcasts telemetry (always) & dashboard diff (conditional).
3. Collector persists samples at configured interval.
4. User toggles mode → LiveComponent event → `set_mode/2` cast → device recomputes state immediately → broadcast updates UI.

---

## 8. Key Design Choices

- Separation of decision logic (`DeviceState`) from orchestration (`Device`) simplifies testing.
- Dual-topic PubSub prevents UI overdraw while retaining raw sampling cadence.
- Manual modes override all schedule logic—clear predictable semantics.
- Hysteresis reduces relay chatter / hardware wear.

---

## 9. Current Limitations & Technical Debt

1. Mode not persisted (loss across restarts).
2. Schedule reload every poll (introduces DB overhead).
3. `days` stored as string flags instead of booleans or bitmask.
4. No authentication / multi-tenant boundary yet.
5. No caching for schedule lookups or diffing.
6. Absence of rate limiting for mode toggles.

---

## 10. Roadmap (Proposed)

Short Term:

- Persist `mode` (migration + schema + restore on load)
- Normalize `days` to booleans
- Cache schedules with change invalidation

Medium Term:

- Add authentication & authorization
- Multi-tenant scoping (household/workspace model)
- External weather integration (adjust predictive targets)
- Historical analytics endpoints & charts

Long Term:

- Alerting (out-of-range temps, device offline)
- Energy optimization strategies
- API keys / remote control API
- Edge deployment / clustering improvements

---

## 11. Development Setup (TBD Sketch)

```
mix deps.get
mix ecto.setup   # creates & migrates DB, loads seeds if added
mix phx.server
# or, for an interactive shell and HTTP server:
iex -S mix phx.server
```

Set `EXTERNAL_TEMP_IP` to the external meter's IP address (and optional port) to
poll `http://<ip>/temp` immediately and every five minutes. The device must
return JSON such as `{"temp": 18.0}`. Leave the variable unset to disable
polling; the dashboard then marks the latest saved temperature as not configured.
Successful readings are stored in `external_temperature_history`.

Environment config keys (example):

- `config :lorx, :device, polling_interval: <ms>, saving_interval: <ms>`

---

## 12. Testing

Tests need PostgreSQL (`docker compose up -d db`). Set `DB_HOST` if it is not on
`localhost`. They never contact real devices: `Lorx.FakeDeviceAdapter` answers
every device request, and an endpoint it does not know raises an error.

Focused tests exist for `DeviceState` decision logic. Recommended additions:

- Mode persistence (future)
- Schedule boundary (overnight, single-day) tests

---

## 13. Contributing

1. Fork & branch
2. Add tests for behavior changes
3. Run formatter & credo (if added later)
4. Open PR with rationale

---

## 14. Glossary

| Term       | Meaning                                                |
| ---------- | ------------------------------------------------------ |
| Device     | Physical heating/thermostat endpoint controlled via IP |
| Schedule   | Time window + target temperature definition            |
| Mode       | Manual override or automatic control strategy          |
| Hysteresis | Threshold band to prevent rapid toggling               |
| Collector  | Background sampler persisting periodic measurements    |

---

## 15. Original TODO (Superseded / Integrated)

- [x] Dashboard device card: show active schedule window
- [x] Temperature history chart
- [ ] External temperature ingestion API
- [ ] Authentication layer
- [ ] Multi-tenant (multi-house, cloud-ready)
- [ ] Current weather (https://open-meteo.com/en/docs?time_mode=time_interval&start_date=2025-09-16&end_date=2025-09-16&timezone=Europe%2FBerlin&latitude=45.54&longitude=10.21&hourly=&current=temperature_2m,apparent_temperature,wind_speed_10m,precipitation)

---

## 16. License

TBD

---

## 17. CI & Deployment

| Workflow  | File                           | Trigger                                              | Purpose                                                          |
| --------- | ------------------------------ | ---------------------------------------------------- | ---------------------------------------------------------------- |
| Elixir CI | `.github/workflows/build.yml`  | `push` on any branch except `release`; `workflow_call` | Format check, compile with warnings as errors, tests             |
| Deploy    | `.github/workflows/deploy.yml` | `push` on `release`                                  | Run Elixir CI, build and push the image, migrate, deploy         |

### Badges

You can add these badges (uncomment if you like) at the top of the README:

```
![CI](https://github.com/emadb/lorx/actions/workflows/build.yml/badge.svg)
![Deploy](https://github.com/emadb/lorx/actions/workflows/deploy.yml/badge.svg)
```

### Flow Summary

1. A push to any branch except `release` runs Elixir CI.
2. A push to `release` runs the Deploy workflow, in this order:
   - `checks`: runs Elixir CI. If it fails, nothing is built or deployed.
   - `build`: builds the image and pushes it to GHCR, tagged with the run number and `latest`.
   - `deploy`: pulls the image, applies pending migrations with `/app/bin/migrate`, then restarts the service.

Only one deploy runs at a time (`concurrency: deploy`). A failed migration stops the deploy and leaves the running version in place.

### Required Secrets / Vars

Secrets expected (GitHub UI → Repo → Settings → Secrets and variables):
| Name | Type | Used In | Notes |
|------|------|---------|-------|
| `POSTGRES_PASSWORD` | Secret | Deploy | Injected into stack deploy env |
| `GITHUB_TOKEN` | Built-in | Deploy | Release + artifact download |

Variables (Repository Variables):
| Name | Used In | Purpose |
|------|---------|---------|
| `ENV_NAME` | Deploy | Environment label / runtime flag |
| `DEVICE_POLLING_INTERVAL` | Deploy | Device poll ms override |
| `SAVING_INTERVAL` | Deploy | Persistence cadence ms |

### Local Test of Docker Build

Replicate locally what `package` does:

```
docker build -t ghcr.io/emadb/lorx:dev .
```

### Future Improvements

- Add a dialyzer step to CI.
- Cache deps & build artifacts (actions/cache) for faster runs.
- Add a security scan (e.g., Trivy or Grype) on the image before push.
- Push SBOM (CycloneDX) alongside the image.

---
