extends Node3D

const PLAYER_SPEED := 5.0
const JUMP_VELOCITY := 5.0
const GRAVITY := 12.0
const SETTINGS_PATH := "user://settings.cfg"
const PROGRESS_PATH := "user://progress.cfg"

var quality := 2
var shadows := true
var ssao := true
var glow := true
var shadow_distance := 50.0
var total_kills := 0
var total_shots := 0

var player: CharacterBody3D
var camera: Camera3D
var env_node: WorldEnvironment
var sun_node: DirectionalLight3D
var hud_label: Label
var pause_panel: CanvasLayer
var dummies: Array = []
var ketchup_material: StandardMaterial3D
var shoot_held := false
var jump_pressed := false

var joy_center := Vector2(180, 900)
var joy_radius := 120.0
var joy_touch_id := -1
var joy_value := Vector2.ZERO

var audio_pool: Array[AudioStreamPlayer3D] = []
var sound_cache := {}

class WeaponData:
    var name := "Pistol"
    var damage := 25.0
    var fire_rate := 0.3
    var spread_degrees := 1.0
    var range := 100.0
    var automatic := false
    var impulse := 8.0
    var pellets := 1
    var color := Color(1, 1, 1)
    var max_ammo := 12
    var reload_time := 1.5
    var sound_key := "pistol"

var weapons: Array[WeaponData] = []
var current_index := 0
var cooldown := 0.0
var trigger_held := false
var reloading := false
var reload_timer := 0.0
var ammo: Array[int] = []

func _ready():
    _load_settings()
    _load_progress()
    _build_audio_pool()
    _setup_environment()
    _setup_floor_and_walls()
    _setup_player()
    _setup_ketchup_system()
    _setup_weapons()
    _setup_ui()
    apply_graphics_settings()
    _spawn_dummy(Vector3(0, 0, -5))
    _spawn_dummy(Vector3(3, 0, -6))
    _spawn_dummy(Vector3(-3, 0, -6))
    _refresh_hud()

func _load_settings():
    var cfg := ConfigFile.new()
    if cfg.load(SETTINGS_PATH) == OK:
        quality = cfg.get_value("g", "q", 2)
        shadows = cfg.get_value("g", "sh", true)
        ssao = cfg.get_value("g", "ss", true)
        glow = cfg.get_value("g", "gl", true)
        shadow_distance = cfg.get_value("g", "sd", 50.0)

func _save_settings():
    var cfg := ConfigFile.new()
    cfg.set_value("g", "q", quality)
    cfg.set_value("g", "sh", shadows)
    cfg.set_value("g", "ss", ssao)
    cfg.set_value("g", "gl", glow)
    cfg.set_value("g", "sd", shadow_distance)
    cfg.save(SETTINGS_PATH)

func _set_quality(q: int):
    quality = q
    match q:
        0:
            shadows = false
            ssao = false
            glow = false
            shadow_distance = 20.0
        1:
            shadows = true
            ssao = false
            glow = true
            shadow_distance = 40.0
        2:
            shadows = true
            ssao = true
            glow = true
            shadow_distance = 80.0
    apply_graphics_settings()
    _save_settings()

func apply_graphics_settings():
    if env_node and env_node.environment:
        env_node.environment.ssao_enabled = ssao
        env_node.environment.glow_enabled = glow
        env_node.environment.glow_intensity = 0.4 if glow else 0.0
    if sun_node:
        sun_node.shadow_enabled = shadows
        sun_node.directional_shadow_max_distance = shadow_distance

func _load_progress():
    var cfg := ConfigFile.new()
    if cfg.load(PROGRESS_PATH) == OK:
        total_kills = cfg.get_value("s", "k", 0)
        total_shots = cfg.get_value("s", "sh", 0)

func _save_progress():
    var cfg := ConfigFile.new()
    cfg.set_value("s", "k", total_kills)
    cfg.set_value("s", "sh", total_shots)
    cfg.save(PROGRESS_PATH)

func _build_audio_pool():
    for i in range(12):
        var p := AudioStreamPlayer3D.new()
        p.unit_size = 5.0
        p.max_distance = 50.0
        add_child(p)
        audio_pool.append(p)

func _make_sound(freq: float, duration: float, noise_mix: float) -> AudioStreamWAV:
    var rate := 22050
    var samples := int(rate * duration)
    var data := PackedByteArray()
    data.resize(samples * 2)
    for i in range(samples):
        var t := float(i) / rate
        var env := exp(-t * 20.0)
        var s := sin(TAU * freq * t) * (1.0 - noise_mix) + randf_range(-1.0, 1.0) * noise_mix
        s *= env
        var v := int(clampf(s, -1.0, 1.0) * 32767.0)
        data[i * 2] = v & 0xFF
        data[i * 2 + 1] = (v >> 8) & 0xFF
    var wav := AudioStreamWAV.new()
    wav.format = AudioStreamWAV.FORMAT_16_BITS
    wav.mix_rate = rate
    wav.stereo = false
    wav.data = data
    return wav

func _get_sound(key: String) -> AudioStreamWAV:
    if sound_cache.has(key):
        return sound_cache[key]
    var wav: AudioStreamWAV
    match key:
        "pistol":
            wav = _make_sound(220.0, 0.18, 0.6)
        "rifle":
            wav = _make_sound(160.0, 0.12, 0.7)
        "shotgun":
            wav = _make_sound(90.0, 0.35, 0.8)
        "hit":
            wav = _make_sound(110.0, 0.15, 0.9)
        "fall":
            wav = _make_sound(70.0, 0.4, 0.5)
        _:
            wav = _make_sound(200.0, 0.15, 0.5)
    sound_cache[key] = wav
    return wav

func play_sound(key: String, pos: Vector3, volume_db := 0.0, pitch := 1.0):
    var chosen: AudioStreamPlayer3D = null
    for p in audio_pool:
        if not p.playing:
            chosen = p
            break
    if chosen == null:
        chosen = audio_pool[0]
    chosen.stream = _get_sound(key)
    chosen.global_position = pos
    chosen.volume_db = volume_db
    chosen.pitch_scale = pitch
    chosen.play()

func _setup_environment():
    env_node = WorldEnvironment.new()
    var e := Environment.new()
    e.background_mode = Environment.BG_COLOR
    e.background_color = Color(0.5, 0.7, 0.9)
    e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    e.ambient_light_color = Color(0.6, 0.6, 0.7)
    e.ambient_light_energy = 0.6
    e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    e.glow_enabled = true
    e.glow_intensity = 0.4
    e.ssao_enabled = true
    env_node.environment = e
    add_child(env_node)

    sun_node = DirectionalLight3D.new()
    sun_node.rotation_degrees = Vector3(-45, -30, 0)
    sun_node.light_energy = 1.5
    sun_node.shadow_enabled = true
    sun_node.directional_shadow_max_distance = 50.0
    add_child(sun_node)

    var fill := DirectionalLight3D.new()
    fill.rotation_degrees = Vector3(-20, 150, 0)
    fill.light_energy = 0.4
    fill.light_color = Color(0.8, 0.85, 1.0)
    add_child(fill)

func _setup_floor_and_walls():
    var floor_body := StaticBody3D.new()
    var floor_shape := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(40, 1, 40)
    floor_shape.shape = box
    floor_body.add_child(floor_shape)
    var floor_mesh := MeshInstance3D.new()
    var plane := BoxMesh.new()
    plane.size = Vector3(40, 1, 40)
    floor_mesh.mesh = plane
    var mat := StandardMaterial3D.new()
    mat.albedo_color = Color(0.35, 0.35, 0.38)
    mat.roughness = 0.9
    floor_mesh.material_override = mat
    floor_body.add_child(floor_mesh)
    floor_body.position = Vector3(0, -0.5, 0)
    add_child(floor_body)

    var buildings := [
        Vector3(-10, 2, -10), Vector3(10, 2, -10),
        Vector3(-10, 2, 10), Vector3(10, 2, 10),
        Vector3(0, 3, -15), Vector3(0, 3, 15),
    ]
    for pos in buildings:
        var b := StaticBody3D.new()
        var cs := CollisionShape3D.new()
        var bs := BoxShape3D.new()
        bs.size = Vector3(4, 4, 4)
        cs.shape = bs
        b.add_child(cs)
        var mi := MeshInstance3D.new()
        var bm := BoxMesh.new()
        bm.size = Vector3(4, 4, 4)
        mi.mesh = bm
        var m := StandardMaterial3D.new()
        m.albedo_color = Color(randf_range(0.4, 0.7), randf_range(0.35, 0.6), randf_range(0.3, 0.5))
        m.roughness = 0.8
        mi.material_override = m
        b.add_child(mi)
        b.position = pos
        add_child(b)

func _setup_player():
    player = CharacterBody3D.new()
    player.name = "Player"
    var col := CollisionShape3D.new()
    var cap := CapsuleShape3D.new()
    cap.radius = 0.4
    cap.height = 1.8
    col.shape = cap
    player.add_child(col)

    camera = Camera3D.new()
    camera.position = Vector3(0, 1.6, 0)
    camera.fov = 75.0
    camera.current = true
    player.add_child(camera)

    player.position = Vector3(0, 1.0, 3)
    add_child(player)

func _setup_ketchup_system():
    ketchup_material = StandardMaterial3D.new()
    ketchup_material.albedo_color = Color(0.7, 0.02, 0.02)
    ketchup_material.roughness = 0.3

func _make_ketchup_texture() -> ImageTexture:
    var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
    img.fill(Color(0, 0, 0, 0))
    for x in range(64):
        for y in range(64):
            var d := Vector2(x - 32, y - 32).length()
            if d < 28:
                var a := clampf(1.0 - d / 28.0, 0.0, 1.0)
                img.set_pixel(x, y, Color(0.7, 0.02, 0.02, a))
    return ImageTexture.create_from_image(img)

func _spawn_decal(pos: Vector3, size: float):
    var decal := Decal.new()
    decal.texture_albedo = _make_ketchup_texture()
    decal.size = Vector3(size, 0.1, size)
    decal.position = pos
    add_child(decal)

func _spawn_wall_decal(pos: Vector3, normal: Vector3, size: float):
    var decal := Decal.new()
    decal.texture_albedo = _make_ketchup_texture()
    decal.size = Vector3(size, size, 0.1)
    decal.position = pos
    var up := Vector3.UP
    if abs(normal.dot(up)) > 0.99:
        up = Vector3.RIGHT
    decal.look_at_from_position(pos, pos + normal, up)
    add_child(decal)

func _spawn_ketchup_burst(pos: Vector3, normal: Vector3):
    play_sound("hit", pos, -4.0, randf_range(0.9, 1.1))
    var p := GPUParticles3D.new()
    p.amount = 24
    p.lifetime = 0.6
    p.one_shot = true
    p.explosiveness = 0.9
    p.emitting = true

    var mat := ParticleProcessMaterial.new()
    mat.direction = normal
    mat.spread = 45.0
    mat.initial_velocity_min = 2.0
    mat.initial_velocity_max = 5.0
    mat.gravity = Vector3(0, -9.8, 0)
    mat.scale_min = 0.03
    mat.scale_max = 0.08
    mat.color = Color(0.7, 0.02, 0.02)
    p.process_material = mat

    var mesh := SphereMesh.new()
    mesh.radius = 0.03
    mesh.height = 0.06
    mesh.material = ketchup_material
    p.draw_pass_1 = mesh

    p.position = pos
    add_child(p)
    get_tree().create_timer(1.0).timeout.connect(func(): p.queue_free())

    if abs(normal.y) > 0.7:
        _spawn_decal(pos + normal * 0.01, 0.25)
    else:
        _spawn_wall_decal(pos, normal, 0.2)

func _setup_weapons():
    var pistol := WeaponData.new()
    pistol.name = "Pistol"
    pistol.damage = 25.0
    pistol.fire_rate = 0.35
    pistol.spread_degrees = 1.0
    pistol.range = 80.0
    pistol.automatic = false
    pistol.impulse = 6.0
    pistol.pellets = 1
    pistol.color = Color(1, 0.9, 0.5)
    pistol.max_ammo = 12
    pistol.reload_time = 1.2
    pistol.sound_key = "pistol"
    weapons.append(pistol)

    var rifle := WeaponData.new()
    rifle.name = "Rifle"
    rifle.damage = 18.0
    rifle.fire_rate = 0.1
    rifle.spread_degrees = 2.5
    rifle.range = 120.0
    rifle.automatic = true
    rifle.impulse = 5.0
    rifle.pellets = 1
    rifle.color = Color(1, 0.7, 0.3)
    rifle.max_ammo = 30
    rifle.reload_time = 2.0
    rifle.sound_key = "rifle"
    weapons.append(rifle)

    var shotgun := WeaponData.new()
    shotgun.name = "Shotgun"
    shotgun.damage = 12.0
    shotgun.fire_rate = 0.8
    shotgun.spread_degrees = 8.0
    shotgun.range = 30.0
    shotgun.automatic = false
    shotgun.impulse = 12.0
    shotgun.pellets = 8
    shotgun.color = Color(1, 0.4, 0.2)
    shotgun.max_ammo = 6
    shotgun.reload_time = 2.5
    shotgun.sound_key = "shotgun"
    weapons.append(shotgun)

    for w in weapons:
        ammo.append(w.max_ammo)

func _process(delta):
    if cooldown > 0.0:
        cooldown -= delta
    if reloading:
        reload_timer -= delta
        if reload_timer <= 0.0:
            _finish_reload()
    if trigger_held and not reloading and weapons[current_index].automatic:
        _try_fire()

func _try_fire():
    if cooldown > 0.0 or reloading:
        return
    var w := weapons[current_index]
    if ammo[current_index] <= 0:
        _start_reload()
        return
    cooldown = w.fire_rate
    ammo[current_index] -= 1
    total_shots += 1
    _refresh_hud()
    _perform_shot(w)
    _save_progress()

func _start_reload():
    if reloading:
        return
    var w := weapons[current_index]
    if ammo[current_index] >= w.max_ammo:
        return
    reloading = true
    reload_timer = w.reload_time
    _refresh_hud()

func _finish_reload():
    reloading = false
    ammo[current_index] = weapons[current_index].max_ammo
    _refresh_hud()

func _next_weapon():
    if reloading:
        reloading = false
    current_index = (current_index + 1) % weapons.size()
    _refresh_hud()

func _perform_shot(weapon: WeaponData):
    play_sound(weapon.sound_key, camera.global_position, -2.0, randf_range(0.95, 1.05))
    var from := camera.global_position
    var base_dir := -camera.global_transform.basis.z
    var space := get_world_3d().direct_space_state

    for i in range(weapon.pellets):
        var dir := _apply_spread(base_dir, weapon.spread_degrees)
        var query := PhysicsRayQueryParameters3D.create(from, from + dir * weapon.range)
        query.collide_with_areas = true
        var result := space.intersect_ray(query)
        if result:
            var hit_pos: Vector3 = result.position
            var collider = result.collider
            _spawn_ketchup_burst(hit_pos, -dir)
            if collider and collider.has_method("on_hit"):
                collider.on_hit(hit_pos, dir, weapon.impulse)

func _apply_spread(dir: Vector3, degrees: float) -> Vector3:
    if degrees <= 0.0:
        return dir
    var rad := deg_to_rad(degrees)
    var rand_dir := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized()
    return (dir + rand_dir * tan(rad)).normalized()

func _spawn_dummy(pos: Vector3):
    var root := Node3D.new()
    root.name = "Dummy"
    root.position = pos
    var parts: Array = []

    var torso := _make_dummy_part(root, "Torso", Vector3(0, 1.1, 0), Vector3(0.5, 0.8, 0.3), 5.0, Color(0.8, 0.75, 0.65), false)
    var head := _make_dummy_part(root, "Head", Vector3(0, 1.75, 0), Vector3(0.36, 0.36, 0.36), 2.0, Color(0.85, 0.8, 0.7), true)
    var arm_l := _make_dummy_part(root, "Arm_L", Vector3(-0.42, 1.3, 0), Vector3(0.18, 0.7, 0.18), 1.5, Color(0.8, 0.75, 0.65), false)
    var arm_r := _make_dummy_part(root, "Arm_R", Vector3(0.42, 1.3, 0), Vector3(0.18, 0.7, 0.18), 1.5, Color(0.8, 0.75, 0.65), false)
    var leg_l := _make_dummy_part(root, "Leg_L", Vector3(-0.18, 0.45, 0), Vector3(0.2, 0.8, 0.2), 2.0, Color(0.8, 0.75, 0.65), false)
    var leg_r := _make_dummy_part(root, "Leg_R", Vector3(0.18, 0.45, 0), Vector3(0.2, 0.8, 0.2), 2.0, Color(0.8, 0.75, 0.65), false)
    parts.append_array([torso, head, arm_l, arm_r, leg_l, leg_r])

    _connect_dummy(root, torso, head, Vector3(0, 0.45, 0))
    _connect_dummy(root, torso, arm_l, Vector3(-0.3, 0.2, 0))
    _connect_dummy(root, torso, arm_r, Vector3(0.3, 0.2, 0))
    _connect_dummy(root, torso, leg_l, Vector3(-0.18, -0.55, 0))
    _connect_dummy(root, torso, leg_r, Vector3(0.18, -0.55, 0))

    root.set_meta("parts", parts)
    root.set_meta("is_dead", false)
    root.set_meta("reacting", false)
    root.set_meta("reaction_timer", 0.0)
    add_child(root)
    dummies.append(root)

func _make_dummy_part(parent: Node3D, part_name: String, pos: Vector3, size: Vector3, mass: float, color: Color, is_sphere: bool) -> RigidBody3D:
    var body := RigidBody3D.new()
    body.name = part_name
    body.mass = mass
    body.position = pos
    body.angular_damp = 1.0
    body.linear_damp = 0.2
    var cs := CollisionShape3D.new()
    if is_sphere:
        var ss := SphereShape3D.new()
        ss.radius = size.x * 0.5
        cs.shape = ss
    else:
        var bs := BoxShape3D.new()
        bs.size = size
        cs.shape = bs
    body.add_child(cs)
    var mi := MeshInstance3D.new()
    if is_sphere:
        var sm := SphereMesh.new()
        sm.radius = size.x * 0.5
        sm.height = size.x
        mi.mesh = sm
    else:
        var bm := BoxMesh.new()
        bm.size = size
        mi.mesh = bm
    var m := StandardMaterial3D.new()
    m.albedo_color = color
    m.roughness = 0.7
    mi.material_override = m
    body.add_child(mi)
    parent.add_child(body)
    return body

func _connect_dummy(root: Node3D, a: RigidBody3D, b: RigidBody3D, local_anchor: Vector3):
    var joint := PinJoint3D.new()
    joint.position = a.position + local_anchor
    joint.node_a = joint.get_path_to(a)
    joint.node_b = joint.get_path_to(b)
    root.add_child(joint)

func _on_dummy_hit(root: Node3D, hit_pos: Vector3, dir: Vector3, impulse_strength: float):
    if root.get_meta("is_dead", false):
        return

    var parts: Array = root.get_meta("parts", [])
    var hit_part: RigidBody3D = null
    var best_d := 1.0
    for p in parts:
        if is_instance_valid(p):
            var d := p.global_position.distance_to(hit_pos)
            if d < best_d:
                best_d = d
                hit_part = p

    if hit_part and not root.get_meta("reacting", false):
        var reaction_hand: RigidBody3D = null
        for p in parts:
            if is_instance_valid(p) and (p.name == "Arm_L" or p.name == "Arm_R"):
                if p.global_position.distance_to(hit_pos) > 0.5:
                    reaction_hand = p
                    break
        if reaction_hand:
            root.set_meta("reacting", true)
            root.set_meta("reaction_timer", 1.0)
            var dir_to_hit := (hit_pos - reaction_hand.global_position).normalized()
            reaction_hand.apply_impulse(dir_to_hit * 5.0)

    var lethal := impulse_strength >= 10.0 or (hit_part and hit_part.name == "Head")
    if lethal:
        root.set_meta("is_dead", true)
        total_kills += 1
        _save_progress()
        _refresh_hud()
        play_sound("fall", root.global_position, -3.0, randf_range(0.9, 1.1))
        for part in parts:
            if is_instance_valid(part):
                var impulse := (part.global_position - hit_pos).normalized() * impulse_strength
                part.apply_impulse(impulse)
        _spawn_decal(root.global_position + Vector3(0, 0.02, 0), 1.4)

func clear_dummies():
    for d in dummies:
        if is_instance_valid(d):
            d.queue_free()
    dummies.clear()

func _refresh_hud():
    if hud_label == null or weapons.is_empty():
        return
    var w := weapons[current_index]
    var status := " RELOADING..." if reloading else ""
    hud_label.text = "Weapon: %s  Ammo: %d/%d  Kills: %d%s" % [w.name, ammo[current_index], w.max_ammo, total_kills, status]

func _setup_ui():
    var ui := CanvasLayer.new()
    add_child(ui)

    var shoot := TouchScreenButton.new()
    shoot.name = "Shoot"
    shoot.position = Vector2(1600, 900)
    shoot.scale = Vector2(2.5, 2.5)
    var s_img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
    s_img.fill(Color(0, 0, 0, 0))
    for x in range(64):
        for y in range(64):
            var d := Vector2(x - 32, y - 32).length()
            if d < 28:
                s_img.set_pixel(x, y, Color(1, 0.2, 0.2, 0.5))
    shoot.texture_normal = ImageTexture.create_from_image(s_img)
    shoot.button_index = MOUSE_BUTTON_LEFT
    shoot.pressed.connect(func():
        shoot_held = true
        _try_fire()
    )
    shoot.released.connect(func(): shoot_held = false)
    ui.add_child(shoot)

    var jump := TouchScreenButton.new()
    jump.name = "Jump"
    jump.position = Vector2(1400, 1000)
    jump.scale = Vector2(1.8, 1.8)
    jump.texture_normal = shoot.texture_normal
    jump.button_index = MOUSE_BUTTON_LEFT
    jump.pressed.connect(func(): jump_pressed = true)
    ui.add_child(jump)

    var w_btn := Button.new()
    w_btn.text = "WEAPON"
    w_btn.position = Vector2(20, 20)
    w_btn.size = Vector2(140, 50)
    w_btn.pressed.connect(_next_weapon)
    ui.add_child(w_btn)

    var reload_btn := Button.new()
    reload_btn.text = "RELOAD"
    reload_btn.position = Vector2(170, 20)
    reload_btn.size = Vector2(140, 50)
    reload_btn.pressed.connect(_start_reload)
    ui.add_child(reload_btn)

    var spawn := Button.new()
    spawn.text = "SPAWN"
    spawn.position = Vector2(320, 20)
    spawn.size = Vector2(140, 50)
    spawn.pressed.connect(func(): _spawn_dummy(player.global_position + Vector3(randf_range(-3, 3), 0, -6)))
    ui.add_child(spawn)

    var clear := Button.new()
    clear.text = "CLEAR"
    clear.position = Vector2(470, 20)
    clear.size = Vector2(140, 50)
    clear.pressed.connect(clear_dummies)
    ui.add_child(clear)

    var pause_btn := Button.new()
    pause_btn.text = "PAUSE"
    pause_btn.position = Vector2(620, 20)
    pause_btn.size = Vector2(140, 50)
    pause_btn.pressed.connect(_toggle_pause)
    ui.add_child(pause_btn)

    hud_label = Label.new()
    hud_label.position = Vector2(20, 80)
    hud_label.add_theme_font_size_override("font_size", 22)
    ui.add_child(hud_label)

    var crosshair := Control.new()
    crosshair.set_anchors_preset(Control.PRESET_CENTER)
    crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
    ui.add_child(crosshair)
    var ch_h := ColorRect.new()
    ch_h.color = Color(1, 1, 1, 0.8)
    ch_h.size = Vector2(20, 2)
    ch_h.position = Vector2(-10, -1)
    crosshair.add_child(ch_h)
    var ch_v := ColorRect.new()
    ch_v.color = Color(1, 1, 1, 0.8)
    ch_v.size = Vector2(2, 20)
    ch_v.position = Vector2(-1, -10)
    crosshair.add_child(ch_v)

    var joy_visual := Control.new()
    joy_visual.set_anchors_preset(Control.PRESET_FULL_RECT)
    joy_visual.mouse_filter = Control.MOUSE_FILTER_IGNORE
    joy_visual.draw.connect(func():
        joy_visual.draw_circle(joy_center, joy_radius, Color(1, 1, 1, 0.15))
        joy_visual.draw_circle(joy_center + joy_value * joy_radius, 45, Color(1, 1, 1, 0.35))
    )
    ui.add_child(joy_visual)
    set_meta("joy_visual", joy_visual)

func _input(event):
    if event is InputEventScreenTouch:
        if event.pressed and joy_touch_id == -1:
            if event.position.distance_to(joy_center) < joy_radius * 1.5:
                joy_touch_id = event.index
        elif not event.pressed and event.index == joy_touch_id:
            joy_touch_id = -1
            joy_value = Vector2.ZERO
            _update_joy_visual()
    elif event is InputEventScreenDrag:
        if event.index == joy_touch_id:
            var delta := event.position - joy_center
            var len := delta.length()
            if len > joy_radius:
                delta = delta.normalized() * joy_radius
            joy_value = delta / joy_radius
            _update_joy_visual()

func _update_joy_visual():
    var jv = get_meta("joy_visual", null)
    if jv:
        jv.queue_redraw()

func _toggle_pause():
    if pause_panel and is_instance_valid(pause_panel):
        pause_panel.queue_free()
        pause_panel = null
        get_tree().paused = false
        return
    get_tree().paused = true
    pause_panel = CanvasLayer.new()
    pause_panel.process_mode = Node.PROCESS_MODE_ALWAYS
    add_child(pause_panel)

    var bg := ColorRect.new()
    bg.color = Color(0, 0, 0, 0.7)
    bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    pause_panel.add_child(bg)

    var vbox := VBoxContainer.new()
    vbox.position = Vector2(490, 300)
    vbox.size = Vector2(300, 300)
    vbox.add_theme_constant_override("separation", 20)
    pause_panel.add_child(vbox)

    var resume := Button.new()
    resume.text = "RESUME"
    resume.custom_minimum_size = Vector2(300, 70)
    resume.add_theme_font_size_override("font_size", 32)
    resume.pressed.connect(_toggle_pause)
    vbox.add_child(resume)

    var settings := Button.new()
    settings.text = "SETTINGS"
    settings.custom_minimum_size = Vector2(300, 70)
    settings.add_theme_font_size_override("font_size", 32)
    settings.pressed.connect(_open_settings_panel)
    vbox.add_child(settings)

    var reset := Button.new()
    reset.text = "RESET"
    reset.custom_minimum_size = Vector2(300, 70)
    reset.add_theme_font_size_override("font_size", 32)
    reset.pressed.connect(func():
        get_tree().paused = false
        get_tree().reload_current_scene()
    )
    vbox.add_child(reset)

func _open_settings_panel():
    var panel := Panel.new()
    panel.position = Vector2(340, 200)
    panel.size = Vector2(600, 480)
    if pause_panel:
        pause_panel.add_child(panel)

    var title := Label.new()
    title.text = "SETTINGS"
    title.add_theme_font_size_override("font_size", 40)
    title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    title.position = Vector2(0, 20)
    title.size
