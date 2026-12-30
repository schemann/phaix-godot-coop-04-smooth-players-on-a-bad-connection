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
var snapshot: Array = []
var snapshots: Array[Array] = [] ## The snapshots that arrived, oldest first.
## The fewest ticks a snapshot was ever behind our own clock:
## how long the connection takes, without its jitter.
var behind := INF

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var body: Node3D = $Body
@onready var animation_tree: AnimationTree = $Body/AnimationTree
@onready var tag: Label3D = $Tag
@onready var mesh: MeshInstance3D = $Body/Root/Skeleton3D/characterMedium
@onready var sync: MultiplayerSynchronizer = $Sync

## The body's name is the peer id of the player it belongs to. That peer, and only that one, moves it.
func _enter_tree() -> void:
	set_multiplayer_authority(name.to_int())

func _ready() -> void:
	tag.text = tag_text
	camera.current = is_multiplayer_authority()
	# Every camera of a body skips layer 3, so you never see your own body from inside. The others go on layer 1, where you see them.
	if not is_multiplayer_authority():
		mesh.layers = 1
		tag.layers = 1
	var skin := StandardMaterial3D.new()
	skin.albedo_texture = SKINS[look % SKINS.size()]
	mesh.set_surface_override_material(0, skin)
	sync.synchronized.connect(_on_synchronized)

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("capture_mouse"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_view((event as InputEventMouseMotion).relative * mouse_sensitivity)

func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		show_the_past()
		return
	var look_input := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	rotate_view(look_input * stick_look_speed * delta)

	if not is_on_floor():
		velocity.y -= gravity * delta

	# get_vector returns (x: left/right, y: forward/back); the basis turns it into
	# the direction the player is facing.
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := transform.basis * Vector3(input.x, 0.0, input.y)
	velocity.x = direction.x * walk_speed
	velocity.z = direction.z * walk_speed
	move_and_slide()
	animate(delta)
	snapshot = [
		Engine.get_physics_frames(), position, rotation.y, body.rotation.y,
		blend_position,
	]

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
