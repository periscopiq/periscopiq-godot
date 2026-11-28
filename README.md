# PeriscopIQ Godot SDK

PeriscopIQ is privacy-first app analytics. The platform uses Zero-ID by default and offers
Anonymous Cohort mode for apps where it is enabled; this Godot SDK currently supports Zero-ID
only. It buffers events in memory and does not persist them to disk or read device identifiers.

## Install

The Godot SDK has **not yet been published to npm or the Godot Asset Library**. Install it from
source:

```sh
git clone https://github.com/periscopiq/periscopiq-godot.git
cp -R periscopiq-godot/addons/periscopiq your-project/addons/
```

Enable the PeriscopIQ editor plugin in your Godot project. Supply an app ID and write-only ingest
key from the app owner through your app's normal secret/configuration mechanism; do not commit
real credentials.

## Usage

Create a `PeriscopIQ` client, configure it with coarse app context, and record static event names:

```gdscript
var analytics := PeriscopIQ.new()

func _ready() -> void:
	var result := analytics.configure({
		"app_id": OS.get_environment("PERISCOPIQ_APP_ID"),
		"ingest_key": OS.get_environment("PERISCOPIQ_INGEST_KEY"),
		"app_version": "1.0.0",
		"platform": "other",
		"os_major": 0,
		"device_class": "other",
		"locale": "und",
		"environment": "debug"
	}, self)
	if result != OK:
		push_error("PeriscopIQ configuration failed.")
		return

	analytics.level_view("game.level.one")
	analytics.progression("tutorial.completed")
	analytics.funnel_step("onboarding", "complete")
	await analytics.flush()
```

Use static names and bounded, non-identifying parameters. Do not send personal data, IDs, free text,
or runtime-generated values. `environment: "debug"` sends test traffic; setting `debug: true`
instead captures events locally and sends nothing. Call `flush()` when the app backgrounds and
close the client at teardown.

## Development

Godot 4.5.1 is used by CI. Run the project import/build check and conformance test with:

```sh
godot --headless --editor --path . --quit
godot --headless --path . --script res://tests/conformance.gd
```

The SDK has no npm runtime dependencies; npm is not used to install or lock dependencies.
Conformance scenarios are vendored in `conformance/scenarios.json`.

Documentation: https://docs.periscopiq.com

## License

MIT. See [LICENSE](LICENSE).
