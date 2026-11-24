class_name EdgegapServerBrowserFilter
extends RefCounted
## Builds the OData [code]$filter[/code] of a Server Browser instance list.
##
## Strings are quoted with single quotes doubled, booleans and numbers written as literals.
## [codeblock]
## const F := preload("res://addons/edgegap_sdk/server_browser/filter.gd")  # EdgegapServerBrowserFilter
## var filter := F.compile([
##     F.where("metadata.mode", F.EQ, "ffa"),
##     F.where("total_joinable_seats", F.GE, 2),
##     F.any_of([F.is_in("metadata.location.city", ["Montreal", "Toronto"]), F.where("metadata.is_ranked", F.EQ, false)]),
## ])
## # metadata.mode eq 'ffa' and total_joinable_seats ge 2 and (metadata.location.city in ('Montreal','Toronto') or metadata.is_ranked eq false)
## agent.list_instances(filter)
## [/codeblock]

const EQ := "eq"
const NE := "ne"
const LT := "lt"
const LE := "le"
const GT := "gt"
const GE := "ge"
## Strings only.
const CONTAINS := "contains"

const _COMPARISONS := [EQ, NE, LT, LE, GT, GE]

## The compiled expression.
var expression: String


func _init(compiled := "") -> void:
	expression = compiled


func _to_string() -> String:
	return expression


## [code]<field> <operator> <value>[/code]. [param value] is a String, bool, int or float.
## Booleans only support [constant EQ] and [constant NE], and [constant CONTAINS] only Strings.
static func where(field: String, operator: String, value: Variant) -> EdgegapServerBrowserFilter:
	var allowed := _COMPARISONS
	var literal: String
	match typeof(value):
		TYPE_STRING, TYPE_STRING_NAME:
			allowed = _COMPARISONS + [CONTAINS]
			literal = quote(str(value))
		TYPE_BOOL:
			allowed = [EQ, NE]
			literal = "true" if value else "false"
		TYPE_INT:
			literal = str(value)
		TYPE_FLOAT:
			literal = String.num(value)
		_:
			push_error("Edgegap SDK Filter | Unsupported value type %s for '%s'." % [type_string(typeof(value)), field])
			return null
	if not operator in allowed:
		push_error("Edgegap SDK Filter | Operator '%s' isn't supported for %s values of '%s'." % [operator, type_string(typeof(value)), field])
		return null
	return EdgegapServerBrowserFilter.new("%s %s %s" % [field, operator, literal])


## [code]<field> in ('a','b')[/code]
static func is_in(field: String, values: Array) -> EdgegapServerBrowserFilter:
	if values.is_empty():
		push_error("Edgegap SDK Filter | Values of '%s' cannot be empty." % field)
		return null
	return EdgegapServerBrowserFilter.new("%s in (%s)" % [field, ",".join(values.map(func(v: Variant) -> String: return quote(str(v))))])


## Matches when any filter matches: [code](a or b)[/code].
static func any_of(filters: Array) -> EdgegapServerBrowserFilter:
	return _group(filters, " or ", "AnyOf")


## Matches when every filter matches: [code](a and b)[/code], for grouping inside [method any_of].
static func all_of(filters: Array) -> EdgegapServerBrowserFilter:
	return _group(filters, " and ", "AllOf")


## Joins [param filters] with [code]and[/code] into the [code]$filter[/code] value.
static func compile(filters: Array) -> String:
	if not _valid(filters, "FilterCompiler"):
		return ""
	return " and ".join(filters.map(func(f: EdgegapServerBrowserFilter) -> String: return f.expression))


## Quotes a string value, escaping single quotes OData-style ([code]''[/code]).
static func quote(value: String) -> String:
	return "'%s'" % value.replace("'", "''")


static func _group(filters: Array, separator: String, name: String) -> EdgegapServerBrowserFilter:
	if not _valid(filters, name):
		return null
	return EdgegapServerBrowserFilter.new("(%s)" % separator.join(filters.map(func(f: EdgegapServerBrowserFilter) -> String: return f.expression)))


static func _valid(filters: Array, name: String) -> bool:
	if filters.is_empty():
		push_error("Edgegap SDK %s | Filters cannot be empty." % name)
		return false
	if filters.any(func(f: Variant) -> bool: return not f is EdgegapServerBrowserFilter):
		push_error("Edgegap SDK %s | Every filter must be an EdgegapServerBrowserFilter." % name)
		return false
	return true
