class_name Pad
extends Node
## Gamepad. Drives the vehicle in a match; moves the mouse pointer in the menu, the editor and dialogs.
## Button codes: buttons 0-20, axes 100 + axis * 2 + (1 if the direction is positive).

signal pressed(player: int, code: int)

enum { A = JOY_BUTTON_A, B = JOY_BUTTON_B, START = JOY_BUTTON_START, GUIDE = JOY_BUTTON_GUIDE,
	UP = JOY_BUTTON_DPAD_UP, DOWN = JOY_BUTTON_DPAD_DOWN, LEFT = JOY_BUTTON_DPAD_LEFT, RIGHT = JOY_BUTTON_DPAD_RIGHT }
## In the order of ACTIONS: left stick drives, RT fire, X weapon, LB/RB turret, Back self-destruct, Y horn, B mine
const DEFAULTS := [102, 103, 100, 101, 111, JOY_BUTTON_X, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_BACK, JOY_BUTTON_Y, JOY_BUTTON_B]
const NAMES := {0: "A", 1: "B", 2: "X", 3: "Y", 4: "Back", 5: "Guide", 6: "Start", 7: "Left stick press", 8: "Right stick press",
	9: "LB", 10: "RB", 11: "D-pad up", 12: "D-pad down", 13: "D-pad left", 14: "D-pad right",
	100: "Left stick left", 101: "Left stick right", 102: "Left stick up", 103: "Left stick down",
	104: "Right stick left", 105: "Right stick right", 106: "Right stick up", 107: "Right stick down", 109: "LT", 111: "RT"}
const SONY := {0: "Cross", 1: "Circle", 2: "Square", 3: "Triangle", 4: "Share", 6: "Options", 7: "L3", 8: "R3", 9: "L1", 10: "R1", 109: "L2", 111: "R2"}
const ON := 0.5
const OFF := 0.35
const STICK := 0.38 ## while driving: a diagonal push means both directions

var capture := false  ## the control settings are waiting for a button
var _down := {}       ## [gamepad, code] -> pressed (axes only)
var _used := [-1e9, -1e9]
var _clicking := false
var _at := Vector2.ZERO
var _roll := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Input.joy_connection_changed.connect(_plug)

func ids() -> Array:
	var all: Array = Array(Input.get_connected_joypads())
	var good := all.filter(func(d: int) -> bool: return Input.is_joy_known(d))
	if not good.is_empty():
		all = good
	if OS.has_environment("RECWAR_PADS"): # tests
		all = range(int(OS.get_environment("RECWAR_PADS")))
	all.sort()
	return all

## Which player uses this gamepad? -1: nobody. In single player every gamepad is player 1.
## Automatic: in splitscreen with one gamepad, the keyboard is player 1 and the gamepad player 2.
func player_of(dev: int) -> int:
	var l := ids()
	var i := l.find(dev)
	if i < 0 or Game.o.pad == 3:
		return -1
	if not Game.two_players:
		return 0
	if i > 1:
		return -1
	if Game.o.pad == 2 or Game.o.pad == 0 and l.size() == 1:
		return 1 - i
	return i

func _value(dev: int, code: int) -> float:
	if code < 100:
		return float(Input.is_joy_button_pressed(dev, code as JoyButton))
	var v := Input.get_joy_axis(dev, ((code - 100) / 2) as JoyAxis)
	return v if code % 2 else -v

## Is the action being held (throttle, brake, left, right, fire, horn)?
func held(player: int, action: int) -> bool:
	if Game.o.pad == 3 or not get_window().has_focus() or pointing():
		return false
	var code: int = Game.pad_keys[action]
	for d: int in ids():
		if player_of(d) == player and (_value(d, code) > STICK or action == 4 and not A in Game.pad_keys and _value(d, A) > 0.0):
			return true
	return false

## Is the button down right now? If it is assigned to an action, it has no other use.
func down(player: int, button: int) -> bool:
	if Game.o.pad == 3 or button in Game.pad_keys or not get_window().has_focus():
		return false
	for d: int in ids():
		if player_of(d) == player and _value(d, button) > 0.0:
			return true
	return false

static func title(code: int) -> String:
	if code < 0:
		return "[NO BUTTON]"
	for d in Input.get_connected_joypads():
		var n := Input.get_joy_name(d).to_lower()
		for w: String in ["playstation", "sony", "ps3", "ps4", "ps5", "dualshock", "dualsense", "wireless controller"]:
			if w in n and not "xbox" in n and SONY.has(code):
				return SONY[code]
	return NAMES.get(code, "Button %d" % code if code < 100 else "Axis %d" % code)

## Buttons reserved for the gamepad itself.
static func reserved(code: int) -> String:
	return "the menu" if code == START else ("the system" if code == GUIDE else "")

static func code_of(e: InputEvent) -> int:
	if e is InputEventJoypadButton:
		return e.button_index
	if e is InputEventJoypadMotion:
		return 100 + e.axis * 2 + int(e.axis_value > 0.0)
	return -1

func _match() -> Node:
	var s := get_tree().current_scene
	return s if s and s.get("commands") is Dictionary else null

## Mouse pointer mode: we are not in a match, or a window is open on top of it.
func pointing() -> bool:
	var m := _match()
	return m == null or m.menu != null or m.paused_game or m.net != null and (m.net.team_box != null or m.net.chat_box != null)

func _input(e: InputEvent) -> void:
	if not (e is InputEventJoypadButton or e is InputEventJoypadMotion):
		return
	if Game.o.pad == 3 or capture:
		_down.clear()
		return
	if not get_window().has_focus() or not e.device in ids():
		return
	var code := code_of(e)
	if e is InputEventJoypadButton:
		_edge(e.device, code, e.pressed)
		return
	for c: int in [code, code ^ 1]:
		var v: float = absf(e.axis_value) if c == code else 0.0
		var was: bool = _down.has([e.device, c])
		if not was and v > ON:
			_down[[e.device, c]] = true
			_edge(e.device, c, true)
		elif was and v < OFF:
			_down.erase([e.device, c])

func _edge(dev: int, code: int, on: bool) -> void:
	if code == A and not on and _clicking:
		_click(false)
		return
	if not on:
		return
	if code == START:
		_escape()
		return
	if pointing():
		if code == A:
			_click(true)
		elif code == B:
			_escape()
		return
	var p := player_of(dev)
	if p >= 0:
		_used[p] = _now()
		pressed.emit(p, code)

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0

func _escape() -> void:
	for on: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = on
		Input.parse_input_event(e)

# ------------------------------------------------------------------ pointer
func _mouse() -> Vector2:
	var w := get_window()
	return w.get_final_transform() * w.get_mouse_position()

func _click(on: bool) -> void:
	_clicking = on
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if on else 0
	e.pressed = on
	e.position = _mouse()
	e.global_position = e.position
	Input.parse_input_event(e)

func _process(dt: float) -> void:
	if Game.o.pad == 3 or capture or not pointing() or not get_window().has_focus():
		if _clicking:
			_click(false)
		return
	var move := Vector2.ZERO
	var roll := 0.0
	for d: int in ids():
		var v := Vector2(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), Input.get_joy_axis(d, JOY_AXIS_LEFT_Y))
		v += Vector2(_value(d, RIGHT) - _value(d, LEFT), _value(d, DOWN) - _value(d, UP)) * 0.55
		if v.length() > move.length():
			move = v
		var r := Input.get_joy_axis(d, JOY_AXIS_RIGHT_Y)
		if absf(r) > absf(roll):
			roll = r
	var full := Vector2(get_window().size)
	if move.length() > 0.2:
		var now := _mouse()
		if now.distance_to(_at) > 2.0:
			_at = now
		var s := clampf((move.length() - 0.2) / 0.8, 0.0, 1.0)
		var step := move.normalized() * s * s * full.y * 1.1 * dt
		_at = (_at + step).clamp(Vector2.ZERO, full - Vector2.ONE)
		Input.warp_mouse(_at)
		var e := InputEventMouseMotion.new()
		e.position = _at
		e.global_position = _at
		e.relative = _at - now
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if _clicking else 0
		Input.parse_input_event(e)
	_roll = _roll + roll * dt * 14.0 if absf(roll) > 0.25 else 0.0
	while absf(_roll) >= 1.0:
		for on: bool in [true, false]:
			var e := InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_WHEEL_DOWN if _roll > 0.0 else MOUSE_BUTTON_WHEEL_UP
			e.pressed = on
			e.factor = 1.0
			e.position = _mouse()
			e.global_position = e.position
			Input.parse_input_event(e)
		_roll -= signf(_roll)

# ------------------------------------------------------------------ vibration and disconnecting
func shake(player: int, weak: float, strong: float, secs: float) -> void:
	if not Game.o.rumble or player < 0 or player > 1 or _now() - _used[player] > 15.0:
		return
	for d: int in ids():
		if player_of(d) == player:
			Input.start_joy_vibration(d, clampf(weak, 0, 1), clampf(strong, 0, 1), secs)

## If the gamepad in use disconnects (empty battery), the match pauses and the menu opens; in a network game only the menu opens.
func _plug(_dev: int, on: bool) -> void:
	_down.clear()
	if not on and _match() and not pointing() and _now() - maxf(_used[0], _used[1]) < 15.0:
		_escape()
