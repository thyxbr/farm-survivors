extends RefCounted
## Cenários de referência das medições do servidor (Etapa 2, Passo 1). Usado pela carga sintética
## (server_metrics.gd) e pelos clientes de medição (tools/net_bench/bench_bot.gd), para os dois porem os jogadores
## nos mesmos lugares. Só lê coordenadas do mundo de hoje: não muda mapa nenhum.
##   spread   espalhados pelo Vale e pelos três mapas de fora
##   region   todos no Vale, fora da vila (campos, ruínas, cemitério)
##   city     todos dentro da cerca da vila de Valdoria (zona da guarda: os monstros não entram)
##   combat   todos na Toca dos Goblins, batendo nos monstros
##   dungeon  todos no Covil das Raízes (dg_bosque), batendo nos monstros

const NAMES := ["spread", "region", "city", "combat", "dungeon"]


## [[centro, raio do passeio], ...]; o jogador i usa o ponto i % tamanho.
static func anchors(scenario: String) -> Array:
	match scenario:
		"city":
			return [[Vector3(0, 0, 74), 22.0]]
		"region":
			return [[Vector3(0, 0, -40), 85.0]]
		"combat":
			return [[Vector3(86, 0, 0), 8.0]]
		"dungeon":
			return [[Regions.arrive_point("dg_bosque") + Vector3(0, 0, -20), 10.0]]
		_:
			return [[Vector3(0, 0, -6), 15.0], [Vector3(86, 0, 0), 12.0], [Vector3(-90, 0, -88), 12.0],
				[Vector3(90, 0, -88), 12.0], [Vector3(0, 0, -110), 15.0],
				[Regions.at("bosque", Vector3(0, 0, 16)), 12.0], [Regions.at("mina", Vector3(0, 0, 20)), 12.0],
				[Regions.at("pico", Vector3(0, 0, 25)), 12.0]]


static func fights(scenario: String) -> bool:
	return scenario in ["combat", "dungeon"]
