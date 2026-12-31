extends Node
## Connection layer: connects to the server, carries room requests and game packets.
## Knows nothing about the rules of the game; for direct connections or Steam only this file would change.

signal rooms_changed
signal entered           ## entered a room (at once for the host, after the welcome for a guest)
signal failed(why: String)
signal packet(from: int, b: StreamPeerBuffer)
signal peer_left(no: int)
signal moving            ## the host left and someone else takes over: save the last state

const VER := 6
const DEFAULT_SERVER := "recwar-relay.onrender.com"
const NOTE := "user://relay_note.txt"
const NO_LAN := "Could not reach that computer.\nIts firewall must allow RecWar on private networks."
const WAKE := 90.0 ## wait at most this long for a sleeping server
const ERRORS := {"quota": "The free server has used up its monthly traffic.\nNew games can be created next month.",
	"rooms": "The server is full, try again later.", "gone": "That game no longer exists.",
	"version": "That game uses a different RecWar version.", "full": "That game is full.",
	"password": "Wrong password.",
	"lan": "That computer already runs its own game.\nJoin it instead of creating one there."}
enum { INPUT = 1, STATE, HELLO, WELCOME, ROSTER, CHAT, ROUND, PING, READY, SYNC, TEAM, LOOK, ORDER, PINGS }

var lan := Lan.new()
var lan_url := ""  ## not empty: we are in a LAN room
var lan_failed := false ## the LAN attempt is over: the menu should reconnect to the server
var _first := {}   ## request to send once connected on the LAN
var ws: WebSocketPeer
var state := "off" ## off, connecting, online
var active := false ## we are in a network game
var host := false
var me := 0
var host_no := 0   ## the player whose PC runs the match; replaced if they leave
var waiting := {}  ## on a new host: players expected to reconnect
var carry := {}    ## state of the match being taken over
var moved := ""    ## text to show in the new scene
var room := {}
var rooms: Array = []
var full := false
var cfg := {}      ## settings of the match (decided by the host)
var want := {}     ## on the host: no -> chosen team, kept between rounds
var roster := {}   ## no -> {nick, type, pattern, c1, c2}
var round_no := 0
var notice := ""   ## text to show after returning to the menu
var ping := 0
var pings := {}    ## no -> ms (on the host)
var sent := 0
var received := 0
var _since := 0.0
var _retry := 0.0
var _todo := {}
var _lag := []     ## tests only: [time to send, data]
var test_delay := 0.0
var test_jitter := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(lan)
	test_delay = float(OS.get_environment("RECWAR_DELAY")) / 1000.0
	test_jitter = float(OS.get_environment("RECWAR_JITTER")) / 1000.0

func server() -> String:
	if lan_url != "":
		return lan_url
	var s: String = (Game.o.server if Game.o.server != "" else DEFAULT_SERVER).strip_edges().trim_suffix("/")
	for p: String in ["https://", "http://"]:
		if s.begins_with(p):
			s = ("wss://" if p == "https://" else "ws://") + s.trim_prefix(p)
	var ip := s.split(":")
	if ip[0].is_valid_ip_address() and ip.size() <= 2: # the address of a computer at home was typed in
		return "ws://%s:%s" % [ip[0], ip[1] if ip.size() == 2 else str(Lan.PORT)]
	return s if s == "" or s.begins_with("ws") and "://" in s else "wss://" + s

# ------------------------------------------------------------------ connection
func connect_server() -> void:
	if state != "off":
		return
	if server() == "":
		failed.emit("Enter a server address first.")
		return
	state = "connecting"
	_since = 0.0
	_open()

func _open() -> void:
	ws = WebSocketPeer.new()
	ws.inbound_buffer_size = 1 << 20
	ws.outbound_buffer_size = 1 << 18
	if ws.connect_to_url(server()) != OK:
		ws = null
		state = "off"
		failed.emit("That server address is not valid.")

func close() -> void:
	if ws:
		ws.close()
	ws = null
	state = "off"
	lan.stop()
	lan_failed = lan_url != ""
	lan_url = ""
	_first = {}
	_reset()

## Connect to a room in the local network (the host connects to the server inside its own game).
func _go_lan(addr: String, port: int, first: Dictionary) -> void:
	lan_url = "ws://%s:%d" % [addr, port]
	_first = first
	connect_server()

func create_lan(name: String, max_players: int, chat: bool, c: Dictionary, pass_ := "") -> void:
	close()
	if not lan.start():
		failed.emit("Could not open a LAN game.\nAnother program may be using ports %d-%d." % [Lan.PORT, Lan.PORT + Lan.PORTS - 1])
		return
	pass_ = safe_text(pass_, 24)
	_todo = {"cfg": c, "pass": pass_}
	_go_lan("127.0.0.1", lan.port, {"t": "create", "name": name, "map": c.map, "mode": c.mode, "max": max_players, "chat": chat, "pass": pass_})

func join_lan(id: String, pass_ := "") -> void:
	var r: Variant = lan.found.get(id)
	if r == null:
		failed.emit(ERRORS.gone)
		return
	close()
	_go_lan(r.addr, r.port, {"t": "join", "id": id, "pass": safe_text(pass_, 24)})

func _reset() -> void:
	active = false
	host = false
	host_no = 0
	waiting = {}
	carry = {}
	moved = ""
	room = {}
	roster = {}
	pings = {}
	ping = 0
	_todo = {}
	_lag.clear()
	Game.remote_map = {}

func _process(dt: float) -> void:
	if ws == null:
		if state == "connecting":
			_since += dt
			_retry -= dt
			if _retry <= 0.0:
				_open()
		return
	ws.poll()
	_since += dt
	var now := Time.get_ticks_msec() / 1000.0
	while _lag.size() > 0 and _lag[0][0] <= now and state == "online" and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send(_lag.pop_front()[1])
	if state == "connecting" and _since > (6.0 if lan_url != "" else WAKE):
		var local := lan_url != ""
		close()
		failed.emit(NO_LAN if local else "Could not reach the server.\nCheck the address and your internet connection.")
		return
	match ws.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if state == "connecting":
				state = "online"
				ws.set_no_delay(true)
				var f := FileAccess.get_file_as_string(NOTE) if FileAccess.file_exists(NOTE) else ""
				say({"t": "hello", "ver": VER} if lan_url != "" else {"t": "hello", "ver": VER, "note": f})
				if not _first.is_empty():
					say(_first)
					_first = {}
			while ws and ws.get_available_packet_count() > 0:
				var p := ws.get_packet()
				received += p.size() + 60
				if ws.was_string_packet():
					_control(p.get_string_from_utf8())
				elif p.size() > 1 and active:
					var b := StreamPeerBuffer.new()
					b.data_array = p
					var from := b.get_u8()
					_game(from, b)
		WebSocketPeer.STATE_CLOSED:
			ws = null
			if state == "connecting" and _since < WAKE and lan_url == "":
				_retry = 2.0 # the server may be waking up
				return
			var was := state
			var playing := active
			var local := lan_url != ""
			close()
			var why := ("The connection to the host was lost." if local else "The connection to the server was lost.") if was == "online" else NO_LAN if local else "Could not reach the server.\nCheck the address and your internet connection."
			if playing:
				_to_menu(why)
			else:
				failed.emit(why)

func say(o: Dictionary) -> void:
	if ws and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(JSON.stringify(o))

## to: player number, 255 is everyone. b: data whose first byte is the packet type.
func send(to: int, b: StreamPeerBuffer) -> void:
	if ws == null or state != "online" or ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var d := PackedByteArray([to])
	d.append_array(b.data_array)
	sent += d.size() + 60
	if test_delay > 0.0:
		var at := Time.get_ticks_msec() / 1000.0 + test_delay + randf() * test_jitter
		if _lag.size() > 0:
			at = maxf(at, _lag[-1][0]) # in order, like TCP
		_lag.append([at, d])
	else:
		ws.send(d)

func busy() -> bool:
	return ws != null and ws.get_current_outbound_buffered_amount() > 24000

static func pack(type: int, v: Variant = null) -> StreamPeerBuffer:
	var b := StreamPeerBuffer.new()
	b.put_u8(type)
	if v != null:
		var d := var_to_bytes(v)
		if d.size() > 1500: # long lists are compressed
			d = var_to_bytes({"z": d.compress(FileAccess.COMPRESSION_DEFLATE)})
		b.put_data(d)
	return b

static func unpack(b: StreamPeerBuffer) -> Dictionary:
	var v: Variant = bytes_to_var(b.data_array.slice(b.get_position())) if b.get_available_bytes() >= 4 else null
	if v is Dictionary and v.get("z") is PackedByteArray:
		var d: PackedByteArray = v.z.decompress_dynamic(200000, FileAccess.COMPRESSION_DEFLATE)
		v = bytes_to_var(d) if d.size() >= 4 else null
	return v if v is Dictionary else {}

# ------------------------------------------------------------------ rooms
func refresh() -> void:
	say({"t": "list"})

func create(name: String, max_players: int, chat: bool, c: Dictionary, pass_ := "") -> void:
	pass_ = safe_text(pass_, 24)
	_todo = {"cfg": c, "pass": pass_}
	say({"t": "create", "name": name, "map": c.map, "mode": c.mode, "max": max_players, "chat": chat, "pass": pass_})

func join(id: String, pass_ := "") -> void:
	say({"t": "join", "id": id, "pass": safe_text(pass_, 24)})

func leave() -> void:
	say({"t": "leave"})
	if lan_url != "":
		close()
	_reset()

func _to_menu(why := "") -> void:
	notice = why
	get_tree().paused = false
	get_tree().change_scene_to_file.call_deferred("res://scenes/menu.tscn")

func _control(s: String) -> void:
	var m: Variant = JSON.parse_string(s)
	if not (m is Dictionary):
		return
	match m.get("t", ""):
		"rooms":
			if lan_url != "":
				return
			rooms = m.rooms
			full = m.get("full", false)
			var f := FileAccess.open(NOTE, FileAccess.WRITE) if m.has("note") else null
			if f:
				f.store_string(str(m.get("note", "")))
			rooms_changed.emit()
		"error":
			if lan_url != "":
				close()
			failed.emit(ERRORS.get(m.get("code", ""), "The server refused the request."))
		"created":
			if _todo.get("pass", "") != "" and not m.room.get("lock", false):
				leave() # an old server does not know passwords; do not open a room without one
				failed.emit("This server does not support passwords yet.\nUpdate server.js on the server.")
				return
			active = true
			host = true
			me = 0
			host_no = 0
			room = m.room
			cfg = _todo.get("cfg", {})
			_attach_map()
			round_no = 1
			want = {}
			roster = {0: my_info()}
			if Game.two_players:
				roster[Netplay.SECOND] = _distinct(my_info(1))
			if lan_url != "" and Lan.my_address() != "":
				moved = "LAN game. If others do not see it, they can type %s as the host address." % (Lan.my_address() + ("" if lan.port == Lan.PORT else ":%d" % lan.port))
			entered.emit()
		"joined":
			active = true
			host = false
			me = int(m.no)
			host_no = int(m.get("host", 0))
			room = m.room
			cfg = {}
			want = {}
			_hello()
		"closed":
			if lan_url != "":
				close()
			_reset()
			_to_menu("Your connection was silent for too long,\nso another player took over the game." if m.get("why", "") == "silent" else "The host has closed the game.")
		"host":
			if active:
				_new_host(int(m.no))
		"left":
			roster.erase(int(m.no))
			roster.erase(int(m.no) + Netplay.SECOND)
			want.erase(int(m.no) + Netplay.SECOND)
			pings.erase(int(m.no))
			want.erase(int(m.no))
			send(255, pack(ROSTER, {"roster": roster}))
			peer_left.emit(int(m.no))

func _hello() -> void:
	var d := my_info()
	if Game.two_players:
		d.second = my_info(1)
	send(host_no, pack(HELLO, d))

## The host left or lost the connection. The new host continues the match from the last known state,
## the others reconnect to it (HELLO -> WELCOME -> READY -> SYNC).
func _new_host(no: int) -> void:
	var old := host_no
	host_no = no
	if cfg.is_empty(): # not welcomed yet
		_hello()
		return
	moving.emit()
	var gone: String = roster[old].nick if roster.has(old) else "The host"
	for id: int in [old, old + Netplay.SECOND]:
		roster.erase(id)
		if carry.has("v"):
			if id == old and carry.v.has(id):
				carry.gap = carry.v[id].team # team of the bot that takes the free place
			carry.v.erase(id)
	var next: String = roster[no].nick if roster.has(no) else "Another player"
	moved = "%s left the game. %s the host now." % [gone, "You are" if no == me else next + " is"]
	want = {}
	pings = {}
	ping = 0
	if no != me:
		_hello()
		return
	host = true
	round_no = round_no % 250 + 1
	waiting = {}
	for k: int in roster:
		if k < Netplay.SECOND and k != me:
			waiting[k] = true
	if carry.get("playing", true) == false: # the round was over: go on to the next one
		carry = {}
		cfg.map = Netplay.next_map(cfg)
		say({"t": "update", "map": cfg.map})
	_attach_map()
	get_tree().change_scene_to_file.call_deferred("res://scenes/match.tscn")

func my_info(i := 0) -> Dictionary:
	var p: Array = Game.players[i]
	return {"nick": p[0], "type": p[1], "pattern": p[2], "c1": p[3], "c2": p[4]}

## Player data from the other side is never used as it is.
static func safe_info(d: Dictionary) -> Dictionary:
	var col := func(k: String) -> Array:
		var c: Variant = d.get(k)
		var out := [0, 255, 255]
		if c is Array and c.size() == 3:
			for i in 3:
				out[i] = clampi(int(c[i]) if c[i] is int or c[i] is float else 0, 0, [1535, 255, 511][i])
		return out
	var num := func(k: String, m: int) -> int:
		var v: Variant = d.get(k)
		return clampi(v, 0, m) if v is int else 0
	var n := safe_text(str(d.get("nick", "")), 24)
	return {"bot": d.get("bot") == true, "nick": n if n != "" else "Player", "type": num.call("type", 2), "pattern": num.call("pattern", 7), "c1": col.call("c1"), "c2": col.call("c2")}

static func safe_text(s: String, n: int) -> String:
	var out := ""
	for ch in s.left(n * 2):
		var u := ch.unicode_at(0)
		if u >= 32 and u != 127 and not (u >= 0x200b and u <= 0x200f) and not (u >= 0x202a and u <= 0x202e) and not (u >= 0x2066 and u <= 0x2069):
			out += ch
	return out.strip_edges().left(n)

func _game(from: int, b: StreamPeerBuffer) -> void:
	var type := b.get_u8()
	match type:
		HELLO:
			if host and from != me and from < Netplay.SECOND and (not roster.has(from) or waiting.has(from)):
				var d := unpack(b)
				if not roster.has(from):
					roster[from] = _distinct(safe_info(d))
					if d.get("second") is Dictionary:
						roster[from + Netplay.SECOND] = _distinct(safe_info(d.second))
				send(from, pack(WELCOME, {"cfg": cfg, "round": round_no, "roster": roster, "go_on": not carry.is_empty()}))
				send(255, pack(ROSTER, {"roster": roster}))
		WELCOME, ROUND:
			if from == host_no and not host:
				var d := unpack(b)
				if d.get("go_on") != true:
					carry = {}
				if not (d.get("cfg") is Dictionary) or not (d.get("roster") is Dictionary) or not d.cfg.get("mode") is int or not _take_map(d.cfg):
					leave()
					_to_menu("The host sent something this version does not understand.")
					return
				cfg = d.cfg
				round_no = int(d.round)
				_take_roster(d.roster)
				entered.emit()
				get_tree().change_scene_to_file.call_deferred("res://scenes/match.tscn")
		ROSTER:
			if from == host_no and not host:
				var d := unpack(b)
				if d.get("roster") is Dictionary:
					_take_roster(d.roster)
		PING:
			if host:
				pings[from] = b.get_u16()
				send(from, b_copy(b))
			else:
				b.get_u16()
				ping = clampi(Time.get_ticks_msec() - b.get_u32(), 0, 9999)
		PINGS: # the host announces everyone's ping
			if from == host_no and not host:
				var d := unpack(b)
				pings = {}
				for k: Variant in d:
					if k is int and d[k] is int:
						pings[k] = clampi(d[k], 0, 9999)
		_:
			packet.emit(from, b)
	if type == ROSTER and not host:
		b.seek(1)
		packet.emit(from, b)

## If the name is taken or the colour is too similar, the newcomer gets a number and a free team colour.
func _distinct(d: Dictionary) -> Dictionary:
	var people: Array = roster.values().filter(func(q: Dictionary) -> bool: return not q.get("bot", false))
	var names := people.map(func(q: Dictionary) -> String: return q.nick)
	var nick: String = d.nick
	var n := 2
	while d.nick in names:
		d.nick = "%s (%d)" % [nick.left(20), n]
		n += 1
	var near := func(a: Array) -> bool:
		var c := Game.color(a)
		for q: Dictionary in people:
			var o := Game.color(q.c1)
			if absf(c.r - o.r) + absf(c.g - o.g) + absf(c.b - o.b) < 0.5:
				return true
		return false
	if cfg.mode == 0 and near.call(d.c1): # in team modes the colour picks the team
		for t: Array in Game.TEAMS:
			if not near.call(t[1]):
				d.c1 = (t[1] as Array).duplicate()
				break
	return d

func b_copy(b: StreamPeerBuffer) -> StreamPeerBuffer:
	var c := StreamPeerBuffer.new()
	c.data_array = b.data_array.slice(1)
	return c

## A map that does not come with the game is compressed and sent to the others.
const MAP_MAX := 11000

static func too_big(n: String) -> bool:
	if not Game.custom.has(n):
		return false
	var top := 0
	var text := Game.map_text(n)
	var rows := text.replace("\r", "").split("\n", false)
	if rows.size() > 125 or rows[0].split(" ", false).size() > 125:
		return true # positions fit in a packet up to this size
	for v in text.replace("\r", "").replace("\n", " ").split(" ", false):
		top = maxi(top, int(v))
	return top >= Game.own_textures() * 4 or packed_map(n).size() > MAP_MAX # the others do not have added textures

static func packed_map(n: String) -> PackedByteArray:
	return Game.map_text(n).replace("\r", "").to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)

func _attach_map() -> void:
	cfg.erase("map_data")
	if Game.remote_map.get("name", cfg.map) != cfg.map:
		Game._bases.erase(Game.remote_map.name)
		Game.remote_map = {}
	if Game.custom.has(cfg.map) or not Game.remote_map.is_empty(): # the old host's map in a match that was taken over
		cfg.map_data = packed_map(cfg.map)

func _take_map(c: Dictionary) -> bool:
	Game.remote_map = {}
	var n: Variant = c.get("map")
	if not n is String:
		return false
	if not c.has("map_data"):
		return n.is_valid_filename() and Game.builtin_map(n) != ""
	if not c.map_data is PackedByteArray or c.map_data.size() > MAP_MAX:
		return false
	var text: String = c.map_data.decompress_dynamic(100000, FileAccess.COMPRESSION_DEFLATE).get_string_from_utf8()
	if Game.map_error(text) != "":
		return false
	Game._bases.erase(n)
	Game.remote_map = {"name": n, "text": text}
	return true

func _take_roster(r: Dictionary) -> void:
	roster = {}
	for k: Variant in r:
		if k is int and r[k] is Dictionary and k >= 0 and k < 32:
			roster[k] = safe_info(r[k])

func send_ping() -> void:
	var b := pack(PING)
	b.put_u16(ping)
	b.put_u32(Time.get_ticks_msec())
	send(host_no, b)

## Host: new map or new round.
func new_round(map: String) -> void:
	carry = {}
	cfg.map = map
	_attach_map()
	round_no = round_no % 250 + 1
	say({"t": "update", "map": map})
	send(255, pack(ROUND, {"cfg": cfg, "round": round_no, "roster": roster}))
