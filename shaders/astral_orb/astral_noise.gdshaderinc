// Ruído 3D compartilhado pelos shaders do Orbe Astral.
float ao_hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float ao_noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(ao_hash(i + vec3(0, 0, 0)), ao_hash(i + vec3(1, 0, 0)), f.x),
			mix(ao_hash(i + vec3(0, 1, 0)), ao_hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(ao_hash(i + vec3(0, 0, 1)), ao_hash(i + vec3(1, 0, 1)), f.x),
			mix(ao_hash(i + vec3(0, 1, 1)), ao_hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float ao_fbm(vec3 p) {
	return 0.6 * ao_noise(p) + 0.3 * ao_noise(p * 2.03 + 7.1) + 0.1 * ao_noise(p * 4.1 + 3.3);
}
