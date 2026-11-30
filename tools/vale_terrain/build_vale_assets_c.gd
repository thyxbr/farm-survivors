extends SceneTree
## I4 Fase C — texturas e material do Terrain3D do Vale (substitui o terrain_assets.tres/terrain_material.tres de
## teste da Fase A). Mesmas texturas e ajustes do protótipo EnvV2 aprovado (scenes/prototypes/vale_visual), mais a
## terra dos caminhos. Rode depois do build_vale_paint.gd e do --import:
##   godot --headless --path . -s res://tools/vale_terrain/build_vale_assets_c.gd -- [--out=...]
## Ids: 0 = rocha (encostas, base do auto-shader), 1 = relva (plano, overlay do auto-shader), 2 = terra, 3 = gelo.

const PROTO_MAT := "res://scenes/prototypes/vale_visual/terrain_material.tres"
const ENV := "res://assets/env_v2/terrain/"

var out := "res://scenes/continente/terrain"


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6).trim_suffix("/")
	var assets := Terrain3DAssets.new()
	var rocha := _tex("Rocha", ENV + "rock023_alb_ht.png", ENV + "rock023_nrm_rgh.png", Color(0.86, 0.83, 0.92), 0.07, 0.2, 1.0)
	var relva := _tex("Relva", ENV + "ground037_alb_ht.png", ENV + "ground037_nrm_rgh.png", Color(0.7, 0.9, 0.5), 0.14, 0.3, 0.6)
	var terra := _tex("Terra", out + "/textures/terra_alb_ht.png", ENV + "ground037_nrm_rgh.png", Color(1, 1, 1), 0.18, 0.4, 0.45)
	var gelo := _tex("Gelo", out + "/textures/gelo_alb_ht.png", ENV + "ground037_nrm_rgh.png", Color(1, 1, 1), 0.16, 0.4, 0.3)
	if rocha == null or relva == null or terra == null or gelo == null:
		quit(1)
		return
	assets.set_texture_asset(0, rocha)
	assets.set_texture_asset(1, relva)
	assets.set_texture_asset(2, terra)
	assets.set_texture_asset(3, gelo)
	var err := ResourceSaver.save(assets, out + "/terrain_assets.tres")
	# material: o do protótipo (auto-shader rocha/relva, macro variação, ruído), sem fundo fora das regiões
	var mat: Resource = (load(PROTO_MAT) as Resource).duplicate(true)
	mat.set("world_background", 0)
	var err2 := ResourceSaver.save(mat, out + "/terrain_material.tres")
	print("[assets_c] assets %s, material %s" % [error_string(err), error_string(err2)])
	quit(0 if err == OK and err2 == OK else 1)


func _tex(nm: String, alb: String, nrm: String, tint: Color, uv: float, rot: float, depth: float) -> Terrain3DTextureAsset:
	var a := load(alb) as Texture2D
	var n := load(nrm) as Texture2D
	if a == null or n == null:
		printerr("[assets_c] textura não carregou (faltou o --import?): ", alb, " / ", nrm)
		return null
	var t := Terrain3DTextureAsset.new()
	t.name = nm
	t.albedo_color = tint
	t.albedo_texture = a
	t.normal_texture = n
	t.normal_depth = depth
	t.uv_scale = uv
	t.detiling_rotation = rot
	return t
