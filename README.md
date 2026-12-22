# Кратко про все взаимодействия
В репозитории содержаться скрипты, в которых есть взаимодействия игрока и сервера.

Ниже - краткое описание методов взаимодействия из приложенных скриптов:

### 1. multiplayer.txt (Центральный сетевой менеджер)
Отвечает за низкоуровневую работу с WebSocket, сериализацию в JSON и маршрутизацию событий.

**Инициация и опрос соединения:**
```
func _process(_delta):
    socket.poll() # Постоянный опрос сокета для получения входящих пакетов

func connect_ws(url: String = ""):
    if url == "": url = get_server_url()
    # Инициализация нового сокета
    socket.connect("data_received", self, "_on_data")
    socket.connect("connection_established", self, "_connected_ok")
    socket.connect_to_url(url)
```

**Отправка данных (Сериализация в JSON):**
```
func send(obj: Dictionary):
    if not connected: return
    obj["from"] = my_id # Добавляется ID отправителя
    # Преобразование словаря в JSON-строку и затем в UTF-8 байты
    socket.get_peer(1).put_packet(JSON.print(obj).to_utf8())

func send_position(pos, rot):
    if connected:
        send({"t": "move", "p": _tv(pos), "r": _tv(rot)}) # _tv преобразует Vector3 в массив [x,y,z]
```

**Прием и парсинг данных (Диспетчеризация):**
```
func _on_data():
    while socket.get_peer(1).get_available_packet_count() > 0:
        var raw = socket.get_peer(1).get_packet().get_string_from_utf8()
        var parsed = JSON.parse(raw)
        if parsed.error != OK: continue
        var d = parsed.result
        
        match d["t"]: # Маршрутизация по типу пакета ("t")
            "welcome":
                my_id = int(d["id"])
                connected = true
                emit_signal("loading_map", current_map)
            "move":
                if is_map_loaded and player_info.has(int(d["from"])):
                    var p = player_info[int(d["from"])]["instance"]
                    p.transform.origin = _rv(d["p"]) # _rv преобразует массив обратно в Vector3
                    p.rotation = _rv(d["r"])
            "hit":
                if is_map_loaded and int(d.get("to", my_id)) == my_id:
                    emit_signal("hit", float(d["d"]), _rt(d["bt"]), int(d["from"]))
```

### 2. Player.txt (Локальный игрок)
Генерирует сетевые события на основе действий пользователя и реагирует на входящие сетевые сигналы.

**Регистрация и подписка на входящие события:**
```
func _ready():
    # Инициализация оружия и здоровья
    Multiplayer.connect("hit", self, "_on_Multiplayer_hit") # Подписка на получение урона из сети
    Multiplayer.register_local_player(self)
```

**Отправка действий в сеть:**
```
func _physics_process(delta):
    # Обработка движения
    if (is_on_floor() or ray_cast_jump.is_colliding()) and not IngameUI.paused:
        if Input.is_action_just_pressed("movement_jump"):
            vel.y = JUMP_POWER
            Multiplayer.jump() # Отправка факта прыжка на сервер

func reload():
    reloading = true
    reload_cooldown.start()
    Multiplayer.reload() # Отправка факта перезарядки
    guns[current_weapon][0].get_node("reload").play()

func die(bullet_global_transform, id):
    if not Multiplayer.dead:
        Multiplayer.die(global_transform.origin, rotation, bullet_global_transform, id)
        # Локальная логика смерти
        Multiplayer.player_respawn(id) # Запрос на возрождение
```

**Обработка входящего урона:**
```
func _on_Multiplayer_hit(damage, bullet_global_trans, id):
    if health <= 0: return
    health -= damage
    if health <= 0:
        die(bullet_global_trans, id)
    emit_signal("health_changed", health)
    if health > 0:
        emit_signal("hit", bullet_global_trans)
```

### 3. map_class.txt (Управление картой и другими игроками)
Синхронизирует состояние мира и визуализирует других игроков.

**Инициализация и уведомление сервера:**
```
func _ready():
    # Получение ссылок на узлы
    Multiplayer.connect("player_died", self, "_player_died")
    Multiplayer.connect("cam_to_map", self, "_cam_to_map")
    Multiplayer.map_loaded() # Сообщает серверу, что клиент загрузил карту и готов к появлению
```

**Постоянная синхронизация позиции:**
```
func _process(delta):
    refresh_queue()
    if not Multiplayer.dead:
        # Отправка своих координат каждый тик
        Multiplayer.send_position(player.transform.origin, player.rotation)
    else:
        Multiplayer.send_position(Vector3(0,-10,0), Vector3(0,0,0))
```

**Реакция на смерть другого игрока (визуализация):**
```
func _player_died(id, pos, rot, bullet_global_transform):
    var player_info = Multiplayer.player_info
    player_info[id]["instance"].hide() # Скрываем модель игрока до возрождения
    
    # Визуальный эффект (разбитая бутылка) на основе сетевых координат
    if Global.customizations["bottles"].has(player_info[id]["info"]["customizations"]["bottles"]):
        var broken_player_inst = Global.customizations["bottles"][player_info[id]["info"]["customizations"]["bottles"]][3].instance()
        add_child(broken_player_inst)
        broken_player_inst.setup(pos, rot, bullet_global_transform)
```

### 4. LoadMap.txt (Сцена загрузки)
Точка входа в сетевую сессию.

**Инициация подключения:**
```
func _ready():
    WS_URL = Multiplayer.get_server_url() # Получение адреса из настроек или браузера
    Multiplayer.connect("loading_map", self, "on_multiplayer_loading_map")
    Multiplayer.connect_ws(WS_URL) # Старт процесса подключения
```

**Реакция на команду сервера о загрузке конкретной карты:**
```
func on_multiplayer_loading_map(map_name):
    loading_text.text = "Загрузка..."
    # Загрузка сцены, путь к которой пришел от сервера в пакете "welcome"
    get_tree().change_scene_to(load(Multiplayer.maps[map_name][1]))
```

### 5. IngameUI.txt (Интерфейс)
Отображает статистику и имена для пользователя.

**Подписка на обновление статистики:**
```
func _ready():
    # Инициализация UI
    Multiplayer.connect("stats_changed", self, "update_player_stats")
```

**Генерация списка игроков на основе сетевых данных:**
```
func show_pause_menu():
    # Очистка старого списка
    # Добавление локального игрока
    var own_item = PLAYER_ITEM.instance()
    own_item.player_name = "Вы"
    own_item.kills = Multiplayer.kills
    own_item.deaths = Multiplayer.deaths
    list_item_container.add_child(own_item)
    
    # Добавление остальных игроков из сетевого словаря player_info
    for i in Multiplayer.player_info.keys():
        var item = PLAYER_ITEM.instance()
        item.id = i
        item.player_name = Multiplayer.player_info[i]["info"]["name"]
        item.kills = Multiplayer.player_info[i]["stats"][0]
        item.deaths = Multiplayer.player_info[i]["stats"][1]
        list_item_container.add_child(item)
        item.update_display()
```

**Выход из игры:**
```
func _on_Disconnect_pressed():
    Multiplayer.stop_multiplayer() # Корректный разрыв WebSocket-соединения и очистка состояния
    get_tree().change_scene("res://Menu.tscn")
```

GDscript не транслируется в JavaScript. Я экспортировал игру в HTML5, а там движок Godot компилируется в WebAssembly. 
Все ресурсы проекта, включая скрипты, упаковываются в бинарный архив index.pck. 
В runtime браузер загружает WebAssembly-движок, который внутри себя читает .pck, интерпретирует код и выполняет его. 
