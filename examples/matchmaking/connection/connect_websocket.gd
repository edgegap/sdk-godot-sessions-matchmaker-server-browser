extends Node
## Game client: connects to the assigned server over WebSockets (wss://), required on Web exports.
## Game servers can still be starting when assigned, so the connection is retried.


## Connects, then sends the ticket ID so the server can check the player. Returns false when every
## attempt failed.
func connect_to_server(assignment: Dictionary, ticket_id: String, attempts := 10) -> bool:
	var url := EdgegapConnection.get_url(assignment, "gameport")  # wss://
	for attempt in attempts:
		var peer := WebSocketMultiplayerPeer.new()
		peer.create_client(url)
		multiplayer.multiplayer_peer = peer
		while peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING:
			await get_tree().process_frame
		if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			submit_ticket.rpc_id(1, ticket_id)
			return true
		await get_tree().create_timer(1.0).timeout
	return false


## Implemented on the server, see match_server.gd. Keep the same node path on both sides.
@rpc("any_peer", "reliable")
func submit_ticket(_ticket_id: String) -> void:
	pass
