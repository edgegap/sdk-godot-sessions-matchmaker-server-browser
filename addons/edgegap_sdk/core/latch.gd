class_name EdgegapLatch
extends RefCounted
## Resolves once with a value. Internal helper to await whichever of several signals fires first.
##
## [codeblock]
## var latch := EdgegapLatch.new()
## some_signal.connect(latch.resolve.bind("first"))
## other_signal.connect(latch.resolve.bind("second"))
## var value = await latch.wait()
## [/codeblock]

signal resolved(value: Variant)

## [code]true[/code] once the value is fixed.
var done := false
var value: Variant = null
var _delivered := false


## Fixes [param result] as the value and resumes waiters now. When the value was already fixed by
## [method settle] but not delivered yet, delivers it now instead.
func resolve(result: Variant = null) -> void:
	if not done:
		done = true
		value = result
	_deliver()


## Fixes [param result] as the value, but resumes waiters at idle time, once the code that settled
## it has finished, like a promise continuation. Awaiting code then never runs in the middle of an
## agent's state change.
func settle(result: Variant = null) -> void:
	if done:
		return
	done = true
	value = result
	_deliver.call_deferred()


## Returns the value, waiting for it if it isn't delivered yet.
func wait() -> Variant:
	if not _delivered:
		await resolved
	return value


func _deliver() -> void:
	if _delivered:
		return
	_delivered = true
	resolved.emit(value)
