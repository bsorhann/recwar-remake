class_name MapData
## An original .map file. Each number = texture * 4 + (counterclockwise quarter turns).

enum { GROUND, SPAWN, WALL, WATER, SNOW, BASE }
const T := 64.0
var size := Vector2i.ZERO
var px := Vector2.ZERO
var cells := PackedInt32Array()
var kinds := PackedInt32Array()
var kind := PackedInt32Array()    ## texture -> kind
var grip := PackedFloat32Array()  ## texture -> friction
var power := PackedFloat32Array() ## texture -> engine power
var spawns: Array[Vector2i] = []
var bases: Array[Vector2i] = []
var nav := AStarGrid2D.new()
var snowy := false ## half or more is snow: mines look snowy everywhere

func _init(map_name: String) -> void:
	var snow := 0
	if Game.textures.is_empty():
		Game.scan_maps()
	for t: Array in Game.textures:
		kind.append(t[1]); grip.append(t[2]); power.append(t[3])
	for l in Game.map_text(map_name).replace("\r", "").replace("\t", " ").split("\n", false):
		var row := l.split(" ", false)
		if row.is_empty():
			continue
		size.x = row.size()
		size.y += 1
		for v in row:
			cells.append(int(v))
			kinds.append(kind[int(v) >> 2])
	px = Vector2(size) * T
	nav.region = Rect2i(Vector2i.ZERO, size)
	nav.cell_size = Vector2(T, T)
	nav.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	nav.update()
	for y in size.y:
		for x in size.x:
			var c := Vector2i(x, y)
			match kind_at(c):
				WALL: nav.set_point_solid(c)
				SPAWN:
					if spawns.size() < 128: # limits of the original
						spawns.append(c)
				BASE:
					if bases.size() < 11:
						bases.append(c)
				SNOW: snow += 1
	snowy = snow * 2 >= size.x * size.y
	if spawns.is_empty():
		for y in size.y:
			for x in size.x:
				if kind_at(Vector2i(x, y)) != WALL:
					spawns.append(Vector2i(x, y))

func inside(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < size.x and c.y < size.y

func kind_at(c: Vector2i) -> int:
	return kinds[c.y * size.x + c.x] if inside(c) else GROUND

func cell(p: Vector2) -> Vector2i:
	return Vector2i(clampi(int(p.x / T), 0, size.x - 1), clampi(int(p.y / T), 0, size.y - 1))

func value(c: Vector2i) -> int:
	return cells[c.y * size.x + c.x]

func center(c: Vector2i) -> Vector2:
	return (Vector2(c) + Vector2(0.5, 0.5)) * T

## Position of the first wall on the way from a to b; Vector2.INF if the way is clear.
func hit(a: Vector2, b: Vector2) -> Vector2:
	var d := b - a
	var c := Vector2i((a / T).floor())
	var e := Vector2i((b / T).floor())
	if kind_at(c) == WALL:
		return a
	var st := Vector2i(1 if d.x > 0 else -1, 1 if d.y > 0 else -1)
	var td := Vector2(INF if d.x == 0 else absf(T / d.x), INF if d.y == 0 else absf(T / d.y))
	var tm := Vector2(
		INF if d.x == 0 else (((c.x + (1 if d.x > 0 else 0)) * T - a.x) / d.x),
		INF if d.y == 0 else (((c.y + (1 if d.y > 0 else 0)) * T - a.y) / d.y))
	for i in absi(e.x - c.x) + absi(e.y - c.y):
		var t := 0.0
		if tm.x < tm.y:
			t = tm.x
			tm.x += td.x
			c.x += st.x
		else:
			t = tm.y
			tm.y += td.y
			c.y += st.y
		if kind_at(c) == WALL:
			return a + d * t
	return Vector2.INF

func clear(a: Vector2, b: Vector2) -> bool:
	return hit(a, b) == Vector2.INF
