extends RefCounted
class_name PeriscopIQ

const VERSION := "0.1.0"
const EVENT_NAME := "^[a-z][a-z0-9_.]{0,63}$"
const PARAM_KEY := "^[A-Za-z][A-Za-z0-9_.-]{0,31}$"
const MAX_EVENTS := 100
const MAX_BYTES := 65536
const MAX_ATTEMPTS := 5
const MAX_RETRY_DELAY_MS := 30000
const DIAGNOSTIC_EVENTS := ["app.launch_time", "app.hang"]
const DIAGNOSTIC_UNITS := ["ns", "us", "ms", "s", "min", "h"]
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
var _active_request: HTTPRequest
var _transport: Callable
var _opted_out := false
var _stopped := false
var _busy := false

func configure(options: Dictionary, request_owner: Node) -> Error:
	if not (OS.get_thread_caller_id() == OS.get_main_thread_id()):
		return ERR_UNAVAILABLE
	if not _options.is_empty() or _stopped:
		return ERR_ALREADY_IN_USE
	for key in options:
		if key not in ALLOWED_OPTIONS:
			return ERR_INVALID_PARAMETER
	var app_id: Variant = options.get("app_id")
	if not app_id is String or not _matches(str(app_id), APP_ID):
		return ERR_INVALID_PARAMETER
	var ingest_key: Variant = options.get("ingest_key")
	if not ingest_key is String or not _matches(str(ingest_key), "^[!-~]{1,512}$"):
		return ERR_INVALID_PARAMETER
	var app_version: Variant = options.get("app_version")
	if not app_version is String or not _matches(str(app_version), APP_VERSION):
		return ERR_INVALID_PARAMETER
	if options.get("platform") not in PLATFORMS or options.get("device_class") not in DEVICE_CLASSES:
		return ERR_INVALID_PARAMETER
	if not options.get("os_major") is int or options.os_major < 0 or options.os_major > 999:
		return ERR_INVALID_PARAMETER
	if options.has("locale") and not options.locale is String:
		return ERR_INVALID_PARAMETER
	var locale := _normalize_locale(str(options.get("locale", "")))
	var endpoint_value: Variant = options.get("endpoint", "https://ingest.periscopiq.com/v1/ingest")
	if not endpoint_value is String:
		return ERR_INVALID_PARAMETER
	var endpoint: String = endpoint_value
	if not endpoint.begins_with("https://") or endpoint.contains("@") or endpoint.contains("?") or endpoint.contains("#") or endpoint.contains("\n") or endpoint.contains("\r"):
		return ERR_INVALID_PARAMETER
	var authority := endpoint.trim_prefix("https://").get_slice("/", 0)
	if not _matches(authority, "^[A-Za-z0-9.-]+(:[0-9]{1,5})?$"):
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
	if options.has("debug") and not options.debug is bool:
		return ERR_INVALID_PARAMETER
	if options.has("transport") and not options.transport is Callable:
		return ERR_INVALID_PARAMETER
	if request_owner == null or not is_instance_valid(request_owner) or not request_owner.is_inside_tree():
		return ERR_INVALID_PARAMETER
	_options = options.duplicate()
	if locale.is_empty():
		_options.erase("locale")
	else:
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
	_stopped = false
	return OK

func view(name: String, params: Dictionary = {}) -> void:
	_record("view", name, params)

func feature(name: String, params: Dictionary = {}) -> void:
	_record("feature", name, params)

func event(name: String, params: Dictionary = {}) -> void:
	_record("event", name, params)

func info(name: String, value: Variant) -> void:
	if not _check_main_thread():
		return
	if not value is bool and (not value is String or not _matches(str(value), "^[a-z0-9][a-z0-9_.-]{0,31}$")):
		_diagnose("invalid info value")
		return
	var item := _create_event("info", name, {})
	if item.is_empty():
		return
	item.value = value
	_enqueue(item)

func value(name: String, amount: float, unit: String = "", params: Dictionary = {}) -> void:
	if not _check_main_thread():
		return
	if not _valid_number(amount) or (not unit.is_empty() and not _matches(unit, "^[a-z][a-z0-9_]{0,15}$")):
		_diagnose("invalid numeric value or unit")
		return
	if name in DIAGNOSTIC_EVENTS and (amount < 0.0 or unit not in DIAGNOSTIC_UNITS or not params.is_empty()):
		_diagnose("invalid duration diagnostic")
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
	if not _check_main_thread():
		return
	var name := "funnel.%s.%s" % [funnel_name, step_name]
	if _matches(name, EVENT_NAME):
		event(name)
	else:
		_diagnose("invalid funnel or step name")

func flush() -> void:
	if not _check_main_thread():
		return
	if _busy or _opted_out or _stopped or _options.is_empty() or bool(_options.get("debug", false)):
		return
	if _owner == null or not is_instance_valid(_owner) or not _owner.is_inside_tree():
		_diagnose("flush skipped because the owner is unavailable")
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
			_diagnose("event exceeded the maximum batch size")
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
				_diagnose("ingest authorization rejected; sending stopped")
				_stopped = true
				_events.clear()
				break
			if attempt == MAX_ATTEMPTS or (status != 408 and status != 429 and status != 0 and status < 500):
				_diagnose("batch dropped after a failed request")
				break
			var delay_ms := _retry_delay(attempt)
			var retry_after: Variant = response.get("retry_after_ms", -1)
			if (retry_after is int or retry_after is float) and is_finite(float(retry_after)) and float(retry_after) >= 0.0:
				delay_ms = int(minf(float(retry_after), MAX_RETRY_DELAY_MS))
			if delay_ms > 0 and _owner != null and is_instance_valid(_owner) and _owner.is_inside_tree():
				await _owner.get_tree().create_timer(float(delay_ms) / 1000.0).timeout
	_busy = false

func opt_out() -> void:
	if not _check_main_thread():
		return
	_opted_out = true
	_events.clear()
	if _active_request != null and is_instance_valid(_active_request):
		_active_request.cancel_request()

func opt_in() -> void:
	if not _check_main_thread():
		return
	if not _stopped:
		_opted_out = false

func close() -> void:
	if not _check_main_thread():
		return
	_events.clear()
	if _active_request != null and is_instance_valid(_active_request):
		_active_request.cancel_request()
	if _timer != null and is_instance_valid(_timer):
		_timer.stop()
		_timer.queue_free()
	_timer = null
	_active_request = null
	_owner = null
	_transport = Callable()
	_options.clear()
	_stopped = true

func _record(kind: String, name: String, params: Dictionary) -> void:
	if not _check_main_thread():
		return
	_enqueue(_create_event(kind, name, params))

func _create_event(kind: String, name: String, params: Dictionary) -> Dictionary:
	if _options.is_empty() or _opted_out or _stopped:
		return {}
	if not _matches(name, EVENT_NAME):
		_diagnose("invalid event name")
		return {}
	if name.begins_with("app.") and not (kind == "value" and name in DIAGNOSTIC_EVENTS):
		_diagnose("reserved diagnostic event name")
		return {}
	if not _valid_params(params):
		_diagnose("invalid event parameters")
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
	if not _check_main_thread() or item.is_empty() or _opted_out or _stopped:
		return
	_events.append(item)
	var queue_limit := int(_options.get("batch_size", 25)) * 10
	if _events.size() > queue_limit:
		_events = _events.slice(_events.size() - queue_limit)
		_diagnose("oldest buffered event discarded at queue limit")
	if _events.size() >= int(_options.get("batch_size", MAX_EVENTS)):
		flush()

func _payload(batch: Array[Dictionary]) -> String:
	var payload := {
		"v": 1,
		"appId": _options.app_id,
		"env": _options.environment,
		"sdk": {"name": "periscopiq-godot", "version": VERSION},
		"privacyMode": "zero_id",
		"context": {
			"platform": _options.platform,
			"osMajor": _options.os_major,
			"deviceClass": _options.device_class,
			"appVersion": _options.app_version
		},
		"events": batch
	}
	if _options.has("locale"):
		payload.context.locale = _options.locale
	return JSON.stringify(payload)

func _send(payload: String, batch_id: String) -> Dictionary:
	if _owner == null or not is_instance_valid(_owner) or not _owner.is_inside_tree():
		return {"status": 0}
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
	request.body_size_limit = 4096
	request.max_redirects = 0
	_owner.add_child(request)
	_active_request = request
	var error := request.request(_options.endpoint, headers, HTTPClient.METHOD_POST, payload)
	if error != OK:
		_active_request = null
		request.queue_free()
		return {"status": 0}
	var result: Array = await request.request_completed
	if is_instance_valid(request):
		request.queue_free()
	if _active_request == request:
		_active_request = null
	var response_headers: PackedStringArray = result[2]
	var retry_after_ms := 0
	for header in response_headers:
		if str(header).to_lower().begins_with("retry-after:"):
			var retry_after_seconds := str(header).get_slice(":", 1).strip_edges().to_float()
			if is_finite(retry_after_seconds) and retry_after_seconds > 0.0:
				retry_after_ms = MAX_RETRY_DELAY_MS if retry_after_seconds >= 30.0 else int(retry_after_seconds * 1000.0)
	var response := {"status": int(result[1])}
	if retry_after_ms > 0:
		response.retry_after_ms = retry_after_ms
	return response

func _retry_delay(attempt: int) -> int:
	var limit := mini(500 * (1 << (attempt - 1)), 30000)
	return int(randf() * limit)

func _normalize_locale(value: String) -> String:
	var parts := value.replace("_", "-").split("-")
	if parts.size() < 2:
		return ""
	var language := parts[0].to_lower()
	if not _matches(language, "^[a-z]{2,3}$"):
		return ""
	var region_index := 1
	if _matches(parts[1], "^[A-Za-z]{4}$"):
		if parts.size() < 3:
			return ""
		region_index = 2
	if not _matches(parts[region_index], "^[A-Za-z]{2}$"):
		return ""
	return "%s-%s" % [language, parts[region_index].to_upper()]

func _valid_params(params: Dictionary) -> bool:
	if params.size() > 10:
		return false
	for key in params:
		var value: Variant = params[key]
		if not _matches(str(key), PARAM_KEY):
			return false
		if value is String and value.to_utf16_buffer().size() / 2 <= 100:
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

func _diagnose(message: String) -> void:
	if bool(_options.get("debug", false)):
		push_warning("PeriscopIQ: %s." % message)

func _check_main_thread() -> bool:
	if (OS.get_thread_caller_id() == OS.get_main_thread_id()):
		return true
	push_warning("PeriscopIQ methods must be called from the main thread.")
	return false
