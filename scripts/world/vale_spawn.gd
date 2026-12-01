extends RefCounted
## Nascimento seguro no Vale (Release B): personagem salvo no mundo antigo que ficaria ENTERRADO no relevo novo do
## .vhm. O chão antigo do Vale era um plano em y = 0 até ±1,3 × half, com os morros rebaixados 0,25 m e a serra da
## borda sem colisão; o novo é o .vhm inteiro (morros sem rebaixar, serra com colisão). Medido na auditoria da
## Release B (física real, cápsula do jogador): até ~0,35 m abaixo do chão a cápsula volta para cima sozinha; de
## 0,35 a ~1,5 m fica presa embaixo do terreno (acima de −25 m, então o resgate de queda do player.gd não pega);
## acima disso cai e volta ao nascimento. Plano interno, Pântano, Geleira, Vulcão, dungeons e Arena não mudam.
##
## Regra (resolve): só mexe em quem está com os pés abaixo do chão novo (mais que TOLERANCE); nunca abaixa.
##   - fora do .vhm (outro mapa, dungeon, Arena, sem posição): não muda;
##   - acima do chão (ou até TOLERANCE abaixo): não muda — inclusive na serra nova, onde dá para ficar em pé;
##   - enterrado dentro de ±half da origem do Vale: sobe para o repouso da cápsula + LIFT no mesmo x, z;
##   - enterrado além de ±half (serra da borda, fora do vale jogável): vai para o ponto de nascimento.
## A altura vem do vale_heightmap.height_at, a mesma grade e os mesmos dois triângulos da HeightMapShape3D da
## colisão (conferido por raio na I4 Fase B); a cápsula conta pela área inteira, não só pelo centro.

const RADIUS := 0.35      ## raio da cápsula do jogador (player.gd)
const LIFT := 0.2         ## folga acima do chão, a mesma do nascimento dos monstros (world._spawn) e do ValeFallGuard
const TOLERANCE := 0.05   ## pés até 5 cm abaixo do repouso: não mexe (a física resolve; evita mover quem está em pé)
## Anéis da área da cápsula (fração do raio) onde a altura é lida: 1 + 4 × 32 = 129 leituras, uma vez no nascimento.
## Com 3 anéis de 12 pontos o repouso numa crista íngreme (maciço SO) saía 5,7 cm abaixo do medido por raio.
const RINGS := [0.0, 0.25, 0.5, 0.75, 1.0]
const RING_POINTS := 32


## Altura dos PÉS de uma cápsula vertical de raio RADIUS apoiada no chão do .vhm em (x, z): o maior valor de
## (chão − queda do hemisfério de baixo) na área da cápsula. NAN fora do mapa de altura.
static func rest_height(vhm, x: float, z: float) -> float:
	var best := -INF
	for f: float in RINGS:
		var rho := RADIUS * f
		var drop := RADIUS - sqrt(RADIUS * RADIUS - rho * rho)
		var n := 1 if f == 0.0 else RING_POINTS
		for k in n:
			var a := TAU * k / n
			var h: float = vhm.height_at(x + cos(a) * rho, z + sin(a) * rho)
			if is_nan(h):
				return NAN
			best = maxf(best, h - drop)
	return best


## Onde o personagem salvo em `pos` deve nascer. `vhm` = mapa de altura do Vale (null = sem .vhm: não mexe),
## `origin`/`half` = centro e meia largura do Vale, `fallback` = ponto de nascimento do Vale.
## Devolve {"pos": posição a usar, "action": "keep" | "lift" | "spawn", "below": quanto os pés estavam abaixo (m)}.
static func resolve(pos: Variant, vhm, origin: Vector3, half: float, fallback: Vector3) -> Dictionary:
	var keep := {"pos": pos, "action": "keep", "below": 0.0}
	if vhm == null or not (pos is Vector3) or not (pos as Vector3).is_finite():
		return keep
	var p: Vector3 = pos
	var rest := rest_height(vhm, p.x, p.z)
	if is_nan(rest):
		return keep
	var below := rest - p.y
	keep.below = below
	if below <= TOLERANCE:
		return keep
	if maxf(absf(p.x - origin.x), absf(p.z - origin.z)) > half:
		return {"pos": fallback, "action": "spawn", "below": below}
	return {"pos": Vector3(p.x, rest + LIFT, p.z), "action": "lift", "below": below}
