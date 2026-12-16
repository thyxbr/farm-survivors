shader_type spatial;
// Traço de fora do Orbe Astral: a mesma malha um pouco mais gorda pela normal, só as faces de trás, na cor
// da sombra. Corta os mesmos buracos da erosão do passe principal (astral_toon), para o contorno abrir junto.
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;
#include "res://shaders/astral_orb/astral_noise.gdshaderinc"

uniform float width = 0.035;

// os mesmos índices do passe principal: os dois passes dividem os parâmetros da instância
instance uniform vec3 shade : instance_index(2) = vec3(0.01, 0.04, 0.3);
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float seed : instance_index(4) = 0.0;
instance uniform float boil : instance_index(5) = 0.0;
instance uniform float hole_scale : instance_index(7) = 2.2;

varying vec3 v_obj;

void vertex() {
	v_obj = VERTEX;
	VERTEX += NORMAL * 0.05 * (ao_noise(VERTEX * 2.5 + vec3(seed * 13.0, boil * 3.0, 0.0)) - 0.5);
	float s = max(length(MODEL_MATRIX[0].xyz), 0.001);
	VERTEX += NORMAL * width / s;
}

void fragment() {
	float n = ao_fbm(v_obj * hole_scale + vec3(seed * 17.0, boil * 0.7, seed * 5.0));
	float fres = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	float cut = erode * 1.25 - 0.12 + (fres - 0.55) * 0.9 * min(erode * 2.5, 1.0);
	// o traço some um pouco antes do miolo: nunca sobra contorno solto em volta de um buraco
	if (n < cut + 0.04 * step(0.001, erode)) {
		discard;
	}
	ALBEDO = shade * 0.45;
}
