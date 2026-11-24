extends Node
## Game server: keeps the match full with backfills, checks joining players' tickets, closes
## backfills and stops the deployment when the match ends.
##
## Set MATCHMAKER_URL and MATCHMAKER_SERVER_TOKEN as app version environment variables.
## Keep server tokens out of game clients.

@export var team_size := 4

var deployment: EdgegapDeploymentEnvironment
var backfill: EdgegapBackfillAgent


func _ready() -> void:
	deployment = EdgegapDeploymentEnvironment.from_env()
	var match_env := EdgegapMatchEnvironment.from_env()
	if not deployment.is_deployment():
		print("Not on Edgegap, skipping backfill.")
		return

	backfill = EdgegapBackfillAgent.new(
		OS.get_environment("MATCHMAKER_URL"),
		OS.get_environment("MATCHMAKER_SERVER_TOKEN"),
		match_env.match_profile,
		{"assignment": deployment.to_deployment_dto()},
		team_size,
	)
	add_child(backfill)
	backfill.initialize(match_env.tickets, Callable(), func(_backfills: EdgegapObservable, _type: EdgegapObservable.ActionType, _message: String, event: Dictionary) -> void:
		if event.code == "assigned":
			print("Ticket %s is joining" % event.ticket_id)
	)
	backfill.add_backfills()


## Call when a client sends its ticket ID after connecting. Kick the peer when it returns false.
func on_player_joined(ticket_id: String) -> bool:
	return backfill == null or not backfill.player_connected(ticket_id).is_empty()


## Call when a player disconnects, to open their seat to a backfill.
func on_player_left(ticket_id: String) -> void:
	if backfill != null:
		backfill.abandon_player(ticket_id)


func end_match() -> void:
	if backfill != null:
		await backfill.abandon_all_backfills()
	await deployment.self_stop(self)
