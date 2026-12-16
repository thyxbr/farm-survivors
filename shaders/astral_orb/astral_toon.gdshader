shader_type spatial;
// Orbe Astral: malha pintada como desenho — três tons chapados em faixas duras pela direção da superfície
// para uma luz fixa, e erosão em buracos irregulares (ruído 3D no espaço do objeto) que abre a forma até sumir.
// O traço de fora vem no segundo passe (astral_ink), que corta os mesmos buracos.
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;
#include "res://shaders/astral_orb/astral_noise.gdshaderinc"

instance uniform vec3 core : instance_index(0) = vec3(1.0);
instance uniform vec3 mid : instance_index(1) = vec3(0.1, 0.55, 1.0);
instance uniform vec3 shade : instance_index(2) = vec3(0.01, 0.04, 0.3);
instance uniform float erode : instance_index(3) = 0.0;   // 0 inteira, 1 sumiu
instance uniform float seed : instance_index(4) = 0.0;
instance uniform float boil : instance_index(5) = 0.0;    // relógio em passos (desenho quadro a quadro)
instance uniform float glow : instance_index(6) = 0.0;
instance uniform float hole_scale : instance_index(7) = 2.2;

varying vec3 v_obj;

void vertex() {
	v_obj = VERTEX;
	// a superfície treme em passos, como desenho redesenhado a cada quadro
	VERTEX += NORMAL * 0.05 * (ao_noise(VERTEX * 2.5 + vec3(seed * 13.0, boil * 3.0, 0.0)) - 0.5);
}

void fragment() {
	float n = ao_fbm(v_obj * hole_scale + vec3(seed * 17.0, boil * 0.7, seed * 5.0));
	// a erosão come de fora para dentro: começa na borda (fresnel alto) e só no fim chega ao meio. Buraco no meio
	// mostraria o avesso escuro do traço, como mancha.
	float fres = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	float cut = erode * 1.25 - 0.12 + (fres - 0.55) * 0.9 * min(erode * 2.5, 1.0);
	if (n < cut) {
		discard;
	}
	vec3 nv = normalize(NORMAL);
	float l = dot(nv, normalize(vec3(-0.45, 0.6, 0.65)));
	vec3 col = mix(shade, mid, step(-0.1, l));
	col = mix(col, core, step(0.55, l));
	// borda do buraco: uma faixa escura fina, como recorte de tinta
	col = mix(shade, col, step(cut + 0.05, n) + step(erode, 0.001));
	ALBEDO = col * (1.0 + glow);
}
