shader_type spatial;
// Nuvem em caroços (Orbe Astral): uma malha só com dezenas de caroços facetados (SmokeCluster). Cada vértice
// sabe o centro do seu caroço (CUSTOM0.xyz), um sorteio (CUSTOM0.w), o quanto o caroço está para fora da nuvem
// (COLOR.g) e a sombra de oclusão (COLOR.r: embaixo e por dentro é mais escuro). Toda a vida acontece aqui:
//   cresce   cada caroço infla no seu tempo (os de dentro primeiro)
//   sobe     a nuvem sobe e alarga; os caroços rolam para fora
//   solta    os caroços de fora se soltam primeiro, derivam, encolhem e somem cada um na sua hora (os fiapos)
//   esfria   a cor vai do quente (energia) para a fumaça, de dentro para fora
// Luz toon dura de um sol fixo no mundo (topo claro, base escura), sem contorno: a forma vem do valor.
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;
#include "res://shaders/astral_orb/astral_noise.gdshaderinc"

instance uniform float age : instance_index(0) = 0.0;       // 0 nasceu .. 1 sumiu
instance uniform float seed : instance_index(1) = 0.0;
instance uniform float boil : instance_index(2) = 0.0;      // relógio em passos (12 por segundo)
instance uniform vec3 hot : instance_index(3) = vec3(1.0);   // cor quente (energia) — 3 tons por cima
instance uniform vec3 hot_mid : instance_index(4) = vec3(0.2, 0.6, 1.0);
instance uniform vec3 hot_dark : instance_index(5) = vec3(0.02, 0.06, 0.35);
instance uniform vec3 lit : instance_index(6) = vec3(0.6);   // fumaça: luz, meio, sombra
instance uniform vec3 mid : instance_index(7) = vec3(0.35);
instance uniform vec3 shade : instance_index(8) = vec3(0.12);
instance uniform float cool_at : instance_index(9) = 0.25;  // quando a energia começa a virar fumaça (age)
instance uniform float rise : instance_index(10) = 0.6;     // quanto sobe (x o raio da nuvem) na vida toda
instance uniform float spread : instance_index(11) = 0.35;  // quanto alarga
instance uniform float detach_at : instance_index(12) = 0.35; // quando os de fora começam a soltar
instance uniform float grow_time : instance_index(13) = 0.12; // quanto da vida leva para inflar

uniform vec3 sun = vec3(-0.7, 0.6, 0.4);

varying float v_heat;
varying float v_ao;
varying float v_fade;
varying vec3 v_obj_n;

void vertex() {
	vec3 c = CUSTOM0.xyz;
	float r = CUSTOM0.w;
	float outer = COLOR.g;
	v_ao = COLOR.r;
	v_obj_n = VERTEX;
	vec3 local = VERTEX - c;
	// infla: de dentro para fora, cada caroço com sua folga
	float g = smoothstep(0.0, 1.0, clamp((age - outer * grow_time * 0.6 - r * 0.04) / grow_time, 0.0, 1.0));
	// solta: os de fora primeiro (e o sorteio mistura), depois encolhe até sumir
	// todos terminam de soltar até o fim da vida (o miolo por último), nenhum some de uma vez
	float t_det = detach_at + (1.0 - outer) * max(0.68 - detach_at, 0.0) + r * 0.06;
	float k = clamp((age - t_det) / 0.26, 0.0, 1.0);
	float shrink = 1.0 - k * k * (3.0 - 2.0 * k);
	// cada caroço "ferve" em passos: muda um pouco de tamanho e forma a cada desenho
	float b = ao_noise(c * 3.1 + vec3(seed * 7.0, boil * 0.9, r * 13.0));
	local *= 0.86 + 0.28 * b;
	local += NORMAL * 0.04 * length(local) * (ao_noise(VERTEX * 4.0 + vec3(boil * 1.7, seed, 0.0)) - 0.5);
	// a nuvem sobe e alarga; os caroços soltos derivam para fora e para cima
	vec3 out_dir = normalize(c * vec3(1.0, 0.35, 1.0) + vec3(0.0, 0.2, 0.0) + 0.001);
	vec3 body = c * (1.0 + spread * age) + vec3(0.0, rise * age * (0.6 + 0.4 * outer), 0.0);
	body += (out_dir * 0.5 + vec3(0.0, 0.45, 0.0)) * k * (0.6 + r * 0.6);
	VERTEX = body + local * g * shrink;
	v_fade = shrink * g;
	// quente no começo e por dentro; esfria de fora para dentro
	v_heat = clamp((cool_at + (1.0 - outer) * 0.25 - age) / 0.12, 0.0, 1.0);
}

void fragment() {
	if (v_fade < 0.02) {
		discard;
	}
	vec3 sv = normalize((VIEW_MATRIX * vec4(normalize(sun), 0.0)).xyz);
	float l = dot(normalize(NORMAL), sv);
	// oclusão em passos: embaixo e por dentro desce uma faixa
	l -= step(v_ao, 0.3) * 0.5;
	// a borda da faixa de luz ondula um pouco por caroço: corte desenhado, não esfera perfeita
	l += 0.12 * (ao_noise(v_obj_n * 4.0 + vec3(boil * 0.6)) - 0.5);
	vec3 smoke = mix(shade, mid, step(-0.12, l));
	smoke = mix(smoke, lit, step(0.38, l));
	vec3 energy = mix(hot_dark, hot_mid, step(-0.25, l));
	energy = mix(energy, hot, step(0.3, l));
	vec3 col = mix(smoke, energy, v_heat);
	ALBEDO = col * (1.0 + v_heat * 0.35);
}
