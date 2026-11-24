class_name EdgegapObservable
extends RefCounted
## State that notifies subscribers of every change, with a typed event describing it.
##
## [member current] and [member previous] are always replaced, never modified in place, and
## Dictionary and Array values are made read-only, so comparing them always shows what changed.
## Call [code]duplicate(true)[/code] on a value to get a copy you can modify.
##
## Subscribers receive [code](observable, type, message, event)[/code]. Branch on
## [code]event.code[/code]: messages are for humans and may change between versions.
## [codeblock]
## agent.group.subscribe(func(group, type, message, event):
##     if event.code == "updated":
##         status_label.text = group.current.status
## )
## # or wait for the next change
## var change: Array = await agent.group.changed  # [observable, type, message, event]
## [/codeblock]

enum ActionType { LOG = 0, UPDATE = 100, WARN = 200, ERROR = 300 }

## Emitted on every notification, update and error.
signal changed(observable: EdgegapObservable, type: ActionType, message: String, event: Dictionary)

## The current state, or [code]null[/code]. Read-only.
var current: Variant:
	get:
		return _current
	set(_value):
		push_error("Edgegap | Observable.current is read-only.")

## The state before the last update, or [code]null[/code]. Read-only.
var previous: Variant:
	get:
		return _previous
	set(_value):
		push_error("Edgegap | Observable.previous is read-only.")

## The formatted message of the last error, or an empty string. Read-only.
var error: String:
	get:
		return _last_error
	set(_value):
		push_error("Edgegap | Observable.error is read-only.")

var _current: Variant = null
var _previous: Variant = null
var _last_error := ""
var _messages: Dictionary


## [param messages] maps each event code to a message String, or to a Callable that takes the
## event Dictionary and returns one.
func _init(initial: Variant = null, messages: Dictionary = {}) -> void:
	_current = freeze(initial)
	_messages = messages


## Calls [param subscriber] with [code](observable, type, message, event)[/code] on every change.
## Returns a Callable that unsubscribes it.
func subscribe(subscriber: Callable) -> Callable:
	if not changed.is_connected(subscriber):
		changed.connect(subscriber)
	return unsubscribe.bind(subscriber)


func unsubscribe(subscriber: Callable) -> void:
	if changed.is_connected(subscriber):
		changed.disconnect(subscriber)


## Removes every subscriber.
func clear() -> void:
	for connection: Dictionary in changed.get_connections():
		changed.disconnect(connection.callable)


## Returns the message for [param event], with its [code]detail[/code] on a new line.
func format(event: Dictionary) -> String:
	var code: String = event.get("code", "")
	var template: Variant = _messages.get(code, code)
	var message: String = template.call(event) if template is Callable else str(template)
	var detail: Variant = event.get("detail")
	return message if detail == null else "%s\n%s" % [message, detail]


## Makes Dictionaries and Arrays read-only, recursively, and returns [param value].
static func freeze(value: Variant) -> Variant:
	if value is Dictionary:
		for key: Variant in value:
			freeze(value[key])
		value.make_read_only()
	elif value is Array:
		for item: Variant in value:
			freeze(item)
		value.make_read_only()
	return value


func _notify(event: Dictionary, type: ActionType = ActionType.LOG) -> void:
	_invoke(type, event, format(event))


func _update(value: Variant, event: Dictionary) -> void:
	_previous = _current
	_current = freeze(value)
	_invoke(ActionType.UPDATE, event, format(event))


## Notifies an error. Pass [param value] to also replace the state, for example with null.
func _error(event: Dictionary, value: Variant = _KEEP) -> void:
	if not (value is StringName and value == _KEEP):
		_previous = _current
		_current = freeze(value)
	_last_error = format(event)
	_invoke(ActionType.ERROR, event, _last_error)


const _KEEP := &"__edgegap_keep__"


func _invoke(type: ActionType, event: Dictionary, message: String) -> void:
	changed.emit(self, type, message, freeze(event))
