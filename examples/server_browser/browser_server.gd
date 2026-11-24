extends Node
## Game server: registers this deployment in the Server Browser, confirms reservations as players
## join, frees seats as they leave, and unregisters before stopping.
##
## Set SB_BASE_URL, SB_SERVER_TOKEN and SB_SCALING_POLICY_NAME as app version environment variables.

@export var seats := 10

var deployment: EdgegapDeploymentEnvironment
var server: EdgegapServerBrowserServer


func _ready() -> void:
	deployment = EdgegapDeploymentEnvironment.from_env()
	if not deployment.is_deployment():
		print("Not on Edgegap, skipping Server Browser registration.")
		return

	server = EdgegapServerBrowserServer.new(OS.get_environment("SB_BASE_URL"), OS.get_environment("SB_SERVER_TOKEN"))
	add_child(server)
	server.initialize(_on_monitor_update, _on_instance_update)


func _on_monitor_update(_monitor: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	if event.code == "healthy" and server.instance.current == null:
		var policy := OS.get_environment("SB_SCALING_POLICY_NAME")
		server.discover_instance(EdgegapServerBrowserServer.instance_from_deployment(
			deployment,
			{"policy_name": policy if not policy.is_empty() else "on-demand", "name": deployment.request_id},
			[{"name": "main", "available_seats": seats}],
		))


func _on_instance_update(_instance: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
	if event.code == "discovery_failed":
		shut_down()


## Call when a player connects and sends their player ID.
func on_player_joined(player_id: String) -> void:
	if server != null:
		server.confirm_reservation(player_id)


## Call when a player disconnects.
func on_player_left() -> void:
	if server != null:
		server.update_slot("main", 1)


func shut_down() -> void:
	if server != null:
		await server.delete_instance()
	await deployment.self_stop(self)
