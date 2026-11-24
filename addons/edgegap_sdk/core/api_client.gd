class_name EdgegapApiClient
extends RefCounted
## Base of the service APIs: JSON requests against [member base_url] with [member auth_token].
##
## Every method returns an [EdgegapResult] whose [code]value[/code] is the parsed JSON payload,
## with the API's snake_case keys unchanged.

var base_url: String
var auth_token: String
var http: EdgegapHttp
## Prefix of parse errors, for example "Matchmaking".
var service: String


func _init(host: Node, token: String, url: String, request_timeout_seconds := 0.0, service_name := "Edgegap") -> void:
	http = EdgegapHttp.new(host, request_timeout_seconds)
	auth_token = token
	base_url = url.trim_suffix("/")
	service = service_name


## Drops every request in flight.
func dispose() -> void:
	http.dispose()


## Sends [param payload] as JSON (unless null) and parses the response as JSON when [param parse]
## is true. [param subject] names the payload in parse errors.
func send_json(method: HTTPClient.Method, path: String, payload: Variant, subject: String, cancel: EdgegapCancelToken = null, parse := true, retry: EdgegapHttp.Retry = null) -> EdgegapResult:
	var body := "" if payload == null else JSON.stringify(payload)
	var response := await http.request(method, "%s/%s" % [base_url, path], auth_token, body, retry, cancel)
	if response.cancelled:
		return EdgegapResult.cancellation()
	if not response.ok:
		return EdgegapResult.failure(response.error, response.status)
	if not parse:
		return EdgegapResult.success(null, response.status)

	var json := JSON.new()
	if json.parse(response.body) != OK:
		var message := "Couldn't parse %s, update Edgegap SDK.\n%s" % [subject, json.get_error_message()]
		EdgegapLogger.error("%s | %s" % [service, message])
		return EdgegapResult.failure(message, response.status)
	return EdgegapResult.success(json.data, response.status)


## Percent-encodes one path segment, such as an ID.
static func segment(value: String) -> String:
	return value.uri_encode()
