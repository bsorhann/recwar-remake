extends Node
## Settings, player and bot definitions, shared resources.

const VEHICLES := ["Tank", "Hovercraft", "Hummer"]
const VKEY := ["tank", "hover", "hummer"]
const PATTERNS := ["(none)", "Stripes 1", "Stripes 2", "Camo", "Tribal", "Sides", "Tiger", "Fire"]
const PKEY := ["", "stripes1", "stripes2", "camo", "tribal", "sides", "tiger", "fire"]
const WKEY := ["wp_bullets", "wp_rail", "wp_cluster", "wp_rocket", "wp_missile", "wp_guided", "wp_bfg"]
enum Mode { DEATHMATCH, TEAM, COW }
## Team names and colours of the original (hue, saturation, brightness: 0-1535, 0-255, 0-511)
const TEAMS := [["Red", [0, 255, 255]], ["Blue", [1023, 255, 255]], ["Green", [511, 255, 128]],
	["Yellow", [255, 255, 255]], ["Orange", [128, 255, 255]], ["Purple", [1279, 255, 255]],
	["Cyan", [767, 255, 255]], ["Lime", [511, 255, 255]], ["White", [0, 0, 511]],
	["Grey", [0, 0, 255]], ["Black", [0, 0, 0]]]
const ACTIONS := ["Forward", "Brake/reverse", "Left", "Right", "Fire", "Change weapon",
	"Rotate turret left", "Rotate turret right", "Self destruct", "Horn", "Drop mine"]
const DEF_KEYS := [
	[KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_CTRL, KEY_SHIFT, KEY_COMMA, KEY_PERIOD, KEY_BACKSLASH, KEY_BACKSPACE, KEY_ENTER],
	[KEY_E, KEY_D, KEY_S, KEY_F, KEY_Z, KEY_A, KEY_W, KEY_R, KEY_C, KEY_Q, KEY_X]]
## View area: the three resolutions of the original plus two wider ones (fixed height, width follows the screen).
const RES := [Vector2i(640, 480), Vector2i(800, 600), Vector2i(1024, 768), Vector2i(1280, 960), Vector2i(1600, 1200)]
const WINDOWS := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1280, 960), Vector2i(1366, 768), Vector2i(1600, 900), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const FPS_CAPS := [0, 30, 60, 75, 120, 144, 165, 240]
enum Display { WINDOWED, BORDERLESS, EXCLUSIVE }

var players: Array = [] ## [name, vehicle, pattern, colour1, colour2]; 0-1 are players, the rest are bots
var taunts: Array = [[], [], []]
var keys: Array = []
var o := {"map": "Arena", "bots": 5, "frags": 30, "mode": 0, "bases": true, "armor": 100,
	"indicators": true, "names": false, "shadows": true, "cycle": true, "left": true,
	"res": 2, "display": 1, "last_full": 1, "window": Vector2i(1280, 720), "vsync": 1, "fps_cap": 0,
	"show_fps": false, "volume": 0.7, "engine": 1.0, "effects": 1.0, "taunt": 30, "server": "", "room": "", "room_max": 2, "room_chat": true, "room_lan": false, "pad": 0, "rumble": true}
var two_players := false
var pad_keys: Array = Pad.DEFAULTS.duplicate()
var pad := Pad.new()
var pack := Pack.new()
const CFG := "user://settings2.cfg"

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for b in ["Engine", "Effects"]:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, b)
	_defaults()
	_make_fps()
	add_child(pad)
	var c := ConfigFile.new()
	if c.load(CFG) == OK:
		for k in o:
			o[k] = c.get_value("game", k, o[k])
		players = c.get_value("game", "players", players)
		taunts = c.get_value("game", "taunts", taunts)
		var pk: Variant = c.get_value("game", "pad_keys", null)
		if pk is Array and pk.size() == ACTIONS.size() and not -1 in pk:
			pad_keys = pk
		var k: Variant = c.get_value("game", "keys", null)
		if k is Array and k.size() == 2 and k[0].size() == ACTIONS.size() and k[1].size() == ACTIONS.size():
			if c.get_value("game", "keys_physical", false):
				var std: Key = keys[0][8]
				keys = k
				# An earlier version put self-destruct on the C-cedilla key next to the period; fixed once.
				if not c.get_value("game", "keys_fixed", false) and k[0][8] != std and k[0][8] != KEY_NONE \
						and label_of(k[0][8]) == KEY_BACKSLASH and not std in k[0] and not std in k[1]:
					keys[0][8] = std
			else: # old version: bindings that were never changed by hand are renewed for the keyboard layout
				for i in 2:
					for j in ACTIONS.size():
						if k[i][j] != DEF_KEYS[i][j]:
							keys[i][j] = k[i][j]
							for a in 2:
								for b in ACTIONS.size():
									if (a != i or b != j) and keys[a][b] == k[i][j]:
										keys[a][b] = KEY_NONE
	scan_maps()
	if not o.map in map_list():
		o.map = "Arena"
	apply()

func reset_keys() -> void:
	keys = default_keys()

## Bindings are stored by the position of the key (physical code) and only compared that way.
## The defaults are given as characters: the key that types them on the current layout is looked up.
func default_keys() -> Array:
	var used := []
	var out := [[], []]
	for i in 2:
		for d: Key in DEF_KEYS[i]:
			var p := physical_of(d)
			if p == KEY_NONE or p in used:
				for q: Key in [KEY_DELETE, KEY_END, KEY_HOME, KEY_PAGEUP, KEY_PAGEDOWN, KEY_INSERT]:
					if not q in used:
						p = q
						break
			used.append(p)
			out[i].append(p)
	return out

const PRINTED := [KEY_COMMA, KEY_PERIOD, KEY_SLASH, KEY_BACKSLASH, KEY_SEMICOLON, KEY_APOSTROPHE, KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_MINUS, KEY_EQUAL, KEY_QUOTELEFT, KEY_SECTION]

func label_of(physical: Key) -> Key:
	if DisplayServer.get_name() != "Windows" or physical < 32 or physical > 255:
		return physical
	var k := DisplayServer.keyboard_get_keycode_from_physical(physical)
	return k if k >= 32 and k <= 255 else physical

func physical_of(want: Key) -> Key:
	if want < 32 or want > 255 or label_of(want) == want and _printed_ok(want, want):
		return want
	for p: Key in PRINTED + range(KEY_A, KEY_Z + 1) + range(KEY_0, KEY_9 + 1):
		if label_of(p) == want and _printed_ok(p, want):
			return p
	return KEY_NONE # cannot be typed with a single key on this layout (such as the backslash on Turkish keyboards)

## Windows reports the C-cedilla key of Turkish Q as backslash, so for symbols the key label is checked too.
func _printed_ok(p: Key, want: Key) -> bool:
	return not want in PRINTED or DisplayServer.get_name() != "Windows" or DisplayServer.keyboard_get_label_from_physical(p) == want

func key_name(k: Key) -> String:
	if k == KEY_NONE:
		return "[NO KEY]"
	var l := label_of(k)
	if DisplayServer.get_name() == "Windows" and k >= 32 and k <= 255:
		l = DisplayServer.keyboard_get_label_from_physical(k) # the label printed on the key (such as Ö)
	if l > 32 and l < 0x250:
		return String.chr(l).to_upper()
	var n := OS.get_keycode_string(l)
	return n if n != "" else OS.get_keycode_string(k)

## Keys the game uses itself cannot be assigned. Empty text: free.
func reserved_key(physical: Key, label: Key) -> String:
	if physical >= KEY_KP_0 and physical <= KEY_KP_9:
		return "orders to your bots"
	if label >= KEY_0 and label <= KEY_9 or physical >= KEY_0 and physical <= KEY_9:
		return "picking weapons and orders"
	if physical >= KEY_F1 and physical <= KEY_F8:
		return "taunts"
	match physical:
		KEY_ESCAPE: return "the menu"
		KEY_F11: return "fullscreen"
		KEY_F12: return "quitting the game"
		KEY_PAUSE: return "pause"
		KEY_TAB: return "the scoreboard"
		KEY_NONE: return "nothing: this key is not recognized"
	match label:
		KEY_P: return "pause"
		KEY_N: return "showing names"
	return ""

## Index of the first action without a key, -1 if all are set.
func missing_key(i: int, list: Array = keys) -> int:
	return (list[i] as Array).find(KEY_NONE)

func _defaults() -> void:
	reset_keys()
	var l := pack.text("Default settings.dat").replace("\r", "").split("\n")
	for i in 12:
		taunts[i / 4].append(l[15 + i])
	var p := 27
	while p + 4 < l.size() and l[p] != "":
		var c := func(s: String) -> Array:
			var q := s.split(" ", false)
			return [int(q[0]), int(q[1]), int(q[2])]
		players.append([l[p], int(l[p + 1]) / 5, int(l[p + 2]), c.call(l[p + 3]), c.call(l[p + 4])])
		p += 5

func save() -> void:
	var c := ConfigFile.new()
	for k in o:
		c.set_value("game", k, o[k])
	c.set_value("game", "players", players)
	c.set_value("game", "taunts", taunts)
	c.set_value("game", "keys", keys)
	c.set_value("game", "pad_keys", pad_keys)
	c.set_value("game", "keys_physical", true)
	c.set_value("game", "keys_fixed", true)
	c.save(CFG)
	apply()

func apply() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(o.volume, 0.0001)))
	for b in ["Engine", "Effects"]:
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index(b), linear_to_db(maxf(o[b.to_lower()], 0.0001)))
	Engine.max_fps = o.fps_cap
	fps_label.visible = o.show_fps
	if DisplayServer.get_name() == "headless" or OS.has_environment("RECWAR_TEST"):
		return
	DisplayServer.window_set_vsync_mode([DisplayServer.VSYNC_DISABLED, DisplayServer.VSYNC_ENABLED, DisplayServer.VSYNC_ADAPTIVE][o.vsync])
	var want: int = [DisplayServer.WINDOW_MODE_WINDOWED, DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN][o.display]
	var had := DisplayServer.window_get_mode()
	if o.display != Display.WINDOWED:
		if had != want:
			DisplayServer.window_set_mode(want)
		return
	if had != want and had != DisplayServer.WINDOW_MODE_MAXIMIZED:
		DisplayServer.window_set_mode(want)
	if had != want or applied_window != o.window:
		if had == DisplayServer.WINDOW_MODE_MAXIMIZED:
			DisplayServer.window_set_mode(want)
		var area := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		var sz: Vector2i = (o.window as Vector2i).min(area.size - Vector2i(16, 40))
		DisplayServer.window_set_size(sz)
		DisplayServer.window_set_position(area.position + (area.size - sz) / 2 + Vector2i(0, 12))
	applied_window = o.window

var applied_window := Vector2i.ZERO
var fps_label: Label

func _make_fps() -> void:
	var l := CanvasLayer.new()
	l.layer = 100
	add_child(l)
	fps_label = Label.new()
	fps_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	fps_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	fps_label.offset_right = -6
	fps_label.add_theme_font_size_override("font_size", 13)
	fps_label.add_theme_color_override("font_color", Color(0, 1, 0))
	fps_label.add_theme_color_override("font_outline_color", Color.BLACK)
	fps_label.add_theme_constant_override("outline_size", 4)
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_child(fps_label)

func _process(_dt: float) -> void:
	if fps_label.visible:
		fps_label.text = "FPS: %d" % Engine.get_frames_per_second()

## F11: switches between a window and the last used kind of fullscreen.
func toggle_fullscreen() -> void:
	if o.display == Display.WINDOWED:
		o.display = o.last_full
	else:
		o.last_full = o.display
		o.display = Display.WINDOWED
	save()

func virtual_size(v: Vector2i) -> void:
	get_window().content_scale_size = v
	fps_label.add_theme_font_size_override("font_size", roundi(13.0 * v.y / 768.0) if v.y > 600 else 11)

func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if e.keycode == KEY_F11:
			toggle_fullscreen()
		elif e.keycode == KEY_F12:
			save()
			get_tree().quit()

# ------------------------------------------------------------------ maps
## .map files in the "maps" folder next to the game join the list too (they can be made with the original MapEditor.exe).
const CREDITS := "Credits..."
var edit_state := {}  ## where the editor continues after a test match
var testing := -1     ## mode of a test match started from the editor
var custom := {}      ## name -> map text
var remote_map := {}  ## map sent by the host in a network game: {name, text}

func maps_dir() -> String:
	return "user://maps" if OS.has_feature("editor") else OS.get_executable_path().get_base_dir().path_join("maps")

func scan_maps() -> void:
	custom.clear()
	_bases.clear()
	_scan_tiles()
	var dir := maps_dir()
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() != "map":
			continue
		var n := f.get_basename()
		var path := dir.path_join(f)
		var stamp := "%s %d %d" % [path, FileAccess.get_modified_time(path), textures.size()]
		if not _checked.has(stamp): # check the same file only once
			var t := FileAccess.get_file_as_string(path)
			_checked[stamp] = t if n != "" and map_error(t) == "" else ""
		var text: String = _checked[stamp]
		if text == "":
			continue
		if builtin_exists(n):
			if _same(text, builtin_map(n)):
				continue
			n += " *"
		custom[n] = text

func _same(a: String, b: String) -> bool:
	return " ".join(a.replace("\r", "").replace("\n", " ").split(" ", false)) == " ".join(b.replace("\r", "").replace("\n", " ").split(" ", false))

## The original MapEditor allows up to 1000 x 1000 tiles and also uses new textures
## added to TextureList.txt; both are supported here.
const MAP_SIZE := 1000
const MAX_TEXTURES := 63
var textures: Array = [] ## [name, kind, friction, power]
var _checked := {}
var _bases := {}

static func _read_tiles(text: String) -> Array:
	var out := []
	for l in text.replace("\r", "").split("\n", false):
		var p := l.split(" ", false)
		if p.size() >= 4 and out.size() < MAX_TEXTURES:
			out.append([p[0], clampi(int(p[1]), 0, 5), float(p[2]), float(p[3])])
	return out

func own_textures() -> int:
	return _read_tiles(pack.text("TextureList.txt")).size()

## The game's own textures never change; those added to the end of "maps/TextureList.txt" join the list.
func _scan_tiles() -> void:
	textures = _read_tiles(pack.text("TextureList.txt"))
	var path := maps_dir().path_join("TextureList.txt")
	if not FileAccess.file_exists(path):
		return
	var mine := _read_tiles(FileAccess.get_file_as_string(path))
	for i in textures.size():
		if i >= mine.size() or (mine[i][0] as String).to_lower() != (textures[i][0] as String).to_lower():
			return # the order was changed: texture numbers would shift, so the additions cannot be used safely
	for i in range(textures.size(), mine.size()):
		textures.append(mine[i])

func tile_image(i: int) -> Image:
	var im: Image
	if i < own_textures():
		im = pack.image("tile%d" % i).duplicate()
	else:
		for f in DirAccess.get_files_at(maps_dir()):
			if f.to_lower() == (textures[i][0] as String).to_lower() + ".bmp":
				im = Image.new()
				if im.load_bmp_from_buffer(FileAccess.get_file_as_bytes(maps_dir().path_join(f))) != OK:
					im = null
		if im == null or im.is_empty():
			im = Image.create(256, 256, false, Image.FORMAT_RGBA8)
			im.fill(Color.MAGENTA)
	im.convert(Image.FORMAT_RGBA8)
	if im.get_size() != Vector2i(256, 256):
		im.resize(256, 256, Image.INTERPOLATE_CUBIC)
	return im

## Empty text: the map is fine. The files come from outside, so they are checked first.
func map_error(text: String) -> String:
	if text.length() > 5000000:
		return "too big"
	if textures.is_empty():
		_scan_tiles()
	var w := 0
	var h := 0
	var open := false
	for l in text.replace("\r", "").replace("\t", " ").split("\n", false):
		var row := l.split(" ", false)
		if row.is_empty():
			continue
		if w == 0:
			w = row.size()
		if row.size() != w:
			return "rows differ in length"
		h += 1
		for v in row:
			var t := int(v) if v.is_valid_int() else -1
			if t < 0 or t >= textures.size() * 4:
				return "unknown tile " + v.left(12)
			if not open and textures[t >> 2][1] != 2:
				open = true
	if w < 1 or h < 1 or w > MAP_SIZE or h > MAP_SIZE:
		return "wrong size"
	return "" if open else "only walls"

func builtin_exists(n: String) -> bool:
	if n == CREDITS.trim_suffix("..."):
		return true
	return n.is_valid_filename() and pack.has_map(n)

func builtin_map(n: String) -> String:
	if n == CREDITS:
		return pack.text("Credits.dat")
	return pack.text(n + ".map")

func map_text(n: String) -> String:
	if remote_map.get("name", "") == n:
		return remote_map.text
	return custom[n] if custom.has(n) else builtin_map(n)

func map_list() -> Array[String]:
	var out := pack.maps()
	for n: String in custom:
		out.append(n)
	out.sort()
	return out

func bases_of(map_name: String) -> int:
	if not _bases.has(map_name):
		if textures.is_empty():
			_scan_tiles()
		var n := 0
		for v in map_text(map_name).replace("\r", "").replace("\n", " ").split(" ", false):
			if textures[int(v) >> 2][1] == 5:
				n += 1
		_bases[map_name] = mini(n, 11)
	return _bases[map_name]

var _cache := {}
func sprite(n: String) -> Texture2D:
	if not _cache.has(n):
		_cache[n] = ImageTexture.create_from_image(pack.image(n))
	return _cache[n]

func sound(n: String) -> AudioStream:
	if not _cache.has("#" + n):
		_cache["#" + n] = pack.sound(n)
	return _cache["#" + n]

func loop_sound(n: String) -> AudioStreamWAV:
	var s: AudioStreamWAV = sound(n).duplicate()
	s.loop_mode = AudioStreamWAV.LOOP_FORWARD
	s.loop_begin = 0
	s.loop_end = int(s.get_length() * s.mix_rate)
	return s

## Colour system of the original: hue 0-1535, saturation 0-255, brightness 0-511.
func color(c: Array) -> Color:
	var h := int(c[0]) % 1536
	var f := h % 256
	var r: Array = [[255, f, 0], [255 - f, 255, 0], [0, 255, f], [0, 255 - f, 255], [f, 0, 255], [255, 0, 255 - f]][h / 256]
	var out: Array[float] = []
	for v: int in r:
		var x := lerpf(127.5, v, c[1] / 255.0)
		x = x * c[2] / 255.0 if c[2] <= 255 else lerpf(x, 255.0, (c[2] - 255) / 256.0)
		out.append(clampf(x / 255.0, 0, 1))
	return Color(out[0], out[1], out[2])

## Rounds the colour to steps of 0 / 128 / 255 and finds the team name (the rule of the original).
func team_of(c: Color) -> int:
	var q := []
	for v in [c.r8, c.g8, c.b8]:
		q.append(0 if v < 0x78 else (128 if v < 0x89 else 255))
	var best := 0
	var bd := INF
	for i in TEAMS.size():
		var t := color(TEAMS[i][1])
		var d := absf(t.r8 - q[0]) + absf(t.g8 - q[1]) + absf(t.b8 - q[2])
		if d < bd:
			bd = d
			best = i
	return best
