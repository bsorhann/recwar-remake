extends Control
## The original RecWar main window (661 x 480): every control in its place.

const SIZE := Vector2i(661, 480)
var box: Control
var who := 0 ## edited in the right panel: 0-1 players, 2+ bots
var opts: Array[Control] = []
var show_opts := false
var show_bots := false
var help: Label
var glyph: TextureRect
var bases_chk: CheckBox
var limit_lbl: Label
var list: ItemList
var name_box: LineEdit
var type_box: OptionButton
var pat_box: OptionButton
var swatch: ColorRect
var who_lbl: Label
var who_btn: Button
var bot_pick: OptionButton
var bot_btn: Button
var opt_btn: Button
var hue: TextureRect
var sat: TextureRect
var bri: TextureRect
var marks: Control
var tank: Control
var team_i := 0
var hull := Sprite2D.new()
var tur := Sprite2D.new()
var filling := false
var game: Node2D ## the match, if the menu was opened on top of one
var back_btn: Button

func _ready() -> void:
	Game.scan_maps()
	Game.virtual_size(SIZE)
	theme = Classic.theme()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(bg)
	box = Control.new()
	box.size = SIZE
	add_child(box)
	resized.connect(func() -> void: box.position = ((size - Vector2(SIZE)) / 2).floor())
	box.position = ((size - Vector2(SIZE)) / 2).floor()
	var back := TextureRect.new()
	back.texture = Game.sprite("menu_back")
	back.position = Vector2(68, 0)
	back.mouse_filter = MOUSE_FILTER_IGNORE
	box.add_child(back)
	_left()
	_options()
	_player_panel()
	_game_panel()
	_refresh()
	Net.failed.connect(_net_failed)
	Net.rooms_changed.connect(_net_rooms)
	Net.lan.found_changed.connect(_net_rooms)
	tree_exiting.connect(func() -> void: Net.lan.search(false))
	Net.entered.connect(func() -> void:
		get_tree().paused = false
		if Net.host:
			get_tree().change_scene_to_file("res://scenes/match.tscn"))
	if Net.notice != "":
		if Net.state == "online":
			_net_list()
		_dialog("RecWar", Net.notice, 330, 124)
		Net.notice = ""

func _put(c: Control, x: float, y: float, w: float, h: float, hint := "") -> Control:
	box.add_child(c)
	c.position = Vector2(x, y)
	c.size = Vector2(w, h)
	c.tooltip_text = hint
	return c

func _label(t: String, x: float, y: float, px := 11, bold := false, hint := "") -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", px)
	if bold:
		l.add_theme_font_override("font", Classic.font(true))
	l.mouse_filter = MOUSE_FILTER_PASS if hint != "" else MOUSE_FILTER_IGNORE
	_put(l, x, y, 0, 0, hint)
	return l

func _button(t: String, x: float, y: float, w: float, h: float, f: Callable, big := false) -> Button:
	var b := Button.new()
	b.text = t
	b.clip_text = true
	if big:
		b.add_theme_font_size_override("font_size", 24)
		b.add_theme_font_override("font", Classic.font(true))
	b.pressed.connect(f)
	_put(b, x, y, w, h)
	return b

func _check(t: String, x: float, y: float, w: float, key: String, hint := "", flip := false) -> CheckBox:
	var c := CheckBox.new()
	c.text = t
	c.button_pressed = Game.o[key] != flip
	c.toggled.connect(func(on: bool) -> void:
		Game.o[key] = on != flip)
	_put(c, x, y, w, 17, hint)
	return c

## A text box with small up/down buttons.
func _updown(x: float, y: float, a: int, b: int, key: String, hint := "") -> Array[Control]:
	var e := LineEdit.new()
	e.text = str(Game.o[key])
	e.text_changed.connect(func(s: String) -> void:
		if s.is_valid_int():
			Game.o[key] = clampi(int(s), a, b))
	_put(e, x, y, 41, 21, hint)
	var out: Array[Control] = [e]
	for i in 2:
		var u := Button.new()
		u.pressed.connect(func() -> void:
			Game.o[key] = clampi(int(Game.o[key]) + (1 if i == 0 else -1), a, b)
			e.text = str(Game.o[key]))
		u.draw.connect(func() -> void:
			var c := u.size / 2
			var d := -2.0 if i == 0 else 2.0
			u.draw_colored_polygon(PackedVector2Array([c + Vector2(-3, -d / 2), c + Vector2(3, -d / 2), c + Vector2(0, d)]), Color.BLACK))
		_put(u, x + 41, y + i * 10.5, 15, 10.5)
		out.append(u)
	return out

# ------------------------------------------------------------------ left buttons
func _left() -> void:
	var ys := [8, 80, 152, 224]
	var tips := ["Start", "Start splitscreen", "Start network game", "Start splitscreen network game"]
	for i in 4:
		var b := _button("", 8, ys[i], 153, 57, _start.bind(i))
		b.mouse_entered.connect(_hover.bind(tips[i], ys[i]))
		b.mouse_exited.connect(func() -> void: help.visible = false)
		b.draw.connect(_draw_glyph.bind(b, i))
	opt_btn = _button("OPTIONS", 8, 295, 153, 57, func() -> void:
		show_opts = not show_opts
		_refresh(), true)
	var in_net: bool = game != null and game.net != null
	var out := _button("LEAVE GAME" if in_net else "EXIT", 8, 416, 153, 57, func() -> void:
		Game.save()
		if in_net:
			Net.leave()
			Net._to_menu()
		else:
			get_tree().quit(), true)
	if in_net:
		out.add_theme_font_size_override("font_size", 18)
	if game:
		back_btn = _button("CONTINUE", 8, 356, 153, 55, func() -> void: game.close_menu(), true)
		back_btn.add_theme_font_size_override("font_size", 20)
		back_btn.tooltip_text = "Esc"
	help = _label("Start", 168, 24, 16, true)
	help.visible = false

func _hover(t: String, y: int) -> void:
	help.text = t
	help.position.y = y + 18
	help.visible = not show_opts

func _draw_glyph(b: Button, i: int) -> void:
	var spots: Array = [[Vector2(72, 28)], [Vector2(50, 28), Vector2(102, 28)], [Vector2(48, 28)], [Vector2(28, 28), Vector2(74, 28)]][i]
	for k in spots.size():
		_mini(b, spots[k], k)
	if i > 1:
		b.draw_texture_rect(Game.sprite("glyph_net"), Rect2(104, 12, 32, 32), false)

func _mini(b: CanvasItem, p: Vector2, k: int) -> void:
	var d: Array = Game.players[k]
	var g: Dictionary = Vehicle.GEO[d[1]]
	for t in 2:
		var tex := Game.sprite(Game.VKEY[d[1]] + ("_turret" if t else ""))
		var s := tex.get_size() / 4.0
		var at := p - Vector2(s.x / 2 - (0.5 - g.p) * g.l, s.y / 2) if t == 0 else p + (g.at as Vector2) + Vector2((0.5 - g.tp) * g.tl - s.x / 2, -s.y / 2)
		# buttons have no shader: multiply by the team colour instead of the blue paint
		b.draw_texture_rect(_tinted(Game.VKEY[d[1]] + ("_turret" if t else ""), Game.color(d[3])), Rect2(at, s), false)

static var _tint_cache := {}
func _tinted(n: String, c: Color) -> Texture2D:
	var k := n + c.to_html()
	if not _tint_cache.has(k):
		var im := Game.sprite(n).get_image()
		if im.is_compressed():
			im.decompress()
		for y in im.get_height():
			for x in im.get_width():
				var q := im.get_pixel(x, y)
				if q.b > 0.05 and q.b - maxf(q.r, q.g) > q.b * 0.3:
					im.set_pixel(x, y, Color(c.r * q.b, c.g * q.b, c.b * q.b, q.a))
		_tint_cache[k] = ImageTexture.create_from_image(im)
	return _tint_cache[k]

func _start(i: int) -> void:
	if (i == 1 or i == 3) and Game.missing_key(1) >= 0:
		_dialog("RecWar", "Player 2 has no key for '%s'.\nSet it in Options > Configure controls." % Game.ACTIONS[Game.missing_key(1)], 340, 118)
		return
	if game and game.net:
		_dialog("RecWar", "You are in a network game.\nPress LEAVE GAME first.", 300, 118)
		return
	if i >= 2:
		Game.two_players = i == 3
		_net_list()
		return
	if Game.o.mode == Game.Mode.COW and Game.bases_of(Game.o.map) < 2:
		_dialog("RecWar", "Select a level", 240, 110)
		return
	Game.two_players = i == 1
	Game.save()
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/match.tscn")

# ------------------------------------------------------------------ options
func _options() -> void:
	var n := box.get_child_count()
	var fr := ReferenceRect.new()
	fr.editor_only = false
	fr.border_color = Color8(192, 192, 192)
	_put(fr, 216, 48, 217, 425)
	fr.mouse_filter = MOUSE_FILTER_IGNORE
	var tip := "The amount of armor of the vehicles: 200% means twice as hard to kill/die"
	_label("Armor:", 224, 56, 11, false, tip)
	var pct := _label("%d %%" % Game.o.armor, 384, 56, 11, false, tip)
	var bar := HScrollBar.new()
	bar.min_value = 1
	bar.max_value = 550
	bar.page = 50
	bar.step = 1
	bar.value = Game.o.armor
	bar.value_changed.connect(func(v: float) -> void:
		Game.o.armor = int(v)
		pct.text = "%d %%" % v)
	_put(bar, 272, 56, 105, 16, tip)
	_check("Tank indicators", 224, 80, 97, "indicators", "Show positions of vehicles at the sides of the screen")
	_check("Show names", 328, 80, 97, "names")
	_button("Display and sound...", 224, 110, 201, 25, _display_config)
	_check("No shadows", 224, 176, 97, "shadows", "Don't draw shadows and cow alarms; this will make the game run faster", true)
	_check("Player 2 left side of screen", 224, 200, 170, "left", "When playing splitscreen, show player 2 left and player 1 right")
	_check("Cycle levels", 224, 224, 97, "cycle", "When a level is finished, go to next level")
	_button("Configure controls", 224, 280, 97, 25, _key_config)
	bot_btn = _button("Configure Bots", 328, 280, 97, 25, func() -> void:
		show_bots = not show_bots
		who = 2 if show_bots else 0
		_refresh())
	_label("Taunts:", 224, 312)
	for i in 2:
		var e := TextEdit.new()
		e.text = "\n".join(PackedStringArray(Game.taunts[i]))
		e.text_changed.connect(func() -> void:
			var l := Array(e.text.split("\n"))
			l.resize(4)
			Game.taunts[i] = l.map(func(z: Variant) -> String: return "" if z == null else z))
		_put(e, 224, 328 + i * 72, 201, 65, "Player %d's list of insults" % (i + 1))
	for i in range(n, box.get_child_count()):
		opts.append(box.get_child(i))

# ------------------------------------------------------------------ player panel
func _player_panel() -> void:
	who_lbl = _label("Player 1:", 464, 8, 16, true)
	who_btn = _button("Set Player 2", 552, 8, 97, 21, func() -> void:
		who = 1 - who if who < 2 else 0
		show_bots = false
		_refresh())
	bot_pick = OptionButton.new()
	bot_pick.item_selected.connect(func(i: int) -> void:
		who = i + 2
		_refresh())
	_put(bot_pick, 464, 8, 185, 21)
	hue = _picker(480, 32, 152, 16)
	bri = _picker(464, 32, 16, 89)
	sat = _picker(632, 32, 16, 89)
	tank = Control.new()
	tank.clip_contents = true
	_put(tank, 512, 50, 89, 73)
	tank.mouse_filter = MOUSE_FILTER_IGNORE
	for s: Sprite2D in [hull, tur]:
		s.scale = Vector2(0.25, 0.25)
		tank.add_child(s)
	marks = Control.new()
	marks.mouse_filter = MOUSE_FILTER_IGNORE
	_put(marks, 0, 0, 0, 0)
	marks.draw.connect(_draw_marks)
	type_box = OptionButton.new()
	for q in Game.VEHICLES:
		type_box.add_item(q)
	type_box.item_selected.connect(func(i: int) -> void:
		Game.players[who][1] = i
		_refresh())
	_put(type_box, 464, 128, 89, 21)
	pat_box = OptionButton.new()
	for q in Game.PATTERNS:
		pat_box.add_item(q)
	pat_box.item_selected.connect(func(i: int) -> void:
		Game.players[who][2] = i
		_refresh())
	_put(pat_box, 560, 128, 89, 21)
	name_box = LineEdit.new()
	name_box.max_length = 24
	name_box.text_changed.connect(func(s: String) -> void: Game.players[who][0] = s)
	_put(name_box, 464, 152, 89, 21)
	swatch = ColorRect.new()
	_put(swatch, 560, 152, 73, 21)
	for i in 2:
		var u := Button.new()
		u.pressed.connect(func() -> void:
			team_i = posmod(team_i + (1 if i == 0 else -1), Game.TEAMS.size())
			Game.players[who][3] = (Game.TEAMS[team_i][1] as Array).duplicate()
			_refresh())
		u.draw.connect(func() -> void:
			var c := u.size / 2
			var d := -2.0 if i == 0 else 2.0
			u.draw_colored_polygon(PackedVector2Array([c + Vector2(-3, -d / 2), c + Vector2(3, -d / 2), c + Vector2(0, d)]), Color.BLACK))
		_put(u, 633, 152 + i * 10.5, 15, 10.5, "Team colors")
	_button("Random", 560, 176, 89, 21, func() -> void:
		var p: Array = Game.players[who]
		p[2] = randi() % 8
		p[3] = [randi() % 1536, 128 + randi() % 128, 128 + randi() % 256]
		p[4] = [randi() % 1536, randi() % 256, randi() % 512]
		_refresh())

## Colour bar: left button sets the main colour, right button the pattern colour.
func _picker(x: float, y: float, w: float, h: float) -> TextureRect:
	var t := TextureRect.new()
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.gui_input.connect(func(e: InputEvent) -> void:
		var b := 0
		if e is InputEventMouseButton and e.pressed:
			b = e.button_index
		elif e is InputEventMouseMotion:
			b = 1 if e.button_mask & 1 else (2 if e.button_mask & 2 else 0)
		if b != 1 and b != 2:
			return
		var c: Array = Game.players[who][3 if b == 1 else 4]
		var q := (e.position as Vector2).clamp(Vector2.ZERO, Vector2(w, h))
		if t == hue:
			c[0] = int(q.x / w * 1535)
		elif t == sat:
			c[1] = int((1.0 - q.y / h) * 255)
		else:
			c[2] = int((1.0 - q.y / h) * 511)
		_refresh())
	_put(t, x, y, w, h, "Left button: main color, right button: pattern color")
	return t

func _draw_marks() -> void:
	for i in [4, 3]:
		var c: Array = Game.players[who][i]
		var col := Color.WHITE if i == 3 else Color.BLACK
		marks.draw_rect(Rect2(480 + c[0] / 1535.0 * 152 - 1, 32, 2, 16), col)
		marks.draw_rect(Rect2(632, 32 + (1.0 - c[1] / 255.0) * 87, 16, 2), col)
		marks.draw_rect(Rect2(464, 32 + (1.0 - c[2] / 511.0) * 87, 16, 2), col)

func _bars() -> void:
	var c: Array = Game.players[who][3]
	var a := Image.create(152, 1, false, Image.FORMAT_RGB8)
	for x in 152:
		a.set_pixel(x, 0, Game.color([x * 1535 / 151, c[1], c[2]]))
	hue.texture = ImageTexture.create_from_image(a)
	for k in 2:
		var im := Image.create(1, 89, false, Image.FORMAT_RGB8)
		for y in 89:
			var f := 1.0 - y / 88.0
			im.set_pixel(0, y, Game.color([c[0], int(f * 255), c[2]] if k == 0 else [c[0], c[1], int(f * 511)]))
		(sat if k == 0 else bri).texture = ImageTexture.create_from_image(im)

# ------------------------------------------------------------------ game panel
func _game_panel() -> void:
	glyph = TextureRect.new()
	glyph.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_put(glyph, 464, 208, 64, 64)
	var g := ButtonGroup.new()
	var names := ["Deathmatch", "Team War", "Capture The Cow"]
	for i in 3:
		var r := CheckBox.new()
		r.text = names[i]
		r.button_group = g
		r.button_pressed = Game.o.mode == i
		r.pressed.connect(func() -> void:
			Game.o.mode = i
			_levels()
			_refresh())
		_put(r, 544, 216 + i * 16, 110, 16)
	bases_chk = _check("Use bases", 544, 264, 90, "bases")
	_label("Level:", 544, 288)
	var dir := _button("Maps...", 602, 286, 47, 17, _open_maps)
	dir.tooltip_text = "Open the folder for your own levels"
	_button("Map editor", 464, 304, 74, 25, func() -> void:
		if game:
			_dialog("RecWar", "Finish this game first, then open the editor\nfrom the main menu.", 330, 118)
			return
		Game.save()
		get_tree().change_scene_to_file("res://scenes/editor.tscn")).tooltip_text = "Make your own levels"
	list = ItemList.new()
	list.item_selected.connect(func(i: int) -> void: Game.o.map = list.get_item_text(i))
	_put(list, 544, 304, 105, 105)
	_label("Bots:", 544, 420)
	_updown(592, 416, 0, 63, "bots")
	limit_lbl = _label("Frag limit:", 544, 452)
	_updown(592, 448, 1, 1000, "frags")
	_levels()

## Folder for your own maps: put .map files here, the list refreshes itself.
func _open_maps() -> void:
	var dir := Game.maps_dir()
	if DirAccess.make_dir_recursive_absolute(dir) != OK and not DirAccess.dir_exists_absolute(dir):
		_dialog("RecWar", "The maps folder could not be created.", 300, 110)
		return
	OS.shell_open(ProjectSettings.globalize_path(dir))

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and list:
		var n := Game.custom.hash()
		Game.scan_maps()
		if Game.custom.hash() != n:
			_levels()

func _levels() -> void:
	list.clear()
	for m in Game.map_list():
		if Game.o.mode != Game.Mode.COW or Game.bases_of(m) >= 2:
			list.add_item(m)
			if m == Game.o.map:
				list.select(list.item_count - 1)
	if Game.o.mode == Game.Mode.DEATHMATCH:
		list.add_item(Game.CREDITS)
		if Game.o.map == Game.CREDITS:
			list.select(list.item_count - 1)
	if not list.is_anything_selected():
		list.select(0)
		Game.o.map = list.get_item_text(0)
	list.ensure_current_is_visible.call_deferred()

func _refresh() -> void:
	for c in opts:
		c.visible = show_opts
	opt_btn.add_theme_font_size_override("font_size", 16 if show_opts else 24)
	opt_btn.text = "HIDE OPTIONS" if show_opts else "OPTIONS"
	bot_btn.text = "Hide botconfig" if show_bots else "Configure Bots"
	if not show_opts and show_bots:
		show_bots = false
		who = 0
	who_lbl.visible = not show_bots
	who_btn.visible = not show_bots
	bot_pick.visible = show_bots
	who_lbl.text = "Player %d:" % (who + 1)
	who_btn.text = "Set Player %d" % (2 - who)
	if show_bots:
		bot_pick.clear()
		for i in range(2, Game.players.size()):
			bot_pick.add_item("Bot %d: %s" % [i - 1, Game.players[i][0]])
		bot_pick.select(who - 2)
	var p: Array = Game.players[who]
	if name_box.text != p[0]:
		name_box.text = p[0]
	type_box.select(p[1])
	pat_box.select(p[2])
	swatch.color = Game.color(p[3])
	_bars()
	marks.queue_redraw()
	var geo: Dictionary = Vehicle.GEO[p[1]]
	hull.texture = Game.sprite(Game.VKEY[p[1]])
	hull.offset.x = (0.5 - geo.p) * geo.l * 4.0
	hull.material = load("res://scripts/match.gd").paint(Game.color(p[3]), Game.color(p[4]), p[1], p[2])
	tur.texture = Game.sprite(Game.VKEY[p[1]] + "_turret")
	tur.offset.x = (0.5 - geo.tp) * geo.tl * 4.0
	tur.material = load("res://scripts/match.gd").paint(Game.color(p[3]), Game.color(p[4]), p[1], 0)
	glyph.texture = Game.sprite(["glyph_dm", "glyph_team", "glyph_ctc"][Game.o.mode])
	bases_chk.visible = Game.o.mode == Game.Mode.TEAM
	limit_lbl.text = "Cow limit:" if Game.o.mode == Game.Mode.COW else "Frag limit:"
	for c in box.get_children():
		if c is Button:
			c.queue_redraw()

func _process(dt: float) -> void:
	_net_tick(dt)
	# as in the original, a slowly turning vehicle whose turret turns twice as fast
	var a := Time.get_ticks_msec() / 30.0 / 256.0 * TAU
	var geo: Dictionary = Vehicle.GEO[Game.players[who][1]]
	hull.position = Vector2(44, 36)
	hull.rotation = a
	tur.position = hull.position + (geo.at as Vector2).rotated(a)
	tur.rotation = a * 2.0 if Game.players[who][1] == 0 else a

# ------------------------------------------------------------------ dialogs
func _dialog(title: String, text: String, w: float, h: float) -> Control:
	var shade := Control.new()
	shade.set_meta("dialog", true)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	shade.mouse_filter = MOUSE_FILTER_STOP
	add_child(shade)
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", Classic.box(Classic.FACE, false))
	p.size = Vector2(w, h)
	p.position = ((size - p.size) / 2).floor()
	shade.add_child(p)
	var bar := ColorRect.new()
	bar.color = Color8(10, 36, 106)
	bar.position = Vector2(3, 3)
	bar.size = Vector2(w - 6, 18)
	p.add_child(bar)
	var t := Label.new()
	t.text = title
	t.position = Vector2(4, 1)
	t.add_theme_font_override("font", Classic.font(true))
	t.add_theme_color_override("font_color", Color.WHITE)
	bar.add_child(t)
	if text != "":
		var l := Label.new()
		l.text = text
		l.add_theme_color_override("font_color", Color.BLACK)
		l.position = Vector2(20, 38)
		p.add_child(l)
		var b := Button.new()
		b.text = "OK"
		b.position = Vector2(w / 2 - 37, h - 36)
		b.pressed.connect(shade.queue_free)
		p.add_child(b)
		b.size = Vector2(75, 25)
	return p

## Modern display and sound settings. Every change is applied at once.
func _display_config() -> void:
	var p := _dialog("Display and sound", "", 330, 322)
	var y := [32]
	var label := func(t: String) -> void:
		var l := Label.new()
		l.text = t
		l.add_theme_color_override("font_color", Color.BLACK)
		l.position = Vector2(16, y[0] + 4)
		p.add_child(l)
	var pick := func(t: String, items: Array, sel: int, f: Callable, hint: String) -> OptionButton:
		label.call(t)
		var b := OptionButton.new()
		for q in items:
			b.add_item(q)
		b.select(sel)
		b.tooltip_text = hint
		b.item_selected.connect(func(i: int) -> void:
			f.call(i)
			Game.save())
		p.add_child(b)
		b.position = Vector2(134, y[0])
		b.size = Vector2(180, 21)
		y[0] += 27
		return b
	var screen := DisplayServer.screen_get_size()
	var wins := Game.WINDOWS.filter(func(v: Vector2i) -> bool: return screen.x <= 0 or (v.x <= screen.x and v.y <= screen.y))
	if wins.is_empty():
		wins = [Game.WINDOWS[0]]
	var wb: Array[OptionButton] = []
	var mode: OptionButton = pick.call("Display mode:", ["Windowed", "Borderless fullscreen", "Exclusive fullscreen"], Game.o.display, func(i: int) -> void:
		Game.o.display = i
		if i > 0:
			Game.o.last_full = i
		wb[0].disabled = i > 0, "Fullscreen always uses your monitor's own resolution. F11 switches at any time.")
	wb.append(pick.call("Window size:", wins.map(func(v: Vector2i) -> String: return "%d x %d" % [v.x, v.y]), maxi(0, wins.find(Game.o.window)), func(i: int) -> void:
		Game.o.window = wins[i], "Used in windowed mode"))
	wb[0].disabled = Game.o.display > 0
	pick.call("View distance:", ["Very close (640x480)", "Close (800x600)", "Original (1024x768)", "Far (1280x960)", "Very far (1600x1200)"], Game.o.res, func(i: int) -> void:
		Game.o.res = i, "How much of the level you can see. The picture stays sharp at every setting.")
	pick.call("VSync:", ["Off", "On", "Adaptive"], Game.o.vsync, func(i: int) -> void:
		Game.o.vsync = i, "On prevents tearing, Off has the lowest input delay")
	pick.call("FPS limit:", Game.FPS_CAPS.map(func(v: int) -> String: return "Unlimited" if v == 0 else str(v)), maxi(0, Game.FPS_CAPS.find(Game.o.fps_cap)), func(i: int) -> void:
		Game.o.fps_cap = Game.FPS_CAPS[i], "A limit keeps a laptop cooler and quieter")
	pick.call("Show FPS:", ["No", "Yes"], 1 if Game.o.show_fps else 0, func(i: int) -> void:
		Game.o.show_fps = i == 1, "")
	for q: Array in [["Master volume:", "volume"], ["Engine volume:", "engine"], ["Effects volume:", "effects"]]:
		label.call(q[0])
		var pct := Label.new()
		var bar := HScrollBar.new()
		bar.max_value = 1.1
		bar.page = 0.1
		bar.step = 0.05
		bar.value = Game.o[q[1]]
		pct.text = "%d %%" % roundi(Game.o[q[1]] * 100)
		pct.add_theme_color_override("font_color", Color.BLACK)
		bar.value_changed.connect(func(v: float) -> void:
			Game.o[q[1]] = v
			pct.text = "%d %%" % roundi(v * 100)
			Game.apply())
		p.add_child(bar)
		p.add_child(pct)
		bar.position = Vector2(134, y[0] + 2)
		bar.size = Vector2(140, 16)
		pct.position = Vector2(280, y[0] + 4)
		y[0] += 25
	var ok := Button.new()
	ok.text = "OK"
	ok.pressed.connect(func() -> void:
		Game.save()
		p.get_parent().queue_free())
	p.add_child(ok)
	ok.position = Vector2(127, 286)
	ok.size = Vector2(75, 25)

## The same key cannot be used twice: it moves to the new action and the old one becomes [NO KEY]. Nothing is saved while a key is missing.
func _key_config() -> void:
	var p := _dialog("Configure controls", "", 320, 424)
	var st := {"who": 0, "wait": -1}
	var work := [(Game.keys[0] as Array).duplicate(), (Game.keys[1] as Array).duplicate(), Game.pad_keys.duplicate()] # 2: gamepad
	var btns: Array[Button] = []
	var note := Label.new()
	note.position = Vector2(16, 350)
	note.size = Vector2(290, 30)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p.add_child(note)
	var tell := func(t: String, bad := true) -> void:
		note.text = t
		note.add_theme_color_override("font_color", Color8(190, 0, 0) if bad else Color.BLACK)
	var grab := Control.new()
	grab.set_script(load("res://scripts/key_grab.gd"))
	var sel_box := [null, null]
	var pad_row := Control.new()
	pad_row.position = Vector2(16, 324)
	p.add_child(pad_row)
	var show_keys := func() -> void:
		grab.waiting = st.wait >= 0
		grab.pad = st.who == 2
		Game.pad.capture = grab.waiting and grab.pad
		pad_row.visible = grab.pad
		for i in 2:
			sel_box[i].text = ["Set Player 1", "Set Player 2", "Set Gamepad"][[1 if st.who == 0 else 0, 1 if st.who == 2 else 2][i]]
		for i in btns.size():
			var k: int = work[st.who][i]
			btns[i].text = ("press a button..." if grab.pad else "press a key...") if st.wait == i else (Pad.title(k) if grab.pad else Game.key_name(k as Key))
			var c := Color8(190, 0, 0) if k == (-1 if grab.pad else KEY_NONE) and st.wait != i else Color.BLACK
			for n in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
				btns[i].add_theme_color_override(n, c)
	var add := func(t: String, x: float, y: float, w: float, f: Callable) -> Button:
		var b := Button.new()
		b.text = t
		b.position = Vector2(x, y)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(f)
		p.add_child(b)
		b.size = Vector2(w, 23)
		return b
	for q: int in 2:
		sel_box[q] = add.call("", 16 + q * 105, 28, 97, func() -> void:
			st.who = [1 if st.who == 0 else 0, 1 if st.who == 2 else 2][q]
			st.wait = -1
			var none: bool = st.who == 2 and Game.pad.ids().is_empty()
			tell.call("No gamepad is connected." if none else ("Start: menu. In menus the stick moves the mouse, %s clicks." % Pad.title(Pad.A) if st.who == 2 else ""), none)
			show_keys.call())
	var whose := OptionButton.new()
	for t: String in ["Automatic", "Player 1", "Player 2", "Off"]:
		whose.add_item(t)
	whose.select(Game.o.pad)
	whose.tooltip_text = "Who uses the gamepad in splitscreen. Automatic: with one gamepad it is Player 2, with two each player has one."
	pad_row.add_child(whose)
	whose.position = Vector2(66, 0)
	whose.size = Vector2(100, 21)
	var used_by := Label.new()
	used_by.text = "Used by:"
	used_by.position = Vector2(0, 4)
	used_by.add_theme_color_override("font_color", Color.BLACK)
	pad_row.add_child(used_by)
	var rumble := CheckBox.new()
	rumble.text = "Vibration"
	rumble.button_pressed = Game.o.rumble
	rumble.focus_mode = Control.FOCUS_NONE
	pad_row.add_child(rumble)
	rumble.position = Vector2(184, 0)
	for n in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		rumble.add_theme_color_override(n, Color.BLACK)
	for n in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		rumble.add_theme_stylebox_override(n, StyleBoxEmpty.new())
	for i in Game.ACTIONS.size():
		var l := Label.new()
		l.text = Game.ACTIONS[i] + ":"
		l.add_theme_color_override("font_color", Color.BLACK)
		l.position = Vector2(16, 60 + i * 24)
		p.add_child(l)
		btns.append(add.call("", 146, 56 + i * 24, 150, func() -> void:
			st.wait = -1 if st.wait == i else i
			tell.call("Press the new %s, or Esc to keep the old one." % ("gamepad button" if st.who == 2 else "key") if st.wait >= 0 else "", false)
			show_keys.call()))
	add.call("OK", 16, 388, 80, func() -> void:
		var gap: int = Game.missing_key(0, work)
		if gap >= 0:
			st.who = 0
			st.wait = -1
			tell.call("Please assign a key to '%s' first." % Game.ACTIONS[gap])
			show_keys.call()
			return
		gap = work[2].find(-1)
		if gap >= 0:
			st.who = 2
			st.wait = -1
			tell.call("Please assign a gamepad button to '%s' first." % Game.ACTIONS[gap])
			show_keys.call()
			return
		Game.keys = work.slice(0, 2)
		Game.pad_keys = work[2]
		Game.o.pad = whose.selected
		Game.o.rumble = rumble.button_pressed
		Game.save()
		p.get_parent().queue_free()
		if Game.missing_key(1) >= 0:
			_dialog("RecWar", "Saved. Player 2 still has actions without a key,\nso splitscreen cannot start until they are set.", 340, 118))
	add.call("Cancel", 106, 388, 80, func() -> void: p.get_parent().queue_free())
	add.call("Reset to default", 200, 388, 104, func() -> void:
		work.assign(Game.default_keys() + [Pad.DEFAULTS.duplicate()])
		whose.select(0)
		rumble.button_pressed = true
		st.wait = -1
		tell.call("All keys are back to default.", false)
		show_keys.call())
	grab.got.connect(func(k: Key, label: Key) -> void:
		if st.wait < 0:
			return
		if k == KEY_ESCAPE:
			st.wait = -1
			tell.call("")
			show_keys.call()
			return
		if st.who == 2:
			tell.call("Press a button on the gamepad, or Esc to cancel.")
			return
		var why: String = Game.reserved_key(k, label)
		if why != "":
			tell.call("%s is used for %s. Press another key." % [Game.key_name(k), why])
			return
		var lost := []
		for i in 2:
			for j in Game.ACTIONS.size():
				if work[i][j] == k and (i != st.who or j != st.wait):
					work[i][j] = KEY_NONE
					lost.append("Player %d's '%s'" % [i + 1, Game.ACTIONS[j]] if i != st.who else "'%s'" % Game.ACTIONS[j])
		work[st.who][st.wait] = k
		st.wait = -1
		tell.call("%s was used for %s, which has no key now." % [Game.key_name(k), " and ".join(PackedStringArray(lost))] if lost.size() > 0 else "", lost.size() > 0)
		show_keys.call())
	grab.got_pad.connect(func(code: int) -> void:
		var why := Pad.reserved(code)
		if why != "":
			tell.call("%s is used for %s. Press another button." % [Pad.title(code), why])
			return
		var old: int = work[2].find(code)
		if old >= 0 and old != st.wait:
			work[2][old] = -1
		tell.call("%s was used for '%s', which has no button now." % [Pad.title(code), Game.ACTIONS[old]] if old >= 0 and old != st.wait else "")
		work[2][st.wait] = code
		st.wait = -1
		show_keys.call())
	p.add_child(grab)
	show_keys.call()

# ------------------------------------------------------------------ network games
var net_win: Control
var net_tree: Tree
var net_status: Label
var net_join: Button
var net_new: Button
var net_go: Button
var net_wait := 0.0

func _net_list() -> void:
	var p := _dialog("Network game" + (" - splitscreen" if Game.two_players else ""), "", 500, 340)
	net_win = p
	Net.lan.search(true)
	p.tree_exiting.connect(func() -> void: Net.lan.search(false))
	var text := func(t: String, x: float, y: float) -> Label:
		var l := Label.new()
		l.text = t
		l.add_theme_color_override("font_color", Color.BLACK)
		l.position = Vector2(x, y)
		p.add_child(l)
		return l
	var btn := func(t: String, x: float, w: float, y: float, f: Callable) -> Button:
		var b := Button.new()
		b.text = t
		b.pressed.connect(f)
		p.add_child(b)
		b.position = Vector2(x, y)
		b.size = Vector2(w, 25)
		return b
	text.call("Host:", 14, 34)
	var host := LineEdit.new()
	host.text = Game.o.server if Game.o.server != "" else Net.DEFAULT_SERVER
	host.placeholder_text = "recwar-relay-xxxx.onrender.com"
	host.add_theme_color_override("font_placeholder_color", Color8(150, 150, 150))
	host.tooltip_text = "Address of the RecWar server, or of a computer in your home network (such as 192.168.1.20)"
	p.add_child(host)
	host.position = Vector2(52, 30)
	host.size = Vector2(264, 21)
	host.text_changed.connect(func(t: String) -> void: Game.o.server = t.strip_edges())
	net_go = btn.call("Search network for games", 326, 160, 28, func() -> void:
		Game.save()
		if Net.state == "online":
			Net.refresh()
		else:
			Net.close()
			Net.connect_server())
	host.text_submitted.connect(func(_t: String) -> void: net_go.pressed.emit())
	net_tree = Tree.new()
	net_tree.columns = 6
	net_tree.hide_root = true
	net_tree.column_titles_visible = true
	net_tree.select_mode = Tree.SELECT_ROW
	var names := ["Game", "Level", "Mode", "Players", "Chat", "Via"]
	for i in 6:
		net_tree.set_column_title(i, names[i])
		net_tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		net_tree.set_column_expand(i, i < 2)
		net_tree.set_column_clip_content(i, true)
		net_tree.set_column_custom_minimum_width(i, [110, 90, 50, 54, 38, 58][i])
	p.add_child(net_tree)
	net_tree.position = Vector2(14, 62)
	net_tree.size = Vector2(472, 204)
	net_tree.item_activated.connect(_net_join)
	net_tree.item_selected.connect(_net_buttons)
	net_status = text.call("", 14, 274)
	net_join = btn.call("Join", 14, 90, 302, _net_join)
	net_new = btn.call("Create game...", 112, 110, 302, _net_create)
	btn.call("Close", 396, 90, 302, func() -> void:
		Net.close()
		net_win = null
		p.get_parent().queue_free())
	if Net.state == "online":
		Net.refresh()
	elif Net.server() != "":
		Net.connect_server()
	_net_rooms()

func _net_buttons() -> void:
	net_join.disabled = net_tree.get_selected() == null
	net_new.disabled = false
	net_go.disabled = Net.state == "connecting"

## LAN rooms first, then those on the server.
func _net_all() -> Array:
	var l: Array = Net.lan.found.values()
	return l + Net.rooms.filter(func(r: Dictionary) -> bool: return not Net.lan.found.has(r.id)) if Net.state == "online" else l

func _net_enter(id: String, pass_ := "") -> void:
	if Net.lan.found.has(id):
		Net.join_lan(id, pass_)
	else:
		Net.join(id, pass_)

func _net_rooms() -> void:
	if not is_instance_valid(net_win):
		return
	var keep := ""
	if net_tree.get_selected():
		keep = net_tree.get_selected().get_metadata(0)
	net_tree.clear()
	var root := net_tree.create_item()
	for r: Dictionary in _net_all():
		var it := net_tree.create_item(root)
		var row := [r.name, r.map, ["DM", "Team", "Cow"][clampi(int(r.mode), 0, 2)], "%d / %d" % [r.players, r.max], "yes" if r.chat else "no", "LAN" if r.has("addr") else "Internet"]
		if r.get("lock", false):
			it.set_icon(0, Classic.lock())
			it.set_tooltip_text(0, "This game needs a password")
		for i in 6:
			it.set_text(i, str(row[i]))
			if r.players >= r.max or int(r.ver) != Net.VER:
				it.set_custom_color(i, Color8(128, 128, 128))
		it.set_metadata(0, r.id)
		if r.id == keep:
			it.select(0)
	_net_buttons()

func _net_join() -> void:
	if net_tree.get_selected():
		Game.save()
		var id: String = net_tree.get_selected().get_metadata(0)
		for r: Dictionary in _net_all():
			if r.id == id and r.get("lock", false):
				_net_password(id, r.name)
				return
		_net_enter(id)

func _net_password(id: String, title: String) -> void:
	var p := _dialog("Password", "", 280, 118)
	var l := Label.new()
	l.text = "Password for \"%s\":" % title
	l.add_theme_color_override("font_color", Color.BLACK)
	l.position = Vector2(16, 30)
	p.add_child(l)
	var e := LineEdit.new()
	e.secret = true
	e.max_length = 24
	p.add_child(e)
	e.position = Vector2(16, 48)
	e.size = Vector2(248, 21)
	var go := func() -> void:
		_net_enter(id, e.text)
		p.get_parent().queue_free()
	e.text_submitted.connect(func(_t: String) -> void: go.call())
	for i in 2:
		var b := Button.new()
		b.text = ["OK", "Cancel"][i]
		p.add_child(b)
		b.position = Vector2(100 + i * 84, 80)
		b.size = Vector2(80, 25)
		b.pressed.connect(go if i == 0 else p.get_parent().queue_free)
	e.grab_focus()

func _net_failed(why: String) -> void:
	_dialog("RecWar", why, 330, 124)
	if Net.state == "online":
		Net.refresh()
	elif Net.lan_failed and is_instance_valid(net_win):
		Net.lan_failed = false
		Net.connect_server()
	_net_rooms()

func _net_tick(dt: float) -> void:
	if not is_instance_valid(net_win):
		return
	net_wait -= dt
	if Net.state == "online" and net_wait <= 0.0:
		net_wait = 3.0
		Net.refresh()
	var t := ""
	match Net.state:
		"off": t = "No internet server. LAN games still work."
		"connecting": t = "Joining the LAN game..." if Net.lan_url != "" else "Connecting... a sleeping server needs up to a minute (%d s). LAN is ready." % int(Net._since)
		"online": t = "Connected. " + ("The monthly traffic is used up, no new games." if Net.full else
			("No games yet: create one." if _net_all().is_empty() else "%d game(s). Double-click to join." % _net_all().size()))
	net_status.text = t
	net_go.text = "Search network for games" if Net.state == "off" else "Refresh"
	net_go.disabled = Net.state == "connecting"

func _net_create() -> void:
	var p := _dialog("Create game", "", 300, 338)
	var row := func(t: String, y: float, c: Control, w: float) -> void:
		var l := Label.new()
		l.text = t
		l.add_theme_color_override("font_color", Color.BLACK)
		l.position = Vector2(16, y + 4)
		p.add_child(l)
		p.add_child(c)
		c.position = Vector2(110, y)
		c.size = Vector2(w, 21)
	var title := LineEdit.new()
	title.max_length = 28
	title.text = Game.o.room if Game.o.room != "" else ("%s's game" % Game.players[0][0]).left(28)
	row.call("Game name:", 32, title, 170)
	var mode := OptionButton.new()
	for q in ["Deathmatch", "Team War", "Capture The Cow"]:
		mode.add_item(q)
	mode.select(Game.o.mode)
	row.call("Mode:", 60, mode, 170)
	var level := OptionButton.new()
	var fill := func() -> void:
		var want: String = level.get_item_text(level.selected) if level.selected >= 0 else Game.o.map
		level.clear()
		for q in Game.map_list():
			if (mode.selected != Game.Mode.COW or Game.bases_of(q) >= 2) and not Net.too_big(q):
				level.add_item(q)
				if q == want:
					level.select(level.item_count - 1)
	fill.call()
	mode.item_selected.connect(func(_i: int) -> void: fill.call())
	level.get_popup().max_size = Vector2i(400, 260)
	row.call("Level:", 88, level, 170)
	var frags := LineEdit.new()
	frags.text = str(Game.o.frags)
	frags.tooltip_text = "Number of frags, or cows in Capture The Cow"
	row.call("Frag/cow limit:", 116, frags, 50)
	var bots := OptionButton.new()
	for i in Netplay.MAX_BOTS + 1:
		bots.add_item(str(i))
	bots.select(clampi(Game.o.bots, 0, Netplay.MAX_BOTS))
	bots.get_popup().max_size = Vector2i(100, 260)
	bots.tooltip_text = "One bot leaves for every player who joins"
	row.call("Bots:", 144, bots, 50)
	var secret := LineEdit.new()
	secret.max_length = 24
	secret.placeholder_text = "(none)"
	secret.add_theme_color_override("font_placeholder_color", Color8(150, 150, 150))
	row.call("Password:", 228, secret, 170)
	var many := OptionButton.new()
	for i in [2, 3, 4]:
		many.add_item(str(i))
	many.select(clampi(Game.o.room_max - 2, 0, 2))
	row.call("Max players:", 172, many, 50)
	var chat := OptionButton.new()
	chat.add_item("Off")
	chat.add_item("On")
	chat.select(1 if Game.o.room_chat else 0)
	row.call("Text chat:", 200, chat, 50)
	var via := OptionButton.new()
	via.add_item("Internet")
	via.add_item("Local network (LAN)")
	via.select(1 if Game.o.room_lan or Net.state != "online" else 0)
	via.tooltip_text = "LAN: for computers in the same home network. Needs no internet and no server."
	row.call("Play over:", 256, via, 170)
	for i in 2:
		var b := Button.new()
		b.text = ["Start", "Cancel"][i]
		p.add_child(b)
		b.position = Vector2(110 + i * 88, 296)
		b.size = Vector2(80, 25)
		b.pressed.connect(func() -> void:
			if i == 0 and via.selected == 0 and Net.state != "online":
				_dialog("RecWar", "The internet server is not connected yet.\nWait a moment or choose Local network (LAN).", 330, 124)
				return
			if i == 0:
				if Net.state == "online": # without a server LAN is picked automatically anyway
					Game.o.room_lan = via.selected == 1
				Game.o.room = Net.safe_text(title.text, 28)
				Game.o.room_max = many.selected + 2
				Game.o.room_chat = chat.selected == 1
				Game.o.map = level.get_item_text(level.selected)
				Game.o.frags = clampi(int(frags.text), 1, 1000)
				Game.o.mode = mode.selected
				Game.o.bots = bots.selected
				Game.save()
				var make := Net.create_lan if via.selected == 1 else Net.create
				make.call(title.text, many.selected + 2, chat.selected == 1, {"map": Game.o.map, "frags": Game.o.frags, "mode": Game.o.mode,
					"bases": Game.o.bases, "armor": Game.o.armor, "cycle": Game.o.cycle, "taunt": Game.o.taunt, "bots": bots.selected}, secret.text)
			p.get_parent().queue_free())

func _unhandled_key_input(e: InputEvent) -> void:
	if e.is_pressed() and not e.is_echo() and (e as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		var top := get_child(get_child_count() - 1)
		if top.has_meta("dialog"): # close the open dialog first, if there is one
			if is_instance_valid(net_win) and net_win.get_parent() == top:
				Net.close()
				net_win = null
			top.queue_free()
		elif game:
			game.close_menu()
		return
	if e.is_pressed() and (e as InputEventKey).keycode == KEY_F2:
		_start(0)
