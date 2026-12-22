extends Node

signal hit
signal loading_map
signal other_loaded
signal bottle_set_pos
signal bottle_hit
signal player_died
signal cam_to_map
signal stats_changed

var other_player_scene
var connected = false
var dead = false
var is_bottle_master = false
var is_map_loaded = false
var current_map
var spectator_camera
var new_player_queue = []
var player_info = {}
var maps = {
	"default": ["Default Map", "res://scenes/maps/Map.tscn"],
	"city": ["City Map", "res://scenes/maps/Map2.tscn"],
}
var kills = 0
var deaths = 0
var current_player: KinematicBody

var socket = WebSocketClient.new()
var my_id = 0

func _ready():
	other_player_scene = preload("res://scenes/OtherPlayer.tscn")

func _process(_delta):
	socket.poll()

func _tv(v: Vector3) -> Array: return [v.x, v.y, v.z]
func _rv(a) -> Vector3: return Vector3(a[0], a[1], a[2])
func _tt(t: Transform) -> Array:
	return [_tv(t.origin), _tv(t.basis.x), _tv(t.basis.y), _tv(t.basis.z)]
func _rt(a) -> Transform:
	var t = Transform()
	t.origin = _rv(a[0]); t.basis.x = _rv(a[1]); t.basis.y = _rv(a[2]); t.basis.z = _rv(a[3])
	return t

func send(obj: Dictionary):
	if not connected: return
	obj["from"] = my_id
	socket.get_peer(1).put_packet(JSON.print(obj).to_utf8())

func get_server_url() -> String:
	var host = ""
	var cfg = ""
	if Global.settings != null and Global.settings.has("server_ip"):
		cfg = String(Global.settings["server_ip"]).strip_edges()
	# Если игрок ввёл внешний адрес - используем его, иначе берём хост из браузера
	if cfg != "" and cfg != "localhost":
		host = cfg
	elif OS.has_feature("JavaScript"):
		host = String(JavaScript.eval("window.location.hostname"))
	if host == "":
		host = "localhost"
	var port = 3001
	if Global.settings != null and Global.settings.has("server_port"):
		port = int(Global.settings["server_port"])
	return "ws://" + host + ":" + str(port)

func connect_ws(url: String = ""):
	if url == "":
		url = get_server_url()
	if socket != null:
		socket.disconnect_from_host()
		socket.poll()
	socket = WebSocketClient.new()
	socket.connect("data_received", self, "_on_data")
	socket.connect("connection_established", self, "_connected_ok")
	socket.connect("connection_error", self, "_connected_fail")
	socket.connect("connection_closed", self, "_server_disconnected")
	socket.connect_to_url(url)

func _connected_ok(_protocol = ""):
	print("WS connected, protocol: " + str(_protocol))
	var hello = {
		"t": "hello",
		"info": {
			"name": Global.settings["username"],
			"customizations": Global.user_customization
		}
	}
	socket.get_peer(1).put_packet(JSON.print(hello).to_utf8())

func _connected_fail():
	connection_failed()

func _server_disconnected(_was_clean_close = true):
	stop_multiplayer()
	if get_tree().current_scene and get_tree().current_scene.name != "Menu":
		get_tree().change_scene("res://scenes/ServerDisconnected.tscn")

func connection_failed():
	connected = false
	get_tree().change_scene("res://scenes/ConnectionFailed.tscn")

func stop_multiplayer():
	connected = false
	is_map_loaded = false
	kills = 0
	deaths = 0
	my_id = 0
	if socket != null:
		socket.disconnect_from_host()
		socket.poll()
	player_info = {}
	new_player_queue = []

func _on_data():
	while socket.get_peer(1).get_available_packet_count() > 0:
		var raw = socket.get_peer(1).get_packet().get_string_from_utf8()
		var parsed = JSON.parse(raw)
		if parsed.error != OK:
			continue
		var d = parsed.result
		if not (d is Dictionary) or not d.has("t"):
			continue
		match d["t"]:
			"welcome":
				my_id = int(d["id"])
				is_bottle_master = (my_id == 1)
				current_map = d.get("map", "default")
				connected = true
				emit_signal("loading_map", current_map)
			"register":
				_register(int(d["from"]), d["info"], d["stats"])
			"stats":
				print("RECEIVED STATS: ", d["stats"])
				_apply_stats(d["stats"])
			"move":
				if is_map_loaded:
					var id = int(d["from"])
					if player_info.has(id):
						var p = player_info[id]["instance"]
						p.transform.origin = _rv(d["p"])
						p.rotation = _rv(d["r"])
			"shoot":
				if is_map_loaded:
					var id = int(d["from"])
					if player_info.has(id):
						player_info[id]["instance"].shoot(_rv(d["hp"]))
			"hit":
				if is_map_loaded and int(d.get("to", my_id)) == my_id:
					emit_signal("hit", float(d["d"]), _rt(d["bt"]), int(d["from"]))
			"player_dead":
				var id = int(d["from"])
				if is_map_loaded and player_info.has(id):
					player_info[id]["instance"].hide()
				emit_signal("player_died", id, _rv(d["p"]), _rv(d["r"]), _rt(d["bt"]))
			"respawn":
				var rid = int(d["from"])
				if is_map_loaded and player_info.has(rid):
					player_info[rid]["instance"].show()
			"change_weapon":
				if is_map_loaded:
					var cid = int(d["from"])
					if player_info.has(cid):
						player_info[cid]["instance"].change_weapon(d["w"])
			"map_loaded":
				emit_signal("other_loaded", int(d["from"]))
			"bottle_set":
				if is_map_loaded:
					emit_signal("bottle_set_pos", int(d["id"]), _rv(d["p"]), _rv(d["r"]))
			"bottle_hit":
				if is_map_loaded:
					emit_signal("bottle_hit", d["id"], float(d["d"]), _rt(d["bt"]))
			"player_left":
				var lid = int(d["id"])
				if player_info.has(lid):
					player_info[lid]["instance"].queue_free()
					player_info.erase(lid)

func _apply_stats(stats_map):
	print("Applying stats: ", stats_map)
	for key in stats_map.keys():
		var id = int(key)
		var arr = stats_map[key]
		print("  id=", id, " arr=", arr)
		if id == my_id:
			kills = int(arr[0])
			deaths = int(arr[1])
			print("  -> Local: kills=", kills, " deaths=", deaths)
		elif player_info.has(id):
			player_info[id]["stats"] = [int(arr[0]), int(arr[1])]
			print("  -> Player ", id, ": ", player_info[id]["stats"])
	emit_signal("stats_changed")

func _register(id, info, stats):
	var inst = other_player_scene.instance()
	inst.name = str(id)
	inst.id = id
	if info.has("customizations"):
		inst.customize(info["customizations"])
	player_info[id] = {"info": info, "instance": inst, "stats": [int(stats[0]), int(stats[1])]}
	new_player_queue.append(inst)

func register_local_player(player: KinematicBody):
	current_player = player

func send_position(pos, rot):
	if connected:
		send({"t": "move", "p": _tv(pos), "r": _tv(rot)})

func shoot(hit_pos: Vector3):
	if connected:
		send({"t": "shoot", "hp": _tv(hit_pos)})

func jump():
	pass

func reload():
	pass

func die(pos: Vector3, rot: Vector3, bullet_global_transform: Transform, id):
	if not dead:
		dead = true
		if connected:
			send({"t": "player_dead", "p": _tv(pos), "r": _tv(rot), "bt": _tt(bullet_global_transform), "k": id})
			if player_info.has(id):
				var other = player_info[id]["instance"]
				var camera = Camera.new()
				other.hide()
				other.add_child(camera)
				camera.name = "spectator"
				camera.rotation_degrees.y = 180
				camera.global_transform.origin.y += 1
				camera.far = 1000
				camera.make_current()
				spectator_camera = camera
			else:
				emit_signal("cam_to_map")
		else:
			emit_signal("cam_to_map")

func suicide(pos: Vector3, rot: Vector3, bullet_global_transform: Transform, id):
	dead = true
	if connected:
		send({"t": "player_dead", "p": _tv(pos), "r": _tv(rot), "bt": _tt(bullet_global_transform), "k": id})

func player_respawn(id):
	if connected:
		send({"t": "respawn"})
	dead = false
	if spectator_camera != null and is_instance_valid(spectator_camera):
		spectator_camera.queue_free()
	if player_info.has(id):
		player_info[id]["instance"].show()

func change_weapon(weapon):
	if connected:
		send({"t": "change_weapon", "w": weapon})

func map_loaded():
	is_map_loaded = true
	if connected:
		send({"t": "map_loaded"})

func send_bottle_pos(target_id, bottle_id, position, rot):
	if connected:
		send({"t": "bottle_set", "to": target_id, "id": bottle_id, "p": _tv(position), "r": _tv(rot)})

func bottle_hit(name, damage, bullet_global_trans):
	if connected:
		send({"t": "bottle_hit", "id": name, "d": damage, "bt": _tt(bullet_global_trans)})

func hit_other_player(id, damage, bullet_global_trans):
	if connected:
		send({"t": "hit", "to": id, "d": damage, "bt": _tt(bullet_global_trans)})

func get_username_from_id(id):
	if player_info.has(id):
		return player_info[id]["info"]["name"]
	elif id == -1:
		return "???"
	return "себя"

func player_added(_id):
	pass
