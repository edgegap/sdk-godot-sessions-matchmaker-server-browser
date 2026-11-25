class_name EdgegapCancelToken
extends RefCounted
## Cancels a unit of work, and every token derived from it with [method child].
##
## Agents start a new token for each matchmaking session, polling loop and request, so
## cancelling one stops its timers and requests in flight without touching the others.

## Emitted once, when the token is cancelled.
signal cancelled

var _cancelled := false
var _children: Array[EdgegapCancelToken] = []
var _parent: WeakRef = null


## Returns a token that is already cancelled.
static func ended() -> EdgegapCancelToken:
	var token := EdgegapCancelToken.new()
	token.cancel()
	return token


## Returns a token cancelled as soon as any of [param tokens] is. Null entries are ignored.
static func any(tokens: Array) -> EdgegapCancelToken:
	var combined := EdgegapCancelToken.new()
	for token: EdgegapCancelToken in tokens:
		if token == null:
			continue
		if token.is_cancelled():
			combined.cancel()
			return combined
		token.cancelled.connect(combined.cancel)
	return combined


func is_cancelled() -> bool:
	return _cancelled


## Cancels this token and its children. Calling it again does nothing.
func cancel() -> void:
	if _cancelled:
		return
	_cancelled = true
	var children := _children
	_children = []
	for token in children:
		token.cancel()
	var parent: EdgegapCancelToken = _parent.get_ref() if _parent != null else null
	if parent != null:
		parent._children.erase(self)
	_parent = null
	cancelled.emit()


## Returns a token cancelled with this one, which can also be cancelled on its own.
func child() -> EdgegapCancelToken:
	var token := EdgegapCancelToken.new()
	if _cancelled:
		token.cancel()
		return token
	token._parent = weakref(self)
	_children.append(token)
	return token
