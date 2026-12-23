# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

@AGENTS.md

The quality gate and the change boundaries are in `AGENTS.md`, imported above. This file adds what is not written there.

## Commands

The toolchain is pinned in `.tool-versions` (use `mise exec -- mix ...` if it is not active in the shell). Keep it aligned with `mix.exs`, `Dockerfile` and `.github/workflows/build.yml`.

```
docker compose up -d db                              # PostgreSQL for development and tests
mix setup                                            # deps, database, assets
mix test test/lorx/device_state_test.exs             # one file
mix test test/lorx/device_state_test.exs:50          # one test
MIX_ENV=test mix compile --force --warnings-as-errors  # also reports warnings in files already compiled
```

`DB_HOST` overrides the database host in the test environment only.

In development the application polls the real addresses in `config/config.exs` and every device in the database, and it can switch their relays.

## Architecture

One `Lorx.Device` GenServer per enabled device runs this cycle: read the device, decide, switch the relay, publish a `%Lorx.NotifyTemp{}` snapshot. Everything else reads snapshots:

- `Lorx.Device.list_snapshots/0` reads them from the `Registry`, where each process stores its own. The dashboard and `/api/current` use it. Do not replace it with a `GenServer.call`: the processes block on HTTP requests while polling.
- PubSub `temperature_notification` carries every poll to `Lorx.Collector.Monitor`, which throttles writes to the history. `status_updated` carries only changes, to the LiveView.

Supervision is built around failure isolation:

- `Lorx.DevicesSupervisor` is `:rest_for_one` and ends with a loader that returns `:ignore`. When `Lorx.DeviceSupervisor` restarts, the loader runs again; without it the supervisor would come back empty and heating control would stop silently.
- `Lorx.MetersSupervisor` keeps the power and external temperature meters away from the heating control.
- Repeated crashes of one device can bring down the shared supervisor, so expected device failures must be values, never exceptions.

Device I/O goes through `Lorx.JsonClient`, which returns `{:ok, map} | {:error, reason}`. After a failed poll the snapshot has `error` set and still carries the last known `temp` and `status`: check `error` before treating them as current.

`Lorx.Management` is both the Ecto context and the place where device rows and processes are kept in step: creating, updating or deleting a device also starts, restarts or stops its process.

## Domain rules

- Schedules are stored and evaluated in local time (`TZ=Europe/Rome` in production). History timestamps are in UTC.
- `Lorx.Management.Schedule.active_at?/2` is the only implementation of schedule matching, shared by control and UI. An overnight window belongs to the day it starts on; if windows overlap, the lowest id wins.
- `days` is a list of 7 booleans, Monday first.
- In auto mode, if the temperature is unreadable the relay is deliberately left as it is, even when it is on.

## Tests

- `Lorx.FakeDeviceAdapter` replaces the network. The device's `ip` selects the behaviour, for example `healthy.test`, `timeout.test` or `null-temp.test`.
- `device_fixture/1` starts a real device process that polls immediately. Such tests must not be `async`, and should subscribe to `temperature_notification` and wait for the snapshot before asserting on it.

## Deployment

A push to `release` runs the CI checks, builds the image, applies migrations and deploys. Other branches run only the checks.

## Ongoing work

`docs/robustness-plan.md` tracks approved work, its status and the decisions taken; `docs/robustness-review.md` holds the findings behind it. Read the plan before changing device control, and update it when an item is completed.
