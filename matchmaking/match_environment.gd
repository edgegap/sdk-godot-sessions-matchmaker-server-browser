class_name EdgegapMatchEnvironment
extends RefCounted
## Match details the Matchmaker passes to game servers as [code]MM_*[/code] environment variables.
##
## Parsing never fails: missing or malformed variables leave empty values.

var match_profile := ""
var match_id := ""
var ticket_ids: PackedStringArray = []
## Tickets by ID: [code]{id, created_at, player_ip, group_id, team_id, attributes}[/code].
var tickets: Dictionary = {}
## Ticket IDs by group ID.
var groups: Dictionary = {}
## Ticket IDs by team ID.
var teams: Dictionary = {}
## Values every ticket matched on, by rule name.
var equality: Dictionary = {}
## Values every ticket had in common, by rule name.
var intersection: Dictionary = {}


## Parses the match variables from [param env], or from the process environment when
## [param env] is null. Tickets are read from [code]MM_TICKET_<id>[/code] for every ID in
## [code]MM_TICKET_IDS[/code], and from every other [code]MM_TICKET_*[/code] key of [param env].
static func from_env(env: Variant = null) -> EdgegapMatchEnvironment:
	var keys := ["MM_MATCH_PROFILE", "MM_MATCH_ID", "MM_TICKET_IDS", "MM_GROUPS", "MM_TEAMS", "MM_EQUALITY", "MM_INTERSECTION"]
	var vars: Dictionary = EdgegapDeploymentEnvironment.read_env(keys) if env == null else env
	var m := EdgegapMatchEnvironment.new()

	m.match_profile = EdgegapDeploymentEnvironment.parse_string("MM_MATCH_PROFILE", vars)
	m.match_id = EdgegapDeploymentEnvironment.parse_string("MM_MATCH_ID", vars)
	var ids: Variant = EdgegapDeploymentEnvironment.parse_json("MM_TICKET_IDS", vars)
	m.ticket_ids = PackedStringArray(ids) if ids is Array else PackedStringArray()
	m.groups = _dictionary(EdgegapDeploymentEnvironment.parse_json("MM_GROUPS", vars))
	m.teams = _dictionary(EdgegapDeploymentEnvironment.parse_json("MM_TEAMS", vars))
	m.equality = _dictionary(EdgegapDeploymentEnvironment.parse_json("MM_EQUALITY", vars))
	m.intersection = _dictionary(EdgegapDeploymentEnvironment.parse_json("MM_INTERSECTION", vars))

	var ticket_keys := {}
	for id in m.ticket_ids:
		ticket_keys["MM_TICKET_%s" % id] = true
	if env == null:
		vars.merge(EdgegapDeploymentEnvironment.read_env(ticket_keys.keys()))
	for key: String in vars:
		if key.begins_with("MM_TICKET_") and key != "MM_TICKET_IDS":
			ticket_keys[key] = true
	for key: String in ticket_keys:
		var ticket: Variant = EdgegapDeploymentEnvironment.parse_json(key, vars)
		if ticket is Dictionary and ticket.get("id") != null:
			m.tickets[str(ticket.id)] = ticket
	return m


static func _dictionary(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}
