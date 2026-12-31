class_name Pack
extends RefCounted
## The original RecWar package (Willem Janssen, 2002) is inside the exe, completely unchanged: original/recwar.zip.
## Maps, texts, sounds and graphics are read from it at start. The GPU enlarges the graphics four times and
## the result is kept on this computer (user://art.bin), so only the first start takes a little longer.

const ZIP := "res://original/recwar.zip"
const CACHE := "user://art.bin"
const VERSION := 1

# Places inside RecWar.exe: the graphics are uncompressed DIBs, the sounds are WAVs
const BODIES := {"tank": 0xa4d25, "hover": 0xa83d0, "hummer": 0xabc3b, "tank_turret": 0xa5983, "hover_turret": 0xa9467, "hummer_turret": 0xac6e3,
	"tank_wreck": 0xa7772, "hover_wreck": 0xaaba9, "hummer_wreck": 0xad9c0}
const KEYED := {"missile": 0xae595, "rocket": 0xae595, "guided": 0xae7a7, "mine": 0xae9af, "mine_snow": 0xaeb93, "mine_water": 0xaed78,
	"cow": 0xb3586, "wp_bullets": 0xaef5e, "wp_rail": 0xaf963, "wp_cluster": 0xb036b, "wp_rocket": 0xb0d72, "wp_missile": 0xb177a,
	"wp_guided": 0xb2181, "wp_bfg": 0xb2b85}
const PLAIN := {"alarm": 0xb40f5, "pat_tank_stripes1": 0x159d1a, "pat_hover_stripes1": 0x15a757, "pat_hummer_stripes1": 0x15b2b1, "pat_tank_stripes2": 0x159e94, "pat_hover_stripes2": 0x15a8fb,
	"pat_hummer_stripes2": 0x15b413, "pat_tank_camo": 0x15a008, "pat_hover_camo": 0x15aa98, "pat_hummer_camo": 0x15b571, "pat_tank_tribal": 0x15a17e, "pat_hover_tribal": 0x15ac37,
	"pat_hummer_tribal": 0x15b6d1, "pat_tank_sides": 0x15a2f3, "pat_hover_sides": 0x15add5, "pat_hummer_sides": 0x15b830, "pat_tank_tiger": 0x15a468, "pat_hover_tiger": 0x15af73,
	"pat_hummer_tiger": 0x15b98f, "pat_tank_fire": 0x15a5dc, "pat_hover_fire": 0x15b110, "pat_hummer_fire": 0x15baed, "glyph_ctc": 0x216055, "glyph_dm": 0x21a8dd,
	"glyph_team": 0x21d97f, "glyph_net": 0x219c3d}
const MENU_BACK := 0x15d440
const SOUNDS := {"alarm": 0x1554c8, "blow_bfg": 0x13cbfb, "bullet_impact": 0xe44f6, "engine_hover": 0xe738b, "engine_hummer": 0xea436, "engine_tank": 0xb5436, "explosion": 0xc3dd8, "explosion_small": 0xbdfff, "fire_bfg": 0x122f15, "fire_bullet": 0xe5a58, "horn": 0x122c8e, "kill_double": 0xee5fa, "kill_monster": 0x10cab4, "kill_multi": 0xf78a2, "kill_ultra": 0x101eca, "moo": 0x14f3cb, "rail": 0xd41e3, "self_destruct": 0x14ed12}

var ok := false
var _files := {}   ## lower case name -> real name
var _zip := ZIPReader.new()
var _exe := PackedByteArray()
var _art := {}     ## name -> Image

func _init() -> void:
	ok = _zip.open(ZIP) == OK
	if ok:
		for f in _zip.get_files():
			_files[f.to_lower()] = f

func bytes(n: String) -> PackedByteArray:
	return _zip.read_file(_files[n.to_lower()]) if _files.has(n.to_lower()) else PackedByteArray()

## Old Windows text (Latin-1).
func text(n: String) -> String:
	var b := bytes(n)
	var out := PackedByteArray()
	for c in b:
		if c < 128:
			out.append(c)
		else:
			out.append(0xc0 | c >> 6)
			out.append(0x80 | c & 63)
	return out.get_string_from_utf8()

func maps() -> Array[String]:
	var out: Array[String] = []
	for f: String in _files.values():
		if f.to_lower().ends_with(".map"):
			out.append(f.get_basename())
	return out

func has_map(n: String) -> bool:
	return _files.has(n.to_lower() + ".map")

func sound(n: String) -> AudioStreamWAV:
	var o: int = SOUNDS[n]
	return AudioStreamWAV.load_from_buffer(exe().slice(o, o + 8 + exe().decode_u32(o + 4)))

func exe() -> PackedByteArray:
	if _exe.is_empty():
		_exe = bytes("RecWar.exe")
	return _exe

func image(n: String) -> Image:
	if _art.is_empty() and not _load():
		_build()
	return _art[n]

# ------------------------------------------------------------------ saved result
func _load() -> bool:
	if not FileAccess.file_exists(CACHE):
		return false
	var f := FileAccess.open_compressed(CACHE, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	var d: Variant = f.get_var()
	if not (d is Dictionary) or d.get("version") != VERSION:
		return false
	for n: String in d.art:
		var q: Array = d.art[n]
		if q[2].size() != q[0] * q[1] * 4:
			_art = {}
			return false
		_art[n] = Image.create_from_data(q[0], q[1], false, Image.FORMAT_RGBA8, q[2])
	return true

func _save() -> void:
	var f := FileAccess.open_compressed(CACHE, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f:
		var d := {}
		for n: String in _art:
			var im: Image = _art[n]
			d[n] = [im.get_width(), im.get_height(), im.get_data()]
		f.store_var({"version": VERSION, "art": d})

# ------------------------------------------------------------------ reading
## A picture inside the exe (1 or 24 bits, bottom-up).
func _dib(o: int) -> Image:
	var b := exe()
	var w := b.decode_s32(o + 4)
	var h := b.decode_s32(o + 8)
	var bits := b.decode_u16(o + 14)
	var px := o + 40 + (8 if bits == 1 else 0)
	var row := (w * bits + 31) / 32 * 4
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var i := 0
	for y in h:
		var r := px + (h - 1 - y) * row
		for x in w:
			var p := r + x * 3
			if bits == 1:
				p = o + 40 + 4 * (b[r + (x >> 3)] >> (7 - (x & 7)) & 1)
			out[i] = b[p + 2]
			out[i + 1] = b[p + 1]
			out[i + 2] = b[p]
			out[i + 3] = 255
			i += 4
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)

func _bmp(n: String) -> Image:
	var im := Image.new()
	im.load_bmp_from_buffer(bytes(n))
	im.convert(Image.FORMAT_RGBA8)
	return im

## The colour of the top left corner becomes transparent.
func _key(im: Image) -> Image:
	var d := im.get_data()
	var k := d.slice(0, 3)
	for i in range(0, d.size(), 4):
		if d[i] == k[0] and d[i + 1] == k[1] and d[i + 2] == k[2]:
			d[i] = 0
			d[i + 1] = 0
			d[i + 2] = 0
			d[i + 3] = 0
	return Image.create_from_data(im.get_width(), im.get_height(), false, Image.FORMAT_RGBA8, d)

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var src := {}
	var i := 0
	for l in text("TextureList.txt").replace("\r", "").split("\n", false):
		src["tile%d" % i] = _bmp(l.get_slice(" ", 0) + ".bmp")
		i += 1
	for n: String in BODIES:
		var im := _dib(BODIES[n])
		var k := im.get_pixel(0, 0)
		if maxf(k.r8, maxf(k.g8, k.b8)) < 8 or k.r8 > 200 and k.b8 > 200:
			im = _key(im)
		src[n] = im
		var m := im.get_data()
		for q in range(0, m.size(), 4):
			m[q] = 255
			m[q + 1] = 255
			m[q + 2] = 255
		src[n + "_mask"] = Image.create_from_data(im.get_width(), im.get_height(), false, Image.FORMAT_RGBA8, m)
	for n: String in KEYED:
		src[n] = _key(_dib(KEYED[n]))
	for n: String in PLAIN:
		src[n] = _dib(PLAIN[n])
	var sharp := _enlarge(src)
	_art["menu_back"] = _dib(MENU_BACK)
	_explosions()
	if sharp:
		_save()
	if OS.is_debug_build():
		print("graphics ready: ", Time.get_ticks_msec() - t0, " ms, gpu ", sharp)

## Explosion: 13 frames, three times bigger; the black background becomes transparent. The BFG's is blue and plays backwards.
func _explosions() -> void:
	var e := _bmp("Explosion.bmp")
	var w := e.get_width() / 13
	var h := e.get_height()
	var red := Image.create(w * 39, h * 3, false, Image.FORMAT_RGBA8)
	var blue := Image.create(w * 39, h * 3, false, Image.FORMAT_RGBA8)
	for k in 13:
		var f := e.get_region(Rect2i(k * w, 0, w, h))
		f.resize(w * 3, h * 3, Image.INTERPOLATE_CUBIC)
		var d := f.get_data()
		var u := d.duplicate()
		for i in range(0, d.size(), 4):
			var r := d[i]
			var g := d[i + 1]
			var b := d[i + 2]
			var a := clampi((maxi(r, maxi(g, b)) - 8) * 51 / 8, 0, 255)
			d[i + 3] = a
			u[i] = mini(255, b * 115 / 100)
			u[i + 1] = mini(255, g * 115 / 100)
			u[i + 2] = mini(255, r * 115 / 100)
			u[i + 3] = a
		var all := Rect2i(0, 0, w * 3, h * 3)
		red.blit_rect(Image.create_from_data(w * 3, h * 3, false, Image.FORMAT_RGBA8, d), all, Vector2i(k * w * 3, 0))
		blue.blit_rect(Image.create_from_data(w * 3, h * 3, false, Image.FORMAT_RGBA8, u), all, Vector2i((12 - k) * w * 3, 0))
	_art["explosion"] = red
	_art["explosion_blue"] = blue

# ------------------------------------------------------------------ enlarging
const PAGE := 512
const PAD := 8 ## so the blur does not reach the neighbouring picture

const HEAD := "shader_type canvas_item; render_mode unshaded, blend_disabled; uniform sampler2D a : filter_nearest; uniform sampler2D b : filter_nearest; uniform vec2 size;"
## Doubles the size without jagged edges (EPX).
const EPX := HEAD + """
bool eq(vec4 p, vec4 q) { return dot(abs(p - q), vec4(255.0)) < 47.5; }
vec4 at(ivec2 p) { return texelFetch(a, clamp(p, ivec2(0), textureSize(a, 0) - 1), 0); }
void fragment() {
	ivec2 o = ivec2(UV * size);
	ivec2 p = o / 2;
	bool right = (o.x & 1) == 1, low = (o.y & 1) == 1;
	vec4 A = at(p + ivec2(0, -1)), B = at(p + ivec2(1, 0)), C = at(p + ivec2(-1, 0)), D = at(p + ivec2(0, 1));
	vec4 c = at(p);
	if (!low && !right && eq(C, A) && !eq(C, D) && !eq(A, B)) c = A;
	if (!low && right && eq(A, B) && !eq(A, C) && !eq(B, D)) c = B;
	if (low && !right && eq(D, C) && !eq(D, B) && !eq(C, A)) c = C;
	if (low && right && eq(B, D) && !eq(B, A) && !eq(D, C)) c = D;
	COLOR = c;
}"""
## Blurs in one direction; with step 2 it also halves the size.
const BLUR := HEAD + """
uniform ivec2 dir; uniform float sigma; uniform int radius; uniform int step_; uniform bool premultiply;
vec4 at(ivec2 p) { vec4 c = texelFetch(a, clamp(p, ivec2(0), textureSize(a, 0) - 1), 0); return premultiply ? vec4(c.rgb * c.a, c.a) : c; }
void fragment() {
	ivec2 o = ivec2(UV * size);
	ivec2 p = o * (ivec2(1) + dir * (step_ - 1));
	vec4 sum = vec4(0.0);
	float all = 0.0;
	for (int s = 0; s < step_; s++)
		for (int i = -radius; i <= radius; i++) {
			float w = exp(-float(i * i) / (2.0 * sigma * sigma));
			sum += at(p + dir * (i + s)) * w;
			all += w;
		}
	COLOR = sum / all;
}"""
const SHARPEN := HEAD + """
void fragment() {
	ivec2 p = ivec2(UV * size);
	vec4 d = texelFetch(a, p, 0);
	vec4 c = d + 0.9 * (d - texelFetch(b, p, 0));
	c.rgb /= max(c.a, 0.001);
	c.a = (c.a - 127.0 / 255.0) * 2.0 + 127.0 / 255.0;
	COLOR = clamp(c, 0.0, 1.0);
}"""

## The pictures are laid out on pages and enlarged together. Falls back to plain scaling if the GPU cannot be used.
func _enlarge(src: Dictionary) -> bool:
	var pages: Array[Image] = []
	var where := {}
	var pen := Vector2i.ZERO
	var line := 0
	var names := src.keys()
	names.sort_custom(func(p: String, q: String) -> bool: return src[p].get_height() > src[q].get_height())
	for n: String in names:
		var im: Image = src[n]
		var c := im.get_size() + Vector2i(PAD, PAD) * 2
		if pen.x + c.x > PAGE:
			pen = Vector2i(0, pen.y + line)
			line = 0
		if pages.is_empty() or pen.y + c.y > PAGE:
			pages.append(Image.create(PAGE, PAGE, false, Image.FORMAT_RGBA8))
			pen = Vector2i.ZERO
			line = 0
		line = maxi(line, c.y)
		where[n] = [pages.size() - 1, pen]
		_place(pages[-1], im, pen)
		pen.x += c.x
	var big: Array[Image] = []
	if DisplayServer.get_name() != "headless":
		for p in pages:
			var r := _gpu(p)
			if r == null:
				big.clear()
				break
			big.append(r)
	for n: String in names:
		var im: Image = src[n]
		var edge := PAD if n.begins_with("tile") else PAD - 4
		var o: Vector2i = where[n][1] + Vector2i(edge, edge)
		var s := im.get_size() + Vector2i(PAD - edge, PAD - edge) * 2
		var out: Image
		if big.size() > 0:
			out = big[where[n][0]].get_region(Rect2i(o * 4, s * 4))
		else:
			out = pages[where[n][0]].get_region(Rect2i(o, s))
			out.resize(s.x * 4, s.y * 4, Image.INTERPOLATE_CUBIC)
		out.fix_alpha_edges()
		_art[n] = out
	return big.size() > 0

## Places a picture with its surroundings: the edges of a solid picture are extended, those of a transparent one stay empty.
func _place(page: Image, im: Image, at: Vector2i) -> void:
	var s := im.get_size()
	if im.detect_alpha() == Image.ALPHA_NONE:
		for k in PAD: # corners and edges
			for d: Vector2i in [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if d.x != 0 and d.y != 0:
					page.fill_rect(Rect2i(at + Vector2i(0 if d.x < 0 else PAD + s.x, 0 if d.y < 0 else PAD + s.y), Vector2i(PAD, PAD)),
						im.get_pixel(0 if d.x < 0 else s.x - 1, 0 if d.y < 0 else s.y - 1))
				elif d.x != 0:
					page.blit_rect(im, Rect2i(0 if d.x < 0 else s.x - 1, 0, 1, s.y), at + Vector2i(k if d.x < 0 else PAD + s.x + k, PAD))
				else:
					page.blit_rect(im, Rect2i(0, 0 if d.y < 0 else s.y - 1, s.x, 1), at + Vector2i(PAD, k if d.y < 0 else PAD + s.y + k))
	page.blit_rect(im, Rect2i(Vector2i.ZERO, s), at + Vector2i(PAD, PAD))

func _gpu(page: Image) -> Image:
	var rs := RenderingServer
	var free: Array[RID] = []
	var keep := [] # keep the materials alive until the drawing is done
	var pass_ := func(code: String, size: Vector2i, a: RID, args := {}) -> RID:
		var sh := Shader.new()
		sh.code = code
		var m := ShaderMaterial.new()
		m.shader = sh
		keep.append(m)
		rs.material_set_param(m.get_rid(), "a", a)
		rs.material_set_param(m.get_rid(), "size", Vector2(size))
		for q: String in args:
			rs.material_set_param(m.get_rid(), q, args[q])
		var vp := rs.viewport_create()
		var canvas := rs.canvas_create()
		var item := rs.canvas_item_create()
		free.append_array([item, canvas, vp])
		rs.viewport_set_size(vp, size.x, size.y)
		rs.viewport_set_transparent_background(vp, true)
		rs.viewport_set_disable_3d(vp, true)
		rs.viewport_attach_canvas(vp, canvas)
		rs.canvas_item_set_parent(item, canvas)
		rs.canvas_item_set_material(item, m.get_rid())
		rs.canvas_item_add_texture_rect(item, Rect2(Vector2.ZERO, size), a)
		rs.viewport_set_update_mode(vp, RenderingServer.VIEWPORT_UPDATE_ONCE)
		rs.viewport_set_active(vp, true)
		rs.force_draw(false)
		rs.viewport_set_active(vp, false)
		return rs.viewport_get_texture(vp)
	var tex := ImageTexture.create_from_image(page)
	var t := tex.get_rid()
	var s := Vector2i(PAGE, PAGE)
	for k in 3:
		s *= 2
		t = pass_.call(EPX, s, t)
	s.x /= 2
	t = pass_.call(BLUR, s, t, {"dir": Vector2i(1, 0), "sigma": 2.6, "radius": 11, "step_": 2, "premultiply": true})
	s.y /= 2
	t = pass_.call(BLUR, s, t, {"dir": Vector2i(0, 1), "sigma": 2.6, "radius": 11, "step_": 2, "premultiply": false})
	var g: RID = pass_.call(BLUR, s, t, {"dir": Vector2i(1, 0), "sigma": 1.6, "radius": 7, "step_": 1, "premultiply": false})
	g = pass_.call(BLUR, s, g, {"dir": Vector2i(0, 1), "sigma": 1.6, "radius": 7, "step_": 1, "premultiply": false})
	var out: Image = rs.texture_2d_get(pass_.call(SHARPEN, s, t, {"b": g}))
	for r in free:
		rs.free_rid(r)
	if out == null or out.get_size() != s:
		return null
	out.convert(Image.FORMAT_RGBA8)
	# sanity check: the result must resemble plain scaling (a broken driver may return an empty or flipped picture)
	var small: Image = out.duplicate()
	small.resize(64, 64, Image.INTERPOLATE_TRILINEAR)
	var plain: Image = page.duplicate()
	plain.resize(64, 64, Image.INTERPOLATE_TRILINEAR)
	var diff := 0.0
	for y in 64:
		for x in 64:
			var p := small.get_pixel(x, y)
			var q := plain.get_pixel(x, y)
			diff += absf(p.r * p.a - q.r * q.a) + absf(p.g * p.a - q.g * q.a) + absf(p.a - q.a)
	if OS.is_debug_build():
		print("  page difference ", diff / 4096.0)
	return out if diff / 4096.0 < 0.25 else null
