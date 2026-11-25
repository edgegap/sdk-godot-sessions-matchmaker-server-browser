class_name EdgegapServerBrowserEvents
extends RefCounted
## Event messages of the Server Browser observables. Branch on [code]event.code[/code], not messages.
##
## [b]Monitor[/b]: [code]healthy[/code], [code]unhealthy[/code], [code]monitor_failed[/code],
## [code]timeout_clamped[/code] (request_timeout_seconds).
##
## [b]Instances[/b] ([code]EdgegapServerBrowserClient.instances[/code]): [code]list_retrieved[/code],
## [code]list_failed[/code], [code]next_page_retrieved[/code], [code]next_page_failed[/code],
## [code]last_page_reached[/code], [code]cache_cleared[/code], [code]reserved_instance[/code],
## [code]seats_reserved[/code], [code]reservation_failed[/code] (reason: not_found,
## capacity_reached, error), [code]details_retrieved[/code], [code]details_prepended[/code],
## [code]details_failed[/code].
##
## [b]Instance[/b] ([code]EdgegapServerBrowserServer.instance[/code]): [code]discovered[/code],
## [code]discovery_duplicate[/code], [code]discovery_failed[/code], [code]deleted[/code],
## [code]delete_failed[/code] (reason: not_found, error), [code]heartbeat_ok[/code],
## [code]heartbeat_failed[/code] (attempt, max_attempts), [code]heartbeat_stopped[/code],
## [code]slot_update_enqueued[/code] (slot), [code]slot_updated[/code] (slot),
## [code]slot_update_failed[/code] (slot, reason: not_found, not_enough_seats, error),
## [code]instance_update_enqueued[/code], [code]instance_updated[/code],
## [code]instance_update_failed[/code], [code]throttled[/code] (operation).
##
## [b]Confirmations[/b] ([code]EdgegapServerBrowserServer.confirmations[/code]): [code]enqueued[/code]
## (user_id), [code]duplicate[/code] (user_id), [code]confirmed[/code], [code]confirm_failed[/code].

static var MONITOR := {
	"healthy": "healthy",
	"unhealthy": "unhealthy",
	"monitor_failed": "get monitor failed",
	"timeout_clamped": func(e: Dictionary) -> String: return "request timeout clamped to heartbeat [%s]" % e.request_timeout_seconds,
}

static var INSTANCES := {
	"list_retrieved": "instance list retrieved",
	"list_failed": "instance list retrieval failed",
	"next_page_retrieved": "instance list next page retrieved",
	"next_page_failed": "instance list next page retrieval failed",
	"last_page_reached": "instance list last page reached",
	"cache_cleared": "cache deleted",
	"reserved_instance": "instance details retrieved",
	"seats_reserved": "seats reserved",
	"reservation_failed": func(e: Dictionary) -> String:
		return {"not_found": "seats reservation failed (not found)", "capacity_reached": "seats reservation failed (reached capacity)"}.get(e.reason, "seats reservation failed"),
	"details_retrieved": "instance details retrieved",
	"details_prepended": "instance not cached, prepending",
	"details_failed": "instance details retrieval failed",
}

static var INSTANCE := {
	"discovered": "discovered",
	"discovery_duplicate": "discovery duplicate",
	"discovery_failed": "discovery failed",
	"deleted": "instance deleted",
	"delete_failed": func(e: Dictionary) -> String:
		return "instance delete failed (not found)" if e.reason == "not_found" else "instance delete failed",
	"heartbeat_ok": "heartbeat ok",
	"heartbeat_failed": func(e: Dictionary) -> String: return "heartbeat failed [%d/%d]" % [e.attempt, e.max_attempts],
	"heartbeat_stopped": "heartbeat stopped, reached maximum retries",
	"slot_update_enqueued": func(e: Dictionary) -> String: return "slot update enqueued [%s]" % e.slot,
	"slot_updated": func(e: Dictionary) -> String: return "slot updated [%s]" % e.slot,
	"slot_update_failed": func(e: Dictionary) -> String:
		return {
			"not_found": "slot update failed (not found) [%s]",
			"not_enough_seats": "slot update failed (not enough seats) [%s]",
		}.get(e.reason, "slot update failed, enqueuing for retry [%s]") % e.slot,
	"instance_update_enqueued": "instance update enqueued",
	"instance_updated": "instance updated",
	"instance_update_failed": "instance update failed, enqueuing for retry",
	"throttled": func(e: Dictionary) -> String: return "agent throttled concurrent %s update" % e.operation,
}

static var CONFIRMATIONS := {
	"enqueued": func(e: Dictionary) -> String: return "enqueued [%s]" % e.user_id,
	"duplicate": func(e: Dictionary) -> String: return "duplicate [%s]" % e.user_id,
	"confirmed": "confirmed",
	"confirm_failed": "failed",
}


## Returns [param base] with every key of [param update] whose value isn't null applied, as a new
## Dictionary. Keys missing from [param update], or set to null, keep their value: partial updates
## never erase stored metadata.
static func merge_metadata(base: Variant, update: Variant) -> Dictionary:
	var result: Dictionary = base.duplicate(true) if base is Dictionary else {}
	if update is Dictionary:
		for key: Variant in update:
			if update[key] != null:
				result[key] = update[key]
	return result
