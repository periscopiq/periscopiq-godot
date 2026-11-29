extends Node

var analytics := PeriscopIQ.new()

func configure(options: Dictionary) -> Error:
	return analytics.configure(options, self)

func view(name: String, params: Dictionary = {}) -> void:
	analytics.view(name, params)

func feature(name: String, params: Dictionary = {}) -> void:
	analytics.feature(name, params)

func event(name: String, params: Dictionary = {}) -> void:
	analytics.event(name, params)

func info(name: String, value: Variant) -> void:
	analytics.info(name, value)

func value(name: String, amount: float, unit: String = "", params: Dictionary = {}) -> void:
	analytics.value(name, amount, unit, params)

func level_view(level_name: String) -> void:
	analytics.level_view(level_name)

func progression(feature_name: String) -> void:
	analytics.progression(feature_name)

func funnel_step(funnel_name: String, step_name: String) -> void:
	analytics.funnel_step(funnel_name, step_name)

func flush() -> void:
	analytics.flush()

func opt_out() -> void:
	analytics.opt_out()

func opt_in() -> void:
	analytics.opt_in()

func _exit_tree() -> void:
	analytics.close()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		analytics.flush()
