extends SceneTree

const FIXTURE_PATH := "res://conformance/scenarios.json"
const PeriscopIQScript = preload("res://addons/periscopiq/periscopiq.gd")

func _initialize() -> void:
	await process_frame
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE_PATH))
	assert(fixture is Dictionary and fixture.version == 1)
	var ids: Array[String] = []
	for scenario in fixture.scenarios:
		ids.append(scenario.id)
	assert(ids == [
		"batching", "retry-429", "retry-408", "retry-5xx", "retry-timeout", "retry-limit",
		"opt-out", "privacy-mode", "payload-validity", "locale-normalization"
	])
	var source := PeriscopIQScript.new()
	assert(source._normalize_locale("zh_Hans_CN") == "zh-CN")
	assert(source._normalize_locale("sr-Latn-RS") == "sr-RS")
	assert(source._normalize_locale("en-US") == "en-US")
	assert(source._normalize_locale("en") == "")
	assert(source._normalize_locale("zh-Hans") == "")
	assert(source._normalize_locale("en--US") == "")

	var parent := Node.new()
	root.add_child(parent)
	await _test_batching(parent)
	await _test_batch_size_limit(parent)
	await _test_retry_paths(parent)
	await _test_opt_out_and_validation(parent)
	await _test_locale_omission(parent)
	_test_configuration_validation(parent)
	_test_bounded_queue(parent)
	parent.queue_free()
	print("Godot SDK conformance passed")
	quit(0)

func _options(transport: Callable, batch_size: int = 25) -> Dictionary:
	return {
		"app_id": "app_test000000000000000000000000",
		"ingest_key": "pq_ing_production_123456789012345678901234",
		"app_version": "1.2.3",
		"platform": "linux",
		"os_major": 0,
		"device_class": "desktop",
		"locale": "zh_Hans_CN",
		"batch_size": batch_size,
		"transport": transport
	}

func _test_batching(parent: Node) -> void:
	var sent: Array[Dictionary] = []
	var transport := func(url: String, headers: Array, body: String) -> Dictionary:
		sent.append({"url": url, "headers": headers, "body": body})
		return {"status": 202}
	var client = PeriscopIQScript.new()
	assert(client.configure(_options(transport, 2), parent) == OK)
	for index in range(5):
		client.event("batch.event%d" % index)
		await process_frame
	await client.flush()
	assert(sent.size() == 3)
	var sizes: Array[int] = []
	for request in sent:
		var payload: Dictionary = JSON.parse_string(request.body)
		sizes.append(payload.events.size())
		assert(request.body.to_utf8_buffer().size() <= 65536)
		assert(payload.v == 1)
		assert(payload.appId == "app_test000000000000000000000000")
		assert(payload.sdk.name == "periscopiq-godot")
		assert(payload.privacyMode == "zero_id")
		assert(payload.context.locale == "zh-CN")
		assert(payload.events[0].ts % 60 == 0)
		assert(not payload.events[0].has("cohortHash"))
		assert(request.url == "https://ingest.periscopiq.com/v1/ingest")
	assert(sizes == [2, 2, 1])
	var first_headers: Array = sent[0].headers
	assert(first_headers.has("Content-Type: application/json"))
	assert(first_headers.has("Authorization: Bearer pq_ing_production_123456789012345678901234"))
	client.close()

func _test_batch_size_limit(parent: Node) -> void:
	var sent: Array[Dictionary] = []
	var transport := func(_url: String, _headers: Array, body: String) -> Dictionary:
		sent.append({"body": body})
		return {"status": 202}
	var client = PeriscopIQScript.new()
	assert(client.configure(_options(transport, 100), parent) == OK)
	var params := {}
	for index in range(10):
		params["param%d" % index] = "x".repeat(100)
	for index in range(100):
		client.event("payload.event%d" % index, params)
	await process_frame
	await client.flush()
	var total_events := 0
	for request in sent:
		assert(request.body.to_utf8_buffer().size() <= 65536)
		var payload: Dictionary = JSON.parse_string(request.body)
		total_events += payload.events.size()
	assert(total_events == 100)
	assert(sent.size() >= 2)
	client.close()

func _test_retry_paths(parent: Node) -> void:
	var retry_cases := [
		[{"status": 429, "retry_after_ms": 0}, {"status": 202}],
		[{"status": 408, "retry_after_ms": 0}, {"status": 202}],
		[{"status": 503, "retry_after_ms": 0}, {"status": 202}],
		[{"status": 0, "retry_after_ms": 0}, {"status": 202}],
	]
	for responses in retry_cases:
		var sent: Array[Dictionary] = []
		var transport := func(url: String, headers: Array, body: String) -> Dictionary:
			sent.append({"headers": headers, "body": body})
			return responses.pop_front()
		var client = PeriscopIQScript.new()
		assert(client.configure(_options(transport), parent) == OK)
		client.event("retry.sample")
		await client.flush()
		assert(sent.size() == 2)
		assert(sent[0].headers[2] == sent[1].headers[2])
		assert(sent[0].body == sent[1].body)
		client.close()

	var failed_responses: Array[Dictionary] = []
	for _attempt in range(5):
		failed_responses.append({"status": 503, "retry_after_ms": 0})
	var failed_requests: Array[Dictionary] = []
	var failed_transport := func(_url: String, _headers: Array, _body: String) -> Dictionary:
		failed_requests.append({})
		return failed_responses.pop_front()
	var failed_client = PeriscopIQScript.new()
	assert(failed_client.configure(_options(failed_transport), parent) == OK)
	failed_client.event("retry.exhausted")
	await failed_client.flush()
	assert(failed_requests.size() == 5)
	assert(failed_client._events.is_empty())
	failed_client.close()

	var rejected_requests: Array[Dictionary] = []
	var rejected_transport := func(_url: String, _headers: Array, _body: String) -> Dictionary:
		rejected_requests.append({})
		return {"status": 400, "retry_after_ms": 0}
	var rejected_client = PeriscopIQScript.new()
	assert(rejected_client.configure(_options(rejected_transport), parent) == OK)
	rejected_client.event("request.rejected")
	await rejected_client.flush()
	assert(rejected_requests.size() == 1)
	rejected_client.close()

	var auth_requests: Array[Dictionary] = []
	var auth_transport := func(_url: String, _headers: Array, _body: String) -> Dictionary:
		auth_requests.append({})
		return {"status": 401}
	var auth_client = PeriscopIQScript.new()
	assert(auth_client.configure(_options(auth_transport), parent) == OK)
	auth_client.event("auth.rejected")
	await auth_client.flush()
	assert(auth_requests.size() == 1)
	auth_client.opt_in()
	auth_client.event("after.auth.error")
	await auth_client.flush()
	assert(auth_requests.size() == 1)
	auth_client.close()

func _test_opt_out_and_validation(parent: Node) -> void:
	var sent: Array[Dictionary] = []
	var transport := func(_url: String, _headers: Array, body: String) -> Dictionary:
		sent.append({"body": body})
		return {"status": 202}
	var client = PeriscopIQScript.new()
	assert(client.configure(_options(transport), parent) == OK)
	client.value("app.launch_time", 1.25, "s")
	client.value("app.hang", -1.0, "s")
	client.value("app.hang", 1.0, "seconds")
	client.value("app.hang", 1.0, "ms", {"extra": true})
	client.event("app.launch_time")
	client.event("valid.event", {"too_long": "x".repeat(101)})
	client.value("valid.metric", 16777216.0)
	client.info("settings.enabled", true)
	await client.flush()
	assert(sent.size() == 1)
	var payload: Dictionary = JSON.parse_string(sent[0].body)
	assert(payload.events.size() == 2)
	assert(payload.events[0].name == "app.launch_time")
	assert(payload.events[0].value == 1.25)
	assert(payload.events[1].name == "settings.enabled")
	client.opt_out()
	client.event("after.opt_out")
	await client.flush()
	assert(sent.size() == 1)
	client.opt_in()
	client.event("after.opt_in")
	await client.flush()
	assert(sent.size() == 2)
	var calls_before_reconfigure := sent.size()
	assert(client.configure(_options(transport), parent) == ERR_ALREADY_IN_USE)
	client.opt_out()
	client.close()
	assert(calls_before_reconfigure == 2)

	var oversized := "😀".repeat(51)
	var param_client = PeriscopIQScript.new()
	assert(param_client._valid_params({"label": "😀".repeat(50)}))
	assert(not param_client._valid_params({"label": oversized}))

	var pre_opted_out = PeriscopIQScript.new()
	pre_opted_out.opt_out()
	assert(pre_opted_out.configure(_options(transport), parent) == OK)
	pre_opted_out.event("before.opt_in")
	await pre_opted_out.flush()
	assert(sent.size() == 2)
	pre_opted_out.close()

func _test_locale_omission(parent: Node) -> void:
	var sent: Array[Dictionary] = []
	var transport := func(_url: String, _headers: Array, body: String) -> Dictionary:
		sent.append({"body": body})
		return {"status": 202}
	var options := _options(transport)
	options.locale = "en"
	var client = PeriscopIQScript.new()
	assert(client.configure(options, parent) == OK)
	client.event("locale.omitted")
	await client.flush()
	var payload: Dictionary = JSON.parse_string(sent[0].body)
	assert(not payload.context.has("locale"))
	client.close()

func _test_configuration_validation(parent: Node) -> void:
	var transport := func(_url: String, _headers: Array, _body: String) -> Dictionary:
		return {"status": 202}
	var client = PeriscopIQScript.new()
	var options := _options(transport)
	options.endpoint = "http://ingest.periscopiq.com/v1/ingest"
	assert(client.configure(options, parent) == ERR_INVALID_PARAMETER)
	options.endpoint = "https://ingest.periscopiq.com/v1/ingest"
	options.ingest_key = "invalid\nheader"
	assert(client.configure(options, parent) == ERR_INVALID_PARAMETER)
	options.ingest_key = "pq_ing_production_123456789012345678901234"
	assert(client.configure(options, parent) == OK)
	client.close()

func _test_bounded_queue(parent: Node) -> void:
	var transport := func(_url: String, _headers: Array, _body: String) -> Dictionary:
		return {"status": 202}
	var options := _options(transport, 1)
	options.debug = true
	var client = PeriscopIQScript.new()
	assert(client.configure(options, parent) == OK)
	for index in range(12):
		client.event("queue.event%d" % index)
	assert(client._events.size() == 10)
	client.close()
