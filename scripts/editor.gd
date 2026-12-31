extends Control
## In-game map editor. Uses the same file format as the original MapEditor.exe.

enum { BRUSH, RECT, FILL, SELECT, PASTE }
enum { NONE, LEFT_RIGHT, TOP_BOTTOM, FOUR, ROTATE }
const VIEW := Vector2i(1280, 720)
const TOOLS := ["Brush", "Rectangle", "Fill", "Select"]
const TOOL_KEYS := [KEY_B, KEY_E, KEY_G, KEY_S]
const SYMMETRY := ["No symmetry", "Left - right", "Top - bottom", "Four corners", "Rotate 180"]
const KINDS := ["ground", "spawn point", "wall", "water", "snow", "base"]
const SIDE := 214.0

var w := 30
var h := 30
var cells := PackedInt32Array()
var title := ""
var opened := ""      ## the file that was opened or last saved
var dirty := false
var undo: Array = []  ## {cells: {i: [old, new]}} or {before, after} (when the size changes)
var redo: Array = []
var stroke := {}

var tool := BRUSH
var tile := 0
var turn := 0
var brush := 1
var symmetry := NONE
var random_turn := false
var grid := true
var zoom := 32.0      ## pixels per tile
var off := Vector2.ZERO
var flip := []        ## texture -> quarter turns to add when mirrored
var clip := {}        ## {w, h, cells}
var sel := Rect2i()
var drag := false
var from := Vector2i.ZERO
var last := Vector2i.ZERO
var panning := false
var problems: Array = []  ## [text, is it important]
var marks: Array[Vector2i] = []
var check_at := 0.0
var base_cells: Array[Vector2i] = []

var canvas: Control
var over: Control
var rects: Array[ColorRect] = []
var idx: Image
var idx_tex: ImageTexture
var fresh := false
var name_box: LineEdit
var size_w: LineEdit
var size_h: LineEdit
var status: Label
var issues: Label
var piece: TextureRect
var piece_lbl: Label
var tool_btns: Array[Button] = []
var tile_btns: Array[Button] = []
var undo_btn: Button
var redo_btn: Button
var icons: Array[ImageTexture] = []
var brush_box: OptionButton
var random_btn: Button

func _ready() -> void:
	Game.scan_maps()
	_scale_ui()
	get_window().size_changed.connect(_scale_ui)
	var th: Theme = Classic.theme().duplicate()
	th.set_color("font_color", "Label", Color.BLACK)
	th.default_font_size = 13
	theme = th
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Classic.FACE
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(bg)
	_tiles()
	_canvas()
	_bar()
	_side()
	var s: Dictionary = Game.edit_state
	if s.is_empty():
		_blank(30, 30)
	else:
		w = s.w
		h = s.h
		cells = s.cells
		opened = s.opened
		undo = s.undo
		redo = s.redo
		symmetry = s.symmetry
		name_box.text = s.title
		dirty = s.dirty
		_rebuild()
	resized.connect(_fit)
	_fit.call_deferred()
	turn = s.get("turn", 0)
	_select_tile(s.get("tile", 0))
	_select_tool(BRUSH)
	if not s.is_empty():
		(func() -> void: (find_child("sym", true, false) as OptionButton).select(symmetry)).call()

## Keeps text readable in small windows: the visible area shrinks, the scale stays.
func _scale_ui() -> void:
	var win := Vector2(get_window().size) / 1.2
	var v := Vector2i(clampi(int(win.x), 840, VIEW.x), clampi(int(win.y), 560, VIEW.y))
	if get_window().content_scale_size != v:
		Game.virtual_size(v)

# ------------------------------------------------------------------ textures and symmetry
func _tiles() -> void:
	var small: Array[Image] = []
	var imgs: Array[Image] = []
	for i in Game.textures.size():
		var im := Game.tile_image(i)
		var s: Image = im.duplicate()
		s.resize(48, 48, Image.INTERPOLATE_LANCZOS)
		icons.append(ImageTexture.create_from_image(s))
		s = im.duplicate()
		s.resize(16, 16, Image.INTERPOLATE_LANCZOS)
		small.append(s)
		im.generate_mipmaps()
		imgs.append(im)
	var arr := Texture2DArray.new()
	arr.create_from_images(imgs)
	set_meta("arr", arr)
	# which rotation of the texture looks most like its mirror image?
	for i in small.size():
		var m: Image = small[i].duplicate()
		m.flip_x()
		var best := 0
		var bd := INF
		var r: Image = small[i].duplicate()
		for k in 4:
			var d := 0.0
			for y in 16:
				for x in 16:
					var a := m.get_pixel(x, y)
					var b := r.get_pixel(x, y)
					d += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
			if d < bd - 0.5:
				bd = d
				best = k
			r.rotate_90(COUNTERCLOCKWISE)
		flip.append(2 if Game.textures[i][1] == MapData.SPAWN else best) # spawn arrows should face the other side

func _mirror_x(v: int) -> int:
	return v - v % 4 + posmod(flip[v >> 2] - v % 4, 4)

func _mirror_y(v: int) -> int:
	return v - v % 4 + posmod(flip[v >> 2] - v % 4 + 2, 4)

func _spin(v: int, n: int) -> int:
	return v - v % 4 + (v + n) % 4

## Every symmetric counterpart of a tile: [[tile, value], ...]
func _twins(c: Vector2i, v: int) -> Array:
	var x := w - 1 - c.x
	var y := h - 1 - c.y
	match symmetry:
		LEFT_RIGHT: return [[Vector2i(x, c.y), _mirror_x(v)], [c, v]]
		TOP_BOTTOM: return [[Vector2i(c.x, y), _mirror_y(v)], [c, v]]
		FOUR: return [[Vector2i(x, y), _mirror_y(_mirror_x(v))], [Vector2i(x, c.y), _mirror_x(v)], [Vector2i(c.x, y), _mirror_y(v)], [c, v]]
		ROTATE: return [[Vector2i(x, y), _spin(v, 2)], [c, v]]
	return [[c, v]]

# ------------------------------------------------------------------ map data
func _blank(a: int, b: int) -> void:
	w = a
	h = b
	cells = PackedInt32Array()
	cells.resize(w * h)
	for i in cells.size():
		cells[i] = randi() % 4 # plain grass, random rotation
	undo.clear()
	redo.clear()
	opened = ""
	dirty = false
	_rebuild()

func inside(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < w and c.y < h

func at(c: Vector2i) -> int:
	return cells[c.y * w + c.x]

func _rebuild() -> void:
	idx = Image.create(w, h, false, Image.FORMAT_RGBA8)
	for i in cells.size():
		idx.set_pixel(i % w, i / w, _texel(cells[i]))
	idx_tex = ImageTexture.create_from_image(idx)
	for r in rects:
		var m: ShaderMaterial = r.material
		m.set_shader_parameter("map_tex", idx_tex)
		m.set_shader_parameter("map_size", Vector2(w, h))
		r.size = Vector2(w, h) * 64.0
	size_w.text = str(w)
	size_h.text = str(h)
	sel = Rect2i()
	check_at = 0.01
	_place()
	_state()

func _texel(v: int) -> Color:
	return Color8(v, Game.textures[v >> 2][1], 0, 255)

func _raw(c: Vector2i, v: int) -> void:
	var i := c.y * w + c.x
	if cells[i] == v:
		return
	if stroke.has(i):
		stroke[i][1] = v
	else:
		stroke[i] = [cells[i], v]
	cells[i] = v
	idx.set_pixelv(c, _texel(v))
	fresh = true

func put(c: Vector2i, v: int) -> void:
	if not inside(c):
		return
	for q: Array in _twins(c, v):
		_raw(q[0], q[1])

func _commit() -> void:
	for i: int in stroke.keys():
		if stroke[i][0] == stroke[i][1]:
			stroke.erase(i)
	if not stroke.is_empty():
		_push({"cells": stroke})
	stroke = {}

func _push(e: Dictionary) -> void:
	undo.append(e)
	if undo.size() > 200:
		undo.pop_front()
	redo.clear()
	dirty = true
	check_at = 0.3
	_state()

func _step(a: Array, b: Array, back: bool) -> void:
	if a.is_empty() or drag:
		return
	var e: Dictionary = a.pop_back()
	b.append(e)
	if e.has("cells"):
		for i: int in e.cells:
			var v: int = e.cells[i][0 if back else 1]
			cells[i] = v
			idx.set_pixel(i % w, i / w, _texel(v))
		fresh = true
	else:
		var s: Array = e.before if back else e.after
		w = s[0]
		h = s[1]
		cells = (s[2] as PackedInt32Array).duplicate()
		_rebuild()
		_fit()
	dirty = true
	check_at = 0.3
	_state()

func _resize_map(a: int, b: int) -> void:
	a = clampi(a, 4, Game.MAP_SIZE)
	b = clampi(b, 4, Game.MAP_SIZE)
	if a == w and b == h:
		_rebuild()
		return
	var before := [w, h, cells.duplicate()]
	var out := PackedInt32Array()
	out.resize(a * b)
	for y in b:
		for x in a:
			out[y * a + x] = cells[y * w + x] if x < w and y < h else randi() % 4
	w = a
	h = b
	cells = out
	_push({"before": before, "after": [w, h, cells.duplicate()]})
	_rebuild()
	_fit()

func text() -> String:
	var rows := PackedStringArray()
	for y in h:
		var row := PackedStringArray()
		for x in w:
			row.append(str(cells[y * w + x]))
		rows.append(" ".join(row))
	return "\r\n".join(rows)

func _load_text(t: String) -> void:
	var rows := t.replace("\r", "").replace("\t", " ").split("\n", false)
	cells = PackedInt32Array()
	h = 0
	for l in rows:
		var row := l.split(" ", false)
		if row.is_empty():
			continue
		w = row.size()
		h += 1
		for v in row:
			cells.append(int(v))
	undo.clear()
	redo.clear()
	dirty = false
	_rebuild()
	_fit()

# ------------------------------------------------------------------ checks
func _check() -> void:
	problems.clear()
	marks.clear()
	base_cells = []
	var spawns: Array[Vector2i] = []
	var bases: Array[Vector2i] = []
	var start := Vector2i(-1, -1)
	for i in cells.size():
		var k: int = Game.textures[cells[i] >> 2][1]
		var c := Vector2i(i % w, i / w)
		if k == MapData.SPAWN:
			spawns.append(c)
		elif k == MapData.BASE:
			bases.append(c)
		if k != MapData.WALL and start.x < 0:
			start = c
	if start.x < 0:
		problems.append(["The map has only walls", true])
		return
	if spawns.is_empty():
		problems.append(["No spawn points: tanks appear anywhere", false])
	else:
		start = spawns[0]
	base_cells = bases
	if bases.size() == 1:
		problems.append(["Capture The Cow needs at least 2 bases", true])
	if bases.size() > 11:
		problems.append(["Only the first 11 bases count", true])
	if spawns.size() > 128:
		problems.append(["Only the first 128 spawn points count", true])
	if bases.size() >= 2 and spawns.size() > 0:
		var near := {}
		for s in spawns:
			var best := 0
			for i in bases.size():
				if bases[i].distance_squared_to(s) < bases[best].distance_squared_to(s):
					best = i
			near[best] = true
		for i in mini(bases.size(), 11):
			if not near.has(i):
				problems.append(["A base has no spawn point near it", true])
				marks.append(bases[i])
	# unreachable places
	if w * h <= 40000:
		var seen := PackedByteArray()
		seen.resize(w * h)
		var todo := [start]
		seen[start.y * w + start.x] = 1
		while todo.size() > 0:
			var c: Vector2i = todo.pop_back()
			for d: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var n: Vector2i = c + d
				if inside(n) and seen[n.y * w + n.x] == 0 and Game.textures[at(n) >> 2][1] != MapData.WALL:
					seen[n.y * w + n.x] = 1
					todo.append(n)
		var lost := 0
		for c: Vector2i in spawns + bases:
			if seen[c.y * w + c.x] == 0:
				lost += 1
				marks.append(c)
		if lost > 0:
			problems.append(["%d spawn point(s) or base(s) cannot be reached" % lost, true])
	if w > 125 or h > 125:
		problems.append(["Bigger than 125 x 125: single player only", false])
	for i in cells.size():
		if cells[i] >= Game.own_textures() * 4:
			problems.append(["Uses your own textures: single player only", false])
			break

func _state() -> void:
	undo_btn.disabled = undo.is_empty()
	redo_btn.disabled = redo.is_empty()

# ------------------------------------------------------------------ interface
func _btn(box: Container, t: String, hint: String, f: Callable, wide := 0.0) -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = hint
	b.focus_mode = FOCUS_NONE
	b.custom_minimum_size = Vector2(wide, 26)
	b.pressed.connect(f)
	box.add_child(b)
	return b

func _lbl(box: Control, t: String) -> Label:
	var l := Label.new()
	l.text = t
	box.add_child(l)
	return l

func _line(box: Container, wide: float, n: int) -> LineEdit:
	var e := LineEdit.new()
	e.custom_minimum_size = Vector2(wide, 26)
	e.max_length = n
	box.add_child(e)
	return e

func _gap(box: Container, n: float) -> void:
	var c := Control.new()
	c.custom_minimum_size = Vector2(n, 0)
	box.add_child(c)

func _bar() -> void:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 4)
	add_child(bar)
	bar.position = Vector2(6, 5)
	_btn(bar, " < Menu ", "Back to the main menu", _leave)
	_gap(bar, 6)
	_btn(bar, " New ", "Start an empty map (Ctrl+N)", _new)
	_btn(bar, " Open... ", "Open a map (Ctrl+O)", _open)
	_btn(bar, " Save ", "Save into the game's maps folder (Ctrl+S)", _save)
	_lbl(bar, " Name:")
	name_box = _line(bar, 170, 40)
	name_box.placeholder_text = "my map (2)"
	name_box.add_theme_color_override("font_placeholder_color", Color8(150, 150, 150))
	name_box.tooltip_text = "By custom the number of bases is written in brackets"
	name_box.text_changed.connect(func(_t: String) -> void: dirty = true)
	_gap(bar, 6)
	undo_btn = _btn(bar, " Undo ", "Ctrl+Z", func() -> void: _step(undo, redo, true))
	redo_btn = _btn(bar, " Redo ", "Ctrl+Y", func() -> void: _step(redo, undo, false))
	_gap(bar, 6)
	_lbl(bar, "Size:")
	size_w = _line(bar, 44, 4)
	_lbl(bar, "x")
	size_h = _line(bar, 44, 4)
	var apply := func(_t := "") -> void:
		_resize_map(int(size_w.text) if size_w.text.is_valid_int() else w, int(size_h.text) if size_h.text.is_valid_int() else h)
		size_w.release_focus()
		size_h.release_focus()
	size_w.text_submitted.connect(apply)
	size_h.text_submitted.connect(apply)
	_btn(bar, " Set ", "Change the size; Undo brings the cut part back", apply)
	_gap(bar, 6)
	_btn(bar, "  TEST  ", "Play this map now with 3 bots (F5). Esc returns here.", _test).add_theme_font_override("font", Classic.font(true))

func _side() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	add_child(box)
	box.set_anchors_and_offsets_preset(PRESET_LEFT_WIDE)
	box.offset_left = 6
	box.offset_top = 40
	box.offset_right = SIDE - 6
	box.offset_bottom = -30
	var row := GridContainer.new()
	row.columns = 2
	box.add_child(row)
	for i in 4:
		var b := _btn(row, "%s (%s)" % [TOOLS[i], OS.get_keycode_string(TOOL_KEYS[i])], ["Drag to draw. Right click picks up a tile.", "Drag a filled rectangle, with Shift only its outline", "Fill the connected area", "Drag to select, then use copy, cut, paste, turn, mirror"][i], _select_tool.bind(i), 98)
		b.toggle_mode = true
		tool_btns.append(b)
	var r2 := HBoxContainer.new()
	box.add_child(r2)
	_lbl(r2, "Brush:")
	brush_box = OptionButton.new()
	brush_box.focus_mode = FOCUS_NONE
	for i in [1, 2, 3, 5, 7]:
		brush_box.add_item("%d x %d" % [i, i], i)
	brush_box.item_selected.connect(func(i: int) -> void: brush = brush_box.get_item_id(i))
	r2.add_child(brush_box)
	var g := _btn(r2, " Grid ", "Show grid lines (H)", func() -> void: pass)
	g.name = "grid"
	g.toggle_mode = true
	g.button_pressed = true
	g.toggled.connect(func(on: bool) -> void: grid = on)
	var sym := OptionButton.new()
	sym.name = "sym"
	sym.focus_mode = FOCUS_NONE
	for t in SYMMETRY:
		sym.add_item(t)
	sym.tooltip_text = "Everything you draw is repeated on the other side"
	sym.custom_minimum_size = Vector2(202, 24)
	sym.item_selected.connect(func(i: int) -> void: symmetry = i)
	box.add_child(sym)
	sym.owner = self
	var r3 := HBoxContainer.new()
	r3.add_theme_constant_override("separation", 8)
	box.add_child(r3)
	var hold := Control.new()
	hold.custom_minimum_size = Vector2(48, 48)
	r3.add_child(hold)
	piece = TextureRect.new()
	piece.size = Vector2(48, 48)
	piece.pivot_offset = Vector2(24, 24)
	hold.add_child(piece)
	var col := VBoxContainer.new()
	r3.add_child(col)
	piece_lbl = _lbl(col, "")
	var r4 := HBoxContainer.new()
	col.add_child(r4)
	_btn(r4, " Turn (R) ", "Turn the tile or the pasted piece", _turn)
	random_btn = _btn(r4, " Mix ", "Give every drawn tile a random direction, nice for grass", func() -> void: pass)
	random_btn.toggle_mode = true
	random_btn.toggled.connect(func(on: bool) -> void: random_turn = on)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var pal := GridContainer.new()
	pal.columns = 3
	pal.add_theme_constant_override("h_separation", 3)
	pal.add_theme_constant_override("v_separation", 3)
	scroll.add_child(pal)
	for i in icons.size():
		var b := Button.new()
		b.icon = icons[i]
		b.toggle_mode = true
		b.focus_mode = FOCUS_NONE
		b.custom_minimum_size = Vector2(60, 56)
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.tooltip_text = "%s (%s)" % [Game.textures[i][0], KINDS[Game.textures[i][1]]]
		b.pressed.connect(_select_tile.bind(i))
		pal.add_child(b)
		tile_btns.append(b)
	var foot := HBoxContainer.new()
	add_child(foot)
	foot.set_anchors_and_offsets_preset(PRESET_BOTTOM_WIDE)
	foot.offset_top = -24
	foot.offset_left = 8
	foot.offset_right = -8
	status = _lbl(foot, "")
	status.size_flags_horizontal = SIZE_EXPAND_FILL
	issues = _lbl(foot, "")

func _canvas() -> void:
	canvas = Control.new()
	canvas.clip_contents = true
	canvas.focus_mode = FOCUS_CLICK
	add_child(canvas)
	canvas.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	canvas.offset_left = SIDE
	canvas.offset_top = 38
	canvas.offset_bottom = -26
	canvas.offset_right = -4
	var bg := ColorRect.new()
	bg.color = Color8(24, 24, 24)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	bg.mouse_filter = MOUSE_FILTER_IGNORE
	canvas.add_child(bg)
	for i in 2:
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/ground.gdshader")
		m.set_shader_parameter("tiles", get_meta("arr"))
		m.set_shader_parameter("layer", i)
		var r := ColorRect.new()
		r.material = m
		r.mouse_filter = MOUSE_FILTER_IGNORE
		canvas.add_child(r)
		rects.append(r)
	over = Control.new()
	over.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	over.mouse_filter = MOUSE_FILTER_IGNORE
	canvas.add_child(over)
	over.draw.connect(_draw_over)
	canvas.gui_input.connect(_mouse)
	canvas.mouse_exited.connect(func() -> void: status.text = "")

func _select_tool(i: int) -> void:
	tool = i
	for k in tool_btns.size():
		tool_btns[k].set_pressed_no_signal(k == i)
	if i != SELECT and i != PASTE:
		sel = Rect2i()

func _select_tile(i: int) -> void:
	tile = i
	for k in tile_btns.size():
		tile_btns[k].set_pressed_no_signal(k == i)
	if tool == PASTE or tool == SELECT:
		_select_tool(BRUSH)
	_show_piece()

func _show_piece() -> void:
	piece.texture = icons[tile]
	piece.rotation = -turn * PI / 2
	piece_lbl.text = "%s\n%s" % [Game.textures[tile][0], KINDS[Game.textures[tile][1]]]

func _turn() -> void:
	if tool == PASTE:
		clip = _turned(clip)
	elif tool == SELECT and sel.has_area():
		_grab()
		clip = _turned(clip)
		_select_tool(PASTE)
	else:
		turn = (turn + 1) % 4
		_show_piece()

# ------------------------------------------------------------------ view
func _fit() -> void:
	if canvas.size.x < 10.0:
		return
	zoom = clampf(minf((canvas.size.x - 20.0) / w, (canvas.size.y - 20.0) / h), 1.0, 64.0)
	off = (canvas.size - Vector2(w, h) * zoom) / 2
	_place()

func _place() -> void:
	for r in rects:
		r.position = off.round()
		r.scale = Vector2.ONE * zoom / 64.0

func _cell(p: Vector2) -> Vector2i:
	return Vector2i(((p - off.round()) / zoom).floor())

func _zoom_at(p: Vector2, f: float) -> void:
	var z := clampf(zoom * f, 1.0, 128.0)
	off = p - (p - off) * z / zoom
	zoom = z
	_place()

func _process(dt: float) -> void:
	if fresh:
		fresh = false
		idx_tex.update(idx)
	if check_at > 0.0 and not drag:
		check_at -= dt
		if check_at <= 0.0:
			_check()
			var bad := problems.filter(func(q: Array) -> bool: return q[1])
			issues.text = "Map is ready to play" if problems.is_empty() else "   |   ".join(PackedStringArray(problems.map(func(q: Array) -> String: return q[0])))
			issues.add_theme_color_override("font_color", Color8(170, 0, 0) if bad.size() > 0 else Color8(0, 100, 0))
	if get_viewport().gui_get_focus_owner() is LineEdit or not find_children("dialog*", "", false, false).is_empty():
		return
	var v := Vector2(float(Input.is_key_pressed(KEY_LEFT)) - float(Input.is_key_pressed(KEY_RIGHT)), float(Input.is_key_pressed(KEY_UP)) - float(Input.is_key_pressed(KEY_DOWN)))
	if v != Vector2.ZERO:
		off += v * 700.0 * dt
		_place()
	over.queue_redraw()

func _draw_over() -> void:
	var o := off.round()
	var full := Rect2(o, Vector2(w, h) * zoom)
	if grid and zoom >= 10.0:
		var c := Color(0, 0, 0, 0.22)
		for x in range(maxi(0, int(-o.x / zoom)), mini(w, int((canvas.size.x - o.x) / zoom) + 1) + 1):
			over.draw_line(o + Vector2(x * zoom, 0), o + Vector2(x * zoom, full.size.y), c)
		for y in range(maxi(0, int(-o.y / zoom)), mini(h, int((canvas.size.y - o.y) / zoom) + 1) + 1):
			over.draw_line(o + Vector2(0, y * zoom), o + Vector2(full.size.x, y * zoom), c)
	over.draw_rect(full, Color(1, 1, 1, 0.5), false, 1.0)
	var mid := full.get_center()
	var axis := Color(1, 1, 0, 0.8)
	if symmetry == LEFT_RIGHT or symmetry == FOUR:
		over.draw_dashed_line(Vector2(mid.x, o.y), Vector2(mid.x, full.end.y), axis, 2.0, 8.0)
	if symmetry == TOP_BOTTOM or symmetry == FOUR:
		over.draw_dashed_line(Vector2(o.x, mid.y), Vector2(full.end.x, mid.y), axis, 2.0, 8.0)
	if symmetry == ROTATE:
		over.draw_arc(mid, 14.0, 0.4, TAU - 0.4, 24, axis, 2.0, true)
	var cow := Game.sprite("cow") # the base texture looks a lot like grass: draw a cow on it
	for c in base_cells:
		var q := Rect2(o + Vector2(c) * zoom, Vector2.ONE * zoom)
		over.draw_rect(q, Color(0.6, 1, 0.3), false, 2.0)
		var z := Vector2(zoom, zoom * cow.get_height() / cow.get_width()) * 0.9
		over.draw_texture_rect(cow, Rect2(q.get_center() - z / 2, z), false)
	for c in marks:
		over.draw_arc(o + (Vector2(c) + Vector2(0.5, 0.5)) * zoom, maxf(8.0, zoom * 0.7), 0, TAU, 24, Color.RED, 3.0, true)
	if sel.has_area():
		over.draw_rect(Rect2(o + Vector2(sel.position) * zoom, Vector2(sel.size) * zoom), Color(1, 1, 1, 0.2))
		over.draw_rect(Rect2(o + Vector2(sel.position) * zoom, Vector2(sel.size) * zoom), Color.WHITE, false, 2.0)
	var mouse := canvas.get_local_mouse_position()
	if not Rect2(Vector2.ZERO, canvas.size).has_point(mouse):
		return
	var m := _cell(mouse)
	match tool:
		BRUSH:
			for q: Array in _twins(m, 0):
				var a := Rect2i(q[0], Vector2i.ONE).grow_individual(brush / 2, brush / 2, (brush - 1) / 2, (brush - 1) / 2)
				if q[0] != m:
					a = Rect2i(q[0], Vector2i.ONE).grow_individual((brush - 1) / 2 if q[0].x != m.x else brush / 2, (brush - 1) / 2 if q[0].y != m.y else brush / 2, brush / 2 if q[0].x != m.x else (brush - 1) / 2, brush / 2 if q[0].y != m.y else (brush - 1) / 2)
				over.draw_rect(Rect2(o + Vector2(a.position) * zoom, Vector2(a.size) * zoom), Color.WHITE if q[0] == m else axis, false, 2.0)
		RECT:
			var a := Rect2i(from, Vector2i.ZERO).expand(m) if drag else Rect2i(m, Vector2i.ZERO)
			over.draw_rect(Rect2(o + Vector2(a.position) * zoom, Vector2(a.size + Vector2i.ONE) * zoom), Color.WHITE, false, 2.0)
		PASTE:
			var p := m - Vector2i(clip.w, clip.h) / 2
			for i in mini(clip.cells.size(), 4000):
				var v: int = clip.cells[i]
				over.draw_set_transform(o + (Vector2(p + Vector2i(i % clip.w, i / clip.w)) + Vector2(0.5, 0.5)) * zoom, -(v % 4) * PI / 2, Vector2.ONE * zoom / 48.0)
				over.draw_texture(icons[v >> 2], Vector2(-24, -24), Color(1, 1, 1, 0.8))
			over.draw_set_transform(Vector2.ZERO)
			over.draw_rect(Rect2(o + Vector2(p) * zoom, Vector2(clip.w, clip.h) * zoom), Color.WHITE, false, 2.0)
		_:
			over.draw_rect(Rect2(o + Vector2(m) * zoom, Vector2.ONE * zoom), Color.WHITE, false, 2.0)

# ------------------------------------------------------------------ mouse
func _value() -> int:
	return tile * 4 + (randi() % 4 if random_turn else turn)

func _stamp(c: Vector2i) -> void:
	for y in brush:
		for x in brush:
			put(c + Vector2i(x, y) - Vector2i.ONE * (brush / 2), _value())

## No tiles are skipped, however fast the mouse moves.
func _stroke_to(c: Vector2i) -> void:
	var d := (c - last).abs()
	var n := maxi(d.x, d.y)
	for i in n:
		_stamp(Vector2i((Vector2(last).lerp(Vector2(c), float(i + 1) / n)).round()))
	last = c

func _mouse(e: InputEvent) -> void:
	if e is InputEventMouseMotion:
		var c := _cell(e.position)
		status.text = "%d, %d   %s" % [c.x, c.y, Game.textures[at(c) >> 2][0]] if inside(c) else ""
		if panning:
			off += e.relative
			_place()
		elif drag:
			if tool == BRUSH:
				_stroke_to(c)
			elif tool == SELECT:
				_drag_select(c)
		return
	if not (e is InputEventMouseButton):
		return
	var c := _cell(e.position)
	match e.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if e.pressed:
				_zoom_at(e.position, 1.2 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.2)
		MOUSE_BUTTON_MIDDLE:
			panning = e.pressed
		MOUSE_BUTTON_RIGHT:
			if e.pressed and tool == PASTE:
				_select_tool(SELECT)
			elif e.pressed and inside(c):
				turn = at(c) % 4
				_select_tile(at(c) >> 2)
		MOUSE_BUTTON_LEFT:
			if Input.is_key_pressed(KEY_SPACE):
				panning = e.pressed
			elif e.pressed:
				_press(c)
			else:
				panning = false
				if drag:
					_release(c, e.shift_pressed)

func _press(c: Vector2i) -> void:
	canvas.grab_focus()
	stroke = {}
	from = c
	last = c
	match tool:
		BRUSH:
			drag = true
			_stamp(c)
		RECT, SELECT:
			drag = true
			sel = Rect2i()
		FILL:
			_flood(c)
			_commit()
		PASTE:
			var p := c - Vector2i(clip.w, clip.h) / 2
			for i in clip.cells.size():
				put(p + Vector2i(i % clip.w, i / clip.w), clip.cells[i])
			_commit()

func _drag_select(c: Vector2i) -> void:
	var a := Rect2i(from, Vector2i.ZERO).expand(c)
	a.size += Vector2i.ONE
	sel = a.intersection(Rect2i(0, 0, w, h))

func _release(c: Vector2i, hollow: bool) -> void:
	drag = false
	if tool == RECT:
		var a := Rect2i(from, Vector2i.ZERO).expand(c)
		for y in range(maxi(a.position.y, 0), mini(a.end.y, h - 1) + 1):
			for x in range(maxi(a.position.x, 0), mini(a.end.x, w - 1) + 1):
				if not hollow or x == a.position.x or y == a.position.y or x == a.end.x or y == a.end.y:
					put(Vector2i(x, y), _value())
	elif tool == SELECT:
		_drag_select(c)
	_commit()

func _flood(c: Vector2i) -> void:
	if not inside(c):
		return
	var t := at(c) >> 2
	if t == tile and not random_turn:
		return
	var seen := {c: true}
	var todo: Array[Vector2i] = [c]
	while todo.size() > 0:
		var q: Vector2i = todo.pop_back()
		for d: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n := q + d
			if inside(n) and not seen.has(n) and at(n) >> 2 == t:
				seen[n] = true
				todo.append(n)
	for q: Vector2i in seen:
		put(q, _value())

# ------------------------------------------------------------------ selection
func _grab() -> void:
	var out := PackedInt32Array()
	for y in sel.size.y:
		for x in sel.size.x:
			out.append(at(sel.position + Vector2i(x, y)))
	clip = {"w": sel.size.x, "h": sel.size.y, "cells": out}

func _turned(q: Dictionary) -> Dictionary: ## counterclockwise
	var out := PackedInt32Array()
	for y in q.w:
		for x in q.h:
			out.append(_spin(q.cells[x * q.w + (q.w - 1 - y)], 1))
	return {"w": q.h, "h": q.w, "cells": out}

func _mirrored(q: Dictionary) -> Dictionary:
	var out := PackedInt32Array()
	for y in q.h:
		for x in q.w:
			out.append(_mirror_x(q.cells[y * q.w + (q.w - 1 - x)]))
	return {"w": q.w, "h": q.h, "cells": out}

func _erase_selection() -> void:
	stroke = {}
	for y in sel.size.y:
		for x in sel.size.x:
			put(sel.position + Vector2i(x, y), randi() % 4)
	_commit()

# ------------------------------------------------------------------ keyboard
func _unhandled_key_input(e: InputEvent) -> void:
	if not e.is_pressed() or not find_children("dialog*", "", false, false).is_empty():
		if e.is_pressed() and (e as InputEventKey).keycode == KEY_ESCAPE:
			find_children("dialog*", "", false, false)[-1].queue_free()
			get_viewport().set_input_as_handled()
		return
	var k: Key = (e as InputEventKey).keycode
	if (e as InputEventKey).is_command_or_control_pressed():
		match k:
			KEY_Z: _step(redo, undo, false) if e.shift_pressed else _step(undo, redo, true)
			KEY_Y: _step(redo, undo, false)
			KEY_S: _save()
			KEY_O: _open()
			KEY_N: _new()
			KEY_A:
				_select_tool(SELECT)
				sel = Rect2i(0, 0, w, h)
			KEY_C, KEY_X:
				if sel.has_area():
					_grab()
					if k == KEY_X:
						_erase_selection()
			KEY_V:
				if not clip.is_empty():
					_select_tool(PASTE)
		get_viewport().set_input_as_handled()
		return
	match k:
		KEY_R: _turn()
		KEY_M:
			if tool == PASTE:
				clip = _mirrored(clip)
			elif sel.has_area():
				_grab()
				clip = _mirrored(clip)
				_select_tool(PASTE)
		KEY_DELETE, KEY_BACKSPACE:
			if sel.has_area():
				_erase_selection()
		KEY_H:
			var g: Button = find_children("grid", "", true, false)[0]
			g.button_pressed = not g.button_pressed
		KEY_F, KEY_HOME: _fit()
		KEY_F5: _test()
		KEY_ESCAPE:
			if tool == PASTE:
				_select_tool(SELECT)
			elif sel.has_area():
				sel = Rect2i()
			else:
				_leave()
		_:
			var i := TOOL_KEYS.find(k)
			if i >= 0:
				_select_tool(i)

# ------------------------------------------------------------------ dialogs and files
func _dialog(t: String, wide: float, high: float) -> VBoxContainer:
	var shade := ColorRect.new()
	shade.name = "dialog"
	shade.color = Color(0, 0, 0, 0.35)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(shade, true)
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", Classic.box(Classic.FACE, false))
	shade.add_child(p)
	p.size = Vector2(wide, high)
	p.position = ((size - p.size) / 2).floor()
	var bar := ColorRect.new()
	bar.color = Color8(10, 36, 106)
	bar.position = Vector2(3, 3)
	bar.size = Vector2(wide - 6, 20)
	p.add_child(bar)
	var l := _lbl(bar, t)
	l.position = Vector2(5, 1)
	l.add_theme_font_override("font", Classic.font(true))
	l.add_theme_color_override("font_color", Color.WHITE)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.position = Vector2(14, 34)
	box.size = Vector2(wide - 28, high - 46)
	p.add_child(box)
	return box

func _ask(t: String, msg: String, choices: Array) -> void:
	var box := _dialog(t, 380, 128)
	var l := _lbl(box, msg)
	l.size_flags_vertical = SIZE_EXPAND_FILL
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(row)
	var shade := box.get_parent().get_parent()
	for c: Array in choices:
		_btn(row, c[0], "", func() -> void:
			shade.queue_free()
			if c.size() > 1:
				c[1].call(), 88)

## Asks first if there are unsaved changes.
func _guard(f: Callable) -> void:
	if not dirty:
		f.call()
		return
	_ask("Unsaved changes", "Save the changes to this map first?", [["Save", func() -> void:
		if _save_now():
			f.call()], ["Don't save", f], ["Cancel"]])

func _leave() -> void:
	_guard(func() -> void:
		Game.edit_state = {}
		get_tree().change_scene_to_file("res://scenes/menu.tscn"))

func _new() -> void:
	_guard(func() -> void:
		name_box.text = ""
		_blank(30, 30)
		_fit())

func _open() -> void:
	_guard(func() -> void:
		Game.scan_maps()
		var box := _dialog("Open map", 340, 420)
		var list := ItemList.new()
		list.size_flags_vertical = SIZE_EXPAND_FILL
		box.add_child(list)
		var own := Game.custom.keys()
		own.sort()
		for n: String in own:
			list.set_item_metadata(list.add_item(n), n)
		for n in Game.map_list():
			if not Game.custom.has(n):
				var i := list.add_item("%s   (original)" % n)
				list.set_item_metadata(i, n)
				list.set_item_custom_fg_color(i, Color8(90, 90, 90))
		_lbl(box, "Original maps open as a copy.")
		var shade := box.get_parent().get_parent()
		var go := func(i: int) -> void:
			var n: String = list.get_item_metadata(i)
			_load_text(Game.map_text(n))
			opened = n.trim_suffix(" *") if Game.custom.has(n) else ""
			name_box.text = opened if opened != "" else "My " + n
			shade.queue_free()
		list.item_activated.connect(go)
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_END
		box.add_child(row)
		_btn(row, "Open", "", func() -> void:
			if list.is_anything_selected():
				go.call(list.get_selected_items()[0]), 88)
		_btn(row, "Cancel", "", shade.queue_free, 88))

func _save() -> void:
	_save_now()

func _save_now(force := false) -> bool:
	var n := name_box.text.strip_edges().trim_suffix(".map").strip_edges()
	if n == "":
		name_box.grab_focus()
		_ask("Save", "Type a name for the map first.", [["OK"]])
		return false
	if not n.is_valid_filename() or n.ends_with("."):
		_ask("Save", "That name contains characters a file cannot have.", [["OK"]])
		return false
	if Game.builtin_exists(n):
		_ask("Save", "An original map has this name, choose another one.", [["OK"]])
		return false
	if Game.map_error(text()) != "":
		_ask("Save", "This map cannot be played: %s." % Game.map_error(text()), [["OK"]])
		return false
	var dir := Game.maps_dir()
	var path := dir.path_join(n + ".map")
	if n != opened and FileAccess.file_exists(path) and not force:
		_ask("Save", "\"%s\" already exists. Replace it?" % n, [["Replace", func() -> void: _save_now(true)], ["Cancel"]])
		return false
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_ask("Save", "Could not write to the maps folder.", [["OK"]])
		return false
	f.store_string(text())
	f.close()
	opened = n
	name_box.text = n
	name_box.release_focus()
	dirty = false
	Game.scan_maps()
	Game.o.map = n
	status.text = "Saved: " + n
	return true

## Plays the map right away; Esc in the match returns here and nothing is lost.
func _test() -> void:
	var e := Game.map_error(text())
	if e != "":
		_ask("Test", "This map cannot be played: %s." % e, [["OK"]])
		return
	var bases := 0
	for v in cells:
		if Game.textures[v >> 2][1] == MapData.BASE:
			bases += 1
	var run := func(mode: int) -> void:
		Game.edit_state = {"w": w, "h": h, "cells": cells, "opened": opened, "undo": undo, "redo": redo, "symmetry": symmetry, "tile": tile, "turn": turn, "title": name_box.text, "dirty": dirty}
		Game.remote_map = {"name": "Test", "text": text()}
		Game._bases.erase("Test")
		Game.testing = mode
		Game.two_players = false
		get_tree().change_scene_to_file("res://scenes/match.tscn")
	if bases >= 2:
		_ask("Test", "Which mode do you want to try?", [["Deathmatch", run.bind(0)], ["Cow", run.bind(2)], ["Cancel"]])
	else:
		run.call(0)
