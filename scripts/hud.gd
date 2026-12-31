extends Control
## Screen layout of the original: score, health, weapon, ranking, messages and edge indicators.

var game: Node2D
var me: Vehicle
var cam: Camera2D
var port: SubViewport
var slot := 0
var msgs := [["", 0.0, Color.BLUE], ["", 0.0, Color.BLUE], ["", 0.0, Color.BLUE]]
var pic: TextureRect
var k := 1.0 ## interface scale, so text does not shrink with a wide view

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = MOUSE_FILTER_IGNORE
	clip_contents = true
	if port:
		pic = TextureRect.new()
		pic.texture = port.get_texture()
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.show_behind_parent = true
		pic.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(pic)
	_layout()

## The match node gets no keys while the game is paused; continuing and leaving is handled here.
func _unhandled_input(e: InputEvent) -> void:
	if slot != 0 or game.menu or not game.paused_game or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	if e.keycode == KEY_P or e.keycode == KEY_PAUSE:
		game.paused_game = false
		get_tree().paused = false
		get_viewport().set_input_as_handled()
	elif e.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		game.open_menu()

func message(line: int, t: String, c: Color) -> void:
	msgs[line] = [t, game.now + 3.0, c]

func _layout() -> void:
	k = maxf(1.0, get_window().content_scale_size.y / 768.0)
	scale = Vector2(k, k)
	var full := get_viewport_rect().size
	if port:
		var w := floorf(full.x / 2) - 4.0
		var right := slot == 0 if Game.o.left else slot == 1
		position = Vector2(full.x - w if right else 0.0, 0)
		size = Vector2(w, full.y) / k
		pic.size = size
		var px := float(get_window().size.y) / full.y
		port.size = Vector2i((size * k * px).max(Vector2(8, 8)))
		cam.zoom = Vector2(port.size) / (size * k)
	else:
		size = full / k

func _process(_dt: float) -> void:
	_layout()
	var at: Vector2 = me.pos + me.off if me.guided.is_empty() else me.guided.p
	if me.hidden:
		at = game.map.px / 2
	var see := size * k
	var p := at - see / 2
	var s: Vector2 = game.map.px
	for i in 2:
		p[i] = (s[i] - see[i]) / 2 if s[i] <= see[i] else clampf(p[i], 0.0, s[i] - see[i])
	cam.position = p
	queue_redraw()

func _text(p: Vector2, t: String, pt: int, c: Color, bold := true, shadow := 1.0, center := false) -> float:
	var f: Font = Classic.font(bold)
	var px := roundi(pt * 96.0 / 72.0)
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	if center:
		p.x -= w / 2
	p.y += f.get_ascent(px)
	if shadow > 0.0:
		draw_string(f, p + Vector2(shadow, shadow), t, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color.BLACK)
	draw_string(f, p, t, HORIZONTAL_ALIGNMENT_LEFT, -1, px, c)
	return w

func _draw() -> void:
	var W := size.x
	var H := size.y
	var o := cam.position
	var view := Rect2(o, size * k)
	# vehicles outside the screen
	if Game.o.indicators:
		var mid := view.get_center()
		for t: Vehicle in game.tanks:
			if t.alive and t != me and not view.has_point(t.pos):
				var c := t.c1
				var ring := t.c2
				if game.teams_on:
					ring = Color(0, 1, 0) if t.team == me.team else Color(1, 0, 0)
				_dot((_edge(mid, t.pos, view) - o) / k, c, ring)
		if game.cows_on and fmod(Time.get_ticks_msec() / 1000.0, 0.75) < 0.375:
			for c: Dictionary in game.cows:
				if not c.home and not view.has_point(c.pos):
					_dot((_edge(mid, c.pos, view) - o) / k, Color.WHITE, Color.BLACK)
	# self-destruct countdown and names
	for t: Vehicle in game.tanks:
		var p := (t.pos + t.off - o) / k
		if t.alive and t.destruct_at > 0.0:
			_text(p - Vector2(0, 8), str(clampi(int((t.destruct_at - t.time) * 2.5) + 1, 1, 3)), 10, Color(1, 1, 0), true, 2.0, true)
		if Game.o.names and not t.hidden:
			_text(p + Vector2(0, 20), t.nick, 8, Color.WHITE, false, 1.0, true)
	# health and weapon bars
	var hp := clampf(me.hp / me.max_hp, 0.0, 1.0) if me.alive else 0.0
	var col := Color(1, hp * 2, 0) if hp <= 0.5 else Color((1.0 - hp) * 2, 1, 0)
	if hp > 0.0:
		draw_rect(Rect2(10, H - 25, 100 * hp, 10), col)
	draw_rect(Rect2(10, H - 10, 100 * game.ready_pct(me), 5), Color(1, 1, 0))
	draw_texture_rect(Game.sprite(Game.WKEY[me.weapon]), Rect2(116, H - 29, 48, 28), false)
	# frags and ranking
	var score := me.frags
	var line := ""
	if game.teams_on:
		score = game.team_score(me.team)
		var order := range(game.teams.size())
		order.sort_custom(func(a: int, b: int) -> bool: return game.team_score(a) > game.team_score(b))
		if game.teams.size() == 2:
			line = "%d - %d" % [score, game.team_score(1 - me.team)]
		else:
			var r := order.find(me.team)
			line = "%d/%d (%s)" % [r + 1, order.size(), _lead(score - game.team_score(order[1 if r == 0 else 0]))]
	else:
		var rank: Array[Vehicle] = game.ranking()
		var r := rank.find(me)
		var lead := 0
		if rank.size() > 1:
			lead = me.frags - rank[1 if r == 0 else 0].frags
		line = "%d/%d (%s)" % [r + 1, rank.size(), _lead(lead)]
	if game.teams_on and game.teams.size() == 2:
		_text(Vector2(10, H - 60), line, 24, Color.WHITE, true, 2.0)
	else:
		var w := _text(Vector2(10, H - 60), str(score), 24, Color.WHITE if score >= 0 else Color.RED, true, 2.0)
		_text(Vector2(w + 20, H - 50), line, 14, Color8(224, 224, 224), false)
	# messages
	var ys := [40, 60, 85]
	var pts := [14, 18, 14]
	for i in 3:
		if game.now < msgs[i][1]:
			_text(Vector2(W / 2, ys[i]), msgs[i][0], pts[i], msgs[i][2], true, 2.0 if i == 1 else 1.0, true)
	if game.cows_on and me.team >= 0 and not game.cows[me.team].home and fmod(game.now, 1.0) < 0.5:
		_text(Vector2(W / 2, H - 75), "YOUR COW HAS BEEN STOLEN!", 14, Color.RED, true, 2.0, true)
	if board_held():
		_board(W / 2, H / 2)
	elif (not me.alive and not me.hidden) or not game.playing:
		_scores(W / 2, H / 2)
	if game.paused_game and fmod(Time.get_ticks_msec() / 1000.0, 1.0) < 0.5:
		_text(Vector2(W / 2, H / 2 - 14), "PAUSED", 18, Color.WHITE, true, 2.0, true)
	if not game.playing and game.now > game.over_at + 4.0:
		var t := "press fire to start next level or Esc to exit"
		var w := Classic.font(false).get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		draw_rect(Rect2((W - w) / 2, H - 100, w, 20), Color8(128, 128, 128))
		_text(Vector2(W / 2, H - 100), t, 12, Color.WHITE, false, 0.0, true)
	_draw_commands()
	# message list
	if slot == 0 or (port and position.x == 0.0):
		var y := 0
		for l: Array in game.log_lines:
			_text(Vector2(1, y), l[0], 8, l[1], true)
			y += 13

## Order menu, in the place (top left) and colours of the original.
func _draw_commands() -> void:
	var o: Dictionary = game.commands.get(me.id, {})
	if o.is_empty():
		return
	var y := 100.0 if game.net else 70.0
	var rows := []
	var cyan := Color(0, 1, 1)
	if o.step < 3:
		var two: bool = o.mates.size() > 9
		for i in o.mates.size():
			var t: Vehicle = o.mates[i]
			var s := t.nick
			if t.bot and game.net == null:
				s += "  (%s)" % t.bot.status()
			rows.append([("%02d:" if two else "%d:") % (i + 1), s, cyan])
		rows.append(["00:" if two else "0:", "CANCEL", Color8(255, 128, 128)])
	else:
		rows.append(["", o.who.nick + ":", cyan])
		for i in 4:
			rows.append(["%d:" % (i + 1), game.ORDERS[i], cyan])
		rows.append(["0:", "CANCEL", Color8(255, 128, 128)])
	var w := 0.0
	var sel: int = o.sel + int(o.step == 3) if o.has("sel") else -1
	for i in rows.size():
		var p := Vector2(10, y + i * 13)
		if i == sel:
			draw_rect(Rect2(7, p.y, 200, 13), Color8(10, 36, 106))
		if rows[i][0] == "":
			w = maxf(w, _text(p, rows[i][1], 8, rows[i][2]))
		else:
			_text(p, rows[i][0], 8, rows[i][2])
			w = maxf(w, 24.0 + _text(p + Vector2(24, 0), rows[i][1], 8, rows[i][2]))
	draw_rect(Rect2(5, y - 5, w + 12, rows.size() * 13 + 10), Color(0, 0, 1), false, 2.0)

func _lead(n: int) -> String:
	return "+%d" % n if n > 0 else str(n)

func _dot(p: Vector2, c: Color, ring: Color) -> void:
	draw_circle(p, 6.0, c, true, -1.0, true)
	draw_circle(p, 6.0, ring, false, 2.0, true)

func _edge(a: Vector2, b: Vector2, r: Rect2) -> Vector2:
	var d := b - a
	var q := INF
	for i in 2:
		if absf(d[i]) > 0.001:
			q = minf(q, r.size[i] / 2 / absf(d[i]))
	return a + d * q

func _scores(cx: float, cy: float) -> void:
	var rank: Array[Vehicle] = game.ranking()
	var rows: int = rank.size() + (game.teams.size() - 1 if game.teams_on else 0)
	var y := maxf(0.0, cy - rows * 7.5)
	var last := -2
	for t in rank:
		if game.teams_on and t.team != last:
			if last != -2:
				y += 15
			last = t.team
			_text(Vector2(cx - 150, y), str(game.team_score(t.team)), 10, Color.WHITE)
		var c := Color.WHITE if t == me else Color8(192, 192, 192)
		_text(Vector2(cx - 100, y), t.nick, 10, c)
		_text(Vector2(cx + 50, y), str(t.frags), 10, c)
		_text(Vector2(cx + 100, y), str(t.deaths), 10, c)
		if game.net and t.id < 8:
			_text(Vector2(cx + 150, y), _ping(t), 8, c, false)
		y += 15

func _ping(t: Vehicle) -> String:
	if t.id >= 8:
		return "bot"
	if t.id % 4 == Net.host_no:
		return "host"
	var ms: int = Net.ping if game.net.is_mine(t) else Net.pings.get(t.id % 4, 0)
	return "%d ms" % ms if ms > 0 else "..."

## The scoreboard is visible while Tab (right stick press on a gamepad) is held.
func board_held() -> bool:
	if game.menu or game.net and game.net.chat_box or not get_window().has_focus():
		return false
	var key: bool = Input.is_physical_key_pressed(KEY_TAB) and not Input.is_key_pressed(KEY_ALT) and not KEY_TAB in Game.keys[0] and not KEY_TAB in Game.keys[1]
	return key or Game.pad.down(me.human, JOY_BUTTON_RIGHT_STICK)

## Scoreboard with headers and a background: teams, frags, deaths and, in network games, ping.
func _board(cx: float, cy: float) -> void:
	var rank: Array[Vehicle] = game.ranking()
	var net: bool = game.net != null
	var cow: bool = game.cows_on
	var w := 430.0 if net else 370.0
	var row := minf(17.0, (size.y - 60.0) / (rank.size() + game.teams.size() * 1.4 + 3.0))
	var h: float = row * (rank.size() + 2.6 + (game.teams.size() * 1.4 if game.teams_on else 0.0)) + 16.0
	var x := cx - w / 2
	var y := maxf(4.0, cy - h / 2)
	draw_rect(Rect2(x, y, w, h), Color(0, 0, 0, 0.72))
	draw_rect(Rect2(x, y, w, h), Color8(120, 120, 120), false, 1.0)
	y += 8
	var limit: int = game.limit
	_text(Vector2(x + 12, y), "%s  -  %s  -  first to %d %s" % [game.cfg.map, ["Deathmatch", "Team War", "Capture The Cow"][game.cfg.mode], limit, "cows" if cow else "frags"], 8, Color8(200, 200, 200), false)
	y += row * 1.3
	var col := [x + 12, x + 230, x + 300, x + 372]
	var names := ["Player", "Frags", "Deaths", "Ping"]
	for i in 4 if net else 3:
		_text(Vector2(col[i], y), names[i], 8, Color8(255, 210, 90))
	y += row * 1.1
	draw_line(Vector2(x + 10, y), Vector2(x + w - 10, y), Color8(120, 120, 120))
	y += row * 0.2
	var last := -2
	for t in rank:
		if game.teams_on and t.team != last:
			last = t.team
			if t.team >= 0:
				var q: Dictionary = game.teams[t.team]
				draw_rect(Rect2(x + 12, y + row * 0.3, 10, 10), q.color)
				_text(Vector2(x + 28, y + row * 0.15), "%s team: %d%s" % [q.name, game.team_score(t.team), (" cow, %d frags" if q.cows == 1 else " cows, %d frags") % q.frags if cow else ""], 10, Color.WHITE)
			y += row * 1.4
		if t == me:
			draw_rect(Rect2(x + 8, y, w - 16, row), Color(1, 1, 1, 0.16))
		var c := Color.WHITE if t == me else Color8(200, 200, 200)
		if not t.alive:
			c = Color8(135, 135, 135)
		if not game.teams_on:
			draw_rect(Rect2(x + 12, y + row * 0.2, 9, 9), t.c1)
		_text(Vector2(x + 28, y), t.nick, 9, c)
		_text(Vector2(col[1], y), str(t.frags), 9, c)
		_text(Vector2(col[2], y), str(t.deaths), 9, c)
		if net:
			_text(Vector2(col[3], y), _ping(t), 8, c, false)
		y += row
