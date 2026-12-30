extends SceneTree
## The tests of Co-op 04: godot --headless --path . -s res://tests/run_tests.gd
##
## Every test starts its peers in this one process. Each peer is the main scene of a step in a SubViewport of its own (its own World3D)
## with a SceneMultiplayer of its own (SceneTree.set_multiplayer on the peer's path), and the peers talk over ENet on localhost, as separate
## windows do; a client with the box "Bad connection" ticked talks through its own lag (lag.gd). The keys are one Input for the whole process, so
## every player whose game reads them walks at once.
##
## The tests that measure run at 60 frames a second of the wall clock (Engine.max_fps), one physics tick a frame as in a game, and log every
## number the video says as a MEASURED line (series rule 36). Waits are in seconds of the wall clock: ENet and the lag run on it.

const STEPS := ["step_00_start", "step_01_a_bad_connection_on_purpose", "step_02_the_others_from_the_past", "step_03_the_host_moves_every_body",
	"step_04_your_own_walk_at_once"]
const STEP_0 := "step_00_start"
const STEP_1 := "step_01_a_bad_connection_on_purpose"
const STEP_2 := "step_02_the_others_from_the_past"
const STEP_3 := "step_03_the_host_moves_every_body"
const STEP_4 := "step_04_your_own_walk_at_once"
const WAIT_SECONDS := 8.0 ## How long a test waits for the network before it fails.
const TICK := 1.0 / 60.0
const Lag := preload("res://steps/step_04_your_own_walk_at_once/lag.gd")

var failures := 0
var _peers: Array[Dictionary] = [] ## {viewport, main, path}
var _log := ErrorLog.new() ## Every error and warning the engine prints while a test runs.


## The engine's errors and warnings, kept in a list: a test that passes while the engine prints an error did not pass.
class ErrorLog extends Logger:
	var _mutex := Mutex.new()
	var _lines: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		_mutex.lock()
		_lines.append("%s: %s (%s, %s:%d)" % ["warning" if error_type == ERROR_TYPE_WARNING else "error", rationale if not rationale.is_empty() else code, function, file.get_file(), line])
		_mutex.unlock()

	## The lines since the last call.
	func taken() -> Array[String]:
		_mutex.lock()
		var out := _lines.duplicate()
		_lines.clear()
		_mutex.unlock()
		return out


## Moves one body along a straight line, one step per physics tick, before the body's own code runs (a lower physics priority runs first).
## In steps 1 and 2 that body's game is its authority, so what the connection carries is exactly this walk: a known position for every tick.
class Mover extends Node:
	var target: Node3D
	var from := Vector3.ZERO
	var velocity := Vector3.ZERO
	var start_tick := 0
	var running := false

	func _init() -> void:
		process_physics_priority = -100

	func begin(body: Node3D, start: Vector3, speed: Vector3) -> void:
		target = body
		from = start
		velocity = speed
		start_tick = Engine.get_physics_frames()
		running = true

	func at(tick: float) -> Vector3:
		return from + velocity * (tick - start_tick) / 60.0

	func _physics_process(_delta: float) -> void:
		if running and is_instance_valid(target):
			target.global_position = at(Engine.get_physics_frames())


func _initialize() -> void:
	OS.add_logger(_log)
	_run.call_deferred()


func _run() -> void:
	var tests: Array[Callable] = [
		test_every_step_loads,
		test_step_0_the_figure_of_version_1_2,
		test_the_lag_holds_every_packet_and_loses_some,
		test_step_1_a_client_on_the_bad_connection_joins_and_plays,
		test_step_1_the_others_stutter_on_the_bad_connection,
		test_step_2_the_others_move_smoothly_from_the_past,
		test_step_3_only_the_player_steers_its_body,
		test_step_3_your_own_walk_waits_for_the_connection,
		test_step_4_your_own_walk_starts_at_once,
		test_step_4_through_a_door_on_the_bad_connection,
		test_one_tick_sent_twice_after_a_gap,
	]
	for test: Callable in tests:
		await test.call()
		engine_is_quiet(String(test.get_method()))
	print("TESTS %s: %d failures" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## Called at the end of a test: the engine printed no error and no warning while it ran.
func engine_is_quiet(test: String) -> void:
	var lines := _log.taken()
	check(lines.is_empty(), "%s: the engine printed no error and no warning%s" % [test, "" if lines.is_empty() else " (%d: %s)" % [lines.size(), lines[0]]])


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


# ---------------------------------------------------------------- peers in one process

func start_peers(step: String, count: int) -> Array[Dictionary]:
	var scene: PackedScene = load("res://steps/%s/main.tscn" % step)
	for i: int in count:
		var viewport := SubViewport.new()
		viewport.name = "Peer%d" % (i + 1)
		viewport.own_world_3d = true
		viewport.size = Vector2i(320, 180)
		root.add_child(viewport)
		var main := scene.instantiate()
		var path := NodePath("%s/%s" % [viewport.get_path(), main.name])
		set_multiplayer(SceneMultiplayer.new(), path)
		viewport.add_child(main)
		_peers.append({viewport = viewport, main = main, path = path})
	await process_frame
	return _peers.duplicate()


## Leaves the network and frees the scene of every peer in the same frame, clients first, so no body runs a tick without its peer.
func stop_peers() -> void:
	_peers.reverse()
	for peer: Dictionary in _peers:
		var main: Node = peer.main
		main.multiplayer.multiplayer_peer = null
		(peer.viewport as Node).free()
		set_multiplayer(null, peer.path)
	_peers.clear()
	for action: String in ["move_forward", "move_back", "move_left", "move_right"]:
		Input.action_release(action)
	await process_frame


## A closed window: the game's peer goes and its scene is freed in the same frame, as the end of a process does.
func close_window(peer: Dictionary) -> void:
	(peer.main as Node).multiplayer.multiplayer_peer = null
	(peer.viewport as Node).free()
	set_multiplayer(null, peer.path)
	_peers.erase(peer)
	await process_frame


func wait_for(done: Callable, seconds := WAIT_SECONDS) -> bool:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < seconds * 1000.0:
		if done.call():
			return true
		await process_frame
	return bool(done.call())


## Waits the given seconds of the wall clock, frame by frame.
func pause(seconds: float) -> void:
	await wait_for(func() -> bool: return false, seconds)


func frames(count: int) -> void:
	for i: int in count:
		await physics_frame


func main_of(peer: Dictionary) -> Node:
	return peer.main as Node


func lobby_of(peer: Dictionary) -> Dictionary:
	return main_of(peer).get("lobby") as Dictionary


func names_of(peer: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for entry: Dictionary in lobby_of(peer).values():
		out.append(String(entry.name))
	return out


func status_of(peer: Dictionary) -> String:
	return (main_of(peer).get("status") as Label).text


func set_name_of(peer: Dictionary, text: String) -> void:
	(main_of(peer).get("player_name") as LineEdit).text = text


func body(peer: Dictionary, id: int) -> CharacterBody3D:
	return main_of(peer).get_node_or_null("Players/%d" % id) as CharacterBody3D


func bodies(peer: Dictionary) -> Array[String]:
	var names: Array[String] = []
	for child: Node in main_of(peer).get_node("Players").get_children():
		if not child.is_queued_for_deletion():
			names.append(String(child.name))
	names.sort()
	return names


func peer_id(peer: Dictionary) -> int:
	return main_of(peer).multiplayer.get_unique_id()


func press(peer: Dictionary, button_path: String) -> void:
	((main_of(peer).get_node(button_path)) as Button).pressed.emit()


## The host takes the first peer, the others join one after the other, each with the name given, as people press the buttons; the peers listed in
## `bad` tick the box "Bad connection" first. Waits until every peer in the lobby holds the same list.
func fill_lobby(peers: Array[Dictionary], names: Array[String], bad: Array[int] = []) -> bool:
	set_name_of(peers[0], names[0])
	main_of(peers[0]).call("host")
	for i: int in range(1, names.size()):
		set_name_of(peers[i], names[i])
		var box := main_of(peers[i]).get_node_or_null("UI/Menu/Box/BadConnection") as CheckBox
		if box != null:
			box.button_pressed = i in bad
		main_of(peers[i]).call("join")
		if not await wait_for(func() -> bool: return lobby_of(peers[0]).size() == i + 1):
			return false
	return await wait_for(func() -> bool:
		for i: int in names.size():
			if lobby_of(peers[i]).size() != names.size():
				return false
		return true)


## Lobby, every flag up, Start: waits until every game holds a body for every player.
func start_the_run(peers: Array[Dictionary], names: Array[String], bad: Array[int] = []) -> bool:
	if not await fill_lobby(peers, names, bad):
		return false
	for i: int in range(1, names.size()):
		press(peers[i], "UI/Lobby/Box/Ready")
	var start := main_of(peers[0]).get("start_button") as Button
	if not await wait_for(func() -> bool: return not start.disabled):
		return false
	press(peers[0], "UI/Lobby/Box/Start")
	return await wait_for(func() -> bool:
		for i: int in names.size():
			if bodies(peers[i]).size() != names.size():
				return false
		return true)



# ---------------------------------------------------------------- the facility

func facility_of(peer: Dictionary) -> Node3D:
	return main_of(peer).get("facility") as Node3D


func layout_of(peer: Dictionary) -> RefCounted:
	return facility_of(peer).get("layout") as RefCounted


func doors_of(peer: Dictionary) -> Array:
	return facility_of(peer).get("doors") as Array


func door_state(peer: Dictionary, index: int) -> int:
	return int((doors_of(peer)[index] as Node).get("opened_from"))


func hinge_angle(peer: Dictionary, index: int) -> float:
	return ((doors_of(peer)[index] as Node).get_node("Hinge") as Node3D).rotation.y


## True when every peer shows door `index` in this state.
func all_doors_are(peers: Array[Dictionary], index: int, state: int) -> bool:
	for peer: Dictionary in peers:
		if door_state(peer, index) != state:
			return false
	return true


## True when every peer's hinge of door `index` has swung to the angle (the door's own swing is 0.5 s).
func all_hinges_are(peers: Array[Dictionary], index: int, angle: float) -> bool:
	for peer: Dictionary in peers:
		if absf(hinge_angle(peer, index) - angle) > 0.03:
			return false
	return true


## The first door that has the start room (cell 0, 0) on one of its two sides.
func door_of_the_start_room(peer: Dictionary) -> int:
	var connections: Array = layout_of(peer).get("doors")
	for index: int in connections.size():
		if connections[index][0] == Vector2i.ZERO or connections[index][1] == Vector2i.ZERO:
			return index
	return -1


## A point on the floor `distance` metres in front of the door, on its +Z side (side 1) or on its -Z side (side -1).
func in_front_of(peer: Dictionary, index: int, side: int, distance: float) -> Vector3:
	var door := doors_of(peer)[index] as Node3D
	return door.global_position + door.global_basis.z * side * distance


## The player's own body is put there, as if the player had walked to the spot.
func put(peer: Dictionary, position: Vector3) -> void:
	var own := body(peer, peer_id(peer))
	own.global_position = position
	own.velocity = Vector3.ZERO



## The body of player `id` as the game of `peer` draws it.
func drawn(peer: Dictionary, id: int) -> Vector3:
	return body(peer, id).global_position


## Every body is put at the spot in every game, facing `yaw`: on the host, which moves it from step 3 on, and in every copy.
func place(peers: Array[Dictionary], id: int, spot: Vector3, yaw: float) -> void:
	for peer: Dictionary in peers:
		var each := body(peer, id)
		each.global_position = spot
		each.rotation.y = yaw
		each.velocity = Vector3.ZERO
		if each.get("snapshots") != null:
			(each.get("snapshots") as Array).clear()


func ms(ticks: float) -> float:
	return ticks * 1000.0 / 60.0


func mean(values: Array[float]) -> float:
	var total := 0.0
	for v: float in values:
		total += v
	return total / maxf(1.0, values.size())


func biggest(values: Array[float]) -> float:
	var most := -INF
	for v: float in values:
		most = maxf(most, v)
	return most


# ---------------------------------------------------------------- the tests

func test_every_step_loads() -> void:
	print("every step's main scene runs")
	for step: String in STEPS:
		var peers := await start_peers(step, 1)
		await frames(10)
		check(is_instance_valid(peers[0].main), "%s: main.tscn runs" % step)
		await stop_peers()


func test_step_0_the_figure_of_version_1_2() -> void:
	print("step 0: the figure of version 1.2 stands as tall as the one of Co-op 03, and walks with the pack's own walk")
	var peers := await start_peers(STEP_0, 1)
	seed(7)
	var typed: Array[String] = ["Mia"]
	check(await start_the_run(peers, typed), "the host is in the run alone")
	var player := body(peers[0], 1)
	var mesh := player.get_node("Body/Root/Skeleton3D/characterMedium") as MeshInstance3D
	var box := mesh.global_transform * mesh.get_aabb()
	var height := box.size.y
	print("MEASURED the figure of 1.2 stands %.2f m tall" % height)
	check(absf(height - 1.81) < 0.03, "the figure is 1.81 m tall, as in Co-op 03 (%.2f m)" % height)
	var skeleton := player.get_node("Body/Root/Skeleton3D") as Skeleton3D
	var toes := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("LeftToes")).origin
	var foot := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("LeftFoot")).origin
	var toes_point := Vector3(toes.x - foot.x, 0.0, toes.z - foot.z).normalized()
	var facing := toes_point.dot(-player.global_basis.z)
	print("MEASURED the toes of the standing figure point along the player's forward by %.2f (1 is straight ahead)" % facing)
	check(facing > 0.7, "the figure looks where the player looks: its toes point forward (%.2f)" % facing)
	var animations := player.get_node("Body/AnimationPlayer") as AnimationPlayer
	for name: String in ["idle/Idle", "walk/Walk", "run/Run"]:
		var animation := animations.get_animation(name)
		check(animation != null and animation.loop_mode == Animation.LOOP_LINEAR, "%s is there and loops" % name)
	await stop_peers()


func test_the_lag_holds_every_packet_and_loses_some() -> void:
	print("the lag: every packet waits, some never arrive, none overtakes another")
	Engine.max_fps = 60
	var host := PacketPeerUDP.new()
	host.bind(0, "127.0.0.1")
	var lag := Lag.new()
	root.add_child(lag)
	var port := lag.open("127.0.0.1", host.get_local_port())
	var client := PacketPeerUDP.new()
	client.bind(0, "127.0.0.1")
	client.set_dest_address("127.0.0.1", port)
	var sent := 0
	var one_way: Array[float] = []
	var round_trip: Array[float] = []
	var order_kept := true
	var last_there := -1
	var last_back := -1
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 9000:
		if Time.get_ticks_msec() - started < 7000:
			for i: int in 3:
				var bytes := PackedByteArray()
				bytes.resize(12)
				bytes.encode_u32(0, sent)
				bytes.encode_s64(4, Time.get_ticks_usec())
				client.put_packet(bytes)
				sent += 1
		await process_frame
		while host.get_available_packet_count() > 0:
			var bytes := host.get_packet()
			var index := bytes.decode_u32(0)
			one_way.append((Time.get_ticks_usec() - bytes.decode_s64(4)) / 1000.0)
			order_kept = order_kept and index > last_there
			last_there = index
			host.set_dest_address(host.get_packet_ip(), host.get_packet_port())
			host.put_packet(bytes)
		while client.get_available_packet_count() > 0:
			var bytes := client.get_packet()
			var index := bytes.decode_u32(0)
			round_trip.append((Time.get_ticks_usec() - bytes.decode_s64(4)) / 1000.0)
			order_kept = order_kept and index > last_back
			last_back = index
	var lost_there := 1.0 - one_way.size() / float(sent)
	var lost_both := 1.0 - round_trip.size() / float(sent)
	one_way.sort()
	round_trip.sort()
	print("MEASURED the lag at delay %.2f s, jitter %.2f s, loss %.2f: %d packets sent, one way %.1f %% lost, there and back %.1f %% lost" % [lag.delay, lag.jitter, lag.loss, sent, lost_there * 100.0, lost_both * 100.0])
	print("MEASURED one way: fastest %.0f ms, middle %.0f ms, slowest %.0f ms; there and back: fastest %.0f ms, middle %.0f ms, slowest %.0f ms" % [
		one_way[0], one_way[int(one_way.size() * 0.5)], one_way[-1], round_trip[0], round_trip[int(round_trip.size() * 0.5)], round_trip[-1]])
	check(absf(lost_there - 0.05) < 0.02, "about one packet in 20 is lost on the way (%.1f %%)" % (lost_there * 100.0))
	check(one_way[0] >= 150.0, "no packet arrives before its 150 ms (fastest %.0f ms)" % one_way[0])
	check(order_kept, "no packet overtakes the one before it")
	lag.queue_free()
	host.close()
	client.close()
	Engine.max_fps = 0
	await process_frame


func test_step_1_a_client_on_the_bad_connection_joins_and_plays() -> void:
	print("step 1: a client with the box ticked joins through its lag; the lobby and the start still arrive, as ENet sends them again")
	Engine.max_fps = 60
	var peers := await start_peers(STEP_1, 2)
	seed(7)
	var typed: Array[String] = ["Mia", "Jonas"]
	var started := Time.get_ticks_msec()
	check(await start_the_run(peers, typed, [1]), "Jonas joins on the bad connection, and the run starts in both games")
	print("MEASURED from Host to both bodies in both games on the bad connection: %.1f s" % ((Time.get_ticks_msec() - started) / 1000.0))
	check(status_of(peers[1]).contains("bad connection"), "Jonas's status line says bad connection (%s)" % status_of(peers[1]))
	check(not status_of(peers[0]).contains("bad connection"), "the host's does not")
	await pause(3.0)
	var enet := main_of(peers[1]).multiplayer.multiplayer_peer as ENetMultiplayerPeer
	var ping := enet.get_peer(1).get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)
	print("MEASURED ENet's round trip time of Jonas on the bad connection: %d ms" % ping)
	check(ping >= 300, "the round trip is at least twice 150 ms (%d ms)" % ping)
	await stop_peers()
	Engine.max_fps = 0


## The host's body walks a straight line at 2 m/s, a known position every tick. Jonas sees it over a good connection, Lea over the bad one.
## Returns, for Jonas and for Lea, the ticks in which the drawn body did not move, the longest step of one tick as a share of a normal one,
## and how far in the past the drawn body is.
func watch_the_host_walk(step: String) -> Dictionary:
	Engine.max_fps = 60
	var peers := await start_peers(step, 3)
	seed(7)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await start_the_run(peers, typed, [2]), "%s: Mia hosts, Jonas joins, Lea joins on the bad connection" % step)
	await pause(1.0)
	var mover := Mover.new()
	root.add_child(mover)
	var host_body := body(peers[0], 1)
	var speed := 2.0
	mover.begin(host_body, Vector3(-2.8, host_body.global_position.y, 0.0), Vector3(speed, 0.0, 0.0))
	var normal := speed / 60.0
	var out := {}
	var last := {}
	for name: String in ["Jonas", "Lea"]:
		out[name] = { "still": 0, "ticks": 0, "steps": [] as Array[float], "behind": [] as Array[float] }
	var ticks := 0
	while ticks < 170:
		await physics_frame
		ticks += 1
		for i: int in [1, 2]:
			var name: String = typed[i]
			var x := drawn(peers[i], 1).x
			if ticks > 50 and last.has(name):
				var moved: float = x - float(last[name])
				out[name].ticks += 1
				if moved < normal * 0.1:
					out[name].still += 1
				(out[name].steps as Array[float]).append(moved / normal)
				var tick_of_x := mover.start_tick + (x - mover.from.x) / speed * 60.0
				(out[name].behind as Array[float]).append(ms(Engine.get_physics_frames() - 1 - tick_of_x))
			last[name] = x
	mover.running = false
	mover.queue_free()
	await stop_peers()
	Engine.max_fps = 0
	return out


func report(step: String, result: Dictionary) -> void:
	for name: String in ["Jonas", "Lea"]:
		var r: Dictionary = result[name]
		print("MEASURED %s, %s %s: the host walks at 2 m/s; the drawn body stood still in %d of %d ticks (%.0f %%), the longest step of one tick was %.1f normal steps, it is drawn %.0f ms in the past on average (at most %.0f ms)" % [
			step, name, "over the good connection" if name == "Jonas" else "over the bad connection", r.still, r.ticks, 100.0 * r.still / maxf(1.0, r.ticks),
			biggest(r.steps), mean(r.behind), biggest(r.behind)])


func test_step_1_the_others_stutter_on_the_bad_connection() -> void:
	print("step 1: over the bad connection the other players jump and stand")
	var result := await watch_the_host_walk(STEP_1)
	report("step 1", result)
	var lea: Dictionary = result.Lea
	check(lea.still / float(lea.ticks) > 0.1, "on the bad connection the body stands still in more than one tick in ten")
	check(biggest(lea.steps) >= 2.0, "and makes steps of two ticks and more")


func test_step_2_the_others_move_smoothly_from_the_past() -> void:
	print("step 2: drawn from the past, the other players move evenly on the bad connection too")
	var result := await watch_the_host_walk(STEP_2)
	report("step 2", result)
	var lea: Dictionary = result.Lea
	check(lea.still / float(lea.ticks) < 0.02, "on the bad connection the body stands still in fewer than one tick in 50")
	check(biggest(lea.steps) < 1.6, "and no step is longer than 1.6 normal steps")


func test_step_3_only_the_player_steers_its_body() -> void:
	print("step 3: the host moves every body, and only the body's own player can steer it")
	var peers := await start_peers(STEP_3, 3)
	seed(7)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await start_the_run(peers, typed), "three players are in the run")
	await pause(0.5)
	var jonas := peer_id(peers[1])
	var lea := peer_id(peers[2])
	check(body(peers[1], jonas).is_multiplayer_authority() == false, "Jonas's game is not the authority of Jonas's body")
	var before := drawn(peers[0], jonas)
	for i: int in 30:
		body(peers[2], jonas).rpc_id(1, "send_input", Vector2(0.0, -1.0), 0.0)
		await physics_frame
	await pause(0.3)
	check(drawn(peers[0], jonas).distance_to(before) < 0.01, "Lea sends inputs for Jonas's body: the host does not move it")
	var lea_before := drawn(peers[0], lea)
	Input.action_press("move_forward")
	await pause(0.4)
	Input.action_release("move_forward")
	await pause(0.3)
	check(drawn(peers[0], lea).distance_to(lea_before) > 0.5, "Lea's own keys move Lea's body on the host")
	await stop_peers()


## Everybody presses forward in the same tick. For each game: how many ticks until its own body moved in its own window,
## and in the windows of the others. With prediction (step 4) the biggest correction of Lea's own body is logged too.
func press_and_watch(step: String) -> Dictionary:
	Engine.max_fps = 60
	var peers := await start_peers(step, 3)
	seed(7)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await start_the_run(peers, typed, [2]), "%s: Mia hosts, Jonas joins, Lea joins on the bad connection" % step)
	var ids: Array[int] = [1, peer_id(peers[1]), peer_id(peers[2])]
	# Three lanes side by side, all facing -Z: nobody walks into anybody, so the host and every game see the same free floor.
	for j: int in 3:
		place(peers, ids[j], Vector3(-2.0 + 2.0 * j, 0.0, 2.0), 0.0)
	await pause(1.5)
	var starts := {}
	for i: int in 3:
		for j: int in 3:
			starts["%d/%d" % [i, j]] = drawn(peers[i], ids[j])
	var first := {}
	var corrections: Array[float] = []
	var pressed := Engine.get_physics_frames()
	Input.action_press("move_forward", 0.6)
	for t: int in 60:
		await physics_frame
		for i: int in 3:
			for j: int in 3:
				var key := "%d/%d" % [i, j]
				if not first.has(key) and drawn(peers[i], ids[j]).distance_to(starts[key]) > 0.02:
					first[key] = Engine.get_physics_frames() - 1 - pressed
		var own := body(peers[2], ids[2])
		if own.get("correction") != null:
			corrections.append(float(own.get("correction")))
	Input.action_release("move_forward")
	await pause(0.5)
	await stop_peers()
	Engine.max_fps = 0
	var out := {}
	for i: int in 3:
		for j: int in 3:
			out["%s sees %s" % [typed[i], typed[j]]] = ms(first.get("%d/%d" % [i, j], 999))
	out["correction"] = biggest(corrections) if not corrections.is_empty() else 0.0
	return out


func test_step_3_your_own_walk_waits_for_the_connection() -> void:
	print("step 3: your own walk waits for the host's answer")
	var r := await press_and_watch(STEP_3)
	print("MEASURED step 3, all press forward in one tick; each game sees its own body move after: Mia (host) %.0f ms, Jonas (good connection) %.0f ms, Lea (bad connection) %.0f ms" % [r["Mia sees Mia"], r["Jonas sees Jonas"], r["Lea sees Lea"]])
	print("MEASURED step 3, Lea's walk in the host's window after %.0f ms, in Jonas's after %.0f ms" % [r["Mia sees Lea"], r["Jonas sees Lea"]])
	check(r["Lea sees Lea"] >= 300.0, "on the bad connection your own body waits at least 300 ms (%.0f ms)" % r["Lea sees Lea"])
	check(r["Mia sees Mia"] <= 34.0, "the host's own body moves at once (%.0f ms)" % r["Mia sees Mia"])


func test_step_4_your_own_walk_starts_at_once() -> void:
	print("step 4: predicted, your own walk starts at once on the bad connection too")
	var r := await press_and_watch(STEP_4)
	print("MEASURED step 4, all press forward in one tick; each game sees its own body move after: Mia (host) %.0f ms, Jonas (good connection) %.0f ms, Lea (bad connection) %.0f ms" % [r["Mia sees Mia"], r["Jonas sees Jonas"], r["Lea sees Lea"]])
	print("MEASURED step 4, Lea's walk in the host's window after %.0f ms, in Jonas's after %.0f ms; the biggest correction of Lea's own body in one second of walking: %.3f m" % [r["Mia sees Lea"], r["Jonas sees Lea"], r.correction])
	check(r["Lea sees Lea"] <= 34.0, "on the bad connection your own body moves at once (%.0f ms)" % r["Lea sees Lea"])
	check(r.correction < 0.05, "the host's answer moves it by less than 5 cm (%.3f m)" % r.correction)


func test_step_4_through_a_door_on_the_bad_connection() -> void:
	var blocked := await walk_through_a_door(1.0, false)
	check(blocked, "without the door's own prediction (its trigger off in Lea's game, as in step 3) Lea at full speed walks into the closed door")
	for strength: float in [1.0, 0.6, 0.45]:
		await walk_through_a_door(strength, true)


## A fast host draws two frames in one physics tick and sends that tick twice. After a gap these two can be the only snapshots left, and the
## moment drawn can be exactly their tick: the other player's place is still a number.
func test_one_tick_sent_twice_after_a_gap() -> void:
	print("steps 2 to 4: one tick sent twice after a gap, drawn at exactly that tick: the other player's place stays a number")
	for step: String in [STEP_2, STEP_3, STEP_4]:
		var peers := await start_peers(step, 2)
		seed(7)
		var typed: Array[String] = ["Mia", "Jonas"]
		check(await start_the_run(peers, typed), "%s: Mia hosts, Jonas joins" % step)
		var remote := body(peers[1], 1)
		check(await wait_for(func() -> bool: return not (remote.get("snapshot") as Array).is_empty()), "%s: a snapshot of Mia's body reached Jonas" % step)
		# No await from here to the checks: no packet and no tick comes in between.
		var shot := (remote.get("snapshot") as Array).duplicate()
		(remote.get("snapshots") as Array).clear() # the gap: every older snapshot is gone
		remote.set("snapshot", shot)
		remote.call("_on_synchronized")
		remote.call("_on_synchronized") # the same tick again
		# show_the_past draws the tick `now - behind - DELAY`: with this `behind` it is the tick of the two snapshots.
		remote.set("behind", Engine.get_physics_frames() - float(remote.get("DELAY")) * Engine.physics_ticks_per_second - shot[0])
		remote.call("show_the_past")
		check(remote.position.is_finite(), "%s: the place of Mia's body in Jonas's game is a number (%s)" % [step, remote.position])
		check(is_finite(remote.rotation.y) and is_finite((remote.get_node("Body") as Node3D).rotation.y), "%s: and so are its turns" % step)
		await stop_peers()


## Lea walks from 4.5 m in front of the door through it. With `predict_door` false her game's doors wait for the host, as in step 3: the
## triggers of her game are off. Returns true when her own body was stopped on the way.
func walk_through_a_door(strength: float, predict_door: bool) -> bool:
	print("step 4: Lea walks through a door on the bad connection, stick at %.2f, %s" % [strength, "the door predicted" if predict_door else "the door waits for the host"])
	Engine.max_fps = 60
	var peers := await start_peers(STEP_4, 2)
	seed(7)
	var typed: Array[String] = ["Mia", "Lea"]
	check(await start_the_run(peers, typed, [1]), "Mia hosts, Lea joins on the bad connection")
	await pause(1.0)
	var lea := peer_id(peers[1])
	var door := door_of_the_start_room(peers[0])
	var door_node := doors_of(peers[0])[door] as Node3D
	place(peers, lea, in_front_of(peers[0], door, 1, 4.5), door_node.global_rotation.y)
	place(peers, 1, Vector3(-3.0, 0.0, -3.0) if door_node.global_position.x > 0.0 else Vector3(3.0, 0.0, 3.0), 0.0)
	if not predict_door:
		for each: Node in doors_of(peers[1]):
			(each.get_node("Trigger") as Area3D).monitoring = false
	await pause(1.0)
	var own := body(peers[1], lea)
	var door_on_lea := doors_of(peers[1])[door] as Node3D
	var entered := -1
	var opening := -1
	var corrections: Array[float] = []
	var slowest := 99.0
	var passed := false
	var started := Time.get_ticks_msec()
	Input.action_press("move_forward", strength)
	while Time.get_ticks_msec() - started < 5000:
		await physics_frame
		corrections.append(float(own.get("correction")))
		var local := door_on_lea.to_local(own.global_position)
		if entered < 0 and (door_on_lea.get_node("Trigger") as Area3D).overlaps_body(own):
			entered = Engine.get_physics_frames()
		if entered < 0 and not predict_door and local.z < in_trigger_depth(door_on_lea):
			entered = Engine.get_physics_frames()
		if opening < 0 and absf(hinge_angle(peers[1], door)) > 0.01:
			opening = Engine.get_physics_frames()
		if local.z < 3.5 and local.z > -1.0:
			slowest = minf(slowest, Vector2(own.velocity.x, own.velocity.z).length())
		if local.z < -1.5:
			passed = true
			break
	Input.action_release("move_forward")
	var speed := 5.0 * (strength - 0.2) / 0.8
	print("MEASURED step 4, %s, Lea at %.1f m/s through a door on the bad connection: the door starts to open in her window %.0f ms after her body reached its zone; slowest %.2f m/s in her own window, biggest correction %.3f m, %s" % [
		"the door predicted" if predict_door else "the door waits for the host", speed, ms(opening - entered), slowest, biggest(corrections),
		"through after %.2f s" % ((Time.get_ticks_msec() - started) / 1000.0) if passed else "not through"])
	if predict_door:
		check(passed and slowest > speed - 0.1, "Lea walks through the door without slowing down (slowest %.2f m/s of %.1f)" % [slowest, speed])
		check(biggest(corrections) < 0.05, "the host's answer moves her by less than 5 cm on the way (%.3f m)" % biggest(corrections))
		check(opening - entered <= 2, "the door starts to open in her window in the tick her body reaches its zone (%.0f ms)" % ms(opening - entered))
	await stop_peers()
	Engine.max_fps = 0
	return slowest < 0.5 * speed


## How far in front of the door its zone begins: the depth of the trigger's box along the door's Z (for a game whose trigger is off).
func in_trigger_depth(door: Node3D) -> float:
	var shape := (door.get_node("Trigger/CollisionShape3D") as CollisionShape3D)
	var box := shape.shape as BoxShape3D
	return shape.position.z + box.size.z / 2.0
