extends SceneTree
## Folha de contato dos candidatos de vegetação/pedras do protótipo visual (só ferramenta, não entra no jogo).
## Uso: godot --path . --script res://tools/proto_visual/contact_sheet.gd -- --out=<arquivo.png>

const ITEMS := [
	"res://addons/proton_scatter/demos/assets/models/tree.glb",
	"res://addons/proton_scatter/demos/assets/pine_tree.tscn",
	"res://assets/models/tree_oak.glb",
	"res://assets/models/tree_maple.glb",
	"res://assets/models/tree_birch.glb",
	"res://assets/models/tree_pine.glb",
	"res://assets/models/tree_cherry.glb",
	"res://assets/models/thorn_tree_ia.glb",
	"res://assets/env_v2/rocks/RockA.tscn",
	"res://assets/env_v2/rocks/RockB.tscn",
	"res://addons/proton_scatter/demos/assets/large_rock.tscn",
	"res://addons/proton_scatter/demos/assets/bush.tscn",
	"res://assets/models/bush.glb",
	"res://assets/models/fern.glb",
	"res://addons/proton_scatter/demos/assets/mushroom.tscn",
	"res://assets/models/knight.glb",
]

var _frames := 0
var _out := "user://contact.png"
var _cx := 6.0


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--cx="):
			_cx = float(a.substr(5))
		if a.begins_with("--out="):
			_out = a.substr(6)
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.62, 0.7)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.65, 0.75)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -35, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 30)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.35, 0.45, 0.25)
	floor_mi.material_override = fm
	floor_mi.position = Vector3(16, 0, 2)
	root.add_child(floor_mi)
	var x := 0.0
	for p in ITEMS:
		var ps := load(p) as PackedScene
		if ps == null:
			print("FALHOU ", p)
			continue
		var n := ps.instantiate() as Node3D
		root.add_child(n)
		var aabb := _aabb(n)
		var w := maxf(aabb.size.x, aabb.size.z)
		var s := 1.0
		n.position = Vector3(x + w * 0.5 * s - aabb.get_center().x, -aabb.position.y, 0)
		var tris := _tris(n)
		print("%s  alt=%.2f m  larg=%.2f m  tris=%d" % [p.get_file(), aabb.size.y, w, tris])
		var l := Label3D.new()
		l.text = "%s\n%.1fm %dk tri" % [p.get_file().get_basename(), aabb.size.y, tris / 1000]
		l.font_size = 64
		l.pixel_size = 0.005
		l.position = Vector3(x + w * 0.5, -0.4, 1.6)
		l.rotation_degrees.x = -30
		root.add_child(l)
		x += w + 0.8
	var cam := Camera3D.new()
	cam.fov = 36
	root.add_child(cam)
	cam.position = Vector3(x * 0.5, 9, 32)
	cam.transform = Transform3D(Basis(), Vector3(_cx, 5, 17)).looking_at(Vector3(_cx, 2.5, 0))
	cam.current = true


func _aabb(n: Node) -> AABB:
	var out := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var gt: Transform3D = (mi as Node3D).transform
		var p := mi.get_parent()
		while p != n and p is Node3D:
			gt = (p as Node3D).transform * gt
			p = p.get_parent()
		var b: AABB = gt * (mi as MeshInstance3D).get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


func _tris(n: Node) -> int:
	var t := 0
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var m: Mesh = (mi as MeshInstance3D).mesh
		if m == null:
			continue
		for s in m.get_surface_count():
			var a := m.surface_get_arrays(s)
			var idx = a[Mesh.ARRAY_INDEX]
			t += (idx.size() if idx != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return t


func _process(_d: float) -> bool:
	_frames += 1
	if _frames == 20:
		get_root().get_texture().get_image().save_png(_out)
		print("salvo ", _out)
		quit()
	return false
