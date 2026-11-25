class_name EdgegapLogger
extends RefCounted
## Console logging with an [code]Edgegap[/code] prefix.

## Set to [code]false[/code] to silence every SDK log, warning and error.
static var enabled := true


static func info(message: Variant) -> void:
	if enabled:
		print("ℹ️ Edgegap %s" % message)


static func warn(message: Variant) -> void:
	if enabled:
		push_warning("⚠️ Edgegap %s" % message)


static func error(message: Variant) -> void:
	if enabled:
		push_error("❗ Edgegap %s" % message)


static func to_string_or_null(value: Variant) -> String:
	if value == null:
		return "null"
	if value is Dictionary or value is Array:
		return JSON.stringify(value)
	return str(value)


static func format_notify_message(service: String, subject: String, message: String, value: Variant) -> String:
	return "%s | %s.notify('%s')\n%s" % [service, subject, message, to_string_or_null(value)]


static func format_update_message(service: String, subject: String, message: String, previous: Variant, current: Variant) -> String:
	return "%s | %s.changed('%s')\ncurrent: %s\nprevious: %s" % [
		service, subject, message, to_string_or_null(current), to_string_or_null(previous)
	]


static func format_error_message(service: String, subject: String, message: String, value: Variant) -> String:
	return "%s | %s.error:%s\n%s" % [service, subject, message, to_string_or_null(value)]


## Logs every change of [param observable]. Returns a Callable that unsubscribes the logger.
static func subscribe_logger(observable: EdgegapObservable, service: String, subject: String, log_enabled := true) -> Callable:
	return observable.subscribe(
		func(obs: EdgegapObservable, type: EdgegapObservable.ActionType, message: String, _event: Dictionary) -> void:
			if not log_enabled:
				return
			match type:
				EdgegapObservable.ActionType.UPDATE:
					info(format_update_message(service, subject, message, obs.previous, obs.current))
				EdgegapObservable.ActionType.ERROR:
					error(format_error_message(service, subject, message, obs.current))
				EdgegapObservable.ActionType.WARN:
					warn(format_notify_message(service, subject, message, obs.current))
				_:
					info(format_notify_message(service, subject, message, obs.current))
	)
