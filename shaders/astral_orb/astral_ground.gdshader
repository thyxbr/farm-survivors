shader_type spatial;
// Chão do Orbe Astral: o que é deitado no chão pode ser pintura plana. Dois desenhos num quad:
//   mode 0  o chão aceso pela cor do orbe: disco de dois tons com borda dura e irregular
//   mode 1  o anel de choque: faixa que corre para fora, mais grossa de um lado e rasgada por ruído
//   mode 2  a marca do impacto: rachaduras (textura claro-em-preto) tingidas, apagando devagar
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_add;
#include "res://shaders/astral_orb/astral_noise.gdshaderinc"

uniform sampler2D cracks : hint_default_black, filter_linear_mipmap;

instance uniform vec3 tint : instance_index(0) = vec3(0.1, 0.5, 1.0);
instance uniform vec3 hot : instance_index(1) = vec3(0.7, 0.9, 1.0);
instance uniform float amount : instance_index(2) = 1.0;
instance uniform float mode : instance_index(3) = 0.0;
instance uniform float radius : instance_index(4) = 0.5;   // anel: raio 0..1 do quad
instance uniform float thick : instance_index(5) = 0.1;
instance uniform float seed : instance_index(6) = 0.0;
instance uniform float boil : instance_index(7) = 0.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	vec3 col = vec3(0.0);
	if (mode < 0.5) {
		float wob = 0.1 * (ao_noise(vec3(cos(a) * 2.0, sin(a) * 2.0, seed + boil * 0.8)) - 0.5);
		float outer = step(r + wob, 0.95);
		float inner = step(r + wob * 1.4, 0.5);
		col = tint * 0.22 * outer + tint * 0.22 * inner + hot * 0.12 * inner * step(r + wob, 0.3);
	} else if (mode < 1.5) {
		// mais grossa de um lado (seno da direção) e rasgada
		float side = 0.55 + 0.45 * sin(a + seed * 6.28);
		float t = thick * (0.45 + side);
		float torn = ao_noise(vec3(cos(a) * 5.0, sin(a) * 5.0, seed * 3.0 + boil * 0.5));
		float band = step(abs(r - radius), t * 0.5) * step(0.32, torn);
		float lead = step(abs(r - (radius + t * 0.3)), t * 0.18) * step(0.32, torn);
		col = tint * band + (hot - tint) * lead;
	} else {
		float c = texture(cracks, UV).r;
		// só as linhas das rachaduras (o fundo da pintura não é preto puro); apagam da borda para o meio
		col = mix(tint, hot, step(0.8, c)) * step(0.55, c) * step(r, 0.95 - 0.5 * (1.0 - amount));
	}
	ALBEDO = col * amount;
}
