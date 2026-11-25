class_name EdgegapHttp
extends RefCounted
## HTTP client with timeouts, retries and cancellation, built on [HTTPRequest].
##
## Retries network failures (status 0), [code]429[/code] and [code]5xx[/code] with jittered
## backoff, and honours [code]Retry-After[/code]. Requests run on [HTTPRequest] nodes added under
## the host node, so they work in every export, including Web.

## Raw response of [method request].
class Response:
	extends RefCounted
	## HTTP status code, [code]0[/code] for network errors and timeouts.
	var status := 0
	## Response headers with lowercase names.
	var headers: Dictionary = {}
	var body := ""
	## [code]true[/code] for a 2xx status.
	var ok := false
	## Formatted error for failed requests: [code]HTTP <status>: <reason>\n<body>[/code].
	var error := ""
	var cancelled := false

	func _to_string() -> String:
		return "Response(%d)" % status if ok else error


## Retry budget and backoff of one request. Don't share one between requests.
class Retry:
	extends RefCounted
	var max_attempts: int
	var remaining_attempts: int
	## Returns the delay before the next attempt in seconds.
	var backoff_seconds: Callable

	func _init(attempts := 3, backoff := Callable()) -> void:
		max_attempts = attempts
		remaining_attempts = attempts
		backoff_seconds = backoff if backoff.is_valid() else func() -> float: return EdgegapTimers.jitter(1.0)


const GET := HTTPClient.METHOD_GET
const POST := HTTPClient.METHOD_POST
const PATCH := HTTPClient.METHOD_PATCH
const DELETE := HTTPClient.METHOD_DELETE

const _METHOD_NAMES := {
	HTTPClient.METHOD_GET: "GET",
	HTTPClient.METHOD_POST: "POST",
	HTTPClient.METHOD_PATCH: "PATCH",
	HTTPClient.METHOD_DELETE: "DELETE",
}

var timeout_seconds: float
var _host: Node
var _lifetime := EdgegapCancelToken.new()


## [param host] owns the [HTTPRequest] nodes and must be inside the tree when requests start.
func _init(host: Node, request_timeout_seconds := 0.0) -> void:
	_host = host
	timeout_seconds = request_timeout_seconds if request_timeout_seconds > 0.0 else 3.0


## Sends a request and returns its [EdgegapHttp.Response], retrying failures that can succeed later.
## Pass [param cancel] to stop retries and drop the request; the response then has
## [code]cancelled[/code] set. [param headers] replaces the default [code]Authorization[/code] and
## [code]Content-Type[/code] headers when not empty.
func request(method: HTTPClient.Method, url: String, auth_token: String, body := "", retry: Retry = null, cancel: EdgegapCancelToken = null, headers := PackedStringArray()) -> Response:
	if retry == null:
		retry = Retry.new()
	var scope := EdgegapCancelToken.any([_lifetime, cancel])
	var delay := -1.0
	while true:
		if delay >= 0.0 and not await EdgegapTimers.wait(_host, delay, scope):
			return _cancelled_response()

		var response := await _send(method, url, auth_token, body, scope, headers)
		if response.cancelled or response.ok:
			return response
		if retry.remaining_attempts <= 0 or not is_retryable(response.status):
			return response

		EdgegapLogger.warn(
			"Retrying (%d/%d) %s %s.\n%s" % [
				retry.remaining_attempts, retry.max_attempts, _METHOD_NAMES.get(method, str(method)), url, response.error
			]
		)
		retry.remaining_attempts -= 1
		var retry_after: Variant = response.headers.get("retry-after")
		delay = retry.backoff_seconds.call() if retry_after == null else EdgegapTimers.jitter(parse_retry_after(retry_after), 1.0, 1.2)
	return _cancelled_response()


## Drops every request in flight and pending retry. The client can't be used afterwards.
func dispose() -> void:
	_lifetime.cancel()


static func is_retryable(status: int) -> bool:
	return status == 0 or status == 429 or status >= 500


## Parses a [code]Retry-After[/code] value in seconds or as an HTTP date. Returns 0 when invalid.
static func parse_retry_after(value: String) -> float:
	var trimmed := value.strip_edges()
	if trimmed.is_valid_float():
		return maxf(0.0, trimmed.to_float())
	var unix := _parse_http_date(trimmed)
	return 0.0 if unix < 0 else maxf(0.0, unix - Time.get_unix_time_from_system())


## Parses an IMF-fixdate such as [code]Wed, 21 Oct 2015 07:28:00 GMT[/code]. Returns -1 when invalid.
static func _parse_http_date(value: String) -> float:
	var months := ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
	var parts := value.split(" ", false)
	if parts.size() != 6 or parts[5].to_upper() != "GMT":
		return -1
	var month := months.find(parts[2].to_lower())
	var time := parts[4].split(":")
	if month < 0 or time.size() != 3 or not parts[1].is_valid_int() or not parts[3].is_valid_int():
		return -1
	return Time.get_unix_time_from_datetime_dict({
		"year": parts[3].to_int(), "month": month + 1, "day": parts[1].to_int(),
		"hour": time[0].to_int(), "minute": time[1].to_int(), "second": time[2].to_int(),
	})


func _send(method: HTTPClient.Method, url: String, auth_token: String, body: String, scope: EdgegapCancelToken, custom_headers: PackedStringArray) -> Response:
	if scope.is_cancelled() or not is_instance_valid(_host) or not _host.is_inside_tree():
		return _cancelled_response()

	var http := HTTPRequest.new()
	http.timeout = timeout_seconds
	_host.add_child(http, false, Node.INTERNAL_MODE_BACK)

	var latch := EdgegapLatch.new()
	http.request_completed.connect(
		func(result: int, code: int, headers: PackedStringArray, data: PackedByteArray) -> void:
			latch.resolve([result, code, headers, data])
	)
	http.tree_exiting.connect(latch.resolve.bind(null))
	var on_cancel := latch.resolve.bind(null)
	scope.cancelled.connect(on_cancel)

	var headers := custom_headers if not custom_headers.is_empty() else PackedStringArray(["Authorization: %s" % auth_token, "Content-Type: application/json"])
	var started := http.request(url, headers, method, body)
	if started != OK:
		latch.resolve([HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray()])

	var outcome: Variant = await latch.wait()
	if scope.cancelled.is_connected(on_cancel):
		scope.cancelled.disconnect(on_cancel)
	if is_instance_valid(http):
		http.cancel_request()
		http.queue_free()

	if outcome == null or scope.is_cancelled():
		return _cancelled_response()
	return _to_response(outcome[0], outcome[1], outcome[2], outcome[3], started)


static func _to_response(result: int, code: int, raw_headers: PackedStringArray, data: PackedByteArray, started: Error) -> Response:
	var response := Response.new()
	if result != HTTPRequest.RESULT_SUCCESS:
		response.error = "HTTP 0: %s\n" % _describe_result(result, started)
		return response

	response.status = code
	response.body = data.get_string_from_utf8()
	for line in raw_headers:
		var separator := line.find(":")
		if separator > 0:
			response.headers[line.substr(0, separator).strip_edges().to_lower()] = line.substr(separator + 1).strip_edges()
	response.ok = code >= 200 and code < 300
	if not response.ok:
		response.error = "HTTP %d: HTTP/1.1 %d\n%s" % [code, code, response.body]
	return response


static func _describe_result(result: int, started: Error) -> String:
	match result:
		HTTPRequest.RESULT_TIMEOUT:
			return "Request timeout"
		HTTPRequest.RESULT_CANT_CONNECT:
			return "Can't connect" if started == OK else "Request not started (%s)" % error_string(started)
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "Can't resolve host"
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "Connection error"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "TLS handshake error"
		HTTPRequest.RESULT_NO_RESPONSE:
			return "No response"
		_:
			return "Request failed (result %d)" % result


static func _cancelled_response() -> Response:
	var response := Response.new()
	response.cancelled = true
	response.error = "HTTP 0: Request cancelled\n"
	return response
