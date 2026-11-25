class_name EdgegapServerBrowserSort
extends RefCounted
## Builds the OData sort order of a Server Browser instance list.
## [codeblock]
## const S := preload("res://addons/edgegap_sdk/server_browser/sort.gd")  # EdgegapServerBrowserSort
## var order := S.compile([S.rank("metadata.location.city", ["Montreal", "Toronto"]), S.desc("total_joinable_seats")])
## # rank(metadata.location.city, 'Montreal','Toronto'),total_joinable_seats desc
## [/codeblock]

const ASCENDING := "asc"
const DESCENDING := "desc"

var expression: String


func _init(compiled := "") -> void:
	expression = compiled


func _to_string() -> String:
	return expression


static func asc(field: String) -> EdgegapServerBrowserSort:
	return EdgegapServerBrowserSort.new("%s %s" % [field, ASCENDING])


static func desc(field: String) -> EdgegapServerBrowserSort:
	return EdgegapServerBrowserSort.new("%s %s" % [field, DESCENDING])


## Sorts instances whose [param field] equals the first value first, then the second, and so on.
static func rank(field: String, values: Array) -> EdgegapServerBrowserSort:
	if values.is_empty():
		push_error("Edgegap SDK RankSort | Values cannot be empty.")
		return null
	var quoted := values.map(func(v: Variant) -> String: return EdgegapServerBrowserFilter.quote(str(v)))
	return EdgegapServerBrowserSort.new("rank(%s, %s)" % [field, ",".join(quoted)])


## Joins [param sorts] into the sort order value.
static func compile(sorts: Array) -> String:
	if sorts.is_empty():
		push_error("Edgegap SDK SortCompiler | Sorts cannot be empty.")
		return ""
	if sorts.any(func(s: Variant) -> bool: return not s is EdgegapServerBrowserSort):
		push_error("Edgegap SDK SortCompiler | Every sort must be an EdgegapServerBrowserSort.")
		return ""
	return ",".join(sorts.map(func(s: EdgegapServerBrowserSort) -> String: return s.expression))
