shader_type spatial;
// Halo do Orbe Astral: esfera aditiva um pouco maior que o orbe. Brilho só na borda, em duas faixas duras
// (toon), que tremem em passos: dá o "inchaço" de luz em volta sem virar névoa.
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled, fog_disabled;
#include "res://shaders/astral_orb/astral_noise.gdshaderinc"

instance uniform vec3 tint : instance_index(0) = vec3(0.15, 0.55, 1.0);
instance uniform float amount : instance_index(1) = 1.0;
instance uniform float boil : instance_index(2) = 0.0;

varying vec3 v_obj;

void vertex() {
	v_obj = VERTEX;
}

void fragment() {
	float f = 1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float wob = 0.12 * (ao_noise(normalize(v_obj) * 3.0 + vec3(boil * 0.8)) - 0.5);
	float band = step(0.78 + wob, f) * 0.3;
	band *= step(f, 0.97);
	ALBEDO = tint * band * amount;
}
