shader_type spatial;
// Fio de água / energia do Orbe Astral: tubo fino ao longo de uma curva (WaterRibbon). UV.x = posição ao
// longo da curva (0..1), UV.y = volta em torno do tubo, CUSTOM0.xyz = o centro do tubo naquele ponto.
// Só um trecho aparece: a cabeça `head` corre pela curva e o rabo fica `len` atrás; o tubo afina nas duas pontas
// do trecho. Toon de água: miolo claro na frente (fresnel baixo), corpo azul, borda azul-escura fina.
// `dash` > 0 corta o trecho em traços (o tracejado do voo).
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

instance uniform float head : instance_index(0) = 1.0;
instance uniform float len : instance_index(1) = 1.0;
instance uniform float dash : instance_index(2) = 0.0;     // quantos traços no comprimento (0 = contínuo)
instance uniform float width : instance_index(3) = 1.0;    // multiplica a grossura
instance uniform vec3 core : instance_index(4) = vec3(1.0);
instance uniform vec3 body : instance_index(5) = vec3(0.15, 0.6, 1.0);
instance uniform vec3 edge : instance_index(6) = vec3(0.02, 0.07, 0.4);
instance uniform float glow : instance_index(7) = 0.3;
instance uniform float fade : instance_index(8) = 1.0;     // 1 inteiro .. 0 sumiu (afina tudo)

varying float v_u;
varying float v_w;

void vertex() {
	v_u = UV.x;
	float tail = head - len;
	float s = clamp((UV.x - tail) / max(len, 0.0001), 0.0, 1.0);   // 0 rabo .. 1 cabeça
	float inside = step(tail, UV.x) * step(UV.x, head);
	// gota: cabeça gorda e redonda, rabo afinando até a ponta
	float w = inside * pow(s, 0.7) * (1.0 - smoothstep(0.82, 1.0, s)) * width * fade;
	w = max(w, 0.0);
	v_w = w;
	vec3 c = CUSTOM0.xyz;
	VERTEX = c + (VERTEX - c) * w;
}

void fragment() {
	if (v_w < 0.02) {
		discard;
	}
	if (dash > 0.0 && fract(v_u * dash) > 0.55) {
		discard;
	}
	float f = abs(dot(normalize(NORMAL), normalize(VIEW)));
	vec3 col = edge;
	col = mix(col, body, step(0.25, f));
	col = mix(col, core, step(0.72, f) * step(0.45, v_w));
	ALBEDO = col * (1.0 + glow);
}
