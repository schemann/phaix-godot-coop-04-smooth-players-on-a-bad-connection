extends CharacterBody3D

## The looks a body can wear: the five skins of the pack.
const SKINS: Array[Texture2D] = [
	preload("res://character/Skins/adventurer.png"),
	preload("res://character/Skins/criminal-masculine.png"),
	preload("res://character/Skins/cyborg-feminine.png"),
	preload("res://character/Skins/skater-feminine.png"),
	preload("res://character/Skins/skater-masculine.png"),
]
## Seconds. The other players are drawn this far in the past, so there is a snapshot
## on both sides of the moment we draw.
const DELAY := 0.2
## On the host: when more inputs than this wait,
## it applies two in one tick until the queue is short again.
const BACKLOG := 4

@export var walk_speed := 5.0
@export var turn_speed := 10.0 ## How fast the body turns to where it is going.
@export var blend_speed := 12.0 ## How fast the blend position follows the real speed, in metres per second, per second.
@export var mouse_sensitivity := 0.002 ## Radians per pixel.
@export var stick_look_speed := 3.0 ## Radians per second.
@export_range(0.0, 90.0) var max_pitch := 89.0 ## Degrees.

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var blend_position := 0.0 ## What the blend space sees. It follows the speed, so the legs never snap.
var tag_text := "" ## The name from the lobby. make_player sets it.
var look := 0 ## Which of the SKINS this body wears. The host picks it when the body spawns.
## What the synchronizer sends, once per tick: [tick, position, yaw, body yaw, blend].
## The host writes it for every body.
var snapshot: Array = []
var snapshots: Array[Array] = [] ## The snapshots that arrived, oldest first.
## The fewest ticks a snapshot was ever behind our own clock:
## how long the connection takes, without its jitter.
var behind := INF
## The peer whose player this is. That player steers the body, the host moves it.
var player_id := 0
## On the host: the inputs of this player that wait for their tick, oldest first.
## [move, yaw]
var inputs: Array[Array] = []

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var body: Node3D = $Body
@onready var animation_tree: AnimationTree = $Body/AnimationTree
@onready var tag: Label3D = $Tag
@onready var mesh: MeshInstance3D = $Body/Root/Skeleton3D/characterMedium
@onready var sync: MultiplayerSynchronizer = $Sync

## The body's name is the peer id of the player it belongs to. The authority stays with
## the host, peer 1: the host moves every body.
func _enter_tree() -> void:
	player_id = name.to_int()

## True in the game of the player this body belongs to.
func is_mine() -> bool:
	return player_id == multiplayer.get_unique_id()

func _ready() -> void:
	tag.text = tag_text
	camera.current = is_mine()
	# Every camera of a body skips layer 3, so you never see your own body from inside. The others go on layer 1, where you see them.
	if not is_mine():
		mesh.layers = 1
		tag.layers = 1
	var skin := StandardMaterial3D.new()
	skin.albedo_texture = SKINS[look % SKINS.size()]
	mesh.set_surface_override_material(0, skin)
	sync.synchronized.connect(_on_synchronized)

func _unhandled_input(event: InputEvent) -> void:
	if not is_mine():
		return
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("capture_mouse"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_view((event as InputEventMouseMotion).relative * mouse_sensitivity)

func _physics_process(delta: float) -> void:
	if is_mine():
		var look_input := Input.get_vector("look_left", "look_right",
				"look_up", "look_down")
		rotate_view(look_input * stick_look_speed * delta)
		# The player's game only asks. The host decides where the body goes.
		var move := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		send_input.rpc_id(1, move, rotation.y)
	if is_multiplayer_authority():
		# One input per tick, as fast as the player made them.
		# A long queue gets two, so the wait never grows.
		var steps := 2 if inputs.size() > BACKLOG else 1
		while steps > 0 and not inputs.is_empty():
			var input: Array = inputs.pop_front()
			walk(input[0], input[1], delta)
			steps -= 1
		animate(delta)
		snapshot = [
			Engine.get_physics_frames(), position, rotation.y, body.rotation.y,
			blend_position,
		]
	else:
		show_the_past()

## The player's game sends its input to the host, every tick.
## Only that player may steer this body.
@rpc("any_peer", "call_local", "unreliable_ordered")
func send_input(move: Vector2, yaw: float) -> void:
	if multiplayer.get_remote_sender_id() != player_id:
		return
	inputs.append([move, yaw])

## One tick of walking: the view's yaw, gravity, the stick's direction, the slide.
## The host runs it for every body.
func walk(move: Vector2, yaw: float, delta: float) -> void:
	rotation.y = yaw
	if not is_on_floor():
		velocity.y -= gravity * delta
	# get_vector returns (x: left/right, y: forward/back); the basis turns it into
	# the direction the player is facing.
	var direction := transform.basis * Vector3(move.x, 0.0, move.y)
	velocity.x = direction.x * walk_speed
	velocity.z = direction.z * walk_speed
	move_and_slide()

## A snapshot arrived.
## We keep it, and the fastest one so far tells us how long the connection takes.
func _on_synchronized() -> void:
	if snapshot.is_empty():
		return # the body has not had its first tick yet
	if not snapshots.is_empty() and snapshots[-1][0] == snapshot[0]:
		return # a fast host draws two frames in one tick, and sends that tick twice
	behind = minf(behind, Engine.get_physics_frames() - snapshot[0])
	snapshots.append(snapshot)

## Other players are drawn DELAY seconds in the past,
## between the two snapshots around that moment.
func show_the_past() -> void:
	var tick := (
			Engine.get_physics_frames() - behind - DELAY * Engine.physics_ticks_per_second
	)
	while snapshots.size() > 2 and snapshots[1][0] <= tick:
		snapshots.pop_front()
	if snapshots.size() < 2:
		return
	var a: Array = snapshots[0]
	var b: Array = snapshots[1]
	var weight := clampf(inverse_lerp(a[0], b[0], tick), 0.0, 1.0)
	position = a[1].lerp(b[1], weight)
	if not is_mine():
		# our own view turns at once, never with the host
		rotation.y = lerp_angle(a[2], b[2], weight)
	body.rotation.y = lerp_angle(a[3], b[3], weight)
	animation_tree.set("parameters/blend_position", lerpf(a[4], b[4], weight))

## The speed goes into the blend space. A moving body turns to where it is going.
func animate(delta: float) -> void:
	var speed := Vector2(velocity.x, velocity.z).length()
	blend_position = move_toward(blend_position, speed, blend_speed * delta)
	animation_tree.set("parameters/blend_position", blend_position)
	if speed > 0.1:
		var heading := atan2(velocity.x, velocity.z) # the figure was built facing +Z
		body.global_rotation.y = lerp_angle(body.global_rotation.y, heading, turn_speed * delta)

## Yaw turns the whole body (so "forward" follows the view), pitch only tilts the head.
## amount is (yaw, pitch) in radians, positive = right / down.
func rotate_view(amount: Vector2) -> void:
	rotation.y -= amount.x
	var limit := deg_to_rad(max_pitch)
	head.rotation.x = clampf(head.rotation.x - amount.y, -limit, limit)
