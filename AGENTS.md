<!-- Integration guidance for the standalone Godot SDK. -->

# PeriscopIQ Godot SDK (periscopiq-godot) — agent guide

You are a coding agent integrating PeriscopIQ into an app. Follow this guide exactly. Zero-ID Godot addon with bounded volatile batching and static level, progression and funnel helpers.
Platform: Godot / GDScript. Supported privacy modes: Zero-ID only.

## 1. Before you start

Ask the developer for the app's platform, goals and (when instrumentation is for an existing
dashboard app) the app ID. Propose an event plan and get it confirmed before editing code. Never
invent an app ID or ingest key, never commit a real key, and never print credentials.

## 2. Install

```sh
Copy addons/periscopiq into the project and enable the PeriscopIQ editor plugin.
```

- The app ID and write-only ingest key must come from the app owner; never commit real credentials.
- The Godot engine is needed to run the GDScript conformance script and sample project.
- The SDK keeps events in memory only and does not read files, preferences or device identifiers.

## 3. Configure

```gdscript
var analytics := PeriscopIQ.new()
var result := analytics.configure({
    "app_id": "app_YOUR_APP_ID",
    "ingest_key": "YOUR_PUBLIC_INGEST_KEY",
    "app_version": "1.0.0",
    "platform": "other",
    "os_major": 0,
    "device_class": "desktop",
    "locale": "en-US",
    "environment": "debug"
}, self)
assert(result == OK)
```

Options:

| Option                   | Meaning                                                         |
| ------------------------ | --------------------------------------------------------------- |
| `app_id`                 | Required. App ID supplied by the app owner.                     |
| `ingest_key`             | Required. Write-only key supplied by the app owner.             |
| `app_version`            | Required. Semantic app version.                                 |
| `platform`               | Required coarse wire-schema platform value supplied by the app. |
| `os_major`               | Coarse OS major version only; use 0 when unavailable.           |
| `device_class`           | Required coarse schema device class.                            |
| `locale`                 | Required BCP 47 locale.                                         |
| `flush_interval_seconds` | Optional flush interval from 1 to 600 seconds; defaults to 30.  |
| `environment`            | `production` (default), `testflight` or `debug`.                |

- Call flush when the app backgrounds and close at teardown.
- Use the `transport` option only for tests; debug is capture-only and does not send.

## 4. Public methods

The method surface below describes the public Godot SDK API.

| Method                         | Description                                                                                   |
| ------------------------------ | --------------------------------------------------------------------------------------------- |
| `configure(options)`           | Configure the SDK for an app. Called once at app start (or at most once per app-id lifetime). |
| `view(name, options?)`         | Send a `view` event.                                                                          |
| `feature(name, options?)`      | Send a `feature` event.                                                                       |
| `event(name, options?)`        | Send a generic `event`.                                                                       |
| `value(name, value, options?)` | Send a `value` event carrying a numeric `value` (and optional `unit`).                        |
| `info(name, value, options?)`  | Send an `info` event (configuration-state count).                                             |
| `flush()`                      | Flush any buffered events immediately (idempotent).                                           |
| `optOut()`                     | Permanently stop sending events (app-level opt-out — the app persists the choice).            |
| `optIn()`                      | Re-enable sending after an opt-out.                                                           |

- Use level_view for a static level view, progression for a feature, and funnel_step for a static funnel event.
- Never use player IDs, level instance IDs, free text or runtime-generated values.

## 5. Naming rules and limits

These event naming and payload limits apply to the SDK and ingest service. An event that
breaks these rules is dropped by the SDK or rejected by ingest.

Everything the SDK accepts at the API boundary MUST conform to the wire-schema limits:

- Event name: `^[a-z][a-z0-9_.]{0,63}$` — lowercase Latin letters, digits, underscores and
  periods, at most 64 characters (`NAME_REGEX`).
- Event count: at most 100 events per batch (`MAX_EVENTS_PER_BATCH`). The per-key quota
  bucket admits exactly one maximal batch per burst window (100 events). Test batches are also
  subject to the per-app test quota; if that stricter quota rejects, the per-key charge is refunded
  and the batch receives `429` without draining normal quota.
- Batch size: at most 64 KiB of UTF-8 JSON per batch (`MAX_BATCH_BYTES`).
- Params: at most 10 per event (`MAX_PARAMS_PER_EVENT`); key ≤ 32 characters
  (`MAX_PARAM_KEY_LENGTH`); string value ≤ 100 UTF-16 code units (`MAX_PARAM_VALUE_LENGTH`);
  number/boolean values (finite numbers only). Numbers follow the ingest field policy
  (`E_PARAM_VALUE`): integers below 2^24 (16,777,216) and
  non-integer floats with |v| ≤ 1e12. Larger integers look like identifiers (phone numbers,
  IPv4-as-integer) and are rejected.
- **Number conventions:** send durations in **seconds** (unit `s`; integers cover up to
  ~194 days, fractions such as `0.25` give sub-second precision), not milliseconds, which pass
  2^24 after ~4.6 h. Send sizes in `kb` or `mb`, and money in minor units only when it stays
  below 2^24 (otherwise major units with fractions). The SDK SHOULD apply the same check and
  drop the param or event with a debug diagnostic rather than send it.
- `value` events: numeric `value` required except for a pre-bucketed duration diagnostic; optional `unit` token
  `^[a-z][a-z0-9_]{0,15}$` (≤ 16 characters, e.g. `s`, `kb`, `usd`, `item`).
- **Diagnostics (opt-in per app):** duration values use `value` events with `unit` `ns`, `us`,
  `ms`, `s`, `min` or `h`, and a finite non-negative sample. The server maps samples to fixed
  millisecond log-linear buckets (<1ms through ≥32768ms); SDKs may instead send a recognized
  `durationBucket` with no raw `value` or `unit`. Error events use only `type: "error"`,
  `domain`, `name`, `code` and `ts`. These fields must be bounded tokens, never free text.
  Messages, stack traces, arbitrary context, params and `cohortHash` MUST NOT be sent. The
  server accepts either diagnostic only when the app's `diagnostics_enabled` setting is enabled;
  SDK configuration cannot opt the app in. To populate the Performance view, instrument app
  lifecycle/operation durations and use the conventional names `app.launch_time` and `app.hang`;
  these are application-reported values, not automatic SDK events. Prefer seconds for the numeric
  value (for example `value("app.launch_time", durationSeconds, { unit: "s" })`). The dashboard
  displays bucketed milliseconds, and does not receive or retain the raw duration.
- `ts`: unix seconds (integer ≥ 0); a multiple of 60 in `zero_id` mode.
- Context (`platform`, `osMajor`, `deviceClass`, `appVersion`, `locale`) MUST be supplied by the
  SDK per the platform it runs on; the SDK MUST NOT fabricate or guess these. The server platform
  uses `osMajor: 0`, `deviceClass: "other"` and `locale: "und"` as explicit unavailable-value
  sentinels unless the integrator supplies coarse, non-identifying context.
- Any object or field not listed in the field table MUST be rejected at `configure` / API-call
  time (no silently-dropped unknown keys).

The app's reporting timezone is configured separately in dashboard settings and is not an SDK
option or event field. Ingest continues to write UTC-hour aggregates; the server uses the saved
IANA timezone for daily compaction and query bucketing.

If a caller passes an event that does **not** satisfy these rules, the SDK MUST drop it and
surface a diagnostic in debug mode. It MUST NOT send the malformed event.

## 6. Forbidden data

Never put the following into event names, parameter keys or parameter values:

- personal data: emails, names, phone numbers, addresses, user or account IDs, session IDs, device
  IDs, advertising IDs, IP addresses, tokens, JWTs, UUIDs and other hex or base64 identifiers
- free text: search queries, form input, messages, error messages, stack traces
- raw URLs, query strings and fragments, and route paths containing resource IDs
- long digit runs, card-like numbers and anything resembling an identifier

Event names must be static. Parameters must be small bounded enums, booleans or small numbers; do
not interpolate runtime values into names. The ingest PII scrubber rejects or drops anything that
looks like personal data, and a rejected event is lost, so avoid triggering it instead of trying to
disguise values. Never read or store identifiers to build your own user linkage.

The SDK itself MUST NEVER:

- persist events to disk, localStorage, IndexedDB, files, or any other durable store
- read advertising identifiers (IDFA / GAID) or any other identifier of any kind — neither to send nor to store
- set cookies
- read device identifiers (UDID, IMEI, MAC, Android ID, etc.)
- use fingerprinting — including device-class or OS-level fingerprinting to disambiguate users
- send IP-derived data (region, location, network details) — regions come from the edge, not from device data
- switch privacy modes on its own (Cohort mode is server-approved per app)
- retry a batch past the maximum attempt count or silently rewrite a rejected event

## 7. Zero-ID versus Cohort

|                 | Zero-ID (`zero_id`, default)                                                | Anonymous Cohort (`cohort`)                                                   |
| --------------- | --------------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| Identifier      | None is read, stored or derived                                             | A hash derived on the device; the identifier source never leaves it           |
| Timestamps      | Quantized to the minute                                                     | Minute-coarse                                                                 |
| Funnels         | Independent aggregate step totals (`ordered: false`); no unique-user counts | Minute-coarse ordering, small-count suppression                               |
| Extra SDK calls | None                                                                        | `setUserIdentifier` is available only in this mode                            |
| How enabled     | Default for every app                                                       | Granted and recorded server-side per app; the SDK never switches modes itself |

This SDK supports Zero-ID only. Do not configure Cohort mode. Never add parameters that
re-identify people in either mode. See the [PeriscopIQ documentation](https://docs.periscopiq.com).

## 8. Instrumentation plan

Prefer a few meaningful events: views for screens or pages, `feature` for feature usage,
`event` for completed actions, and `value` only for a numeric measure with a unit. Check the
plan against the app's existing events with the MCP `describe_schema` tool or the
`instrument_app` MCP prompt. When the app uses a closed schema (`schemaMode: "closed"`), only
declared event names, parameter keys, types and enum values are accepted, so add new names to the
registry first or they will be rejected.

Example plan — A Godot game with static level and progression events.

```gdscript
analytics.level_view("game.level.one")
analytics.progression("tutorial.completed")
analytics.funnel_step("onboarding", "complete")
await analytics.flush()
```

## 9. Verify with Live Tail

1. Configure with `environment: "debug"` (test traffic) and run the app. Do not set `debug: true`
   for this step: it captures events locally and sends nothing.
2. Open **Live Tail** for the app in the PeriscopIQ dashboard and trigger each planned event.
3. Accepted events appear with normalized dimensions and scrubbed params. Rejected events show
   reason codes only, never values. Live Tail forwards at most five events and stores nothing.
4. Fix every rejection (naming, limits, forbidden data) and re-run until none remain.
5. Switch `environment` back to the real value for release builds.

Reference: [PeriscopIQ documentation](https://docs.periscopiq.com).
