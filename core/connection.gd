class_name EdgegapConnection
extends RefCounted
## Builds the address a client connects to from a deployment: a matchmaking assignment, a Server
## Browser instance's [code]server[/code], or a seat reservation.


## Returns [code]{host, ip, port, protocol, link}[/code] for [param port_name], to connect a native
## client with [ENetMultiplayerPeer] or [StreamPeerTCP]. [code]host[/code] is the FQDN,
## [code]ip[/code] the public IP. Returns an empty Dictionary and logs an error when the port is missing.
## [codeblock]
## var address := EdgegapConnection.get_address(assignment, "gameport")
## peer.create_client(address.ip, address.port)
## [/codeblock]
static func get_address(deployment: Dictionary, port_name: String) -> Dictionary:
	var port := _find_port(deployment, port_name)
	if port.is_empty():
		return {}
	return {
		"host": str(deployment.get("fqdn", "")),
		"ip": str(deployment.get("public_ip", "")),
		"port": int(port.get("external", 0)),
		"protocol": str(port.get("protocol", "")).to_upper(),
		"link": str(port.get("link", "")),
	}


## Returns the WebSocket URL of [param port_name], for [WebSocketMultiplayerPeer] or [WebSocketPeer].
##
## [code]WSS[/code] and [code]HTTPS[/code] ports give [code]wss://[/code]. [code]WS[/code],
## [code]Websocket[/code] and [code]HTTP[/code] ports give [code]wss://[/code], or [code]ws://[/code]
## with [param tls] false: the Matchmaker reports a WS port as [code]Websocket[/code] whether TLS
## upgrade is on or not, so the default assumes it is. Use [code]tls = false[/code] only for local
## development. UDP and TCP ports return an empty string and log an error: use [method get_address].
static func get_url(deployment: Dictionary, port_name: String, tls := true) -> String:
	var port := _find_port(deployment, port_name)
	if port.is_empty():
		return ""

	var protocol := str(port.get("protocol", "")).to_upper()
	var link := str(port.get("link", ""))
	if protocol == "WSS" or protocol == "HTTPS":
		return "wss://%s" % link
	if protocol != "WS" and protocol != "WEBSOCKET" and protocol != "HTTP":
		EdgegapLogger.error(
			"Connection | Port '%s' uses protocol '%s', which WebSockets can't open. Use get_address() for UDP and TCP ports, or protocol 'WS' with TLS upgrade enabled for this port in your app version." % [port_name, port.get("protocol")]
		)
		return ""
	if tls:
		return "wss://%s" % link

	if OS.has_feature("web") and str(JavaScriptBridge.eval("location.protocol", true)) == "https:":
		EdgegapLogger.warn(
			"Connection | Port '%s' uses '%s' without TLS, browsers block ws:// from https:// pages. Enable TLS upgrade for this port in your app version." % [port_name, port.get("protocol")]
		)
	return "ws://%s" % link


static func _find_port(deployment: Dictionary, port_name: String) -> Dictionary:
	var ports: Variant = deployment.get("ports")
	var port: Variant = ports.get(port_name) if ports is Dictionary else null
	if not port is Dictionary:
		var available := ", ".join(ports.keys()) if ports is Dictionary and not ports.is_empty() else "none"
		EdgegapLogger.error("Connection | Port '%s' not found in deployment, available ports: %s." % [port_name, available])
		return {}
	return port
