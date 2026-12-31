class_name Lan
extends Node
## Local network. The host's game runs a small relay server with a single room (speaks the same protocol as relay/server.js).
## Rooms are found by UDP broadcast: the searcher asks, the host answers. Needs no server and no internet.

signal found_changed

const PORT := 47800
const PORTS := 4       ## so several rooms can be open on the same computer
const ASK := "RECWAR?"
const MAX_CLIENTS := 8

var searching := false
var found := {}        ## room id -> {id, name, map, mode, players, max, chat, ver, lock, addr, port, seen}
var port := 0          ## 0: no room is open
var room := {}
var _pass := ""
var _tcp := TCPServer.new()
var _udp := PacketPeerUDP.new()
var _ask := PacketPeerUDP.new()
var _next := 0.0
var _clients: Array[Dictionary] = [] ## {ws, no, ver, at, open, wrong, budget, local}
var _refill := 0.0
var _closing: Array = [] ## [ws, time to drop it]: lets the goodbye message get out

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -10
	process_physics_priority = -10

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0

func _process(_dt: float) -> void:
	_poll()
	_search()
	for q: Array in _closing.duplicate():
		q[0].poll()
		if q[1] < _now():
			q[0].close()
			_closing.erase(q)

func _physics_process(_dt: float) -> void:
	if port: # forward messages without waiting for a frame
		_poll()

## Address of this computer in the home network.
static func my_address() -> String:
	var best := ""
	for a in addresses():
		if best == "" or a.begins_with("192.168.") and not best.begins_with("192.168."):
			best = a
	return best

static func addresses() -> Array[String]:
	var out: Array[String] = []
	for a in IP.get_local_addresses():
		var p := a.split(".")
		if p.size() == 4 and (p[0] == "10" or p[0] == "192" and p[1] == "168" or p[0] == "172" and int(p[1]) >= 16 and int(p[1]) < 32):
			out.append(a)
	return out

# ------------------------------------------------------------------ search
func search(on: bool) -> void:
	if on == searching:
		return
	searching = on
	_next = 0.0
	found = {}
	_ask.close()
	if on and _ask.bind(0, "0.0.0.0") == OK:
		_ask.set_broadcast_enabled(true)

func _search() -> void:
	if not searching or not _ask.is_bound():
		return
	var before := found.size()
	if _next <= _now():
		_next = _now() + 2.0
		var to := {"127.0.0.1": true, "255.255.255.255": true}
		for a in addresses():
			to[a.rsplit(".", true, 1)[0] + ".255"] = true
		for a: String in to:
			for i in PORTS:
				_ask.set_dest_address(a, PORT + i)
				_ask.put_packet(ASK.to_utf8_buffer())
		for id: String in found.keys():
			if found[id].seen < _now() - 7.0:
				found.erase(id)
	var news := found.size() != before
	for k in 64:
		if _ask.get_available_packet_count() == 0:
			break
		var b := _ask.get_packet()
		var ip := _ask.get_packet_ip()
		var from := _ask.get_packet_port()
		if b.size() > 1000 or from < PORT or from >= PORT + PORTS:
			continue
		var m: Variant = JSON.parse_string(b.get_string_from_utf8())
		if not (m is Dictionary) or not (m.get("recwar") is String):
			continue
		var id := Net.safe_text(m.recwar, 16)
		if id == "" or not found.has(id) and found.size() >= 20:
			continue
		var num := func(n: String, lo: int, hi: int) -> int:
			var v: Variant = m.get(n)
			return clampi(int(v), lo, hi) if v is float else lo
		var r := {"id": id, "name": Net.safe_text(str(m.get("name", "")), 28), "map": Net.safe_text(str(m.get("map", "")), 40),
			"mode": num.call("mode", 0, 2), "players": num.call("players", 1, 4), "max": num.call("max", 2, 4), "chat": m.get("chat") == true,
			"ver": num.call("ver", 0, 1000000), "lock": m.get("lock") == true, "addr": ip, "port": from, "seen": _now()}
		if found.has(id) and found[id].addr == "127.0.0.1":
			r.addr = "127.0.0.1" # same computer
		news = news or not found.has(id) or found[id].players != r.players or found[id].map != r.map
		found[id] = r
	if news:
		found_changed.emit()

# ------------------------------------------------------------------ the host's server
func start() -> bool:
	stop()
	for i in PORTS:
		if _tcp.listen(PORT + i) == OK:
			if _udp.bind(PORT + i, "0.0.0.0") == OK:
				port = PORT + i
				return true
			_tcp.stop()
	return false

func stop() -> void:
	for c in _clients:
		if c.no > 0:
			_tell(c, {"t": "closed"})
		_closing.append([c.ws, _now() + 0.5])
	_clients.clear()
	room = {}
	port = 0
	_tcp.stop()
	_udp.close()

func _info() -> Dictionary:
	var d := room.duplicate()
	d.players = _clients.filter(func(c: Dictionary) -> bool: return c.no >= 0).size()
	d.lock = _pass != ""
	return d

func _tell(c: Dictionary, o: Dictionary) -> void:
	if c.ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		c.ws.send_text(JSON.stringify(o))

func _of(no: int) -> Dictionary:
	for c in _clients:
		if c.no == no:
			return c
	return {}

func _poll() -> void:
	if port == 0:
		return
	while _udp.get_available_packet_count() > 0:
		var q := _udp.get_packet()
		if q.get_string_from_ascii() == ASK and not room.is_empty():
			var d := _info()
			d.recwar = d.id
			_udp.set_dest_address(_udp.get_packet_ip(), _udp.get_packet_port())
			_udp.put_packet(JSON.stringify(d).to_utf8_buffer())
	while _tcp.is_connection_available():
		var s := _tcp.take_connection()
		if _clients.size() >= MAX_CLIENTS:
			s.disconnect_from_host()
			continue
		s.set_no_delay(true)
		var w := WebSocketPeer.new()
		w.inbound_buffer_size = 1 << 18
		w.outbound_buffer_size = 1 << 20
		w.max_queued_packets = 4096
		if w.accept_stream(s) == OK:
			_clients.append({"ws": w, "no": -1, "ver": 0, "at": _now(), "wrong": 0, "budget": 600.0, "local": s.get_connected_host().trim_prefix("::ffff:") == "127.0.0.1"})
	if _refill < _now():
		_refill = _now() + 1.0
		for c in _clients:
			c.budget = minf(900.0, c.budget + 300.0)
	for c: Dictionary in _clients.duplicate():
		var w: WebSocketPeer = c.ws
		w.poll()
		while port and w.get_ready_state() == WebSocketPeer.STATE_OPEN and w.get_available_packet_count() > 0:
			var p := w.get_packet()
			c.at = _now()
			c.budget -= 1.0
			if w.was_string_packet():
				_control(c, p.get_string_from_utf8())
			elif c.no >= 0 and p.size() > 1:
				var to := p[0]
				p[0] = c.no
				for o in _clients: # players only talk to the host
					if o != c and o.no >= 0 and (o.no == 0 if c.no != 0 else to == 255 or to == o.no) and o.ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
						o.ws.send(p)
		if port == 0:
			return
		# drop connections that closed, never shook hands, went silent or send too many messages
		var quiet: float = _now() - c.at
		if w.get_ready_state() == WebSocketPeer.STATE_CLOSED or c.no != 0 and (quiet > (20.0 if c.no > 0 else 30.0) or c.budget < 0.0) \
				or w.get_ready_state() == WebSocketPeer.STATE_CONNECTING and quiet > 5.0:
			_leave(c)
			_clients.erase(c)
			w.close()

func _leave(c: Dictionary) -> void:
	var no: int = c.no
	c.no = -1
	if no > 0 and not _of(0).is_empty():
		_tell(_of(0), {"t": "left", "no": no})

func _control(c: Dictionary, s: String) -> void:
	var m: Variant = JSON.parse_string(s) if s.length() < 4000 else null
	if not (m is Dictionary):
		return
	match m.get("t", ""):
		"hello":
			c.ver = int(m.ver) if m.get("ver") is float else 0
			_tell(c, {"t": "rooms", "rooms": [] if room.is_empty() else [_info()]})
		"list":
			_tell(c, {"t": "rooms", "rooms": [] if room.is_empty() else [_info()]})
		"create":
			if not c.local or not room.is_empty():
				_tell(c, {"t": "error", "code": "lan"})
				return
			room = {"id": "%08x" % randi(), "name": Net.safe_text(str(m.get("name", "")), 28), "map": str(m.get("map", "")).left(40),
				"mode": int(m.get("mode", 0)), "max": clampi(int(m.get("max", 2)), 2, 4), "chat": m.get("chat") != false, "ver": c.ver}
			if room.name == "":
				room.name = "RecWar"
			_pass = str(m.get("pass", ""))
			c.no = 0
			_tell(c, {"t": "created", "room": _info()})
		"join":
			var code := ""
			if room.is_empty() or m.get("id") != room.id:
				code = "gone"
			elif c.ver != room.ver:
				code = "version"
			elif _info().players >= room.max:
				code = "full"
			elif _pass != "" and str(m.get("pass", "")) != _pass:
				code = "password"
				c.wrong += 1
				if c.wrong > 10:
					c.budget = -1e9
			if c.no >= 0:
				return
			if code != "":
				_tell(c, {"t": "error", "code": code})
				return
			var no := 1
			while not _of(no).is_empty():
				no += 1
			c.no = no
			_tell(c, {"t": "joined", "no": no, "host": 0, "room": _info()})
		"update":
			if c.no == 0:
				room.map = str(m.get("map", "")).left(40)
		"leave":
			_leave(c)
