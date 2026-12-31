extends Control
## Catches the pressed key or gamepad button in the control settings. When not waiting, only lets Esc through (closes the dialog).
signal got(physical: Key, label: Key)
signal got_pad(code: int)
var waiting := false
var pad := false ## the gamepad page is open

func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if not waiting and e.keycode == KEY_ESCAPE:
			return
		got.emit(e.physical_keycode if e.physical_keycode != KEY_NONE else e.keycode, e.keycode)
		get_viewport().set_input_as_handled()
	elif waiting and pad and (e is InputEventJoypadButton and e.pressed or e is InputEventJoypadMotion and absf(e.axis_value) > 0.7):
		get_viewport().set_input_as_handled()
		got_pad.emit(Pad.code_of(e))

func _exit_tree() -> void:
	Game.pad.capture = false
