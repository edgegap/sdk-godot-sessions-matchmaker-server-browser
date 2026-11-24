extends Node
## Base of test suites. Methods named test_* run in order, each with a fresh mock server.

const MockServer := preload("res://tests/mock_server.gd")

var failures: Array = []
var current_test := ""
var mock: Node


func before_each() -> void:
	mock = MockServer.new()
	add_child(mock)
	mock.start()


func after_each() -> void:
	for child in get_children():
		child.queue_free()
	await get_tree().process_frame


func check(condition: bool, message: String) -> bool:
	if not condition:
		failures.append("%s: %s" % [current_test, message])
	return condition


func check_eq(actual: Variant, expected: Variant, message := "") -> bool:
	var same: bool = typeof(actual) == typeof(expected) and actual == expected
	if not same and (actual is float or actual is int) and (expected is float or expected is int):
		same = is_equal_approx(float(actual), float(expected))
	return check(same, "%sexpected %s, got %s" % ["" if message.is_empty() else message + ": ", var_to_str(expected), var_to_str(actual)])


## Waits until [param condition] returns true, up to [param timeout] seconds. Returns its last value.
func wait_until(condition: Callable, timeout := 3.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await get_tree().process_frame
	return true


func wait_seconds(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## Records every change of [param observable] as [code]"<code>"[/code] strings.
func record(observable: EdgegapObservable) -> Array:
	var codes: Array = []
	observable.subscribe(func(_o: EdgegapObservable, _t: int, _m: String, event: Dictionary) -> void: codes.append(event.code))
	return codes
