class_name EdgegapMatchmakingEvents
extends RefCounted
## Event messages of the Matchmaking observables. Branch on [code]event.code[/code], not messages.
##
## [b]Monitor[/b] ([code]agent.monitor[/code]): [code]healthy[/code], [code]unhealthy[/code],
## [code]monitor_failed[/code], [code]beacons_failed[/code].
##
## [b]Group[/b] ([code]EdgegapGroupAgent.group[/code]): [code]created[/code], [code]joined[/code],
## [code]resumed[/code], [code]member_updated[/code] (is_ready), [code]updated[/code] (status),
## [code]abandoned[/code], [code]removed[/code], [code]conflict[/code], [code]not_found[/code],
## [code]create_failed[/code], [code]join_failed[/code], [code]update_failed[/code],
## [code]member_update_failed[/code], [code]abandon_failed[/code] (reason: match_found, not_found,
## error), [code]restart_skipped[/code], [code]polling[/code] (attempt, max_attempts),
## [code]polling_stopped[/code], [code]polling_failed[/code] (reason: max_retries, error).
##
## [b]Backfill[/b] ([code]EdgegapBackfillAgent.backfills[/code]): [code]created[/code] (backfill_id),
## [code]assigned[/code] (backfill_id, ticket_id), [code]removed[/code], [code]abandoned[/code],
## [code]capacity_reached[/code], [code]create_failed[/code], [code]remove_failed[/code],
## [code]abandon_failed[/code] (reason: not_found, error), [code]polling[/code],
## [code]polling_stopped[/code], [code]polling_failed[/code] (reason: max_retries, not_found, error).

static var MONITOR := {
	"healthy": "healthy",
	"unhealthy": "unhealthy",
	"monitor_failed": "get monitor failed (unexpected error)",
	"beacons_failed": "get beacons failed",
}

static var GROUP := {
	"conflict": "conflict, abandon and restart",
	"resumed": "resumed",
	"created": "created",
	"create_failed": "group create failed",
	"joined": "joined",
	"join_failed": "group join failed",
	"not_found": "group not found",
	"member_updated": func(e: Dictionary) -> String: return "member updated [%s]" % ("True" if e.is_ready else "False"),
	"member_update_failed": "member update failed",
	"update_failed": "group update failed",
	"updated": func(e: Dictionary) -> String: return "group updated [%s]" % ("" if e.status == null else e.status),
	"polling": func(e: Dictionary) -> String: return "polling [%d/%d]" % [e.attempt, e.max_attempts],
	"polling_stopped": "polling stopped",
	"polling_failed": func(e: Dictionary) -> String:
		return "polling failed, reached maximum retries" if e.reason == "max_retries" else "polling failed",
	"abandoned": "abandoned",
	"abandon_failed": func(e: Dictionary) -> String:
		return {"match_found": "abandon failed (match found)", "not_found": "abandon failed (not found)"}.get(e.reason, "abandon failed"),
	"restart_skipped": "restart skipped (match found)",
	"removed": "removed",
}

static var BACKFILL := {
	"created": func(e: Dictionary) -> String: return "created [%s]" % e.backfill_id,
	"create_failed": "create failed",
	"capacity_reached": "maximum capacity currently reached",
	"assigned": func(e: Dictionary) -> String: return "assigned [%s]" % e.backfill_id,
	"removed": func(e: Dictionary) -> String: return "removed [%s]" % e.backfill_id,
	"remove_failed": func(e: Dictionary) -> String: return "remove failed (not found) [%s]" % e.backfill_id,
	"abandoned": func(e: Dictionary) -> String: return "abandoned [%s]" % e.backfill_id,
	"abandon_failed": func(e: Dictionary) -> String:
		return ("abandon failed (not found) [%s]" if e.reason == "not_found" else "abandon failed [%s]") % e.backfill_id,
	"polling": func(e: Dictionary) -> String: return "polling [%d/%d]" % [e.attempt, e.max_attempts],
	"polling_stopped": "polling stopped",
	"polling_failed": func(e: Dictionary) -> String:
		return {
			"max_retries": "polling failed (reached maximum retries) [%s]",
			"not_found": "polling failed (not found) [%s]",
		}.get(e.reason, "polling failed [%s]") % e.backfill_id,
}
