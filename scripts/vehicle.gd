class_name Vehicle
extends RefCounted
## A vehicle: state, dimensions read from the original, and drawing nodes.

enum { TANK, HOVER, HUMMER }
## length, width, centre of mass, turret length, turret pivot, turret position
const GEO := [
	{"l": 40.0, "w": 25.0, "p": 0.4, "tl": 53.0, "tp": 0.25, "at": Vector2.ZERO},
	{"l": 45.0, "w": 30.0, "p": 0.5, "tl": 25.0, "tp": 0.15, "at": Vector2(-10, 5)},
	{"l": 42.0, "w": 20.0, "p": 0.5, "tl": 13.0, "tp": 0.5, "at": Vector2(-13, 0)}]

var id := 0
var nick := ""
var type := TANK
var pattern := 0
var c1 := Color.RED
var c2 := Color.BLACK
var team := -1
var human := -1 ## 0/1 local player, -1 bot
var bot: Bot

var pos := Vector2.ZERO
var vel := Vector2.ZERO
var acc := Vector2.ZERO
var ang := 0.0
var spin := 0.0
var throttle := 0.0
var steer := 0.0
var turret := 0.0
var turret_step := 0
var turret_dir := 0.0
var corners := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])

var alive := false
var hp := 100.0
var max_hp := 100.0
var weapon := 0
var firing := false
var was_firing := false
var next_shot := 0.0
var last_shot := 0.0
var bullets := 50
var clip := 6
var mines := 10
var guided: Dictionary = {}
var bfg_at := -1.0
var destruct_at := -1.0
var beep_at := 0.0
var horn := false
var frags := 0
var deaths := 0
var died_at := 0.0
var multi := 0
var multi_until := 0.0
var killer := -1
var killed_at := -10.0

# network game
var hidden := false      ## network: not on the field yet (picking a team)
var time := 0.0          ## the vehicle's own clock (in single player the match clock)
var tick := 0            ## number of processed inputs
var off := Vector2.ZERO  ## offset that smooths the drawing
var aoff := 0.0
var lag := 0             ## how many steps in the past the player sees the opponents
var hist: Array = []     ## past positions [pos, ang]

var hull_s: Sprite2D
var tur_s: Sprite2D
var hull_sh: Sprite2D
var tur_sh: Sprite2D

func geo() -> Dictionary:
	return GEO[type]

func setup_shape(armor: float) -> void:
	max_hp = armor * (1.6 if type == TANK else 1.0) # the tank has 1.6 times the armour
	hp = max_hp

func update_corners() -> void:
	var g := geo()
	var f := Vector2.from_angle(ang)
	var s := f.orthogonal() * -1.0 # right side (down on the screen)
	var a: float = (1.0 - g.p) * g.l
	var b: float = -g.p * g.l
	var h: float = g.w / 2
	corners[0] = pos + f * a - s * h
	corners[1] = pos + f * a + s * h
	corners[2] = pos + f * b + s * h
	corners[3] = pos + f * b - s * h

func hull_point(p: Vector2) -> Vector2:
	return pos + p.rotated(ang)

func turret_point(p: Vector2) -> Vector2:
	return pos + (geo().at as Vector2).rotated(ang) + p.rotated(ang + turret)

## The Hummer's weapons other than rockets sit on the front right corner and point along the body.
func gun_angle() -> float:
	return ang if type == HUMMER else ang + turret

func muzzle(small := false) -> Vector2:
	match type:
		HUMMER: return hull_point(Vector2(21, 10))
		HOVER: return turret_point(Vector2(21.25, 0))
	return turret_point(Vector2(13.25, -5.25)) if small else turret_point(Vector2(39.75, 0))

func contains(p: Vector2) -> bool:
	var q := (p - pos).rotated(-ang)
	var g := geo()
	return q.x <= (1.0 - g.p) * g.l and q.x >= -g.p * g.l and absf(q.y) <= g.w / 2

func crossed(a: Vector2, b: Vector2) -> bool:
	if contains(b):
		return true
	for i in 4:
		if Geometry2D.segment_intersects_segment(a, b, corners[i], corners[(i + 1) % 4]) != null:
			return true
	return false
