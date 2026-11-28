# Godot SDK

Enable the `PeriscopIQ` editor plugin or add `addons/periscopiq` to a project, then use
`PeriscopIQ` from GDScript. The implementation uses only an in-memory queue and Godot's
`HTTPRequest`; the host supplies `platform`, `os_major`, `device_class`, `app_version`, `locale`,
app ID and ingest key. Zero-ID does not access files, preferences, device identifiers, cookies or
user-agent values. It flushes periodically, at the batch threshold, and on application pause via
the editor custom node. Keep names and funnel/level labels static and free of identifiers.

Use `level_view("game.level.one")`, `progression("tutorial.completed")`, and
`funnel_step("onboarding", "complete")` for gameplay instrumentation. The sample project is
`project.godot`; tests are `tests/conformance.gd` and can be run with
`godot --headless --path sdks/godot --script res://tests/conformance.gd`.

The native Godot runtime is required to validate the plugin and scene. The package is MIT-licensed.
