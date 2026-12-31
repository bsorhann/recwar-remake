class_name Bot
extends RefCounted
## The original AI: it never turns the turret and only fires when its nose points at an enemy.

enum { CAPTURE, DEFEND, FOLLOW, HUNT, RETRIEVE, SYNC }
var me: Vehicle
var m: Node2D
var mission := HUNT
var base_mission := HUNT
var goal_team := -1
var leader: Vehicle      ## the teammate being escorted (FOLLOW)
var base_leader: Vehicle
var target: Vehicle
var goal := Vector2.ZERO
var path: Array[Vector2i] = []
var change_at := 0.0
var bump := 0.0
var bump_at := -10.0
var repath := 0.0

func _init(v: Vehicle, g: Node2D) -> void:
	me = v
	m = g

func nearest(p: Vector2) -> Vehicle:
	var best: Vehicle = null
	var bd := INF
	for t: Vehicle in m.tanks:
		if t != me and t.alive and not m.same_team(t, me):
			var d := p.distance_squared_to(t.pos)
			if d < bd:
				bd = d
				best = t
	return best

func spawned() -> void:
	path.clear()
	target = null
	bump = 0.0
	if mission == CAPTURE:
		reset()
	goal_team = -1

## Goes back to the duty it was given.
func reset() -> void:
	mission = base_mission
	leader = base_leader

func think(dt: float) -> void:
	if not me.alive:
		if me.died_at + 3.0 < m.now:
			m.spawn(me)
		return
	if m.now > change_at:
		change_at = m.now + randf() * 60.0
		me.weapon = randi() % 7
		while me.weapon == 5 and mission == CAPTURE:
			me.weapon = randi() % 7
	var map: MapData = m.map
	me.firing = _should_fire()
	repath -= dt
	var stop := 0.0
	var direct := false
	var idle := false
	match mission:
		CAPTURE:
			if goal_team < 0 or m.cow_of(goal_team).is_empty():
				goal_team = m.random_enemy_team(me.team)
			var cow: Dictionary = m.cow_of(goal_team)
			if cow.is_empty():
				idle = true
			elif cow.holder == me:
				goal = m.base_pos(me.team)
			elif cow.holder and m.same_team(cow.holder, me):
				mission = FOLLOW # a teammate took the cow: escort it
				leader = cow.holder
				goal = cow.pos
			else:
				goal = cow.pos
				direct = cow.holder != null
		DEFEND:
			var home: Vector2 = m.base_pos(me.team)
			target = nearest(home)
			if target and target.pos.distance_squared_to(home) < 589824.0:
				goal = target.pos
				stop = 150.0
				direct = true
			else:
				goal = home
				stop = 256.0
				idle = me.pos.distance_to(home) < 256.0
		FOLLOW:
			if leader == me or leader == null or not leader in m.tanks:
				reset()
				return
			if leader.bot and leader.bot.mission == FOLLOW and leader.bot.leader == me:
				leader.bot.reset() # so two bots do not wait for each other
				reset()
				return
			if not leader.alive:
				if base_mission == FOLLOW and m.cows_on:
					mission = CAPTURE
					goal_team = _near_team()
				else:
					reset()
				return
			target = nearest(leader.pos)
			if target and target.pos.distance_squared_to(leader.pos) < 160000.0:
				goal = target.pos
				stop = 150.0
				direct = true
			else:
				goal = (leader.pos + Vector2.from_angle(leader.ang) * 400.0).clamp(Vector2(32, 32), map.px - Vector2(32, 32))
				stop = 400.0
		SYNC: # they all follow the same curve in line: flat eight, upright eight or circle
			var n: int = maxi(1, m.tanks.size() - 1)
			var a: float = me.id * TAU / n + m.sync_dir * (0.4 if m.sync_shape == 2 else 1.0 / 3.0) * m.now
			var q: Vector2 = [Vector2(sin(a) * 0.4, sin(a * 2.0) * 0.3), Vector2(sin(a * 2.0) * 0.3, sin(a) * 0.4), Vector2(cos(a) * 0.4, sin(a) * 0.4)][m.sync_shape]
			goal = (q + Vector2(0.5, 0.5)) * map.px
			stop = 50.0
		RETRIEVE:
			var own: Dictionary = m.cow_of(me.team)
			if own.is_empty() or own.home:
				reset()
				return
			goal = own.pos
			if own.holder:
				stop = 150.0
				direct = true
		_:
			if target == null or not target.alive or target.pos.distance_squared_to(me.pos) > 160000.0:
				target = nearest(me.pos)
			if target:
				goal = target.pos
				stop = 150.0
				direct = true
			else:
				idle = true
	if idle:
		me.throttle = 0.0
		me.steer = 0.0
		return
	var next := goal
	if map.clear(me.pos, goal):
		path.clear()
	else:
		var bad := path.is_empty() or not map.clear(map.center(path[-1]), goal) or not map.clear(me.pos, map.center(path[0]))
		if bad and repath <= 0.0:
			repath = 0.25
			_find_path()
		if path.size() > 0 and (map.cell(me.pos) == path[0] or (path.size() > 1 and map.clear(me.pos, map.center(path[1])))):
			path.remove_at(0)
		if path.size() > 0:
			next = map.center(path[0])
			stop = 0.0
			direct = false
	_drive(next, stop, direct)

func _near_team() -> int:
	var best := -1
	for i in m.teams.size():
		if i != me.team and (best < 0 or m.base_pos(i).distance_squared_to(me.pos) < m.base_pos(best).distance_squared_to(me.pos)):
			best = i
	return best

func status() -> String:
	match mission:
		CAPTURE: return "Capturing %s's cow" % m.teams[goal_team].name if goal_team >= 0 and goal_team < m.teams.size() else ""
		DEFEND: return "Defending base"
		FOLLOW: return "Covering %s" % (leader.nick if leader else "")
		RETRIEVE: return "Retrieving cow"
	return "Freelancing"

func _should_fire() -> bool:
	if mission == SYNC:
		return false
	if base_mission == HUNT or mission != RETRIEVE:
		for t: Vehicle in m.tanks:
			if t == me or not t.alive or m.same_team(t, me):
				continue
			var d := t.pos - me.pos
			if d.length_squared() < 160000.0 and absf(angle_difference(me.ang, d.angle())) < 0.2 \
					and (me.weapon == 2 or m.map.clear(me.pos, t.pos)):
				if m.teams_on:
					var far := me.pos + Vector2.from_angle(me.ang) * 400.0
					for f: Vehicle in m.tanks:
						if f != me and f.alive and m.same_team(f, me) and f.crossed(me.pos, far) and m.map.clear(me.pos, f.pos):
							return false
				return true
	return false

## Finds a grid path, then shortens it by line of sight.
func _find_path() -> void:
	path.clear()
	var map: MapData = m.map
	var ids := map.nav.get_id_path(map.cell(me.pos), map.cell(goal), true)
	var at := me.pos
	var i := 0
	while i < ids.size():
		var j := ids.size() - 1
		while j > i and not map.clear(at, map.center(ids[j])):
			j -= 1
		path.append(ids[j])
		at = map.center(ids[j])
		i = j + 1
		if path.size() >= 9:
			break

func _drive(p: Vector2, stop: float, direct: bool) -> void:
	var to := p - me.pos
	var dist := to.length()
	var d := angle_difference(me.ang, to.angle())
	var fwd := Vector2.from_angle(me.ang)
	var slide := 0.0
	if me.type == Vehicle.HOVER and not direct and absf(d) < 0.7854 and me.vel.dot(fwd) > 0.0 and me.vel.length() > 5.0:
		slide = wrapf(to.angle() * 2.0 - me.vel.angle() - me.ang, -PI, PI) # counter the drift
	if absf(d) >= PI / 2:
		me.throttle = -1.0
	elif dist > stop or me.throttle == 0.0:
		me.throttle = 1.0
	elif dist < stop / 3.0:
		me.throttle = -1.0
	if absf(d) > 0.16 or (not direct and (absf(d) > 0.03 or absf(slide) > 0.03)):
		if me.type == Vehicle.HUMMER:
			me.steer = signf(d) * (signf(me.vel.dot(fwd)) if me.vel.length() > 1.0 else 1.0)
		elif me.type == Vehicle.HOVER and absf(slide) > 0.03:
			me.steer = signf(slide)
		else:
			me.steer = signf(d)
	else:
		me.steer = 0.0
	if bump != 0.0:
		me.throttle = bump
		if bump_at < m.now - 0.7:
			bump = 0.0
	if me.throttle == 1.0 and absf(d) < 0.7854:
		var r := me.vel.length() * 0.5 + 38.4
		var lh: bool = not m.map.clear(me.corners[0], me.corners[0] + Vector2.from_angle(me.ang - 0.1) * r)
		var rh: bool = not m.map.clear(me.corners[1], me.corners[1] + Vector2.from_angle(me.ang + 0.1) * r)
		if lh and not rh:
			me.steer = 1.0
		elif rh and not lh:
			me.steer = -1.0
