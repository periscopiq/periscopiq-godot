extends Node

var analytics := PeriscopIQ.new()

func _ready() -> void:
	var options := {
		"app_id": OS.get_environment("PERISCOPIQ_APP_ID"),
		"ingest_key": OS.get_environment("PERISCOPIQ_INGEST_KEY"),
		"app_version": "1.0.0",
		"platform": "other",
		"os_major": 0,
		"device_class": "desktop",
		"locale": OS.get_locale(),
		"environment": "debug"
	}
	if analytics.configure(options, self) != OK:
		push_error("Set a valid app ID and ingest key in the local environment.")
		return
	analytics.level_view("game.level.one")
	analytics.progression("tutorial.completed")
	analytics.funnel_step("onboarding", "complete")
	await analytics.flush()

func _exit_tree() -> void:
	analytics.close()
