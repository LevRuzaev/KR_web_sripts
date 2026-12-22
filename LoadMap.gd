extends Control

var WS_URL
const CONNECTING_TEXT = "Подключение..."
const LOADING_SPINNER_SPEED = 400
const BACKGROUND_LOADING = false
const FONT_PATH = "res://fonts/Font.tres"

onready var loading_text = $MarginContainer/VBoxContainer/loading_text
onready var loading_spinner = $loading_anchor/loading_spinner

func _ready():
	WS_URL = Multiplayer.get_server_url()
	_apply_font_to_ui()
	loading_text.text = CONNECTING_TEXT
	Multiplayer.connect("loading_map", self, "on_multiplayer_loading_map")
	Multiplayer.connect_ws(WS_URL)

func _apply_font_to_ui():
	var font = load(FONT_PATH)
	if font == null or font.font_data == null:
		return
	_apply_font(self, font)

func _apply_font(node: Node, font: DynamicFont):
	if node is Control:
		node.add_font_override("font", font)
	for c in node.get_children():
		_apply_font(c, font)

func on_multiplayer_loading_map(map_name):
	loading_text.text = "Загрузка..."
	if BACKGROUND_LOADING:
		BackgroundLoader.load_scene(Multiplayer.maps[map_name][1])
	else:
		yield(get_tree(), "idle_frame")
		get_tree().change_scene_to(load(Multiplayer.maps[map_name][1]))

func _process(delta):
	loading_spinner.rotation_degrees += delta * LOADING_SPINNER_SPEED

func _on_connection_timeout_timeout():
	if loading_text.text == CONNECTING_TEXT:
		Multiplayer.connection_failed()
