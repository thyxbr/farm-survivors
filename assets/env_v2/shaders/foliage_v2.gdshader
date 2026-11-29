// Folhagem do protótipo visual (anime semi-realista): cartões de folha com recorte alfa, copa sombreada como
// um volume (as normais apontam para fora do centro da copa, então a luz desliza macia pela copa inteira em vez
// de acender cartão por cartão), sombra própria fria, luz atravessando as folhas e vento leve.
// Instância de MultiMesh: cada árvore puxa um tom um pouco diferente pela posição no mundo.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

uniform sampler2D texture_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.45;
// Cores: miolo da copa (sombra de oclusão), copa iluminada e as pontas que pegam sol.
uniform vec3 color_core : source_color = vec3(0.10, 0.23, 0.17);
uniform vec3 color_mid : source_color = vec3(0.30, 0.55, 0.22);
uniform vec3 color_tip : source_color = vec3(0.70, 0.82, 0.32);
// Variação de tom entre árvores (0 = todas iguais).
uniform float hue_variation : hint_range(0.0, 1.0) = 0.35;
uniform vec3 color_variant : source_color = vec3(0.45, 0.62, 0.20);
// Centro e raio da copa no espaço do modelo, para as normais de volume.
uniform vec3 crown_center = vec3(0.0, 4.0, 0.0);
uniform float crown_radius = 2.5;
uniform float volume_normals : hint_range(0.0, 1.0) = 0.85;
// Sombra: tom frio e corte suave (0 = Lambert puro, 1 = corte mais marcado).
uniform vec3 shadow_tint : source_color = vec3(0.42, 0.47, 0.62);
uniform float shade_softness : hint_range(0.05, 1.0) = 0.55;
uniform vec3 transmission : source_color = vec3(0.32, 0.38, 0.10);
uniform float wind_strength = 0.06;
uniform float wind_speed = 1.1;

// Clima e estação do jogo (os mesmos globais do tree_wind.gdshader das árvores antigas). No protótipo ficam
// no padrão do project.godot (0 = sem vento extra, sem neve, sem chuva, verão).
global uniform float weather_wind;
global uniform vec2 weather_wind_dir;
global uniform float weather_snow;
global uniform float weather_wet;
global uniform float season_autumn;
// 1 = folhosa que muda no outono; 0 = conífera (fica verde).
uniform float autumn_leaf : hint_range(0.0, 1.0) = 1.0;

varying float v_depth;
varying float v_tone;
varying float v_up;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	vec3 from_center = VERTEX - crown_center;
	// profundidade na copa: 0 no miolo, 1 na casca externa
	v_depth = clamp(length(from_center / vec3(1.0, 0.8, 1.0)) / crown_radius, 0.0, 1.0);
	NORMAL = normalize(mix(NORMAL, normalize(from_center + vec3(0.0001)), volume_normals));
	vec3 origin = NODE_POSITION_WORLD;
	v_tone = hash(origin.xz);
	// vento: balanço lento da copa inteira e tremor nas pontas, mais forte em cima
	float sway = sin(TIME * wind_speed + origin.x * 0.13 + origin.z * 0.07);
	float flutter = sin(TIME * wind_speed * 4.3 + VERTEX.x * 2.1 + VERTEX.z * 1.7 + v_tone * 6.28);
	float k = clamp(VERTEX.y / max(crown_center.y + crown_radius, 0.1), 0.0, 1.0);
	// ventania do clima: balança mais e verga para o lado do vento
	float gust = 1.0 + weather_wind * 3.0;
	vec2 wdir = normalize(weather_wind_dir + vec2(0.0001));
	VERTEX.x += (sway * 0.6 + flutter * 0.25 * v_depth) * wind_strength * gust * k * crown_radius;
	VERTEX.z += (sway * 0.3) * wind_strength * gust * k * crown_radius;
	VERTEX.xz += wdir * weather_wind * 0.12 * k * k * crown_radius;
	v_up = NORMAL.y;
}

void fragment() {
	vec4 tex = texture(texture_albedo, UV);
	if (tex.a < alpha_scissor) {
		discard;
	}
	float lum = dot(tex.rgb, vec3(0.299, 0.587, 0.114));
	vec3 base = mix(color_core, color_mid, smoothstep(0.15, 0.75, v_depth));
	base = mix(base, color_tip, smoothstep(0.7, 1.0, v_depth) * 0.6);
	base = mix(base, color_variant * (0.6 + 0.8 * v_depth), v_tone * hue_variation);
	// o detalhe da textura (nervuras, folhas soltas) sobrevive como variação de valor, não de cor
	// outono: a copa das folhosas vai para dourado e laranja (cada árvore no seu tom)
	vec3 fall = mix(vec3(0.78, 0.45, 0.12), vec3(0.95, 0.72, 0.25), v_tone) * (0.55 + 0.6 * v_depth);
	base = mix(base, fall, season_autumn * autumn_leaf * 0.85);
	ALBEDO = base * mix(0.75, 1.25, lum);
	// neve assenta no alto da copa; chuva escurece
	float snow_k = weather_snow * smoothstep(0.1, 0.7, v_up) * smoothstep(0.4, 0.9, v_depth);
	ALBEDO = mix(ALBEDO, vec3(0.92, 0.94, 0.98), snow_k);
	ALBEDO *= 1.0 - weather_wet * 0.25;
	ROUGHNESS = 0.85;
	SPECULAR = 0.15;
	BACKLIGHT = transmission * v_depth;
	AO = mix(0.55, 1.0, v_depth);
	AO_LIGHT_AFFECT = 0.4;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float wrap = clamp((ndl + 0.5) / 1.5, 0.0, 1.0);
	float soft = smoothstep(0.5 - shade_softness * 0.5, 0.5 + shade_softness * 0.5, wrap);
	float lit = mix(wrap, soft, 0.6) * ATTENUATION;
	vec3 shade = mix(shadow_tint * 0.35, vec3(1.0), lit);
	DIFFUSE_LIGHT += LIGHT_COLOR * shade / PI;
	// luz do outro lado da copa atravessando as folhas
	DIFFUSE_LIGHT += BACKLIGHT * clamp(-ndl, 0.0, 1.0) * ATTENUATION * LIGHT_COLOR / PI;
}
