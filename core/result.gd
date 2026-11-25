class_name EdgegapResult
extends RefCounted
## Outcome of an awaitable SDK call. GDScript has no exceptions, so calls that can fail return this.
##
## [codeblock]
## var result := await agent.next_assignment()
## if result.ok:
##     connect_to(result.value)
## else:
##     show_error(result.error)
## [/codeblock]

## [code]true[/code] when the call succeeded and [member value] holds its result.
var ok := false
## The result: a parsed JSON payload, or whatever the method documents.
var value: Variant = null
## A human-readable error, empty on success.
var error := ""
## HTTP status code of the failed request, [code]0[/code] for network errors and non-HTTP failures.
var status := 0
## [code]true[/code] when the call was cancelled, for example by stopping matchmaking or freeing the agent.
var cancelled := false
## The event that ended the call, when it was ended by an observable event. Empty otherwise.
var event: Dictionary = {}


static func success(result: Variant = null, http_status := 200) -> EdgegapResult:
	var r := EdgegapResult.new()
	r.ok = true
	r.value = result
	r.status = http_status
	return r


static func failure(message: String, http_status := 0, failed_event: Dictionary = {}) -> EdgegapResult:
	var r := EdgegapResult.new()
	r.error = message
	r.status = http_status
	r.event = failed_event
	return r


static func cancellation(message := "Cancelled.") -> EdgegapResult:
	var r := failure(message)
	r.cancelled = true
	return r


func _to_string() -> String:
	if ok:
		return "EdgegapResult(ok, %s)" % EdgegapLogger.to_string_or_null(value)
	return "EdgegapResult(error %d%s, %s)" % [status, ", cancelled" if cancelled else "", error]
