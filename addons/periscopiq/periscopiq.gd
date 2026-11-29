extends RefCounted
class_name PeriscopIQ

const VERSION := "0.1.0"
const EVENT_NAME := "^[a-z][a-z0-9_.]{0,63}$"
const PARAM_KEY := "^[A-Za-z][A-Za-z0-9_.-]{0,31}$"
const MAX_EVENTS := 100
const MAX_BYTES := 65536
const MAX_ATTEMPTS := 5
const ALLOWED_OPTIONS := [
	"app_id", "ingest_key", "app_version", "platform", "os_major",
	"device_class", "locale", "endpoint", "environment", "batch_size",
	"flush_interval_seconds", "debug", "transport"
]
const PLATFORMS := ["ios", "android", "web", "macos", "windows", "linux", "server", "other"]
const DEVICE_CLASSES := ["phone", "tablet", "desktop", "tv", "watch", "headset", "other"]
const APP_ID := "^app_[A-Za-z0-9_-]{8,64}$"
const APP_VERSION := "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\\+[0-9A-Za-z.-]+)?$"

var _options: Dictionary = {}
var _events: Array[Dictionary] = []
var _owner: Node
var _timer: Timer
var _transport: Callable
var _opted_out := false
var _stopped := false
var _busy := false

func configure(options: Dictionary, request_owner: Node) -> Error:
	for key in options:
		if key not in ALLOWED_OPTIONS:
			return ERR_INVALID_PARAMETER
	if not _matches(str(options.get("app_id", "")), APP_ID):
		return ERR_INVALID_PARAMETER
	if str(options.get("ingest_key", "")).is_empty():
		return ERR_INVALID_PARAMETER
	if not _matches(str(options.get("app_version", "")), APP_VERSION):
		return ERR_INVALID_PARAMETER
	if options.get("platform") not in PLATFORMS or options.get("device_class") not in DEVICE_CLASSES:
		return ERR_INVALID_PARAMETER
	if not options.get("os_major") is int or options.os_major < 0 or options.os_major > 999:
		return ERR_INVALID_PARAMETER
	if not options.has("locale") or str(options.locale).is_empty():
		return ERR_INVALID_PARAMETER
	var locale := _normalize_locale(str(options.locale))
	var endpoint := str(options.get("endpoint", "https://ingest.periscopiq.com/v1/ingest"))
	if not endpoint.begins_with("https://") or endpoint.contains("@"):
		return ERR_INVALID_PARAMETER
	var batch_size: Variant = options.get("batch_size", 25)
	if not batch_size is int or batch_size < 1 or batch_size > MAX_EVENTS:
		return ERR_INVALID_PARAMETER
	var flush_interval: Variant = options.get("flush_interval_seconds", 30)
	if not flush_interval is int or flush_interval < 1 or flush_interval > 600:
		return ERR_INVALID_PARAMETER
	var environment := str(options.get("environment", "production"))
	if environment not in ["production", "testflight", "debug"]:
		return ERR_INVALID_PARAMETER
	if options.has("transport") and not options.transport is Callable:
		return ERR_INVALID_PARAMETER
	if request_owner == null or not is_instance_valid(request_owner):
		return ERR_INVALID_PARAMETER
	_options = options.duplicate()
	_options.locale = locale
	_options.endpoint = endpoint
	_options.batch_size = batch_size
	_options.environment = environment
	_options.flush_interval_seconds = flush_interval
	_owner = request_owner
	_transport = options.get("transport", Callable())
	_timer = Timer.new()
	_timer.wait_time = flush_interval
	_timer.timeout.connect(Callable(self, "flush"))
	_owner.add_child(_timer)
	_timer.start()
	_events.clear()
	_opted_out = false
	_stopped = false
	return OK

func view(name: String, params: Dictionary = {}) -> void:
	_record("view", name, params)

func feature(name: String, params: Dictionary = {}) -> void:
	_record("feature", name, params)

func event(name: String, params: Dictionary = {}) -> void:
	_record("event", name, params)

func info(name: String, value: Variant) -> void:
	if not value is bool and (not value is String or not _matches(str(value), "^[a-z0-9][a-z0-9_.-]{0,31}$")):
		return
	var item := _create_event("info", name, {})
	if item.is_empty():
		return
	item.value = value
	_enqueue(item)

func value(name: String, amount: float, unit: String = "", params: Dictionary = {}) -> void:
	if not _valid_number(amount) or (not unit.is_empty() and not _matches(unit, "^[a-z][a-z0-9_]{0,15}$")):
		return
	var item := _create_event("value", name, params)
	if item.is_empty():
		return
	item.value = amount
	if not unit.is_empty():
		item.unit = unit
	_enqueue(item)

func level_view(level_name: String) -> void:
	view(level_name)

func progression(feature_name: String) -> void:
	feature(feature_name)

func funnel_step(funnel_name: String, step_name: String) -> void:
	var name := "funnel.%s.%s" % [funnel_name, step_name]
	if _matches(name, EVENT_NAME):
		event(name)

func flush() -> void:
	if _busy or _opted_out or _stopped or bool(_options.get("debug", false)):
		return
	_busy = true
	while not _events.is_empty() and not _opted_out and not _stopped:
		var batch_size: int = mini(mini(_events.size(), int(_options.batch_size)), MAX_EVENTS)
		var payload := _payload(_events.slice(0, batch_size))
		while batch_size > 1 and payload.to_utf8_buffer().size() > MAX_BYTES:
			batch_size -= 1
			payload = _payload(_events.slice(0, batch_size))
		if payload.to_utf8_buffer().size() > MAX_BYTES:
			_events.pop_front()
			continue
		var batch := _events.slice(0, batch_size)
		_events = _events.slice(batch_size)
		var random_bytes := Crypto.new().generate_random_bytes(16)
		random_bytes[6] = (random_bytes[6] & 0x0f) | 0x40
		random_bytes[8] = (random_bytes[8] & 0x3f) | 0x80
		var hex_id := random_bytes.hex_encode()
		var batch_id := "%s-%s-%s-%s-%s" % [
			hex_id.substr(0, 8), hex_id.substr(8, 4), hex_id.substr(12, 4),
			hex_id.substr(16, 4), hex_id.substr(20, 12)
		]
		for attempt in range(1, MAX_ATTEMPTS + 1):
			if _opted_out or _stopped:
				break
			var response: Dictionary = await _send(payload, batch_id)
			var status := int(response.get("status", 0))
			if _opted_out or _stopped:
				break
			if status == 202:
				break
			if status == 401:
				_stopped = true
				_events.clear()
				break
			if attempt == MAX_ATTEMPTS or (status != 429 and status != 0 and status < 500):
				break
			var delay_ms := int(response.get("retry_after_ms", -1))
			if delay_ms < 0:
				delay_ms = _retry_delay(attempt)
			await _owner.get_tree().create_timer(float(maxi(delay_ms, 0)) / 1000.0).timeout
	_busy = false

func opt_out() -> void:
	_opted_out = true
	_events.clear()

func opt_in() -> void:
	if not _stopped:
		_opted_out = false

func close() -> void:
	_events.clear()
	if _timer != null and is_instance_valid(_timer):
		_timer.queue_free()
	_timer = null
	_owner = null

func _record(kind: String, name: String, params: Dictionary) -> void:
	_enqueue(_create_event(kind, name, params))

func _create_event(kind: String, name: String, params: Dictionary) -> Dictionary:
	if _options.is_empty() or _opted_out or _stopped or not _matches(name, EVENT_NAME) or name.begins_with("app.") or not _valid_params(params):
		return {}
	var item := {
		"type": kind,
		"name": name,
		"ts": int(Time.get_unix_time_from_system() / 60.0) * 60,
	}
	if not params.is_empty():
		item.params = params.duplicate()
	return item

func _enqueue(item: Dictionary) -> void:
	if item.is_empty() or _opted_out or _stopped:
		return
	_events.append(item)
	var queue_limit := int(_options.get("batch_size", 25)) * 10
	if _events.size() > queue_limit:
		_events = _events.slice(_events.size() - queue_limit)
	if _events.size() >= int(_options.get("batch_size", MAX_EVENTS)):
		flush()

func _payload(batch: Array[Dictionary]) -> String:
	return JSON.stringify({
		"v": 1,
		"appId": _options.app_id,
		"env": _options.environment,
		"sdk": {"name": "periscopiq-godot", "version": VERSION},
		"privacyMode": "zero_id",
		"context": {
			"platform": _options.platform,
			"osMajor": _options.os_major,
			"deviceClass": _options.device_class,
			"appVersion": _options.app_version,
			"locale": _options.locale
		},
		"events": batch
	})

func _send(payload: String, batch_id: String) -> Dictionary:
	var headers := [
		"Authorization: Bearer %s" % _options.ingest_key,
		"Content-Type: application/json",
		"Idempotency-Key: %s" % batch_id
	]
	if _transport.is_valid():
		var injected: Variant = _transport.call(_options.endpoint, headers, payload)
		# Only await coroutine/signal results. Awaiting a plain Dictionary can hang on Godot 4.5.
		if injected is Dictionary:
			return injected
		if injected == null:
			return {}
		injected = await injected
		return injected if injected is Dictionary else {}
	var request := HTTPRequest.new()
	request.timeout = 20.0
	_owner.add_child(request)
	var error := request.request(_options.endpoint, headers, HTTPClient.METHOD_POST, payload)
	if error != OK:
		request.queue_free()
		return {"status": 0}
	var result: Array = await request.request_completed
	request.queue_free()
	var response_headers: PackedStringArray = result[2]
	var retry_after_ms := 0
	for header in response_headers:
		if str(header).to_lower().begins_with("retry-after:"):
			retry_after_ms = int(str(header).get_slice(":", 1).strip_edges().to_float() * 1000.0)
	var response := {"status": int(result[1])}
	if retry_after_ms > 0:
		response.retry_after_ms = retry_after_ms
	return response

func _retry_delay(attempt: int) -> int:
	var limit := mini(500 * (1 << (attempt - 1)), 30000)
	return int(randf() * limit)

func _normalize_locale(value: String) -> String:
	var parts := value.replace("_", "-").split("-")
	var language := parts[0].to_lower()
	if not _matches(language, "^[a-z]{2,3}$"):
		return "und"
	if parts.size() > 1 and _matches(parts[1], "^[A-Za-z]{2}$"):
		return "%s-%s" % [language, parts[1].to_upper()]
	if parts.size() > 2 and _matches(parts[1], "^[A-Za-z]{4}$") and _matches(parts[2], "^[A-Za-z]{2}$"):
		return "%s-%s" % [language, parts[2].to_upper()]
	return language

func _valid_params(params: Dictionary) -> bool:
	if params.size() > 10:
		return false
	for key in params:
		var value: Variant = params[key]
		if not _matches(str(key), PARAM_KEY):
			return false
		if value is String and value.length() <= 100:
			continue
		if value is bool:
			continue
		if (value is int or value is float) and _valid_number(float(value)):
			continue
		return false
	return true

func _valid_number(value: float) -> bool:
	return is_finite(value) and (not value == floor(value) or abs(value) < 16777216.0) and abs(value) <= 1.0e12

func _matches(value: String, pattern: String) -> bool:
	var regex := RegEx.new()
	return regex.compile(pattern) == OK and regex.search(value) != null
