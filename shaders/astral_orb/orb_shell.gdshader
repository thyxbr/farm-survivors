shader_type spatial;
// Casca do Orbe Astral: esfera em volta do miolo branco. Manchas chapadas e irregulares (ruído 3D girando
// em passos) em três tons: crista clara, azul saturado e cortes azul-escuros. Onde o ruído é alto abre buraco e o
// miolo branco aparece por trás. A borda (fresnel) ganha a crista clara: a luz vai para a beira, o azul-escuro
// fica no meio, como na arte conceitual.
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;
#include "res://shaders/astral_orb/astral_noise.gdshaderinc"

instance uniform vec3 crest : instance_index(0) = vec3(0.85, 0.97, 1.0);
instance uniform vec3 mid : instance_index(1) = vec3(0.1, 0.55, 1.0);
instance uniform vec3 shade : instance_index(2) = vec3(0.01, 0.04, 0.3);
instance uniform float boil : instance_index(5) = 0.0;
instance uniform float seed : instance_index(4) = 0.0;
instance uniform float spin : instance_index(6) = 0.0;     // giro do desenho (rad), em passos
instance uniform float gap : instance_index(7) = 0.66;     // acima disto abre buraco (menor = mais buracos)
instance uniform float dark_amt : instance_index(8) = 0.3; // abaixo disto é corte azul-escuro
instance uniform float rim_light : instance_index(9) = 0.62; // fresnel acima disto vira crista clara

varying vec3 v_obj;

mat3 rot_y(float a) {
	float c = cos(a);
	float s = sin(a);
	return mat3(vec3(c, 0.0, -s), vec3(0.0, 1.0, 0.0), vec3(s, 0.0, c));
}

mat3 rot_x(float a) {
	float c = cos(a);
	float s = sin(a);
	return mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, c, s), vec3(0.0, -s, c));
}

void vertex() {
	v_obj = VERTEX;
}

void fragment() {
	vec3 p = rot_x(0.6) * rot_y(spin) * normalize(v_obj);
	// manchas alongadas no sentido do giro: o desenho parece escorrer em volta
	float n = ao_fbm(vec3(p.x * 1.6, p.y * 3.2, p.z * 1.6) + vec3(seed * 9.0, boil * 0.9, 0.0));
	float fres = 1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	if (n > gap && fres < 0.8) {
		discard;
	}
	vec3 col = mid;
	col = mix(col, shade, step(n, dark_amt));
	col = mix(col, crest, step(gap - 0.08, n));
	col = mix(col, crest, step(rim_light, fres + 0.12 * (n - 0.5)));
	ALBEDO = col;
}
