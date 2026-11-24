class_name EdgegapMatchmakingApi
extends EdgegapApiClient
## Matchmaker REST API. Every method returns an [EdgegapResult] with the parsed JSON payload.
##
## Prefer [EdgegapGroupAgent] and [EdgegapBackfillAgent], which add polling, retries and state.

const PATH_MONITOR := "monitor"
const PATH_BEACONS := "locations/beacons"
const PATH_GROUP_UP := "groups"
const PATH_BACKFILL := "backfills"


func _init(host: Node, token: String, url: String, request_timeout_seconds := 0.0) -> void:
	super(host, token, url, request_timeout_seconds, "Matchmaking")


## [code]{status, message, healthy_components, unhealthy_components}[/code]
func get_monitor(cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, PATH_MONITOR, null, "monitor", cancel)


## [code]{count, beacons: [{fqdn, public_ip, tcp_port, udp_port, location}]}[/code]
func get_beacons(cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, PATH_BEACONS, null, "beacons", cancel)


## [param group] is [code]{profile, attributes, is_ready, player_ip?}[/code]. Returns the member:
## [code]{member_id, group_id, is_ready, status, ticket_id, assignment, team_id}[/code].
func create_group(group: Dictionary, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.POST, PATH_GROUP_UP, group, "group", cancel)


## [code]{status, assignment, team_id}[/code]
func get_group(group_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, "%s/%s" % [PATH_GROUP_UP, segment(group_id)], null, "details", cancel)


func delete_group(group_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.DELETE, "%s/%s" % [PATH_GROUP_UP, segment(group_id)], null, "group", cancel, false)


func create_group_member(member: Dictionary, group_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.POST, "%s/%s/members" % [PATH_GROUP_UP, segment(group_id)], member, "member", cancel)


func get_group_member(group_id: String, member_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, _member_path(group_id, member_id), null, "details", cancel)


func update_group_member(group_id: String, member_id: String, is_ready: bool, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.PATCH, _member_path(group_id, member_id), {"is_ready": is_ready}, "member", cancel)


func delete_group_member(group_id: String, member_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.DELETE, _member_path(group_id, member_id), null, "member", cancel, false)


## [param backfill] is [code]{profile, attributes: {assignment}, tickets}[/code]. Returns
## [code]{id, profile, tickets, status, assigned_ticket}[/code].
func create_backfill(backfill: Dictionary, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.POST, PATH_BACKFILL, backfill, "backfill", cancel)


func get_backfill(backfill_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.GET, "%s/%s" % [PATH_BACKFILL, segment(backfill_id)], null, "backfill", cancel)


func delete_backfill(backfill_id: String, cancel: EdgegapCancelToken = null) -> EdgegapResult:
	return await send_json(EdgegapHttp.DELETE, "%s/%s" % [PATH_BACKFILL, segment(backfill_id)], null, "backfill", cancel, false)


static func _member_path(group_id: String, member_id: String) -> String:
	return "%s/%s/members/%s" % [PATH_GROUP_UP, segment(group_id), segment(member_id)]
