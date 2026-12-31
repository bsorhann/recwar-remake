extends Node2D
## The game itself. Physics, weapons and rules use values read from the original RecWar.exe.
## The code uses screen coordinates (y points down), angles grow clockwise.

const WEAPON_KEYS := 7
var map: MapData
var tanks: Array[Vehicle] = []
var locals: Array[Vehicle] = []
var views: Array[Control] = []
var now := 0.0
var playing := true
var over_at := 0.0
var teams_on := false
var cows_on := false
var bases_on := false
var teams: Array = [] ## {id, name, color, frags, deaths, cows, base}
var cows: Array = []  ## {team, pos, ang, holder, home, moo_at}
var limit := 30
var winner := ""
var paused_game := false

var shots: Array = []   ## machine gun bullets
var bombs: Array = []   ## cluster bombs
var rockets: Array = [] ## rockets and guided missiles
var balls: Array = []   ## BFG
var mines: Array = []
var sparks: Array = []  ## water and rail particles
var blasts: Array = []
var log_lines: Array = [] ## [text, colour, end]

var layers := {}
var walls: ColorRect
var blast_pool: Array[Sprite2D] = []
var rocket_pool: Array[Sprite2D] = []
var mine_pool: Array[Sprite2D] = []
var cow_pool: Array[Sprite2D] = []
var cow_shadows: Array[Sprite2D] = []
var engines: Array[AudioStreamPlayer] = []
var alarm: AudioStreamPlayer
var bar_layer: CanvasLayer
var autoplay := false
var cfg: Dictionary      ## match settings: Game.o in single player, the host's settings in a network game
var net: Netplay         ## only in network games
var client := false      ## guest in a network game: the host computes damage and score
var credits := false     ## the "Credits..." level
var quiet := false       ## no sounds or bullets while a prediction is replayed

func _ready() -> void:
	autoplay = OS.has_environment("RECWAR_AUTOPLAY")
	Game.virtual_size(Game.RES[Game.o.res])
	cfg = Net.cfg if Net.active else Game.o
	if Game.testing >= 0:
		cfg = Game.o.duplicate()
		cfg.merge({"map": "Test", "mode": Game.testing, "bots": 5 if Game.testing else 3, "frags": 1000, "bases": true}, true)
	credits = cfg.map == Game.CREDITS and not Net.active
	if credits: # as in the original: 20 tanks driving in formation
		cfg = Game.o.duplicate()
		cfg.merge({"mode": 0, "bots": 19}, true)
	client = Net.active and not Net.host
	map = MapData.new(cfg.map)
	limit = cfg.frags
	cows_on = cfg.mode == Game.Mode.COW and map.bases.size() >= 2
	teams_on = cfg.mode == Game.Mode.TEAM or cows_on
	bases_on = teams_on and map.bases.size() >= 2 and (cows_on or cfg.bases)
	_build_layers()
	Game.pad.pressed.connect(_pad)
	if Net.active:
		net = Netplay.new()
		net.m = self
		add_child(net)
		net.start()
		_make_views()
		return
	_make_tanks()
	if teams_on:
		_make_teams()
	_paint_all()
	for t in tanks:
		spawn(t)
	_make_views()

# ------------------------------------------------------------------ setup
func _build_layers() -> void:
	var imgs: Array[Image] = []
	for i in map.kind.size():
		var im := Game.tile_image(i)
		im.generate_mipmaps()
		imgs.append(im)
	var arr := Texture2DArray.new()
	arr.create_from_images(imgs)
	var idx := Image.create(map.size.x, map.size.y, false, Image.FORMAT_RGBA8)
	for y in map.size.y:
		for x in map.size.x:
			var c := Vector2i(x, y)
			idx.set_pixelv(c, Color8(map.value(c), map.kind_at(c), 0, 255))
	var itex := ImageTexture.create_from_image(idx)
	var rects: Array[ColorRect] = []
	for i in 2:
		var mat := ShaderMaterial.new()
		mat.shader = load("res://shaders/ground.gdshader")
		mat.set_shader_parameter("tiles", arr)
		mat.set_shader_parameter("map_tex", itex)
		mat.set_shader_parameter("map_size", Vector2(map.size))
		mat.set_shader_parameter("layer", i)
		var r := ColorRect.new()
		r.size = map.px
		r.material = mat
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rects.append(r)
	add_child(rects[0])
	for n in ["mines", "shadows", "low", "hulls", "cows", "rockets", "balls", "turrets", "blasts"]:
		var l := Node2D.new()
		layers[n] = l
		add_child(l)
	add_child(rects[1])
	layers.top = Node2D.new()
	add_child(layers.top)
	layers.low.draw.connect(_draw_low)
	if credits:
		layers.mines.draw.connect(_draw_credits)
	layers.balls.draw.connect(_draw_balls)
	layers.top.draw.connect(_draw_top)
	alarm = AudioStreamPlayer.new()
	alarm.stream = Game.loop_sound("horn")
	alarm.bus = "Effects"
	add_child(alarm)

func _make_tanks() -> void:
	var n: int = (2 if Game.two_players else 1) + int(cfg.bots)
	for i in n:
		var src := i if (Game.two_players or i == 0) else i + 1
		var p: Array = Game.players[src % Game.players.size()]
		var v := Vehicle.new()
		v.id = i
		v.nick = p[0]
		v.type = p[1]
		v.pattern = p[2]
		v.c1 = Game.color(p[3])
		v.c2 = Game.color(p[4])
		if i < (2 if Game.two_players else 1) and not autoplay:
			v.human = i
			locals.append(v)
		else:
			v.bot = Bot.new(v, self)
			if credits:
				v.type = Vehicle.TANK
				v.bot.mission = Bot.SYNC
				v.bot.base_mission = Bot.SYNC
			if autoplay and i == 0:
				locals.append(v)
		add_tank(v)
	_make_engines()

func add_tank(v: Vehicle) -> void:
	v.setup_shape(cfg.armor)
	tanks.append(v)
	v.hull_sh = _spr("shadows", Game.VKEY[v.type] + "_mask")
	v.tur_sh = _spr("shadows", Game.VKEY[v.type] + "_turret_mask")
	for s: Sprite2D in [v.hull_sh, v.tur_sh]:
		s.modulate = Color(0, 0, 0, 0.25)
		s.visible = Game.o.shadows
	v.hull_s = _spr("hulls", Game.VKEY[v.type])
	v.tur_s = _spr("turrets", Game.VKEY[v.type] + "_turret")
	var g := v.geo()
	var off := Vector2((0.5 - g.p) * g.l * 4.0, 0)
	v.hull_s.offset = off
	v.hull_sh.offset = off
	off = Vector2((0.5 - g.tp) * g.tl * 4.0, 0)
	v.tur_s.offset = off
	v.tur_sh.offset = off

func _make_engines() -> void:
	for v in locals:
		var e := AudioStreamPlayer.new()
		e.stream = Game.loop_sound(["engine_tank", "engine_hover", "engine_hummer"][v.type])
		e.volume_db = -8.0
		e.bus = "Engine"
		add_child(e)
		e.play()
		engines.append(e)

func _spr(layer: String, tex: String) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = Game.sprite(tex)
	s.scale = Vector2(0.25, 0.25)
	(layers[layer] as Node2D).add_child(s)
	return s

func _paint_all() -> void:
	for v in tanks:
		paint_tank(v)

func paint_tank(v: Vehicle) -> void:
	v.hull_s.material = paint(v.c1, v.c2, v.type, v.pattern)
	v.tur_s.material = paint(v.c1, v.c2, v.type, 0)

static func paint(a: Color, b: Color, type: int, pattern: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/paint.gdshader")
	mat.set_shader_parameter("c1", a)
	mat.set_shader_parameter("c2", b)
	if pattern > 0:
		mat.set_shader_parameter("has_pat", true)
		mat.set_shader_parameter("pat", Game.sprite("pat_%s_%s" % [Game.VKEY[type], Game.PKEY[pattern]]))
	return mat

func _make_teams() -> void:
	var most := map.bases.size() if bases_on else 64
	for v in tanks:
		var t := Game.team_of(v.c1)
		var at := teams.find_custom(func(q: Dictionary) -> bool: return q.id == t)
		if at < 0 and teams.size() < most:
			_add_team(t)
			at = teams.size() - 1
		v.team = at
	for i in Game.TEAMS.size():
		if teams.size() >= (most if cows_on else 2):
			break
		if teams.find_custom(func(q: Dictionary) -> bool: return q.id == i) < 0:
			_add_team(i)
	# bots without a team join one that is not the biggest; no team should stay empty
	var count := []
	count.resize(teams.size())
	count.fill(0)
	for v in tanks:
		if v.team >= 0:
			count[v.team] += 1
	for v in tanks:
		if v.team < 0:
			v.team = count.find(count.min())
			count[v.team] += 1
	for k in teams.size():
		if count[k] == 0:
			for i in range(tanks.size() - 1, -1, -1):
				if tanks[i].bot and count[tanks[i].team] > 1:
					count[tanks[i].team] -= 1
					tanks[i].team = k
					count[k] = 1
					break
	for v in tanks:
		if Game.team_of(v.c1) != teams[v.team].id:
			v.c1 = teams[v.team].color
	var start := randi() % maxi(1, map.bases.size())
	var seen := {}
	for i in teams.size():
		teams[i].base = (start + i) % map.bases.size() if bases_on else -1
	if cows_on:
		for i in teams.size():
			var b := base_pos(i)
			cows.append({"team": i, "pos": b, "ang": 0.0, "holder": null, "home": true, "moo_at": 0.0})
			add_cow_sprite()
		for v in tanks:
			if v.bot:
				var k: int = seen.get(v.team, 0)
				seen[v.team] = k + 1
				v.bot.base_mission = Bot.CAPTURE if k % 2 == 0 else Bot.DEFEND
				v.bot.mission = v.bot.base_mission

## Cow events: in a network game they also go to the guests.
func _cow_say(t: String) -> void:
	say(t)
	if net:
		net.ev_say(t)

func _cow_sound(n: String, p: Vector2, db := 0.0) -> void:
	sound(n, p, db)
	if net:
		net.ev_sound(n, p)

func add_cow_sprite() -> void:
	var sh := _spr("shadows", "cow")
	sh.modulate = Color(0, 0, 0, 0.25)
	cow_shadows.append(sh)
	cow_pool.append(_spr("cows", "cow"))

func _add_team(id: int) -> void:
	teams.append({"id": id, "name": Game.TEAMS[id][0], "color": Game.color(Game.TEAMS[id][1]), "frags": 0, "deaths": 0, "cows": 0, "base": -1})

func _make_views() -> void:
	bar_layer = CanvasLayer.new()
	add_child(bar_layer)
	if locals.size() < 2:
		var cam := Camera2D.new()
		cam.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
		add_child(cam)
		cam.make_current()
		_add_hud(locals[0], cam, null)
	else:
		var far := Camera2D.new()
		far.position = Vector2(-100000, -100000)
		add_child(far)
		far.make_current()
		for i in 2:
			var sv := SubViewport.new()
			sv.world_2d = get_viewport().world_2d
			sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			sv.audio_listener_enable_2d = false
			bar_layer.add_child(sv)
			var cam := Camera2D.new()
			cam.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
			sv.add_child(cam)
			cam.make_current()
			_add_hud(locals[i], cam, sv)

func _add_hud(v: Vehicle, cam: Camera2D, sv: SubViewport) -> void:
	var h: Control = load("res://scripts/hud.gd").new()
	h.game = self
	h.me = v
	h.cam = cam
	h.port = sv
	h.slot = views.size()
	bar_layer.add_child(h)
	views.append(h)

# ------------------------------------------------------------------ helpers
func same_team(a: Vehicle, b: Vehicle) -> bool:
	return teams_on and a.team == b.team

func base_pos(team: int) -> Vector2:
	return map.center(map.bases[teams[team].base])

func cow_of(team: int) -> Dictionary:
	return cows[team] if team >= 0 and team < cows.size() else {}

func random_enemy_team(t: int) -> int:
	if teams.size() < 2:
		return -1
	return (t + 1 + randi() % (teams.size() - 1)) % teams.size()

func say(t: String, c := Color(0, 1, 0)) -> void:
	if log_lines.size() >= (7 if net else 4):
		log_lines.pop_front()
	log_lines.append([t, c, now + 5.0])

func tell(v: Vehicle, line: int, t: String, c := Color(0, 0, 1)) -> void:
	for h in views:
		if h.me == v:
			h.message(line, t, c)

func sound(n: String, p := Vector2.INF, db := 0.0) -> void:
	if quiet:
		return
	var vol := 1.0
	if p != Vector2.INF:
		vol = 0.0
		for v in locals:
			vol = maxf(vol, 1.0 - v.pos.distance_to(p) / 1000.0)
		if vol <= 0.02:
			return
	var a := AudioStreamPlayer.new()
	a.stream = Game.sound(n)
	a.volume_db = db + linear_to_db(vol)
	a.bus = "Effects"
	add_child(a)
	a.finished.connect(a.queue_free)
	a.play()

## kind: 1 small, 2 big, 3 blue, -1 double size
func blast(p: Vector2, kind: int, snd := true) -> void:
	if blasts.size() < 256:
		blasts.append([p, kind, now])
	if snd:
		sound({1: "explosion_small", 2: "explosion", 3: "blow_bfg", -1: "explosion"}[kind], p)

# ------------------------------------------------------------------ spawning, damage, score
func spawn(v: Vehicle) -> void:
	var list := map.spawns
	if bases_on:
		var near: Array[Vector2i] = []
		for s in map.spawns:
			var best := 0
			for i in map.bases.size():
				if (map.bases[i] - s).length_squared() < (map.bases[best] - s).length_squared():
					best = i
			if best == teams[v.team].base:
				near.append(s)
		if near.size() > 0:
			list = near
	var c := list[randi() % list.size()]
	v.pos = map.center(c)
	v.ang = wrapf(-(map.value(c) % 4) * PI / 2, -PI, PI)
	v.vel = Vector2.ZERO
	v.spin = 0.0
	v.turret = 0.0
	v.turret_step = 0
	v.turret_dir = 0.0
	v.throttle = 0.0
	v.steer = 0.0
	v.alive = true
	v.hidden = false
	v.hp = v.max_hp
	v.bullets = 50
	v.clip = 12 if v.type == Vehicle.HUMMER else 6
	v.next_shot = v.time
	v.last_shot = v.time
	v.guided = {}
	v.bfg_at = -1.0
	v.destruct_at = -1.0
	v.firing = false
	v.horn = false
	v.hull_s.texture = Game.sprite(Game.VKEY[v.type])
	v.update_corners()
	if v.bot:
		v.bot.spawned()

func damage(v: Vehicle, by: Vehicle, amount: float) -> void:
	if client or not v.alive or not playing:
		return
	v.hp -= amount
	if v.hp > 0.0:
		return
	kill(v, by)
	if net:
		net.ev_kill(v, by)

func kill(v: Vehicle, by: Vehicle) -> void:
	v.alive = false
	v.died_at = now
	v.deaths += 1
	v.horn = false
	v.firing = false
	v.destruct_at = -1.0
	v.throttle = 0.0
	v.steer = 0.0
	v.hull_s.texture = Game.sprite(Game.VKEY[v.type] + "_wreck")
	if teams_on:
		teams[v.team].deaths += 1
	if by == v:
		by.frags -= 1
		if teams_on:
			teams[v.team].frags -= 1
		say("%s commited suicide" % v.nick)
		tell(v, 1, "You killed yourself")
	else:
		var traitor := same_team(v, by)
		if credits: # a new pattern with every hit
			sync_shape = randi() % 3
			sync_dir = randi() % 2 * 2 - 1
		by.frags += -1 if traitor else 1
		if teams_on:
			teams[by.team].frags += -1 if traitor else 1
		say("%s killed %s" % [by.nick, v.nick])
		tell(v, 1, "You were killed by %s" % by.nick)
		tell(by, 0, ("You killed %s, you traitor!" if traitor else "You killed %s") % v.nick)
		if not traitor:
			v.killer = by.id
			v.killed_at = now
			if now < by.multi_until:
				by.multi = by.multi + 1
				if by.multi > 4:
					by.multi = 5
					say("%s made a monsterkill!" % by.nick)
				if by in locals:
					sound(["kill_double", "kill_multi", "kill_ultra", "kill_monster"][clampi(by.multi - 2, 0, 3)])
			else:
				by.multi = 1
			by.multi_until = now + 3.0
			if by.bot and randf() * 100.0 < cfg.taunt:
				taunt(by, Game.taunts[2][randi() % 4])
	blast(v.pos, 2)
	_check_limit()

func taunt(by: Vehicle, text: String) -> void:
	if net:
		net.bot_taunt(by, text)
		return
	say("%s: %s" % [by.nick, text], by.c1)
	for v in locals:
		if v.killer == by.id and now - v.killed_at < 3.0:
			tell(v, 2, text, by.c1)

func ranking() -> Array[Vehicle]:
	var r := tanks.duplicate()
	r.sort_custom(func(a: Vehicle, b: Vehicle) -> bool:
		if teams_on and a.team != b.team:
			var x := team_score(a.team)
			var y := team_score(b.team)
			return x > y if x != y else a.team < b.team
		if a.frags != b.frags:
			return a.frags > b.frags
		return a.deaths < b.deaths if a.deaths != b.deaths else a.id < b.id)
	return r

func team_score(t: int) -> int:
	return teams[t].cows if cows_on else teams[t].frags

func _check_limit() -> void:
	if not playing:
		return
	if teams_on:
		for t in teams.size():
			if team_score(t) >= limit:
				winner = "TEAM %s ARE THE WINNERS" % (teams[t].name as String).to_upper()
	else:
		for v in tanks:
			if v.frags >= limit:
				winner = "%s IS THE WINNER" % v.nick
	if winner != "":
		playing = false
		over_at = now
		say(winner)
		for v in locals:
			tell(v, 1, winner)
		for v in tanks:
			v.horn = false

func next_round() -> void:
	if net:
		net.next_round()
		return
	if Game.o.cycle and Game.testing < 0:
		var l := Game.map_list()
		if cows_on:
			l = l.filter(func(q: String) -> bool: return Game.bases_of(q) >= 2)
		Game.o.map = l[(l.find(Game.o.map) + 1) % l.size()]
	get_tree().reload_current_scene()

# ------------------------------------------------------------------ loop
func _physics_process(dt: float) -> void:
	if net:
		net.tick(dt)
		return
	now += dt
	for v in tanks:
		v.time = now
	_players()
	if playing:
		for v in tanks:
			if v.bot:
				v.bot.think(dt)
			elif not v.alive and v.died_at + 6.0 < now:
				spawn(v)
	elif now > over_at + 16.0:
		next_round()
		return
	for v in tanks:
		_move(v, dt)
	if not credits: # in the original, vehicles do not collide with each other here either
		_ram()
	for v in tanks:
		_hit_walls(v)
	_projectiles(dt)
	if playing:
		_mines()
		for v in tanks:
			_weapons(v)
	if cows_on:
		_cows(dt)
	_old_sparks()

func _old_sparks() -> void:
	var i := 0
	while i < sparks.size():
		if sparks[i][2] < now:
			sparks[i] = sparks[-1]
			sparks.pop_back()
		else:
			i += 1

func _players() -> void:
	for v in locals:
		if v.human < 0:
			continue
		var k: Array = Game.keys[v.human]
		var on := func(a: int) -> bool: return Input.is_physical_key_pressed(k[a]) or Game.pad.held(v.human, a)
		v.throttle = float(on.call(0)) - float(on.call(1)) if v.alive else 0.0
		v.steer = float(on.call(3)) - float(on.call(2)) if v.alive else 0.0
		v.firing = v.alive and playing and on.call(4)
		v.horn = v.alive and on.call(9)

func _unhandled_input(e: InputEvent) -> void:
	if not (e is InputEventKey) or not e.pressed or e.echo:
		return
	if net:
		net.key(e)
		return
	if e.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		open_menu()
		return
	if e.keycode == KEY_P and locals.size() == 1 or e.keycode == KEY_PAUSE:
		paused_game = not paused_game
		get_tree().paused = paused_game
		get_viewport().set_input_as_handled()
		return
	if e.physical_keycode == KEY_NONE:
		return
	if e.keycode == KEY_N:
		Game.o.names = not Game.o.names
	for v in locals:
		if v.human >= 0 and _command_key(v, e):
			return
	for v in locals:
		if v.human < 0:
			continue
		var k: Array = Game.keys[v.human]
		var a := k.find(e.physical_keycode)
		var f0 := KEY_F5 if v.human == 0 else KEY_F1
		if e.keycode >= f0 and e.keycode < f0 + 4:
			taunt(v, Game.taunts[v.human][e.keycode - f0])
		if locals.size() == 1 and e.keycode >= KEY_1 and e.keycode <= KEY_7:
			v.weapon = e.keycode - KEY_1
		if a >= 0 and not press(v, a):
			return

## Actions that happen once per press. false: the scene is changing.
func press(v: Vehicle, a: int) -> bool:
	match a:
		4:
			if not playing:
				if now > over_at + 4.0:
					next_round()
					return false
			elif not v.alive and v.died_at + 0.5 < now:
				spawn(v)
		5: v.weapon = (v.weapon + 1) % 7
		6: _step_turret(v, 1)
		7: _step_turret(v, -1)
		8:
			if v.alive and playing and v.destruct_at < 0.0:
				v.destruct_at = v.time + 1.2
				v.beep_at = v.time + 0.4
				sound("self_destruct", v.pos)
		10: _drop_mine(v)
	return true

## A gamepad button. Unless the D-pad is assigned to something else: left/right picks a weapon, up opens the bot orders.
func _pad(player: int, code: int) -> void:
	for v in locals:
		if v.human != player:
			continue
		if _pad_orders(v, code):
			return
		var a := Game.pad_keys.find(code)
		if a < 0 and code == Pad.A:
			a = 4
		if a >= 0:
			if net:
				net.press(v, a)
			else:
				press(v, a)
		elif code == Pad.LEFT or code == Pad.RIGHT:
			var d := 1 if code == Pad.RIGHT else 6
			if net:
				net.mine[v.human].weapon = (net.mine[v.human].weapon + d) % 7
			else:
				v.weapon = (v.weapon + d) % 7
		return

func _pad_orders(v: Vehicle, code: int) -> bool:
	if not cows_on or not playing:
		return false
	var open: Dictionary = commands.get(v.id, {})
	if open.is_empty():
		if code != Pad.UP or code in Game.pad_keys:
			return false
		_open_commands(v)
		if commands.has(v.id):
			commands[v.id].sel = 0
		return true
	var n: int = (open.mates.size() if open.step < 3 else 4) + 1 # the last one: CANCEL
	var sel: int = open.get("sel", 0)
	match code:
		Pad.UP: open.sel = (sel + n - 1) % n
		Pad.DOWN: open.sel = (sel + 1) % n
		Pad.B: commands.erase(v.id)
		Pad.A:
			if sel == n - 1:
				commands.erase(v.id)
			elif open.step < 3:
				open.who = open.mates[sel]
				open.step = 3
				open.sel = 0
			else:
				_give(v, open.who, sel)
		_: return false
	return true

func _open_commands(v: Vehicle) -> void:
	var mates := tanks.filter(func(t: Vehicle) -> bool: return t != v and t.team == v.team)
	if mates.size() > 0:
		mates.sort_custom(func(a: Vehicle, b: Vehicle) -> bool: return a.id < b.id)
		commands[v.id] = {"step": 1, "mates": mates, "tens": 0, "who": null}

func _give(v: Vehicle, who: Vehicle, cmd: int) -> void:
	say("%s: (to %s) %s!" % [v.nick, who.nick, ORDERS[cmd]], Color(1, 1, 0))
	if net:
		net.send_order(who, cmd, v)
	else:
		order(who, cmd, v)
	commands.erase(v.id)

## Vibration: when a local player loses health or dies.
var felt := {}
func _feel() -> void:
	for v in locals:
		if v.human < 0:
			continue
		var old: Array = felt.get(v.id, [v.alive, v.hp])
		if old[0] and not v.alive:
			Game.pad.shake(v.human, 1.0, 1.0, 0.5)
		elif v.alive and old[0] and v.hp < old[1] - 0.5:
			var hit: float = (old[1] - v.hp) / v.max_hp
			Game.pad.shake(v.human, 0.3 + hit, hit * 2.0, 0.12 + hit * 0.3)
		felt[v.id] = [v.alive, v.hp]

# ------------------------------------------------------------------ switching to the menu (Esc)
var menu: Control
var menu_layer: CanvasLayer

## As in the original: the match does not end, the menu opens on top of it and Esc continues. Network games keep running behind it.
func open_menu() -> void:
	if menu:
		return
	if Game.testing >= 0: # a map tested from the editor: go straight back to the editor
		Game.testing = -1
		Game.remote_map = {}
		paused_game = false
		get_tree().paused = false
		get_tree().change_scene_to_file("res://scenes/editor.tscn")
		return
	Game.save()
	paused_game = false
	if net == null:
		get_tree().paused = true
	else:
		net.menu_opened()
	menu_layer = CanvasLayer.new()
	menu_layer.layer = 50
	menu_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(menu_layer)
	menu = load("res://scenes/menu.tscn").instantiate()
	menu.game = self
	menu_layer.add_child(menu)
	DisplayServer.window_set_title("RecWar (press Esc to continue game)")

func close_menu() -> void:
	if menu == null:
		return
	Game.save()
	menu_layer.queue_free()
	menu = null
	Game.virtual_size(Game.RES[Game.o.res])
	DisplayServer.window_set_title("RecWar")
	for v in locals:
		if v.human >= 0:
			_new_look(v)
	if net == null:
		get_tree().paused = false

func _exit_tree() -> void:
	DisplayServer.window_set_title("RecWar")

## Colours and patterns changed in the menu are applied to the match; the vehicle type does not change (the rule of the original).
func _new_look(v: Vehicle) -> void:
	var p: Array = Game.players[v.human]
	if net:
		net.new_look(v, p)
		return
	v.nick = p[0]
	v.pattern = p[2]
	v.c2 = Game.color(p[4])
	var c := Game.color(p[3])
	if teams_on:
		var id := Game.team_of(c)
		var t := teams.find_custom(func(q: Dictionary) -> bool: return q.id == id)
		if t >= 0 and t != v.team: # a player who changes teams loses the vehicle and the score is reset
			for q: Dictionary in cows:
				if q.holder == v:
					q.holder = null
			v.team = t
			v.frags = 0
			v.deaths = 0
			disable(v)
		if t < 0:
			c = teams[v.team].color
	v.c1 = c
	paint_tank(v)

## Disables a vehicle without counting it in the score.
func disable(v: Vehicle) -> void:
	if not v.alive:
		return
	v.alive = false
	v.died_at = now
	v.guided = {}
	v.destruct_at = -1.0
	v.horn = false
	v.hull_s.texture = Game.sprite(Game.VKEY[v.type] + "_wreck")
	blast(v.pos, 2)

# ------------------------------------------------------------------ bot orders (Capture The Cow)
const ORDERS := ["Defend the base", "Capture the cow", "Cover me", "Freelance"]
var commands := {} ## vehicle id -> {step, mates, tens, who}

func command_key() -> Key:
	for k: Key in [KEY_B, KEY_G, KEY_H]:
		if not k in Game.keys[0]:
			return k
	return KEY_INSERT # splitscreen uses the numpad and the digits

## Numpad 0-9 (player 2: digits) opens the menu: first pick a teammate, then an order.
func _command_key(v: Vehicle, e: InputEventKey) -> bool:
	if not cows_on or not playing:
		commands.erase(v.id)
		return false
	var open: Dictionary = commands.get(v.id, {})
	var n := -1
	if v.human == 1:
		n = e.keycode - KEY_0 if e.keycode >= KEY_0 and e.keycode <= KEY_9 else -1
	else:
		if e.physical_keycode >= KEY_KP_0 and e.physical_keycode <= KEY_KP_9:
			n = e.physical_keycode - KEY_KP_0
		elif locals.size() == 1:
			if e.physical_keycode == command_key():
				if not open.is_empty():
					commands.erase(v.id)
					return true
				n = 0
			elif not open.is_empty() and e.keycode >= KEY_0 and e.keycode <= KEY_9:
				n = e.keycode - KEY_0
	if n < 0:
		return false
	if open.is_empty():
		_open_commands(v)
		return true
	open.erase("sel") # continues with the keyboard: remove the gamepad highlight
	var m: Array = open.mates
	match open.step:
		1:
			if m.size() > 9:
				open.tens = n * 10
				open.step = 2
				if open.tens > m.size():
					commands.erase(v.id)
			elif n == 0 or n > m.size():
				commands.erase(v.id)
			else:
				open.who = m[n - 1]
				open.step = 3
		2:
			var i: int = open.tens + n
			if i == 0 or i > m.size():
				commands.erase(v.id)
			else:
				open.who = m[i - 1]
				open.step = 3
		3:
			if n >= 1 and n <= 4:
				_give(v, open.who, n - 1)
			if n <= 4:
				commands.erase(v.id)
	return true

func order(t: Vehicle, cmd: int, by: Vehicle) -> void:
	if not t in tanks or t.team != by.team:
		return
	if t.bot:
		var b := t.bot
		b.base_mission = [Bot.DEFEND, Bot.CAPTURE, Bot.FOLLOW, Bot.HUNT][cmd]
		b.base_leader = by
		b.reset()
		if cmd == 0 and not cows[t.team].home:
			b.mission = Bot.RETRIEVE
		for i in cows.size(): # if it carries a cow, it takes that home first
			if cows[i].holder == t:
				b.mission = Bot.CAPTURE
				b.goal_team = i
	elif net:
		net.tell_order(t, cmd, by)
	else:
		tell(t, 2, "%s: %s!" % [by.nick, ORDERS[cmd]], Color(1, 1, 0))

## The turret turns in steps of 45 degrees (left: +1). At most 90 degrees on the hovercraft because of its fans.
func _step_turret(v: Vehicle, d: int) -> void:
	if not v.alive or (v.type == Vehicle.HOVER and absi(v.turret_step + d) > 2):
		return
	v.turret_step += d
	v.turret_dir = -d
	if v.turret_step > 4:
		v.turret_step = -3
	elif v.turret_step < -4:
		v.turret_step = 3

# ------------------------------------------------------------------ movement
func _move(v: Vehicle, dt: float) -> void:
	var c := map.cell(v.pos)
	var tex := map.value(c) >> 2
	var a := map.grip[tex]
	var b := map.power[tex]
	var f := Vector2.from_angle(v.ang)
	var acc := Vector2.ZERO
	var tor := 0.0
	var drive := v.alive and playing and v.guided.is_empty()
	if drive:
		match v.type:
			Vehicle.TANK:
				acc = f * v.throttle * 200.0 * b
				tor = v.steer * 8.0 * b
			Vehicle.HOVER:
				acc = f * v.throttle * 200.0
				tor = v.steer * 8.0
			Vehicle.HUMMER:
				acc = f * v.throttle * 225.0 * b
				var s := v.vel.dot(f)
				tor = signf(s) * v.steer * 10.0 * b * minf(1.0, absf(s) / 75.0)
	if v.type == Vehicle.HOVER:
		if v.alive:
			acc -= v.vel * v.vel.length() * 0.003
			tor -= 2.0 * v.spin
		else:
			acc -= v.vel * 2.0 * a
			tor -= 4.0 * a * v.spin
	else:
		acc -= f * v.vel.dot(f) * a
		tor -= 4.0 * a * v.spin
		var sp := v.vel.length()
		if sp > 0.001:
			var side := f.orthogonal()
			var vs := v.vel.dot(side)
			var drop := 500.0 * a * minf(1.0, sp) * absf(vs) / sp * dt
			v.vel -= side * (vs - move_toward(vs, 0.0, drop))
	v.vel += acc * dt
	if (v.throttle == 0.0 or not drive) and v.vel.length() < acc.length() * dt * 0.5 + 0.4 and v.type != Vehicle.HOVER:
		v.vel = Vector2.ZERO
	v.pos += v.vel * dt
	v.spin += tor * dt
	v.ang = wrapf(v.ang + v.spin * dt, -PI, PI)
	if v.turret_dir != 0.0:
		v.turret = wrapf(v.turret + v.turret_dir * 2.0 * dt, -PI, PI)
		var want := wrapf(-v.turret_step * PI / 4, -PI, PI)
		if absf(angle_difference(v.turret, want)) < 2.0 * dt:
			v.turret = want
			v.turret_dir = 0.0
	v.update_corners()
	# edge of the map
	for i in 4:
		var p := v.corners[i]
		var bump := false
		for k in 2:
			if p[k] < 0.0:
				v.pos[k] -= 0.3 * p[k]
				v.vel[k] = 0.3 * absf(v.vel[k])
				bump = true
			elif p[k] > map.px[k]:
				v.pos[k] += 0.3 * (map.px[k] - p[k])
				v.vel[k] = -0.3 * absf(v.vel[k])
				bump = true
		if bump and v.bot and v.type == Vehicle.HUMMER:
			_bump(v, -1.0 if i < 2 else 1.0)
	v.update_corners()
	if not quiet:
		_water(v, dt)

func _water(v: Vehicle, dt: float) -> void:
	for i in 4:
		if sparks.size() < 3000 and map.kind_at(map.cell(v.corners[i])) == MapData.WATER and randf() < dt * 60.0:
			for q in 3:
				var at := v.corners[i].lerp(v.corners[(i + 1) % 4], randf() * 0.5) + Vector2.from_angle(randf() * TAU) * randf() * 8.0
				sparks.append([at, Color8(0, randi() % 256, 255), now + 0.1 + randf() * 0.1])

func _bump(v: Vehicle, dir: float) -> void:
	v.bot.bump = dir
	v.bot.bump_at = now

func _hit_walls(v: Vehicle) -> void:
	for i in range(-1, 4):
		var p := v.pos if i < 0 else v.corners[i]
		var c := map.cell(p)
		if map.kind_at(c) != MapData.WALL:
			continue
		if v.bot and v.type == Vehicle.HUMMER and i >= 0:
			_bump(v, -1.0 if i < 2 else 1.0)
		var d := p - map.center(c)
		var k := 0 if absf(d.x) > absf(d.y) else 1
		# do not push towards a neighbour that is a wall too
		var n := c
		n[k] += 1 if d[k] >= 0.0 else -1
		if map.kind_at(n) == MapData.WALL:
			k = 1 - k
		var s := 1.0 if d[k] >= 0.0 else -1.0
		v.pos[k] += s * 1.3 * (32.0 - absf(d[k]))
		v.vel[k] = s * 0.3 * absf(v.vel[k])
		v.update_corners()
	# if wall corners get into the body
	var c0 := map.cell(v.pos)
	for y in range(c0.y, c0.y + 2):
		for x in range(c0.x, c0.x + 2):
			var p := Vector2(x, y) * MapData.T
			var free := Vector2.ZERO
			var solid := false
			for q: Vector2i in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
				if map.kind_at(Vector2i(x, y) + q) == MapData.WALL:
					solid = true
				else:
					free += Vector2(q) + Vector2(0.5, 0.5)
			if not solid or free == Vector2.ZERO or not v.contains(p):
				continue
			free = free.normalized()
			var into := v.vel.dot(free)
			if into < 0.0:
				v.vel -= free * into * 1.3
			for step in 60:
				v.pos += free * 0.5
				if not v.contains(p):
					break
			v.update_corners()

func _ram() -> Array:
	var hit := []
	for i in tanks.size():
		var a := tanks[i]
		for j in range(i + 1, tanks.size()):
			var b := tanks[j]
			if a.pos.distance_squared_to(b.pos) > 2700.0 or not _overlap(a, b):
				continue
			hit.append(a)
			hit.append(b)
			var mean := (a.vel + b.vel) * 0.5
			var va := a.vel
			a.vel = mean + (mean - a.vel) * 0.3
			b.vel = mean + (mean - b.vel) * 0.3
			var d := a.pos - b.pos
			d = Vector2.RIGHT.rotated(randf() * TAU) if d.length() < 0.01 else d.normalized()
			for step in 80:
				a.pos += d * 0.25
				b.pos -= d * 0.25
				a.update_corners()
				b.update_corners()
				if not _overlap(a, b):
					break
			for q: Array in [[a, b], [b, a]]:
				var v: Vehicle = q[0]
				if v.bot and v.alive:
					var ahead: float = (q[1].pos - v.pos).dot(Vector2.from_angle(v.ang))
					if absf(ahead) > 12.0:
						_bump(v, -1.0 if ahead > 0.0 else 1.0)
	return hit

func _overlap(a: Vehicle, b: Vehicle) -> bool:
	for i in 4:
		if a.contains(b.corners[i]) or b.contains(a.corners[i]):
			return true
	for i in 4:
		for j in 4:
			if Geometry2D.segment_intersects_segment(a.corners[i], a.corners[(i + 1) % 4], b.corners[j], b.corners[(j + 1) % 4]) != null:
				return true
	return false

# ------------------------------------------------------------------ weapons
func _weapons(v: Vehicle) -> void:
	var t := v.time + 0.0001
	if v.destruct_at > 0.0 and v.alive:
		if t >= v.destruct_at:
			v.destruct_at = -1.0
			if client:
				return # the host reports the result
			boom(v.pos, -1)
			var p := v.pos
			damage(v, v, 100000.0)
			for q in tanks:
				var d := q.pos.distance_to(p)
				if q != v and d < 200.0:
					damage(q, v, (1.0 - 0.005 * d) * 300.0)
			return
		if t >= v.beep_at:
			v.beep_at += 0.4
			sound("self_destruct", v.pos)
	if v.bfg_at > 0.0 and t >= v.bfg_at:
		v.bfg_at = -1.0
		var dir := v.gun_angle() if v.alive else randf() * TAU
		_launch(v, 6, v.muzzle() if v.alive else v.pos, dir, v.vel, v.tick)
	if not v.alive or not v.firing or t < v.next_shot:
		v.was_firing = v.firing and v.alive
		return
	v.last_shot = v.time
	# the seed comes from the player's step count, so both sides produce the same spread
	rng.seed = hash(v.tick * 16 + v.id) if net else randi()
	var a := v.gun_angle()
	match v.weapon:
		0:
			sound("fire_bullet", v.pos, -4.0)
			var at := v.next_shot if v.was_firing and v.bullets < 50 else v.time
			while at <= t:
				_launch(v, 0, v.muzzle(true), a + rng.randf() * 0.1 - 0.05, v.vel, v.tick, v.time - at)
				v.bullets -= 1
				if v.bullets <= 0:
					v.bullets = 50
					at += 1.0
					break
				at += 0.016 if v.type == Vehicle.HOVER else 0.05
			v.next_shot = at
		1:
			v.next_shot = v.time + 1.0
			_launch(v, 1, v.muzzle(), a, v.vel, v.tick)
		2:
			v.next_shot = v.time + 1.5
			_launch(v, 2, v.muzzle(), a, v.vel, v.tick)
		3:
			var hum := v.type == Vehicle.HUMMER
			var g := v.ang + v.turret + ((rng.randf() - 0.5) * 0.15 if hum else 0.0)
			_launch(v, 3, v.turret_point(Vector2(6.5, (0.3 - 0.11667 * (v.clip % 6)) * 22.0)) if hum else v.muzzle(), g, v.vel, v.tick)
			v.clip -= 1
			if v.clip <= 0:
				v.clip = 12 if hum else 6
				v.next_shot = v.time + 1.5
			else:
				v.next_shot = v.time + (0.1 if hum else 0.2)
		4, 5:
			v.next_shot = v.time + 1.5
			var g := v.geo()
			var left := Vector2.from_angle(v.ang - PI / 2)
			_launch(v, v.weapon, v.hull_point(Vector2(g.l / 4.0, -0.45 * g.w)), v.ang, v.vel + left * (100.0 if v.weapon == 4 else 200.0), v.tick)
		6:
			v.next_shot = v.time + 2.5
			v.bfg_at = v.time + 0.818
			_launch(v, 7, v.pos, 0.0, Vector2.ZERO, v.tick)
	v.was_firing = true

var rng := RandomNumberGenerator.new()

## The shot itself. In a network game the same data goes to the other players. w: weapon, 6 BFG ball, 7 BFG charging sound.
func _launch(v: Vehicle, w: int, p: Vector2, a: float, vel: Vector2, sd: int, early := 0.0) -> void:
	var id := v.id << 26 | sd
	if quiet:
		if w == 5:
			v.guided = net.known_rocket(id)
		return
	if net and not client:
		net.ev_fire(v, w, p, a, vel, sd)
	match w:
		0:
			shots.append({"p": p, "v": Vector2.from_angle(a) * 800.0 + vel, "by": v, "t": now - early, "q": p, "lag": v.lag})
		1: _rail(v, p, a)
		2:
			rng.seed = hash(sd)
			for i in 40:
				if bombs.size() >= 1024:
					break
				var z := Vector2.from_angle(a) * 300.0 + vel + Vector2.from_angle(rng.randf() * TAU) * rng.randf() * 180.0
				bombs.append({"p": p, "v": z, "by": v, "end": now + ((rng.randf() - 0.5) * 0.4 + 1.0) * 0.8})
		3, 4, 5:
			var r := {"id": id, "k": w - 3, "p": p, "v": vel, "a": a, "w": 0.0, "by": v, "t": now, "lock": null, "end": 1 << 40}
			rockets.append(r)
			if w == 5:
				v.guided = r
		6:
			var dir := Vector2.from_angle(a)
			balls.append({"id": id, "p": p, "d": dir, "v": vel + dir * 150.0, "by": v, "t": now, "hits": []})
		7: sound("fire_bfg", p)

## An explosion; in a network game the guests are told too.
func boom(p: Vector2, kind: int, id := 0) -> void:
	if net:
		net.ev_boom(p, kind, id)
	blast(p, kind)

## The shot looks back by the delay the shooter saw on screen (machine gun and railgun only).
func _crossed(t: Vehicle, lag: int, a: Vector2, b: Vector2) -> bool:
	if lag <= 0 or t.hist.size() <= lag:
		return t.pos.distance_squared_to(b) < 6400.0 and t.crossed(a, b)
	var p := t.pos
	var g := t.ang
	var old: Array = t.hist[-1 - lag]
	t.pos = old[0]
	t.ang = old[1]
	t.update_corners()
	var hit := t.crossed(a, b)
	t.pos = p
	t.ang = g
	t.update_corners()
	return hit

## How ready the weapon is, in percent (yellow bar).
func ready_pct(v: Vehicle) -> float:
	if v.weapon == 0 and v.bullets < 50:
		return v.bullets / 50.0
	var full := 12 if v.type == Vehicle.HUMMER else 6
	if v.weapon == 3 and v.clip < full:
		return float(v.clip) / full
	if v.next_shot <= v.last_shot:
		return 1.0
	return clampf((v.time - v.last_shot) / (v.next_shot - v.last_shot), 0.0, 1.0)

func _rail(v: Vehicle, from: Vector2, a: float) -> void:
	sound("rail", from)
	if map.kind_at(map.cell(from)) == MapData.WALL:
		return
	var to := from + Vector2.from_angle(a) * (map.size.x + map.size.y) * 64.0
	var h := map.hit(from, to)
	if h != Vector2.INF:
		to = h
	for t in tanks:
		if t != v and t.alive and (_crossed(t, v.lag, from, to) if v.lag > 0 else t.crossed(from, to)):
			if not client:
				t.vel += Vector2.from_angle(a) * 200.0
			damage(t, v, 75.0)
	var n := int(minf(from.distance_to(to), 2500.0))
	for i in n:
		if sparks.size() > 12000:
			break
		var p := from.lerp(to, randf()) + Vector2.from_angle(randf() * TAU) * randf() * 5.0
		sparks.append([p, Color8(0, randi() % 128 + 128, 255), now + 0.1 + randf() * 0.4])

func _drop_mine(v: Vehicle) -> void:
	if not v.alive or not playing or v.mines <= 0:
		return
	v.mines -= 1
	var g := v.geo()
	var p := v.hull_point(Vector2(-g.p * g.l - 5.5, 0))
	add_mine(p, v, now + 0.25)
	if net:
		net.ev_mine(mines[-1])

var mine_id := 0
func add_mine(p: Vector2, by: Vehicle, t: float, id := 0) -> void:
	var k := map.kind_at(map.cell(p))
	mine_id += 1
	mines.append({"id": id if id else -mine_id, "p": p, "by": by, "t": t, "tex": "mine_water" if k == MapData.WATER else ("mine_snow" if map.snowy else "mine")})

func _mines() -> void:
	var i := 0
	while i < mines.size():
		var q: Dictionary = mines[i]
		var gone := false
		if q.t < now:
			if q.t + 60.0 < now:
				gone = true
				boom(q.p, 1, q.id)
			else:
				for t in tanks:
					if t.contains(q.p):
						gone = true
						boom(q.p, 1, q.id)
						t.vel += (t.pos - q.p).normalized() * 150.0
						damage(t, q.by if q.by else t, 50.0)
						break
		if gone:
			if q.by:
				q.by.mines += 1
			mines.remove_at(i)
		else:
			i += 1

func _splash(p: Vector2, r: float, dmg: float, by: Vehicle) -> void:
	for t in tanks:
		if t.alive and t.pos.distance_to(p) < r:
			damage(t, by, dmg)

func _projectiles(dt: float) -> void:
	var i := 0
	while i < shots.size():
		var s: Dictionary = shots[i]
		var step: float = now - s.t
		s.t = now
		s.q = s.p
		s.p += s.v * step
		var end := map.hit(s.q, s.p)
		var gone := end != Vector2.INF or not Rect2(Vector2.ZERO, map.px).has_point(s.p)
		var stop: Vector2 = s.p if end == Vector2.INF else end
		for t in tanks:
			if t != s.by and t.alive and _crossed(t, s.lag, s.q, stop):
				damage(t, s.by, 4.0)
				sound("bullet_impact", s.p, -6.0)
				gone = true
				break
		if gone:
			shots[i] = shots[-1]
			shots.pop_back()
		else:
			i += 1
	i = 0
	while i < bombs.size():
		var s: Dictionary = bombs[i]
		s.p += s.v * dt
		for k in 2:
			if s.p[k] < 0.0 or s.p[k] > map.px[k]:
				s.p[k] = clampf(s.p[k], 0.0, map.px[k])
				s.v[k] = -s.v[k]
		if s.end < now:
			bombs[i] = bombs[-1]
			bombs.pop_back()
			blast(s.p, 1, randi() % 6 == 0)
			_splash(s.p, 30.0, 30.0, s.by)
		else:
			i += 1
	for r: Dictionary in rockets.duplicate():
		if net == null or not net.steers(r, dt):
			step_rocket(r, dt)
	i = 0
	while i < balls.size():
		var s: Dictionary = balls[i]
		var from: Vector2 = s.p
		s.v += (s.d * 150.0 - s.v) * dt
		s.p += s.v * dt
		s.hits = []
		var wall := map.hit(from, s.p) != Vector2.INF or not Rect2(Vector2.ZERO, map.px).has_point(s.p)
		var gone := wall
		if playing:
			for t in tanks:
				if t != s.by and t.alive and t.pos.distance_to(s.p) < 150.0 and map.clear(s.p, t.pos):
					s.hits.append(t)
					damage(t, s.by, 50.0 * dt)
		for t in tanks:
			if not gone and t.alive and (t != s.by or now - s.t > 0.6) and t.crossed(from, s.p):
				gone = true
		if gone:
			balls.remove_at(i)
			if client:
				if wall:
					net.shown(s.id)
					blast(s.p, 3)
				continue
			boom(s.p, 3, s.id)
			_splash(s.p, 60.0, 160.0, s.by)
		else:
			i += 1

## Moves a rocket; removes it from the list if it exploded.
func step_rocket(s: Dictionary, dt: float) -> void:
	var from: Vector2 = s.p
	var f := Vector2.from_angle(s.a)
	var by: Vehicle = s.by
	if s.k == 0:
		s.v += (f * 1000.0 - s.v * 0.7) * dt
	else:
		var tor := 0.0
		if s.k == 2 and by.human >= 0:
			tor = by.steer * 14.0 if by.alive and is_same(by.guided, s) else 0.0
		else:
			tor = _seek(s)
		s.v += (f * 1000.0 - s.v * 3.0) * dt
		if s.k == 2:
			var side := f.orthogonal()
			var vs: float = s.v.dot(side)
			var sp: float = maxf(s.v.length(), 0.01)
			s.v -= side * (vs - move_toward(vs, 0.0, 1000.0 * dt * minf(1.0, sp) * absf(vs) / sp))
		s.w += (tor - 5.0 * s.w) * dt
		s.a = wrapf(s.a + s.w * dt, -PI, PI)
	s.p += s.v * dt
	var end := map.hit(from, s.p)
	var wall := end != Vector2.INF or not Rect2(Vector2.ZERO, map.px).has_point(s.p)
	var gone := wall
	if end != Vector2.INF:
		s.p = end
	if not gone:
		for t in tanks:
			if t.alive and (t != by or (s.k > 0 and now - s.t > 0.4)) and t.pos.distance_squared_to(s.p) < 3600.0 and t.crossed(from, s.p):
				gone = true
				break
	if not gone:
		return
	end_rocket(s)
	if client:
		if wall: # both sides compute wall hits; vehicle hits are reported by the host
			net.shown(s.id)
			blast(s.p, 1 if s.k == 0 else 2)
		return
	boom(s.p, 1 if s.k == 0 else 2, s.id)
	_splash(s.p, 30.0 if s.k == 0 else 60.0, 40.0 if s.k == 0 else 90.0, by)

func end_rocket(s: Dictionary) -> void:
	s.end = s.by.tick
	for i in rockets.size():
		if is_same(rockets[i], s):
			rockets.remove_at(i)
			break
	if is_same(s.by.guided, s):
		s.by.guided = {}

## Homing missile: locks on to the nearest vehicle it sees within 45 degrees of its nose.
func _seek(s: Dictionary) -> float:
	var t: Vehicle = s.lock
	if t and (not t.alive or absf(angle_difference(s.a, (t.pos - s.p).angle())) > 0.7854):
		t = null
	if t == null:
		var bd := INF
		for q in tanks:
			if q == s.by or not q.alive:
				continue
			if absf(angle_difference(s.a, (q.pos - s.p).angle())) < 0.7854 and map.clear(s.p, q.pos):
				var d: float = q.pos.distance_squared_to(s.p) * (1000000.0 if same_team(q, s.by) else 1.0)
				if d < bd:
					bd = d
					t = q
	s.lock = t
	if t == null:
		return 0.0
	var a := angle_difference(s.a, (t.pos - s.p).angle())
	if s.k == 2:
		return 0.0 if absf(a) <= 0.2 else signf(a) * 14.0
	return signf(a) * 10.0

# ------------------------------------------------------------------ cows
func _cows(dt: float) -> void:
	for i in cows.size():
		var c: Dictionary = cows[i]
		var own: String = teams[i].name
		var holder: Vehicle = c.holder
		if holder and not holder.alive:
			c.holder = null
			_cow_sound("moo", c.pos)
			var at := _base_at(c.pos)
			if at == i:
				_cow_say("%s dropped team %s's cow at it's base" % [holder.nick, own])
				_cow_home(i)
				continue
			if at >= 0 and cows[at].home:
				_cow_say("%s dropped team %s's cow at team %s's base" % [holder.nick, own, teams[at].name])
				_score_cow(at, i, 1, holder)
				continue
			_cow_say("%s dropped team %s's cow" % [holder.nick, own])
			while map.kind_at(map.cell(c.pos)) == MapData.WALL:
				c.pos += (holder.pos - c.pos).normalized() * 8.0 + Vector2(randf() - 0.5, randf() - 0.5)
		elif holder:
			c.pos = holder.pos - Vector2.from_angle(holder.ang) * 6.0
			c.ang = holder.ang + PI / 2
			for k in teams.size():
				if k == holder.team and cows[k].home and map.cell(c.pos) == map.bases[teams[k].base]:
					_cow_sound("moo", c.pos)
					_cow_say("%s scored with team %s's cow!!!" % [holder.nick, own])
					_score_cow(k, i, 0, holder)
		if c.holder == null:
			if c.home:
				var b := base_pos(i)
				var q := Vector2(sin(now * 0.2), sin(now * 0.30581)) * 25.6
				var np := b + q
				if np.distance_to(c.pos) > 0.001:
					c.ang = (np - c.pos).angle()
				c.pos = np
			else:
				# a cow left alone wanders around slowly
				var n: Vector2 = c.pos + Vector2.from_angle(c.ang) * 21.333
				var tries := 0
				while (not map.clear(c.pos, n) or not Rect2(Vector2.ZERO, map.px).has_point(n)) and tries < 20:
					c.ang = randf() * TAU
					n = c.pos + Vector2.from_angle(c.ang) * 21.333
					tries += 1
				c.ang += (randf() - 0.5) * dt * 4.0
				c.pos += Vector2.from_angle(c.ang) * 6.0 * dt
				if map.cell(c.pos) == map.bases[teams[i].base]:
					_cow_say("Team %s's cow retunred to base by itself" % own)
					_cow_home(i)
				else:
					var at := _base_at(c.pos)
					if at >= 0 and cows[at].home:
						_cow_sound("moo", c.pos)
						_cow_say("Team %s's cow walked to team %s's base by itself!!!" % [own, teams[at].name])
						_score_cow(at, i, 2, null)
			for v in tanks:
				if not v.alive or not playing or v.pos.distance_to(c.pos) > 32.0:
					continue
				if v.team == i:
					if not c.home:
						_cow_sound("moo", c.pos)
						_cow_say("%s returned team %s's cow" % [v.nick, own])
						_cow_home(i)
						break
				elif cows.find_custom(func(z: Dictionary) -> bool: return z.holder == v) < 0:
					c.holder = v
					c.home = false
					c.moo_at = now
					_cow_sound("moo", c.pos)
					_cow_say("%s captured team %s's cow!" % [v.nick, own])
					for t in tanks:
						if t.bot and t.team == i and (t.bot.mission != Bot.CAPTURE or (t.bot.base_mission != Bot.CAPTURE and cow_of(t.bot.goal_team).get("holder") != t)):
							t.bot.mission = Bot.RETRIEVE
						if t == v and t.bot:
							t.bot.mission = Bot.CAPTURE
							t.bot.goal_team = i
					break
		if not c.home and c.moo_at < now:
			c.moo_at = now + 0.9
			_cow_sound("alarm", base_pos(i), -6.0)

func _base_at(p: Vector2) -> int:
	var c := map.cell(p)
	for k in teams.size():
		if map.bases[teams[k].base] == c:
			return k
	return -1

## how: 0 carried, 1 dropped on top, 2 the cow walked by itself.
func _score_cow(k: int, i: int, how: int, by: Vehicle) -> void:
	teams[k].cows += 1
	cow_scored(k, i, how, by)
	if net:
		net.ev_score(k, i, how, by)
	for t in tanks: # the carrier and its escorts return to their own duty
		if t.bot and (t == by or (t.bot.mission == Bot.FOLLOW and by and t.bot.leader == by)):
			t.bot.reset()
			t.bot.goal_team = -1
	_cow_home(i)
	_check_limit()

func _cow_home(i: int) -> void:
	cows[i].home = true
	cows[i].holder = null
	for t in tanks:
		if t.bot and t.team == i and t.bot.mission == Bot.RETRIEVE:
			t.bot.reset()

func cow_scored(k: int, i: int, how: int, by: Vehicle) -> void:
	for v in locals:
		if v.team == k:
			tell(v, 1, [("Your team scored with team %s's cow" % teams[i].name), "%s gave you a cow" % (by.nick if by else "Someone"), "Team %s's cow walked to your base" % teams[i].name][how])

# ------------------------------------------------------------------ drawing
func _process(_dt: float) -> void:
	_feel()
	for v in tanks:
		var g := v.ang + v.aoff
		v.hull_s.position = v.pos + v.off
		v.hull_s.rotation = g
		v.hull_s.z_index = 0
		v.hull_s.visible = not v.hidden
		v.hull_sh.visible = Game.o.shadows and not v.hidden
		v.tur_s.visible = v.alive
		v.tur_s.position = v.hull_s.position + (v.geo().at as Vector2).rotated(g)
		v.tur_s.rotation = g + v.turret
		v.hull_sh.position = v.hull_s.position + Vector2(4, 4)
		v.hull_sh.rotation = g
		v.tur_sh.visible = v.alive and Game.o.shadows
		v.tur_sh.position = v.tur_s.position + Vector2(6, 6)
		v.tur_sh.rotation = v.tur_s.rotation
	_sync(rocket_pool, rockets.size(), "rockets", func(s: Sprite2D, i: int) -> void:
		var r: Dictionary = rockets[i]
		s.texture = Game.sprite(["rocket", "missile", "guided"][r.k])
		s.position = r.p
		s.rotation = r.a
		s.offset.x = -24.0)
	_sync(mine_pool, mines.size(), "mines", func(s: Sprite2D, i: int) -> void:
		s.texture = Game.sprite(mines[i].tex)
		s.position = mines[i].p)
	for i in cows.size():
		cow_pool[i].position = cows[i].pos
		cow_pool[i].rotation = cows[i].ang
		cow_shadows[i].position = cows[i].pos + Vector2(4, 4)
		cow_shadows[i].rotation = cows[i].ang
		cow_shadows[i].visible = Game.o.shadows
	var k := 0
	while k < blasts.size():
		if blasts[k][2] + 0.5 < now:
			blasts.remove_at(k)
		else:
			k += 1
	_sync(blast_pool, blasts.size(), "blasts", func(s: Sprite2D, i: int) -> void:
		var b: Array = blasts[i]
		s.texture = Game.sprite("explosion_blue" if b[1] == 3 else "explosion")
		s.hframes = 13
		s.frame = clampi(int((now - b[2]) * 26.0), 0, 12)
		s.scale = Vector2.ONE / 3.0 * ({1: 0.5, 2: 1.0, 3: 1.0, -1: 2.0}[b[1]] as float)
		s.position = b[0])
	for n in ["low", "balls", "top"]:
		(layers[n] as Node2D).queue_redraw()
	for i in locals.size():
		var v := locals[i]
		var sp := v.vel.length()
		var hz: float = [25000.0 + fmod(sp * 350.0, 20000.0) * 0.5, 14000.0 + sp * 100.0, 10000.0 + absf(v.throttle) * 5000.0 + fmod(sp * sp, 20000.0) * 0.5][v.type]
		engines[i].pitch_scale = hz / [16000.0, 16000.0, 16000.0][v.type]
		engines[i].stream_paused = not v.alive or not playing
	var h := false
	for v in tanks:
		if v.horn:
			for l in locals:
				h = h or l.pos.distance_to(v.pos) < 800.0
	if h != alarm.playing:
		alarm.playing = h
	while log_lines.size() > 0 and log_lines[0][2] < now:
		log_lines.pop_front()

func _sync(pool: Array[Sprite2D], n: int, layer: String, f: Callable) -> void:
	while pool.size() < n:
		pool.append(_spr(layer, "rocket"))
	for i in pool.size():
		pool[i].visible = i < n
		if i < n:
			f.call(pool[i], i)

var sync_shape := 0
var sync_dir := 1

## The text lies on the ground; job on the left, name on the right (places and colours of the original).
func _draw_credits() -> void:
	var l: Node2D = layers.mines
	var f := Classic.font(true)
	var y := 0
	var rows := []
	for t in Game.pack.text("credits.txt").replace("\r", "").split("\n"):
		var who := t.begins_with("Wil") or t.begins_with("Dir")
		if not who:
			y += 1
		rows.append([t.strip_edges(), Vector2(704 if who else 192, y * 64 + 30)])
	# below the original list: who made the remake
	rows.append(["Modernized by", Vector2(192, (y + 1) * 64 + 30)])
	rows.append(["Batuhan Semih Orhan", Vector2(704, (y + 1) * 64 + 30)])
	for k in 2:
		for q: Array in rows:
			l.draw_string(f, q[1] + (Vector2(3, 3) if k == 0 else Vector2.ZERO), q[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 32, Color8(0, 92, 0) if k == 0 else Color8(0, 160, 0))

func _draw_low() -> void:
	var l: Node2D = layers.low
	for s: Array in sparks:
		l.draw_rect(Rect2(s[0] - Vector2(0.6, 0.6), Vector2(1.2, 1.2)), s[1])
	for b: Dictionary in balls:
		for t: Vehicle in b.hits:
			l.draw_line(b.p, t.pos, Color(0, 1, 0), 1.0, true)

func _draw_balls() -> void:
	for b: Dictionary in balls:
		(layers.balls as Node2D).draw_circle(b.p, 4.0, Color8(randi() % 256, 255, randi() % 256), true, -1.0, true)

func _draw_top() -> void:
	var l: Node2D = layers.top
	for r: Dictionary in rockets:
		if r.k == 1 and r.lock:
			var t: Vector2 = r.lock.pos
			for i in 16:
				l.draw_arc(t, 20.0, i * TAU / 16, (i + 0.5) * TAU / 16, 4, Color(0, 1, 0), 1.0, true)
			l.draw_dashed_line(t + (r.p - t).normalized() * 20.0, r.p, Color(0, 1, 0), 1.0, 3.0)
	for s: Dictionary in shots:
		l.draw_line(s.p, s.p - s.v * 0.01, Color(1, 1, 0), 1.2, true)
	for b: Dictionary in bombs:
		l.draw_rect(Rect2(b.p + Vector2(0.4, 0.4), Vector2(1.4, 1.4)), Color.BLACK)
		l.draw_rect(Rect2(b.p - Vector2(0.6, 0.6), Vector2(1.4, 1.4)), Color(1, 1, 0))
	if cows_on and Game.o.shadows: # in the original, "No shadows" also turns off the alarm lights
		for c: Dictionary in cows:
			if not c.home:
				var tex := Game.sprite("alarm")
				var b := base_pos(c.team)
				for q: Vector2 in [Vector2(-29, -29), Vector2(29, -29), Vector2(-29, 29), Vector2(29, 29)]:
					l.draw_set_transform(b + q, now * 6.1, Vector2(0.25, 0.25))
					l.draw_texture(tex, -tex.get_size() / 2, Color(1, 1, 1, 0.75))
				l.draw_set_transform(Vector2.ZERO)
