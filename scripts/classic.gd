class_name Classic
## The Windows control look of 2002: grey, bevelled buttons and MS Sans Serif.

const FACE := Color8(212, 208, 200)
static var _fonts := {}
static var _theme: Theme

static func font(bold := false) -> Font:
	if not _fonts.has(bold):
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Microsoft Sans Serif", "MS Sans Serif", "Arial", "Liberation Sans", "DejaVu Sans"])
		if bold:
			f.font_names = PackedStringArray(["Arial", "Liberation Sans", "Microsoft Sans Serif", "DejaVu Sans"])
			f.font_weight = 700
		_fonts[bold] = f
	return _fonts[bold]

## A two pixel bevel. Sunken if in_ is true.
static func box(fill: Color, in_: bool, pad := 3) -> StyleBoxTexture:
	var im := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	im.fill(fill)
	var hi := Color.WHITE
	var lo := Color8(64, 64, 64)
	var mid := Color8(128, 128, 128)
	for i in 8:
		var tl := mid if in_ else hi
		var br := hi if in_ else lo
		im.set_pixel(i, 7, br); im.set_pixel(7, i, br)
	for i in 7:
		im.set_pixel(i, 0, mid if in_ else hi); im.set_pixel(0, i, mid if in_ else hi)
	for i in range(1, 7):
		im.set_pixel(i, 6, FACE if in_ else mid); im.set_pixel(6, i, FACE if in_ else mid)
	for i in range(1, 6):
		im.set_pixel(i, 1, lo if in_ else FACE); im.set_pixel(1, i, lo if in_ else FACE)
	var s := StyleBoxTexture.new()
	s.texture = ImageTexture.create_from_image(im)
	s.set_texture_margin_all(3)
	s.set_content_margin_all(pad)
	return s

static func _icon(w: int, h: int, f: Callable) -> ImageTexture:
	var im := Image.create(w * 4, h * 4, false, Image.FORMAT_RGBA8)
	for y in h * 4:
		for x in w * 4:
			im.set_pixel(x, y, f.call((x + 0.5) / 4.0, (y + 0.5) / 4.0))
	var t := ImageTexture.create_from_image(im)
	t.set_size_override(Vector2i(w, h))
	return t

static var _lock: Texture2D
static func lock() -> Texture2D:
	if _lock == null:
		_lock = _icon(10, 12, func(x: float, y: float) -> Color:
			if y > 5.0 and x > 0.8 and x < 9.2 and y < 11.5:
				return Color.BLACK if absf(x - 5.0) < 0.8 and y > 7.0 and y < 9.8 else Color8(226, 170, 30)
			var r := Vector2(x - 5.0, minf(0.0, y - 4.0)).length()
			return Color8(90, 90, 90) if y <= 5.0 and r > 1.9 and r < 3.4 else Color(0, 0, 0, 0))
	return _lock

static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = 11
	for k in ["Button", "OptionButton"]:
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
			t.set_color(c, k, Color.BLACK)
		t.set_color("font_disabled_color", k, Color8(128, 128, 128))
	t.set_stylebox("normal", "Button", box(FACE, false, 2))
	t.set_stylebox("hover", "Button", box(FACE, false, 2))
	t.set_stylebox("disabled", "Button", box(FACE, false, 2))
	t.set_stylebox("pressed", "Button", box(FACE, true))
	var none := StyleBoxEmpty.new()
	var dark := StyleBoxFlat.new()
	dark.bg_color = Color.BLACK
	for k in ["Button", "OptionButton", "CheckBox", "LineEdit", "ItemList", "TextEdit"]:
		t.set_stylebox("focus", k, none)
	for st in ["normal", "hover", "pressed", "disabled"]:
		t.set_stylebox(st, "OptionButton", box(Color.WHITE, true, 3))
		t.set_stylebox(st, "CheckBox", dark)
		t.set_stylebox("hover_pressed", "CheckBox", dark)
	t.set_icon("arrow", "OptionButton", _icon(15, 15, func(x: float, y: float) -> Color:
		if y > 5.5 and y < 9.5 and absf(x - 7.5) < 9.5 - y: return Color.BLACK
		if x < 1 or y < 1: return Color.WHITE
		if x > 14 or y > 14: return Color8(64, 64, 64)
		return FACE))
	t.set_constant("arrow_margin", "OptionButton", 3)
	var chk := func(on: bool) -> Callable: return func(x: float, y: float) -> Color:
		if x < 1 or y < 1: return Color8(128, 128, 128)
		if x < 2 or y < 2: return Color8(64, 64, 64)
		if x > 12 or y > 12: return Color.WHITE
		if on and x > 3 and x < 10:
			var m := 6.0 + (x - 3.0) if x < 5.5 else 8.5 - (x - 5.5)
			if y > m - 1.0 and y < m + 1.8: return Color.BLACK
		return Color.WHITE
	t.set_icon("unchecked", "CheckBox", _icon(13, 13, chk.call(false)))
	t.set_icon("checked", "CheckBox", _icon(13, 13, chk.call(true)))
	var rad := func(on: bool) -> Callable: return func(x: float, y: float) -> Color:
		var r := Vector2(x - 6.5, y - 6.5).length()
		if r > 6.0: return Color(0, 0, 0, 0)
		if r > 5.0: return Color8(128, 128, 128) if x + y < 13 else Color.WHITE
		return Color.BLACK if on and r < 2.2 else Color.WHITE
	t.set_icon("radio_unchecked", "CheckBox", _icon(13, 13, rad.call(false)))
	t.set_icon("radio_checked", "CheckBox", _icon(13, 13, rad.call(true)))
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "CheckBox", Color.RED)
	t.set_color("font_disabled_color", "CheckBox", Color8(110, 0, 0))
	t.set_constant("h_separation", "CheckBox", 4)
	for k in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", k, box(Color.WHITE, true, 2))
		t.set_color("font_color", k, Color.BLACK)
		t.set_color("caret_color", k, Color.BLACK)
		t.set_color("selection_color", k, Color8(10, 36, 106))
		t.set_color("font_selected_color", k, Color.WHITE)
	t.set_constant("minimum_character_width", "LineEdit", 0)
	t.set_stylebox("panel", "ItemList", box(Color.WHITE, true, 3))
	t.set_color("font_color", "ItemList", Color.BLACK)
	t.set_color("font_hovered_color", "ItemList", Color.BLACK)
	t.set_color("font_selected_color", "ItemList", Color.WHITE)
	t.set_color("guide_color", "ItemList", Color(0, 0, 0, 0))
	t.set_constant("v_separation", "ItemList", 0)
	var sel := StyleBoxFlat.new()
	sel.bg_color = Color8(10, 36, 106)
	for st in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
		t.set_stylebox(st, "ItemList", sel)
	t.set_stylebox("cursor", "ItemList", none)
	t.set_stylebox("cursor_unfocused", "ItemList", none)
	t.set_stylebox("hovered", "ItemList", none)
	var pm := StyleBoxFlat.new()
	pm.bg_color = Color.WHITE
	pm.border_color = Color.BLACK
	pm.set_border_width_all(1)
	pm.set_content_margin_all(2)
	t.set_stylebox("panel", "PopupMenu", pm)
	t.set_stylebox("hover", "PopupMenu", sel)
	t.set_color("font_color", "PopupMenu", Color.BLACK)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	t.set_constant("v_separation", "PopupMenu", 2)
	var blank := ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
	t.set_icon("radio_checked", "PopupMenu", blank)
	t.set_icon("radio_unchecked", "PopupMenu", blank)
	var tip := StyleBoxFlat.new()
	tip.bg_color = Color8(255, 255, 225)
	tip.border_color = Color.BLACK
	tip.set_border_width_all(1)
	tip.set_content_margin_all(3)
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", Color.BLACK)
	t.set_color("font_color", "Label", Color.RED)
	t.set_stylebox("panel", "Tree", box(Color.WHITE, true, 3))
	t.set_stylebox("focus", "Tree", none)
	for st in ["cursor", "cursor_unfocused", "hovered", "hovered_dimmed"]:
		t.set_stylebox(st, "Tree", none)
	for st in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
		t.set_stylebox(st, "Tree", sel)
	for st in ["title_button_normal", "title_button_hover", "title_button_pressed"]:
		t.set_stylebox(st, "Tree", box(FACE, false, 2))
	for c in ["font_color", "font_hovered_color", "title_button_color"]:
		t.set_color(c, "Tree", Color.BLACK)
	for c in ["font_selected_color", "font_hovered_selected_color"]:
		t.set_color(c, "Tree", Color.WHITE)
	t.set_color("guide_color", "Tree", Color(0, 0, 0, 0))
	t.set_constant("v_separation", "Tree", 2)
	t.set_constant("draw_guides", "Tree", 0)
	for k in ["VScrollBar", "HScrollBar"]:
		var tr := StyleBoxFlat.new()
		tr.bg_color = Color8(234, 232, 228)
		tr.set_content_margin_all(6)
		t.set_stylebox("scroll", k, tr)
		for g in ["grabber", "grabber_highlight", "grabber_pressed"]:
			t.set_stylebox(g, k, box(FACE, false, 6))
	_theme = t
	return t
