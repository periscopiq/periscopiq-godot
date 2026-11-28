extends SceneTree

const FIXTURE_PATH := "res://../../packages/conformance/scenarios.json"
const PeriscopIQScript = preload("res://addons/periscopiq/periscopiq.gd")

func _initialize() -> void:
	# Wait one frame so root is inside the tree (Timer.start() needs it). Hard runtime cap is enforced by the CI step (timeout).
	await process_frame
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE_PATH)) as Dictionary
	assert(fixture is Dictionary and fixture.version == 1)
	var sdk_source := FileAccess.get_file_as_string("res://addons/periscopiq/periscopiq.gd")
	for forbidden in ["FileAccess.", "ConfigFile.", "DirAccess.", "user://", "localStorage", "PlayerPrefs"]:
		assert(not sdk_source.contains(forbidden))
	var ids: Array[String] = []
	for scenario in fixture.scenarios:
		ids.append(scenario.id)
	assert(ids == [
		"batching", "retry-429", "retry-5xx", "retry-timeout", "retry-limit",
		"opt-out", "privacy-mode", "payload-validity"
	])
	var client = PeriscopIQScript.new()
	var parent := Node.new()
	root.add_child(parent)
	var sent: Array[Dictionary] = []
	var transport := func(_url: String, headers: Array, body: String) -> Dictionary:
		sent.append({"headers": headers, "body": body})
		return {"status": 202}
	var configured := client.configure({
		"app_id": "app_test000000000000000000000000",
		"ingest_key": "pq_ing_production_123456789012345678901234",
		"app_version": "1.2.3",
		"platform": "linux",
		"os_major": 0,
		"device_class": "desktop",
		"locale": "en-US-u-mu-celsius",
		"batch_size": 5,
		"transport": transport
	}, parent)
	assert(configured == OK)
	client.view("game.level.one")
	client.progression("tutorial.completed")
	client.funnel_step("onboarding", "complete")
	await client.flush()
	assert(sent.size() == 1)
	var payload: Dictionary = JSON.parse_string(sent[0].body)
	assert(payload.privacyMode == "zero_id")
	assert(payload.events.size() == 3)
	assert(int(payload.events[0].ts) % 60 == 0)
	assert(payload.context.locale == "en-US")
	assert(not payload.events[0].has("cohortHash"))
	client.opt_out()
	client.event("after.opt_out")
	await client.flush()
	assert(sent.size() == 1)
	client.close()
	parent.queue_free()
	print("Godot SDK conformance passed")
	quit(0)
