class_name EdgegapTimers
extends RefCounted
## Cancellable delays and jitter.
##
## Delays run on [Timer] nodes added under a host node, never on [SceneTreeTimer], so freeing
## the host (usually an agent) frees its pending timers instead of resuming code on a freed object.


## Returns [param seconds] multiplied by a random factor between [param min_factor] and
## [param max_factor]. The default ±20% spreads out clients that start at the same time.
static func jitter(seconds: float, min_factor := 0.8, max_factor := 1.2) -> float:
	return seconds * randf_range(min_factor, max_factor)


## Waits [param seconds] on [param host]. Returns [code]true[/code] when the time elapsed, or
## [code]false[/code] when [param cancel] was cancelled first or [param host] left the tree.
static func wait(host: Node, seconds: float, cancel: EdgegapCancelToken) -> bool:
	if cancel.is_cancelled() or not is_instance_valid(host) or not host.is_inside_tree():
		return false

	var latch := EdgegapLatch.new()
	var timer := Timer.new()
	timer.one_shot = true
	timer.wait_time = maxf(seconds, 0.001)
	timer.timeout.connect(latch.resolve.bind(true))
	timer.tree_exiting.connect(latch.resolve.bind(false))
	var on_cancel := latch.resolve.bind(false)
	cancel.cancelled.connect(on_cancel)
	host.add_child(timer, false, Node.INTERNAL_MODE_BACK)
	timer.start()

	var elapsed: bool = await latch.wait()
	if cancel.cancelled.is_connected(on_cancel):
		cancel.cancelled.disconnect(on_cancel)
	if is_instance_valid(timer):
		timer.queue_free()
	return elapsed
