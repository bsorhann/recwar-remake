class_name Netplay
extends Node
## A network match. Host: runs the match and sends the state 30 times per second.
## Guest: drives its own tank at once (prediction) and corrects it when the host answers; shows the others slightly in the past, smoothly.

const DT := 1.0 / 120.0
const EVERY := 4 ## steps per packet
enum { FWD = 1, BACK = 2, LEFT = 4, RIGHT = 8, FIRE = 16, HORN = 32, TURN_L = 64, TURN_R = 128, DESTRUCT = 256, MINE = 512, SPAWN = 1024 }
enum { E_FIRE = 1, E_BOOM, E_KILL, E_MINE, E_SAY, E_SOUND, E_SCORE }
const SOUNDS := ["moo", "alarm"]
const SECOND := 4 ## number of player 2 on the same computer: connection no + 4
const BOTS := 8 ## bot numbers 8-31
const MAX_BOTS := 24

var m: Node2D
var me: Vehicle
var tk := 0

## One person playing on this computer. There are two of them in splitscreen.
class Own:
	var v: Vehicle
	var acts := 0
	var turns: Array[int] = []
	var weapon := 0
	var pend: Array[int] = [] ## guest: inputs not confirmed yet; the oldest one is first
	var first := 1
	var sent := 0

var mine: Array[Own] = []
var chat_box: LineEdit
var team_box: Control
var team_at := 0.0
var team_for: Vehicle
# host
var peers := {} ## no -> {own: [{v, q, first, target, run, low, drain}], ev, chat_at}
# guest
var snaps: Array = []
var events: Array = []
var offs: Array[float] = []
var base := 0.0
var delay := 8.0
var rt := -1.0
var guided_seen := {}
var blown := {}
var heard_at := 0.0
var ready_at := 0.0
var synced := false

func start() -> void:
	Net.packet.connect(_packet)
	Net.peer_left.connect(_left)
	Net.moving.connect(_keep)
	if Net.moved != "":
		_note(Net.moved)
		Net.moved = ""
	if Net.host and Net.carry.has("v"):
		_take_over()
	elif Net.host:
		for no: int in Net.roster.keys():
			if no >= BOTS:
				Net.roster.erase(no)
		for no: int in [Net.me, Net.me + SECOND]:
			if Net.roster.has(no):
				_add(no)
		for i in _bots_wanted():
			_add_bot()
		if m.teams_on:
			for no: int in [Net.me, Net.me + SECOND]:
				if Net.want.has(no) and Net.roster.has(no):
					_find(no).c1 = Game.color(Game.TEAMS[Net.want[no]][1])
			m._make_teams()
			m._paint_all()
	else:
		m.teams_on = false # the teams arrive with the host's SYNC packet
		m.cows_on = false
		for no: int in Net.roster:
			_restore(_add(no))
	me = _find(Net.me)
	for no: int in [Net.me, Net.me + SECOND]:
		if Net.roster.has(no):
			var o := Own.new()
			o.v = _find(no)
			o.v.human = mine.size()
			mine.append(o)
			m.locals.append(o.v)
	m._make_engines()
	if Net.host:
		for v: Vehicle in m.tanks:
			if v.hidden and not v.has_meta("kept") and (not is_mine(v) or not m.teams_on or Net.want.has(v.id)):
				m.spawn(v)
		_next_team.call_deferred()
	else:
		for o in mine:
			if o.v.hidden:
				o.v.pos = m.map.px / 2
		_send_ready()

# ------------------------------------------------------------------ taking over a match
## When the host leaves, the last seen state is saved. Everything goes on except bullets in the air.
func _keep() -> void:
	if not synced:
		return # not in the match yet: an earlier save stays valid if there is one
	while events.size() > 0:
		_event(events.pop_front())
	var c := {"playing": m.playing, "v": {}, "mines": [], "teams": [], "cows": []}
	var last: Dictionary = snaps[-1] if snaps.size() > 0 else {"v": {}, "c": []}
	for v: Vehicle in m.tanks:
		var d := {"frags": v.frags, "deaths": v.deaths, "team": v.team, "c1": v.c1, "hidden": v.hidden, "alive": v.alive,
			"pos": v.pos, "vel": v.vel, "ang": v.ang, "turret": v.turret, "hp": v.hp / v.max_hp}
		if is_mine(v):
			d.ammo = [v.bullets, v.clip, v.mines, v.weapon]
		elif last.v.has(v.id):
			var p: Array = last.v[v.id]
			d.merge({"pos": p[0], "vel": p[1], "ang": p[2], "turret": p[3], "alive": p[4] & 1 != 0, "hp": (p[4] >> 3) / 31.0}, true)
			d.hidden = d.hidden and not d.alive
		c.v[v.id] = d
	c.mines = m.mines.map(func(q: Dictionary) -> Array: return [q.id, q.p, q.get("own", 255)])
	c.teams = m.teams.map(func(t: Dictionary) -> Array: return [t.id, t.base, t.frags, t.deaths, t.cows])
	c.cows = last.c
	Net.carry = c

func _restore(v: Vehicle) -> bool:
	var d: Variant = Net.carry.get("v", {}).get(v.id)
	if d == null:
		return false
	v.set_meta("kept", true)
	v.frags = d.frags
	v.deaths = d.deaths
	v.c1 = d.c1
	m.paint_tank(v)
	if d.team < m.teams.size():
		v.team = d.team
	if d.hidden:
		return true
	v.pos = d.pos
	v.vel = d.vel if d.alive else Vector2.ZERO
	v.ang = d.ang
	v.turret = d.turret
	v.turret_step = roundi(-d.turret / (PI / 4))
	v.hp = maxf(1.0, d.hp * v.max_hp)
	v.clip = 12 if v.type == Vehicle.HUMMER else 6
	if d.has("ammo"):
		v.bullets = d.ammo[0]
		v.clip = d.ammo[1]
		v.mines = d.ammo[2]
		v.weapon = d.ammo[3]
	v.died_at = m.now
	v.hidden = false
	v.update_corners()
	_set_alive(v, d.alive)
	return true

## New host: teams, cows, mines, bots and my own vehicles. The other players come in through _welcome.
func _take_over() -> void:
	var c := Net.carry
	for q: Array in c.teams:
		m._add_team(clampi(q[0], 0, Game.TEAMS.size() - 1))
		m.teams[-1].merge({"base": q[1], "frags": q[2], "deaths": q[3], "cows": q[4]}, true)
	for no: int in Net.roster.keys():
		if no % SECOND == Net.me and no < BOTS:
			_restore(_add(no))
		elif no >= BOTS:
			var v := _add(no)
			v.bot = Bot.new(v, m)
			_restore(v)
	if m.teams_on:
		for no: int in c.v:
			if no < BOTS and not c.v[no].hidden and c.v[no].team >= 0:
				Net.want[no] = m.teams[c.v[no].team].id
	if m.cows_on:
		for i in m.teams.size():
			var q: Array = c.cows[i] if i < c.cows.size() else [m.base_pos(i), 0.0, 255]
			m.cows.append({"team": i, "pos": q[0], "ang": q[1], "holder": _find(q[2]), "home": q[2] == 255, "moo_at": 0.0})
			m.add_cow_sprite()
		for v in _bots():
			_mission(v)
	for q: Array in c.mines:
		m.add_mine(q[1], _find(q[2]), m.now, q[0])
		m.mines[-1].own = q[2]
		m.mine_id = maxi(m.mine_id, -q[0])
	while _bots().size() < _bots_wanted():
		_bot_back(clampi(c.get("gap", 0), 0, maxi(0, m.teams.size() - 1)))
	if m.teams_on:
		_even_out()

## New host: a player of the old match has reconnected.
func _is_back(v: Vehicle) -> bool:
	if not _restore(v):
		return false
	Net.carry.v.erase(v.id)
	for i in m.cows.size():
		if i < Net.carry.cows.size() and Net.carry.cows[i][2] == v.id and m.cows[i].holder == null and not m.cows[i].home and v.alive:
			m.cows[i].holder = v
	for q: Dictionary in m.mines:
		if q.get("own", 255) == v.id:
			q.by = v
	if v.hidden and not m.teams_on:
		m.spawn(v)
	return true

func is_mine(v: Vehicle) -> bool:
	return m.locals.has(v)

## Opens the team picker for the first local player without a team.
func _next_team() -> void:
	for o in mine:
		if o.v.hidden and m.teams_on and not Net.want.has(o.v.id):
			_open_teams(o.v)
			return

func _add(no: int) -> Vehicle:
	var i: Dictionary = Net.roster[no]
	var v := Vehicle.new()
	v.id = no
	v.nick = i.nick
	v.type = i.type
	v.pattern = i.pattern
	v.c1 = Game.color(i.c1)
	v.c2 = Game.color(i.c2)
	v.human = -1 if i.get("bot", false) else 0
	v.pos = Vector2(-2000, -2000)
	v.hidden = true
	m.add_tank(v)
	m.paint_tank(v)
	return v

# ------------------------------------------------------------------ bots and teams (host)
## Every guest takes the place of a bot; the bot returns when they leave.
func _bots_wanted() -> int:
	var people := Net.roster.keys().filter(func(no: int) -> bool: return no < BOTS and no % SECOND != Net.me and (peers.has(no % SECOND) or Net.waiting.has(no % SECOND))).size()
	return clampi(int(Net.cfg.bots) - people, 0, MAX_BOTS)

func _bots() -> Array:
	return m.tanks.filter(func(v: Vehicle) -> bool: return v.bot != null)

func _add_bot() -> Vehicle:
	var no := BOTS
	while Net.roster.has(no):
		no += 1
	var p: Array = Game.players[2 + (no - BOTS) % (Game.players.size() - 2)]
	Net.roster[no] = Net.safe_info({"bot": true, "nick": p[0], "type": p[1], "pattern": p[2], "c1": p[3], "c2": p[4]})
	var v := _add(no)
	v.bot = Bot.new(v, m)
	return v

func menu_opened() -> void:
	_close_teams()
	if m.teams_on:
		for o in mine:
			if o.v.hidden:
				_send_pick(o.v, -1)
	if chat_box:
		_close_chat()

func new_look(v: Vehicle, p: Array) -> void:
	var d := {"pattern": p[2], "c1": p[3], "c2": p[4], "i": v.human}
	if Net.host:
		_take_look(v, d)
	else:
		Net.send(Net.host_no, Net.pack(Net.LOOK, d))

## Host: patterns and colours changed in the menu. In team modes the main colour stays the team colour.
func _take_look(v: Vehicle, d: Dictionary) -> void:
	var old: Dictionary = Net.roster[v.id]
	d.nick = old.nick
	d.type = old.type
	d = Net.safe_info(d)
	d.bot = false
	if d.pattern == old.pattern and d.c1 == old.c1 and d.c2 == old.c2:
		return
	Net.roster[v.id] = d
	_wear(v, d)
	_push_roster()

func _wear(v: Vehicle, i: Dictionary) -> void:
	v.pattern = i.pattern
	v.c2 = Game.color(i.c2)
	var c := Game.color(i.c1)
	if m.teams_on and v.team >= 0 and Game.team_of(c) != m.teams[v.team].id:
		c = m.teams[v.team].color
	v.c1 = c
	m.paint_tank(v)

func send_order(t: Vehicle, cmd: int, by: Vehicle) -> void:
	if Net.host:
		m.order(t, cmd, by)
	else:
		Net.send(Net.host_no, Net.pack(Net.ORDER, {"who": t.id, "cmd": cmd, "i": by.human}))

func tell_order(t: Vehicle, cmd: int, by: Vehicle) -> void:
	if is_mine(t):
		m.tell(t, 2, "%s: %s!" % [by.nick, m.ORDERS[cmd]], Color(1, 1, 0))
	else:
		Net.send(t.id % SECOND, Net.pack(Net.ORDER, {"to": t.id, "by": by.id, "cmd": cmd}))

func _team_sizes() -> Array:
	var n := []
	n.resize(m.teams.size())
	n.fill(0)
	for v: Vehicle in m.tanks:
		if v.team >= 0:
			n[v.team] += 1
	return n

func _set_team(v: Vehicle, t: int) -> void:
	v.team = t
	if Game.team_of(v.c1) != m.teams[t].id:
		v.c1 = m.teams[t].color
		m.paint_tank(v)

## If a guest's colour is a team colour, they join that team; otherwise the smallest one.
func _join_team(v: Vehicle) -> void:
	var size := _team_sizes()
	var id: int = Net.want.get(v.id, Game.team_of(v.c1))
	var t: int = m.teams.find_custom(func(q: Dictionary) -> bool: return q.id == id)
	var least: int = size.find(size.min())
	var bots := _bots()
	if bots.size() > _bots_wanted():
		var from := bots.filter(func(b: Vehicle) -> bool: return b.team == t)
		if from.is_empty():
			from = bots.filter(func(b: Vehicle) -> bool: return size[b.team] == size.max())
			if from.is_empty():
				from = bots
			if t < 0:
				t = from[-1].team
		_drop(from[-1])
	elif t < 0:
		if size[least] > 0 and not m.bases_on:
			m._add_team(id)
			t = m.teams.size() - 1
		else:
			t = least
	size = _team_sizes()
	if size[t] > size.min() + 1 and not Net.want.has(v.id):
		t = size.find(size.min()) # keep the teams balanced
	_set_team(v, t)
	_even_out()

## Players pick any team they like; the bots switch sides to balance it.
func _even_out() -> void:
	for i in 40:
		var size := _team_sizes()
		var low := size.find(size.min())
		var bots := _bots()
		var pick: Vehicle = null
		for b: Vehicle in bots:
			if size[b.team] > size[low] + 1 and (pick == null or size[b.team] > size[pick.team]):
				pick = b
		if pick == null:
			return
		_change(pick, low)

func _change(v: Vehicle, t: int) -> void:
	for c: Dictionary in m.cows:
		if c.holder == v:
			c.holder = null
	_set_team(v, t)
	if v.bot:
		if m.cows_on:
			_mission(v)
		if m.playing and not v.hidden:
			m.spawn(v)

func _mission(v: Vehicle) -> void:
	var mates := _bots().filter(func(b: Vehicle) -> bool: return b != v and b.team == v.team)
	var att := mates.filter(func(b: Vehicle) -> bool: return b.bot.base_mission == Bot.CAPTURE).size()
	v.bot.base_mission = Bot.CAPTURE if att * 2 <= mates.size() else Bot.DEFEND
	v.bot.base_leader = null
	v.bot.reset()
	v.bot.goal_team = -1

## Host: a player's team choice. -1: automatic.
func _choose(v: Vehicle, t: int) -> void:
	if not m.teams_on or t >= m.teams.size() or v.team < 0:
		return
	if t < 0:
		if not v.hidden:
			return
		t = v.team
	Net.want[v.id] = m.teams[t].id
	if t != v.team:
		_change(v, t)
		_even_out()
		_note("%s joined team %s" % [v.nick, m.teams[t].name])
		if not v.hidden and v.alive: # a player who changes teams during the match spawns again
			m.disable(v)
		_push_roster()
	if v.hidden and m.playing:
		m.spawn(v)

func _bot_back(t: int) -> void:
	if _bots().size() >= _bots_wanted():
		return
	var v := _add_bot()
	if m.teams_on:
		_set_team(v, t)
		if m.cows_on:
			_mission(v)
	if m.playing:
		m.spawn(v)

func _drop(v: Vehicle) -> void:
	Net.roster.erase(v.id)
	_remove(v)

func _push_roster() -> void:
	Net.send(255, Net.pack(Net.ROSTER, {"roster": Net.roster}))
	for no: int in peers:
		_send_sync(no, false)

func _remove(v: Vehicle) -> void:
	v.alive = false
	v.horn = false
	m.tanks.erase(v)
	for s: Node in [v.hull_s, v.tur_s, v.hull_sh, v.tur_sh]:
		s.queue_free()

func _find(no: int) -> Vehicle:
	for v: Vehicle in m.tanks:
		if v.id == no:
			return v
	return null

func _note(t: String) -> void:
	m.say(t, Color(0.75, 0.75, 0.75))

# ------------------------------------------------------------------ input
func key(e: InputEventKey) -> void:
	if chat_box or m.menu:
		return
	if team_box:
		var n := e.keycode - KEY_1
		if n >= 0 and n < 9 and n < m.teams.size():
			_pick(n)
		elif e.keycode == KEY_0 or e.keycode == KEY_ESCAPE:
			_pick(-1)
		if n >= 0 and n < 9 or e.keycode == KEY_0 or e.keycode == KEY_ESCAPE:
			return
	if e.physical_keycode == team_key() and m.teams_on:
		if team_box:
			_pick(-1)
		else:
			_open_teams(mine[-1].v if e.shift_pressed else me)
		return
	if e.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		m.open_menu()
		return
	for o in mine:
		if m._command_key(o.v, e):
			return
	if e.physical_keycode == chat_key():
		if Net.room.get("chat", true):
			_open_chat()
			get_viewport().set_input_as_handled()
		else:
			_note("Chat is turned off in this game")
		return
	if e.keycode == KEY_N:
		Game.o.names = not Game.o.names
	for o in mine:
		var i := o.v.human
		var f0 := KEY_F5 if i == 0 else KEY_F1
		if e.keycode >= f0 and e.keycode < f0 + 4:
			_say_chat(Game.taunts[i][e.keycode - f0], i)
		if mine.size() == 1 and e.keycode >= KEY_1 and e.keycode <= KEY_7:
			o.weapon = e.keycode - KEY_1
		var k: Array = Game.keys[i]
		var a := k.find(e.physical_keycode) if e.physical_keycode != KEY_NONE else -1
		press(o.v, a)

func press(v: Vehicle, a: int) -> void:
	var o := mine[v.human]
	match a:
		4: o.acts |= SPAWN
		5: o.weapon = (o.weapon + 1) % 7
		6: o.turns.append(TURN_L)
		7: o.turns.append(TURN_R)
		8: o.acts |= DESTRUCT
		10: o.acts |= MINE

## The first key the players do not use.
static func free_key(list: Array, other: Key) -> Key:
	for k: Key in list:
		if not k in Game.keys[0] and not (Game.two_players and k in Game.keys[1]):
			return k
	return other

static func team_key() -> Key:
	return free_key([KEY_M, KEY_J, KEY_K], KEY_HOME)

static func chat_key() -> Key:
	return free_key([KEY_T, KEY_Y, KEY_U], KEY_INSERT)

func _word(o: Own) -> int:
	var w := o.weapon << 11 | o.acts
	o.acts = 0
	if o.turns.size() > 0:
		w |= o.turns.pop_front()
	if chat_box == null and m.menu == null:
		var k: Array = Game.keys[o.v.human]
		for q: Array in [[0, FWD], [1, BACK], [2, LEFT], [3, RIGHT], [4, FIRE], [9, HORN]]:
			if Input.is_physical_key_pressed(k[q[0]]) or Game.pad.held(o.v.human, q[0]):
				w |= q[1]
	return w

## One step of a player. Host and guest get the same result from the same input.
func _step(v: Vehicle, w: int) -> void:
	v.tick += 1
	v.time = v.tick * DT
	v.weapon = mini(w >> 11 & 7, 6)
	v.throttle = float(w & FWD != 0) - float(w & BACK != 0) if v.alive else 0.0
	v.steer = float(w & RIGHT != 0) - float(w & LEFT != 0) if v.alive else 0.0
	v.firing = v.alive and m.playing and w & FIRE != 0
	v.horn = v.alive and w & HORN != 0
	if w & TURN_L:
		m._step_turret(v, 1)
	if w & TURN_R:
		m._step_turret(v, -1)
	if w & DESTRUCT and v.alive and m.playing and v.destruct_at < 0.0:
		v.destruct_at = v.time + 1.2
		v.beep_at = v.time + 0.4
		m.sound("self_destruct", v.pos)
	if v.hidden:
		return
	if not m.client:
		if w & MINE:
			m._drop_mine(v)
		if w & SPAWN:
			if not m.playing:
				if m.now > m.over_at + 4.0:
					m.next_round()
			elif not v.alive and v.died_at + 0.5 < m.now:
				m.spawn(v)
				v.off = Vector2.ZERO
	if not v.guided.is_empty() and v.tick >= v.guided.end:
		v.guided = {}
	m._move(v, DT)
	m._hit_walls(v)
	if m.client:
		_push_out(v)
	if not v.guided.is_empty() and not m.quiet and not v.guided.has("dummy"):
		m.step_rocket(v.guided, DT)
	if m.playing:
		m._weapons(v)

## A guest pushes its own tank out of the vehicles it sees; the host has the final say.
func _push_out(v: Vehicle) -> void:
	for t: Vehicle in m.tanks:
		if t == v or t.pos.distance_squared_to(v.pos) > 2700.0 or not m._overlap(v, t):
			continue
		var mean := (v.vel + t.vel) * 0.5
		v.vel = mean + (mean - v.vel) * 0.3
		var d := (v.pos - t.pos).normalized()
		for i in 80:
			v.pos += d * 0.25
			v.update_corners()
			if not m._overlap(v, t):
				break

## Should the match loop move the missile? true: it is handled here.
func steers(r: Dictionary, _dt: float) -> bool:
	if not m.client:
		return r.k == 2 and r.by.human >= 0
	if is_mine(r.by):
		return r.k == 2
	if r.k == 0 or snaps.is_empty():
		return false
	var last: Array = []
	for s: Dictionary in snaps:
		if not s.r.has(r.id):
			continue
		var q: Array = s.r[r.id]
		if s.t >= rt:
			if last.is_empty():
				return false
			var f: float = clampf((rt - last[2]) / maxf(1.0, s.t - last[2]), 0.0, 1.0)
			r.p = (last[0] as Vector2).lerp(q[0], f)
			r.a = lerp_angle(last[1], q[1], f)
			r.v = (q[0] - last[0]) / maxf(DT, (s.t - last[2]) * DT)
			m._seek(r)
			return true
		last = [q[0], q[1], s.t]
	return false

func known_rocket(id: int) -> Dictionary:
	return guided_seen.get(id, {"id": id, "end": 1 << 40, "dummy": true, "p": me.pos})

func shown(id: int) -> void:
	blown[id] = m.now

# ------------------------------------------------------------------ loop
func tick(dt: float) -> void:
	tk += 1
	m.now += dt
	if m.client:
		_client_tick(dt)
	else:
		_host_tick(dt)
	m._old_sparks()
	if team_box and tk % 30 == 0:
		_fill_teams()
		if team_for.hidden and m.now > team_at + 30.0:
			_pick(-1)

func _host_tick(dt: float) -> void:
	if tk % 240 == 120 and peers.size() > 0:
		Net.send(255, Net.pack(Net.PINGS, Net.pings))
	if not m.playing and m.now > m.over_at + 16.0:
		m.next_round()
		return
	for o in mine:
		_step(o.v, _word(o))
	for no: int in peers:
		for q: Dictionary in peers[no].own:
			_run_peer(q)
	for v: Vehicle in m.tanks:
		if v.bot:
			v.tick += 1
			v.time = v.tick * DT
			if m.playing:
				v.bot.think(dt)
			m._move(v, dt)
			m._hit_walls(v)
			if m.playing:
				m._weapons(v)
	for v: Vehicle in m.tanks:
		if m.playing and not v.alive and not v.hidden and v.died_at + 6.0 < m.now:
			m.spawn(v)
			v.off = Vector2.ZERO
	for v: Vehicle in m._ram():
		m._hit_walls(v)
	m._projectiles(dt)
	if m.playing:
		m._mines()
	if m.cows_on:
		m._cows(dt)
	for v: Vehicle in m.tanks:
		v.hist.append([v.pos, v.ang])
		if v.hist.size() > 64:
			v.hist.pop_front()
	if tk % EVERY == 0 and not Net.busy():
		for no: int in peers:
			_send_state(no)

## A guest's inputs arrive unevenly: they wait in a short queue and are processed at a steady pace.
func _run_peer(p: Dictionary) -> void:
	var v: Vehicle = p.v
	var q: Array = p.q
	var want := v.pos + v.vel * DT
	var ang := v.ang + v.spin * DT
	var was := v.alive
	if not p.run and q.size() >= p.target:
		p.run = true
	if p.run:
		var n := 1
		if q.size() > p.target + 60:
			n = 4
		elif q.size() > p.target + 16:
			n = 2
		elif p.drain > 0 and tk % 4 == 0:
			p.drain -= 1
			n = 2
		for i in n:
			if q.is_empty():
				p.run = false
				p.target = mini(p.target + 2, 30)
				break
			_step(v, q.pop_front())
		p.low = mini(p.low, q.size())
		if tk % 120 == 0:
			p.drain = maxi(0, p.low - 2)
			p.low = 999
			if tk % 960 == 0:
				p.target = maxi(5, p.target - 1)
	if v.alive and was and want.distance_to(v.pos) < 60.0:
		v.off = (v.off + want - v.pos).limit_length(48.0) * 0.95
		v.aoff = clampf(v.aoff + angle_difference(v.ang, ang), -0.7, 0.7) * 0.95
	else:
		v.off *= 0.9
		v.aoff *= 0.9

func _client_tick(dt: float) -> void:
	if tk % 240 == 1:
		Net.send_ping()
	if heard_at == 0.0:
		if m.now > ready_at + 0.7:
			_send_ready()
		if m.now > 25.0:
			Net.leave()
			Net._to_menu("The host did not answer.")
		return
	var quiet_for: float = m.now - heard_at
	if quiet_for > 1.5:
		m.tell(me, 1, "Connection problem...", Color(1, 0.3, 0))
		if quiet_for > 25.0:
			Net.leave()
			Net._to_menu("The connection to the host was lost.")
			return
	for o in mine:
		var v := o.v
		if o.pend.size() < 240:
			var w := _word(o)
			o.pend.append(w)
			_step(v, w)
			if not v.guided.is_empty() and not v.guided.has("dummy"):
				guided_seen[v.guided.id] = v.guided
		v.off *= 0.93
		v.aoff *= 0.93
	if mine[-1].v.tick - mine[-1].sent >= EVERY:
		_send_input()
	var target: float = base + tk - delay
	rt = target if rt < 0.0 or absf(target - rt) > 120.0 else rt + 1.0 + clampf((target - rt) * 0.05, -0.5, 0.5)
	while events.size() > 0 and events[0][0] <= rt:
		_event(events.pop_front())
	_show_others(dt)
	m._projectiles(dt)
	if tk % 600 == 0:
		for id: int in blown.keys():
			if blown[id] < m.now - 5.0:
				blown.erase(id)
		while guided_seen.size() > 12:
			guided_seen.erase(guided_seen.keys()[0])

func _show_others(dt: float) -> void:
	while snaps.size() > 2 and snaps[1].t <= rt:
		snaps.pop_front()
	if snaps.is_empty():
		return
	var a: Dictionary = snaps[0]
	var b: Dictionary = snaps[1] if snaps.size() > 1 and rt > a.t else a
	for v: Vehicle in m.tanks:
		if is_mine(v) or not a.v.has(v.id):
			continue
		var p: Array = a.v[v.id]
		var pos: Vector2 = p[0]
		var ang: float = p[2]
		var tur: float = p[3]
		var cur := p
		if b != a and b.v.has(v.id):
			var q: Array = b.v[v.id]
			var f: float = clampf((rt - a.t) / (b.t - a.t), 0.0, 1.0)
			if (q[0] as Vector2).distance_to(pos) < 100.0 and p[4] & 1 == q[4] & 1:
				pos = pos.lerp(q[0], f)
				ang = lerp_angle(ang, q[2], f)
				tur = lerp_angle(tur, q[3], f)
				if rt > b.t:
					pos += q[1] * minf(rt - b.t, 12.0) * DT
			if f >= 1.0:
				cur = q
				pos = q[0] + q[1] * clampf(rt - b.t, 0.0, 12.0) * DT if q[4] & 1 else q[0]
				ang = q[2]
				tur = q[3]
		v.pos = pos
		v.vel = cur[1]
		v.ang = ang
		v.turret = tur
		v.time = m.now
		_set_alive(v, cur[4] & 1 != 0)
		v.horn = cur[4] & 2 != 0
		if cur[4] & 4:
			if v.destruct_at < 0.0:
				v.beep_at = m.now
			v.destruct_at = m.now + cur[5] / 100.0
			if m.now >= v.beep_at:
				v.beep_at = m.now + 0.4
				m.sound("self_destruct", v.pos)
		else:
			v.destruct_at = -1.0
		v.update_corners()
		m._water(v, dt)
	if not m.cows_on:
		return
	for i in mini(m.cows.size(), a.c.size()):
		var c: Dictionary = m.cows[i]
		var p: Array = a.c[i]
		var f: float = clampf((rt - a.t) / maxf(1.0, b.t - a.t), 0.0, 1.0)
		var q: Array = b.c[i]
		var cur := q if f >= 1.0 else p
		var far: bool = (p[0] as Vector2).distance_to(q[0]) > 60.0
		c.pos = cur[0] if far else (p[0] as Vector2).lerp(q[0], f)
		c.ang = cur[1] if far else lerp_angle(p[1], q[1], f)
		c.home = cur[2] == 255
		for o in mine:
			if cur[2] == o.v.id and o.v.alive: # my own tank is drawn ahead, so its cow should not lag behind
				c.pos = o.v.pos + o.v.off - Vector2.from_angle(o.v.ang) * 6.0
				c.ang = o.v.ang + PI / 2

func _set_alive(v: Vehicle, on: bool) -> void:
	if on:
		v.hidden = false
	if v.alive != on:
		v.alive = on
		v.hull_s.texture = Game.sprite(Game.VKEY[v.type] + ("" if on else "_wreck"))

func next_round() -> void:
	if not Net.host or not is_inside_tree() or peers.has(-1):
		return
	peers = {-1: null} # only once
	Net.new_round(next_map(Net.cfg))
	peers = {}
	set_physics_process(false)
	m.set_physics_process(false)
	m.get_tree().reload_current_scene.call_deferred()

static func next_map(c: Dictionary) -> String:
	if not c.cycle:
		return c.map
	var l: Array = Game.map_list().filter(func(q: String) -> bool: return not Net.too_big(q))
	if c.mode == Game.Mode.COW:
		l = l.filter(func(q: String) -> bool: return Game.bases_of(q) >= 2)
	return l[(l.find(c.map) + 1) % l.size()] if l.size() > 0 else c.map

# ------------------------------------------------------------------ packets
static func _put_pos(b: StreamPeerBuffer, p: Vector2) -> void:
	b.put_u16(clampi(roundi(p.x * 8.0), 0, 65535))
	b.put_u16(clampi(roundi(p.y * 8.0), 0, 65535))

static func _get_pos(b: StreamPeerBuffer) -> Vector2:
	var x := b.get_u16() / 8.0
	return Vector2(x, b.get_u16() / 8.0)

static func _put_vel(b: StreamPeerBuffer, p: Vector2) -> void:
	b.put_16(clampi(roundi(p.x * 16.0), -32768, 32767))
	b.put_16(clampi(roundi(p.y * 16.0), -32768, 32767))

static func _get_vel(b: StreamPeerBuffer) -> Vector2:
	var x := b.get_16() / 16.0
	return Vector2(x, b.get_16() / 16.0)

static func _put_ang(b: StreamPeerBuffer, a: float) -> void:
	b.put_16(clampi(roundi(wrapf(a, -PI, PI) / PI * 32767.0), -32767, 32767))

static func _get_ang(b: StreamPeerBuffer) -> float:
	return b.get_16() / 32767.0 * PI

func _send_ready() -> void:
	ready_at = m.now
	Net.send(Net.host_no, Net.pack(Net.READY, {"round": Net.round_no}))

func _send_input() -> void:
	var b := Net.pack(Net.INPUT)
	b.put_u8(Net.round_no)
	b.put_u32(maxi(0, int(rt)))
	for o in mine:
		var from := o.sent + 1
		var runs := []
		var i := from - o.first
		while i < o.pend.size() and runs.size() < 255:
			var n := 1
			while i + n < o.pend.size() and o.pend[i + n] == o.pend[i] and n < 255:
				n += 1
			runs.append([o.pend[i], n])
			i += n
		b.put_u32(from)
		b.put_u8(runs.size())
		for q: Array in runs:
			b.put_u16(q[0])
			b.put_u8(q[1])
		o.sent = o.first + i - 1
	Net.send(Net.host_no, b)

func _packet(from: int, b: StreamPeerBuffer) -> void:
	b.seek(1)
	var type := b.get_u8()
	if Net.host:
		match type:
			Net.READY:
				if Net.unpack(b).get("round", -1) == Net.round_no and Net.roster.has(from):
					_welcome(from)
			Net.INPUT:
				if peers.has(from) and b.get_u8() == Net.round_no:
					_take_input(peers[from], b)
			Net.TEAM:
				if peers.has(from):
					var d := Net.unpack(b)
					if d.get("team") is int:
						_choose(_own_of(from, d), d.team)
			Net.LOOK:
				if peers.has(from):
					var d := Net.unpack(b)
					_take_look(_own_of(from, d), d)
			Net.ORDER:
				if peers.has(from) and m.cows_on:
					var d := Net.unpack(b)
					var t := _find(d.who) if d.get("who") is int else null
					if t and d.get("cmd") is int and d.cmd >= 0 and d.cmd < 4:
						m.order(t, d.cmd, _own_of(from, d))
			Net.CHAT:
				if peers.has(from) and Net.room.get("chat", true) and m.now > peers[from].chat_at + 0.3:
					peers[from].chat_at = m.now
					var d := Net.unpack(b)
					_chat_out(_own_of(from, d).id, str(d.get("s", "")))
	elif from == Net.host_no:
		match type:
			Net.STATE:
				if b.get_u8() == Net.round_no:
					_take_state(b)
			Net.SYNC: _take_sync(Net.unpack(b))
			Net.ORDER:
				var d := Net.unpack(b)
				var by := _find(d.by) if d.get("by") is int else null
				var to := _find(d.to) if d.get("to") is int else null
				if by and to and d.get("cmd") is int and d.cmd >= 0 and d.cmd < 4:
					m.tell(to, 2, "%s: %s!" % [by.nick, m.ORDERS[d.cmd]], Color(1, 1, 0))
			Net.CHAT:
				var d := Net.unpack(b)
				if d.get("no") is int:
					_show_chat(d.no, str(d.get("s", "")))
			Net.ROSTER:
				for v: Vehicle in m.tanks.duplicate():
					if not is_mine(v) and (not Net.roster.has(v.id) or Net.roster[v.id].nick != v.nick):
						if v.human >= 0:
							_note("%s left the game" % v.nick)
						_remove(v)
				for no: int in Net.roster:
					if _find(no):
						_wear(_find(no), Net.roster[no])
					if _find(no) == null:
						var v := _add(no)
						if v.human >= 0:
							_note("%s joined the game" % v.nick)

func _own_of(no: int, d: Dictionary) -> Vehicle:
	var own: Array = peers[no].own
	return own[1 if d.get("i") is int and d.i == 1 and own.size() > 1 else 0].v

func _welcome(no: int) -> void:
	if not peers.has(no):
		peers[no] = {"own": [], "ev": StreamPeerBuffer.new(), "chat_at": 0.0}
		for id: int in [no, no + SECOND]:
			if not Net.roster.has(id):
				continue
			var v := _add(id)
			peers[no].own.append({"v": v, "q": [], "first": 1, "target": 6, "run": false, "low": 999, "drain": 0})
			if _is_back(v):
				continue
			if m.teams_on:
				_join_team(v)
			else:
				while _bots().size() > _bots_wanted():
					_drop(_bots()[-1])
			if m.playing and (not m.teams_on or Net.want.has(id)):
				m.spawn(v)
			if Net.round_no == 1 or tk > 600:
				_note("%s joined the game" % v.nick)
		Net.waiting.erase(no)
		_push_roster()
	_send_sync(no, true)

func _send_sync(no: int, all: bool) -> void:
	var d := {"scores": {}, "playing": m.playing, "winner": m.winner}
	for v: Vehicle in m.tanks:
		d.scores[v.id] = [v.frags, v.deaths, v.team]
	if m.teams_on:
		d.teams = m.teams.map(func(t: Dictionary) -> Array: return [t.id, t.base, t.frags, t.deaths, t.cows])
		d.cows = m.cows_on
		d.bases = m.bases_on
	if all:
		d.pick = m.teams_on and peers[no].own.any(func(q: Dictionary) -> bool: return q.v.hidden)
		d.mines = m.mines.map(func(q: Dictionary) -> Array: return [q.id, q.p, q.by.id if q.by else q.get("own", 255)])
	Net.send(no, Net.pack(Net.SYNC, d))

func _left(no: int) -> void:
	if not Net.host:
		return
	peers.erase(no)
	var came := not Net.waiting.erase(no)
	for id: int in [no, no + SECOND]:
		var v := _find(id)
		if not came and Net.carry.get("v", {}).has(id): # never returned to the match that was taken over
			_bot_back(maxi(0, Net.carry.v[id].team))
		if v:
			_note("%s left the game" % v.nick)
			_remove(v)
			_bot_back(v.team)
			if m.teams_on:
				_even_out()
	_push_roster()

func _take_input(p: Dictionary, b: StreamPeerBuffer) -> void:
	var view := b.get_u32()
	for o: Dictionary in p.own:
		if b.get_available_bytes() < 5:
			return
		var from := b.get_u32()
		var ok: bool = from == o.first and o.q.size() < 600
		o.v.lag = clampi(tk - view, 0, 48) if view > 0 else 0
		for k in b.get_u8():
			var w := b.get_u16()
			var n := b.get_u8()
			if ok:
				for i in n:
					o.q.append(w)
				o.first += n

# --- events
func _each(skip: int, f: Callable) -> void:
	for no: int in peers:
		if no != skip and no >= 0:
			f.call(peers[no].ev)

func ev_fire(v: Vehicle, w: int, p: Vector2, a: float, vel: Vector2, sd: int) -> void:
	_each(v.id % SECOND if v.alive and v.id < BOTS else -1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_FIRE)
		b.put_u8(v.id)
		b.put_u8(w)
		_put_pos(b, p)
		_put_ang(b, a)
		_put_vel(b, vel)
		b.put_u32(sd))

func ev_boom(p: Vector2, kind: int, id: int) -> void:
	_each(-1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_BOOM)
		b.put_32(id)
		b.put_8(kind)
		_put_pos(b, p))

func ev_kill(v: Vehicle, by: Vehicle) -> void:
	_each(-1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_KILL)
		b.put_u8(v.id)
		b.put_u8(by.id)
		b.put_16(v.frags)
		b.put_u16(v.deaths)
		b.put_16(by.frags)
		var a: Dictionary = m.teams[v.team] if m.teams_on else {"frags": 0, "deaths": 0}
		b.put_16(a.frags)
		b.put_u16(a.deaths)
		b.put_16(m.teams[by.team].frags if m.teams_on else 0))

func ev_say(t: String) -> void:
	_each(-1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_SAY)
		b.put_utf8_string(t))

func ev_sound(n: String, p: Vector2) -> void:
	_each(-1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_SOUND)
		b.put_u8(SOUNDS.find(n))
		_put_pos(b, p))

func ev_score(k: int, i: int, how: int, by: Vehicle) -> void:
	_each(-1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_SCORE)
		b.put_u8(k)
		b.put_u8(i)
		b.put_u8(how)
		b.put_u8(by.id if by else 255)
		b.put_u16(m.teams[k].cows))

func ev_mine(q: Dictionary) -> void:
	_each(-1, func(b: StreamPeerBuffer) -> void:
		b.put_u8(E_MINE)
		b.put_32(q.id)
		_put_pos(b, q.p)
		b.put_u8(q.by.id))

func _read_events(t: int, b: StreamPeerBuffer) -> void:
	while b.get_available_bytes() > 0:
		var k := b.get_u8()
		match k:
			E_FIRE:
				var by := b.get_u8()
				var w := b.get_u8()
				var p := _get_pos(b)
				var a := _get_ang(b)
				var vel := _get_vel(b)
				events.append([t, k, by, w, p, a, vel, b.get_u32()])
			E_BOOM:
				var id := b.get_32()
				var kind := b.get_8()
				events.append([t, k, id, kind, _get_pos(b)])
			E_KILL:
				var v := b.get_u8()
				var by := b.get_u8()
				var vf := b.get_16()
				var vd := b.get_u16()
				var bf := b.get_16()
				var tf := b.get_16()
				var td := b.get_u16()
				events.append([t, k, v, by, vf, vd, bf, tf, td, b.get_16()])
			E_SAY: events.append([t, k, Net.safe_text(b.get_utf8_string(), 120)])
			E_SOUND:
				var n := b.get_u8()
				events.append([t, k, n, _get_pos(b)])
			E_SCORE:
				var team := b.get_u8()
				var own := b.get_u8()
				var how := mini(b.get_u8(), 2)
				var by := b.get_u8()
				events.append([t, k, team, own, b.get_u16(), how, by])
			E_MINE:
				var id := b.get_32()
				var p := _get_pos(b)
				events.append([t, k, id, p, b.get_u8()])
			_: return

func _event(e: Array) -> void:
	match e[1]:
		E_FIRE:
			var v := _find(e[2])
			if v:
				if e[3] == 0:
					m.sound("fire_bullet", e[4], -4.0)
				m._launch(v, e[3], e[4], e[5], e[6], e[7])
		E_BOOM:
			var id: int = e[2]
			if id < 0:
				m.mines = m.mines.filter(func(q: Dictionary) -> bool: return q.id != id)
			elif id > 0:
				for r: Dictionary in m.rockets:
					if r.id == id:
						m.end_rocket(r)
						break
				m.balls = m.balls.filter(func(q: Dictionary) -> bool: return q.id != id)
			if not blown.erase(id):
				m.blast(e[4], e[3])
		E_KILL:
			var v := _find(e[2])
			var by := _find(e[3])
			if v:
				m.kill(v, by if by else v)
				if by:
					by.frags = e[6]
				v.frags = e[4]
				v.deaths = e[5]
				if by == v:
					v.frags = e[6]
				if m.teams_on and v.team >= 0 and (by == null or by.team >= 0):
					if by:
						m.teams[by.team].frags = e[9]
					m.teams[v.team].frags = e[7]
					m.teams[v.team].deaths = e[8]
				m._check_limit()
		E_SAY: m.say(e[2])
		E_SOUND:
			if e[2] < SOUNDS.size():
				m.sound(SOUNDS[e[2]], e[3], -6.0 if e[2] == 1 else 0.0)
		E_SCORE:
			if e[2] < m.teams.size() and e[3] < m.teams.size():
				m.teams[e[2]].cows = e[4]
				m.cow_scored(e[2], e[3], e[5], _find(e[6]))
				m._check_limit()
		E_MINE:
			m.add_mine(e[3], null, 0.0, e[2])
			m.mines[-1].own = e[4]

# --- state
func _send_state(no: int) -> void:
	var p: Dictionary = peers[no]
	var b := Net.pack(Net.STATE)
	b.put_u8(Net.round_no)
	b.put_u32(tk)
	var own: Array = p.own.map(func(q: Dictionary) -> Vehicle: return q.v)
	for v: Vehicle in own:
		_put_own(b, v)
	b.put_u8(m.tanks.size() - own.size())
	for t: Vehicle in m.tanks:
		if t in own:
			continue
		b.put_u8(t.id)
		_put_pos(b, t.pos)
		_put_vel(b, t.vel)
		_put_ang(b, t.ang)
		_put_ang(b, t.turret)
		b.put_u8(int(t.alive) | int(t.horn) << 1 | int(t.destruct_at > 0.0) << 2 | clampi(ceili(t.hp / t.max_hp * 31.0), 0, 31) << 3)
		b.put_u8(clampi(int((t.destruct_at - t.time) * 100.0), 0, 255))
	var rk: Array = m.rockets.filter(func(r: Dictionary) -> bool: return r.k > 0 and not r.by in own)
	b.put_u8(mini(rk.size(), 255))
	for r: Dictionary in rk.slice(0, 255):
		b.put_u32(r.id)
		_put_pos(b, r.p)
		_put_ang(b, r.a)
	b.put_u8(m.cows.size())
	for c: Dictionary in m.cows:
		_put_pos(b, c.pos)
		_put_ang(b, c.ang)
		b.put_u8(255 if c.home else (254 if c.holder == null else int(c.holder.id)))
	b.put_data((p.ev as StreamPeerBuffer).data_array)
	p.ev = StreamPeerBuffer.new()
	Net.send(no, b)

func _put_own(b: StreamPeerBuffer, v: Vehicle) -> void:
	b.put_u32(v.tick)
	b.put_u8(int(v.alive) | int(v.was_firing) << 1 | int(v.turret_dir + 1.0) << 2)
	for f: float in [v.pos.x, v.pos.y, v.vel.x, v.vel.y, v.ang, v.spin, v.turret, v.hp,
			v.next_shot - v.time, v.last_shot - v.time, v.bfg_at - v.time if v.bfg_at > 0.0 else -1.0,
			v.destruct_at - v.time if v.destruct_at > 0.0 else -1.0]:
		b.put_float(f)
	b.put_8(v.turret_step)
	b.put_u8(v.bullets)
	b.put_u8(v.clip)
	b.put_u8(v.mines)
	b.put_u32(0 if v.guided.is_empty() else int(v.guided.id))

func _take_state(b: StreamPeerBuffer) -> void:
	heard_at = m.now
	var t := b.get_u32()
	# estimate the host's clock: the fastest packet sets the measure, late ones set the waiting margin
	offs.append(float(t - tk))
	if offs.size() > 90:
		offs.pop_front()
	var s := offs.duplicate()
	s.sort()
	base = s[-1]
	delay = 8.0 + clampf(base - s[int(s.size() * 0.05)], 0.0, 40.0)
	for o in mine:
		_take_own(b, o)
	# the others
	var snap := {"t": t, "v": {}, "r": {}, "c": []}
	for i in b.get_u8():
		var id := b.get_u8()
		var p := _get_pos(b)
		var vel := _get_vel(b)
		var a := _get_ang(b)
		var tu := _get_ang(b)
		var q := b.get_u8()
		snap.v[id] = [p, vel, a, tu, q, b.get_u8()]
	for i in b.get_u8():
		var id := b.get_u32()
		var p := _get_pos(b)
		snap.r[id] = [p, _get_ang(b)]
	for i in b.get_u8():
		var p := _get_pos(b)
		var a := _get_ang(b)
		snap.c.append([p, a, b.get_u8()])
	snaps.append(snap)
	if snaps.size() > 90:
		snaps.pop_front()
	_read_events(t, b)

## My own tank: start from the host's result and replay the unconfirmed inputs.
func _take_own(b: StreamPeerBuffer, o: Own) -> void:
	var ack := b.get_u32()
	var fl := b.get_u8()
	var f: Array[float] = []
	for i in 12:
		f.append(b.get_float())
	var v := o.v
	var seen := v.pos + v.off
	var seen_a := v.ang + v.aoff
	var was := v.alive
	_set_alive(v, fl & 1 != 0)
	v.was_firing = fl & 2 != 0
	v.turret_dir = float(fl >> 2 & 3) - 1.0
	v.pos = Vector2(f[0], f[1])
	v.vel = Vector2(f[2], f[3])
	v.ang = f[4]
	v.spin = f[5]
	v.turret = f[6]
	v.hp = f[7]
	var now_tick := maxi(v.tick, ack)
	v.tick = ack
	v.time = ack * DT
	v.next_shot = v.time + f[8]
	v.last_shot = v.time + f[9]
	v.bfg_at = v.time + f[10] if f[10] >= 0.0 else -1.0
	v.destruct_at = v.time + f[11] if f[11] >= 0.0 else -1.0
	v.turret_step = b.get_8()
	v.bullets = b.get_u8()
	v.clip = b.get_u8()
	v.mines = b.get_u8()
	var gid := b.get_u32()
	v.guided = known_rocket(gid) if gid else {}
	v.update_corners()
	while o.first <= ack and o.pend.size() > 0:
		o.pend.pop_front()
		o.first += 1
	var beep := v.beep_at
	m.quiet = true
	for w: int in o.pend:
		_step(v, w)
	m.quiet = false
	v.beep_at = beep
	assert(v.tick == now_tick)
	var err := seen - v.pos
	var moved := was != v.alive or err.length() > 90.0
	v.off = Vector2.ZERO if moved else err
	v.aoff = 0.0 if moved else angle_difference(v.ang, seen_a)
	stats_err = maxf(stats_err, err.length() if not moved else 0.0)

var stats_err := 0.0 ## the biggest correction, for tests

func _take_sync(d: Dictionary) -> void:
	if d.is_empty():
		return
	if d.has("mines"):
		m.mines.clear()
		for q: Array in d.mines:
			m.add_mine(q[1], null, 0.0, q[0])
			m.mines[-1].own = q[2]
	if d.has("teams"):
		m.teams.clear()
		for q: Array in d.teams:
			m._add_team(clampi(q[0], 0, Game.TEAMS.size() - 1))
			m.teams[-1].merge({"base": q[1], "frags": q[2], "deaths": q[3], "cows": q[4]}, true)
	for no: int in d.get("scores", {}):
		var v := _find(no)
		if v:
			v.frags = d.scores[no][0]
			v.deaths = d.scores[no][1]
			if d.has("teams"):
				_set_team(v, clampi(d.scores[no][2], 0, m.teams.size() - 1))
	if d.has("teams"):
		m.teams_on = true
		m.bases_on = d.bases
		if d.cows and m.cows.is_empty():
			for i in m.teams.size():
				m.cows.append({"team": i, "pos": m.base_pos(i), "ang": 0.0, "holder": null, "home": true, "moo_at": 0.0})
				m.add_cow_sprite()
			m.cows_on = true
	if not synced:
		synced = true
		Net.carry = {}
		Net.say({"t": "able"})
	if d.get("pick", false):
		_next_team()
	if not d.get("playing", true) and m.playing:
		m.playing = false
		m.over_at = m.now
		m.winner = str(d.get("winner", ""))
		for o in mine:
			m.tell(o.v, 1, m.winner)

# ------------------------------------------------------------------ picking a team
func _open_teams(v: Vehicle) -> void:
	if team_box or not m.teams_on or m.menu:
		return
	team_for = v
	team_at = m.now
	var h: float = 62.0 + m.teams.size() * 27.0 + 30.0
	team_box = Panel.new()
	team_box.theme = Classic.theme()
	team_box.add_theme_stylebox_override("panel", Classic.box(Classic.FACE, false))
	m.bar_layer.add_child(team_box)
	var k: float = m.views[0].k
	var full: Vector2 = m.views[0].size
	team_box.scale = Vector2(k, k)
	team_box.size = Vector2(300, h)
	team_box.position = ((full - team_box.size) / 2 * k).floor()
	var bar := ColorRect.new()
	bar.color = Color8(10, 36, 106)
	bar.position = Vector2(3, 3)
	bar.size = Vector2(294, 18)
	team_box.add_child(bar)
	var t := Label.new()
	t.text = "Select team" if mine.size() < 2 else "Select team: %s" % v.nick
	t.position = Vector2(4, 1)
	t.add_theme_font_override("font", Classic.font(true))
	t.add_theme_color_override("font_color", Color.WHITE)
	bar.add_child(t)
	for i in m.teams.size() + 1:
		var last: bool = i == m.teams.size()
		var b := Button.new()
		b.name = "b%d" % i
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_pick.bind(-1 if last else i))
		team_box.add_child(b)
		b.position = Vector2(40.0 if not last else 14.0, 32 + i * 27)
		b.size = Vector2(246.0 if not last else 272.0, 24)
		if last:
			b.text = "0.  Auto" if v.hidden else "0.  Stay in my team"
		else:
			var c := ColorRect.new()
			c.color = m.teams[i].color
			c.position = Vector2(14, 34 + i * 27)
			c.size = Vector2(20, 20)
			team_box.add_child(c)
	var hint := Label.new()
	hint.text = "Click or press a number. %s opens this later." % Game.key_name(team_key())
	hint.add_theme_color_override("font_color", Color.BLACK)
	hint.position = Vector2(14, h - 24)
	team_box.add_child(hint)
	_fill_teams()

func _fill_teams() -> void:
	for i: int in m.teams.size():
		var b: Button = team_box.get_node_or_null("b%d" % i)
		if b == null: # the number of teams changed
			_close_teams()
			_open_teams(team_for)
			return
		var names := []
		var bots := 0
		for v: Vehicle in m.tanks:
			if v.team == i and v.human >= 0 and v != team_for:
				names.append(v.nick)
			elif v.team == i and v.human < 0:
				bots += 1
		var who := ", ".join(PackedStringArray(names))
		b.text = "%d.  %s   (%d bots%s)" % [i + 1, m.teams[i].name, bots, ", " + who if who != "" else ""]
		b.clip_text = true

func _pick(t: int) -> void:
	_close_teams()
	var v := team_for
	if t < 0 and not v.hidden:
		return
	_send_pick(v, t)
	for o in mine: # the next local player
		if o.v != v and o.v.hidden and not Net.want.has(o.v.id):
			_open_teams(o.v)

func _send_pick(v: Vehicle, t: int) -> void:
	if Net.host:
		_choose(v, t)
	else:
		Net.want[v.id] = 0 # on a guest this only marks "has chosen"
		Net.send(Net.host_no, Net.pack(Net.TEAM, {"team": t, "i": v.human}))

func _close_teams() -> void:
	if team_box:
		team_box.queue_free()
		team_box = null

# ------------------------------------------------------------------ chat
func bot_taunt(by: Vehicle, text: String) -> void:
	if Net.host and by.bot and Net.room.get("chat", true):
		_chat_out(by.id, text)

func _open_chat() -> void:
	chat_box = LineEdit.new()
	chat_box.theme = Classic.theme()
	chat_box.max_length = 100
	chat_box.placeholder_text = "Message (Enter: send, Esc: cancel)"
	chat_box.add_theme_color_override("font_placeholder_color", Color8(128, 128, 128))
	m.bar_layer.add_child(chat_box)
	var k: float = m.views[0].k
	var full := chat_box.get_viewport_rect().size
	chat_box.scale = Vector2(k, k)
	chat_box.size = Vector2(minf(420.0, full.x / k - 20.0), 21)
	chat_box.position = Vector2((full.x - chat_box.size.x * k) / 2, full.y - 60.0 * k)
	chat_box.text_submitted.connect(func(s: String) -> void:
		_close_chat()
		_say_chat(s))
	chat_box.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
			chat_box.accept_event()
			_close_chat())
	chat_box.focus_exited.connect(_close_chat)
	chat_box.grab_focus.call_deferred()

func _close_chat() -> void:
	if chat_box:
		var c := chat_box
		chat_box = null
		c.queue_free()

func _say_chat(s: String, i := 0) -> void:
	s = Net.safe_text(s, 100)
	if s == "" or not Net.room.get("chat", true):
		return
	if Net.host:
		_chat_out(mine[i].v.id, s)
	else:
		Net.send(Net.host_no, Net.pack(Net.CHAT, {"s": s, "i": i}))

func _chat_out(no: int, s: String) -> void:
	s = Net.safe_text(s, 100)
	if s == "":
		return
	Net.send(255, Net.pack(Net.CHAT, {"no": no, "s": s}))
	_show_chat(no, s)

func _show_chat(no: int, s: String) -> void:
	var v := _find(no)
	if v:
		var c := v.c1
		m.say("%s: %s" % [v.nick, Net.safe_text(s, 100)], c if c.get_luminance() > 0.3 else c.lerp(Color.WHITE, 0.6))
		m.log_lines[-1][2] = m.now + 10.0
