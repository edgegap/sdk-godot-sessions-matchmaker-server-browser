extends Node
## Minimal HTTP/1.1 server for tests. Routes match a method and a regex on the path (without query).
## Handlers receive the request and return [code]{status, body?, headers?}[/code]; body is JSON-encoded
## unless it's a String.

var port := 0
## Every request received: [code]{method, path, query, body, json, headers}[/code].
var requests: Array = []

var _server := TCPServer.new()
var _routes: Array = []
var _clients: Array = []
var _hanging: Array = []


func start() -> int:
	var error := _server.listen(0, "127.0.0.1")
	assert(error == OK, "mock server can't listen: %s" % error_string(error))
	port = _server.get_local_port()
	return port


func url() -> String:
	return "http://127.0.0.1:%d" % port


## [param response] is a Dictionary, or a Callable taking the request and returning one.
func route(method: String, path_pattern: String, response: Variant) -> void:
	var regex := RegEx.new()
	regex.compile("^%s$" % path_pattern)
	_routes.push_front({"method": method, "regex": regex, "response": response})


func count(method: String, path_pattern: String) -> int:
	var regex := RegEx.new()
	regex.compile("^%s$" % path_pattern)
	return requests.filter(func(r: Dictionary) -> bool: return r.method == method and regex.search(r.path) != null).size()


func last(method: String, path_pattern: String) -> Dictionary:
	var regex := RegEx.new()
	regex.compile("^%s$" % path_pattern)
	for i in range(requests.size() - 1, -1, -1):
		if requests[i].method == method and regex.search(requests[i].path) != null:
			return requests[i]
	return {}


func _exit_tree() -> void:
	for client: Dictionary in _clients:
		client.peer.disconnect_from_host()
	for peer: StreamPeerTCP in _hanging:
		peer.disconnect_from_host()
	_server.stop()


func _process(_delta: float) -> void:
	while _server.is_connection_available():
		_clients.append({"peer": _server.take_connection(), "buffer": PackedByteArray()})
	for client: Dictionary in _clients.duplicate():
		var peer: StreamPeerTCP = client.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_clients.erase(client)
			continue
		var available := peer.get_available_bytes()
		if available > 0:
			client.buffer.append_array(peer.get_data(available)[1])
		var request := _parse(client.buffer)
		if request.is_empty():
			continue
		requests.append(request)
		_clients.erase(client)
		if _respond(peer, request):
			peer.disconnect_from_host()
		else:
			_hanging.append(peer)


func _parse(buffer: PackedByteArray) -> Dictionary:
	var text := buffer.get_string_from_utf8()
	var header_end := text.find("\r\n\r\n")
	if header_end < 0:
		return {}
	var lines := text.substr(0, header_end).split("\r\n")
	var request_line := lines[0].split(" ")
	var headers := {}
	for i in range(1, lines.size()):
		var separator := lines[i].find(":")
		if separator > 0:
			headers[lines[i].substr(0, separator).strip_edges().to_lower()] = lines[i].substr(separator + 1).strip_edges()
	var length := int(headers.get("content-length", "0"))
	var body_bytes := buffer.slice(text.substr(0, header_end + 4).to_utf8_buffer().size())
	if body_bytes.size() < length:
		return {}
	var body := body_bytes.slice(0, length).get_string_from_utf8()
	var target := request_line[1]
	var question := target.find("?")
	return {
		"method": request_line[0],
		"path": (target if question < 0 else target.substr(0, question)).trim_prefix("/"),
		"query": _parse_query("" if question < 0 else target.substr(question + 1)),
		"body": body,
		"json": JSON.parse_string(body) if not body.is_empty() else null,
		"headers": headers,
	}


static func _parse_query(query: String) -> Dictionary:
	var params := {}
	for pair in query.split("&", false):
		var separator := pair.find("=")
		if separator < 0:
			params[pair.uri_decode()] = ""
		else:
			params[pair.substr(0, separator).uri_decode()] = pair.substr(separator + 1).uri_decode()
	return params


## Returns false when the route hangs, leaving the connection open without a response.
func _respond(peer: StreamPeerTCP, request: Dictionary) -> bool:
	var response: Dictionary = {"status": 404, "body": {"message": "no route for %s %s" % [request.method, request.path]}}
	for r: Dictionary in _routes:
		if r.method == request.method and r.regex.search(request.path) != null:
			response = r.response.call(request) if r.response is Callable else r.response
			break
	if response.get("hang", false):
		return false
	var body: Variant = response.get("body", "")
	var payload: String = body if body is String else JSON.stringify(body)
	var bytes := payload.to_utf8_buffer()
	var head := "HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n" % [response.get("status", 200), bytes.size()]
	var headers: Dictionary = response.get("headers", {})
	for name: String in headers:
		head += "%s: %s\r\n" % [name, headers[name]]
	peer.put_data((head + "\r\n").to_utf8_buffer() + bytes)
	return true
