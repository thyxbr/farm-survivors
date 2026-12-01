# Etapa 2, Passo 2: área de interesse (AOI) dos monstros

Data: 28/11/2026. Situação: **implementado e medido, aguardando a sua avaliação. Sem commit, push, merge nem rebase.**

Escopo: só os **monstros**. A visibilidade entre jogadores (relay de estado, eventos, `look`, título, chat) **não
mudou**. Não foram feitos: AOI de jogadores, visibilidade social, streaming, migração de mapas, Jolt, IA, aggro,
dano, loot, respawn, spawn, buffs, grupo, dungeons, coordenadas, física nem `MAX_PLAYERS` (continua 8).

Como ler: **(medido)** vem de um arquivo em `resultados_passo2/`. **(estimativa)** é conta feita a partir de um
valor medido. **(hipótese)** é um valor de partida ainda não validado.

---

## 1. Isolamento

| Item | Valor |
|---|---|
| Worktree | `D:\Projeto Godot\farm-survivors\.claude\worktrees\aoi-monstros-valdoria-79ff30` |
| Branch | `claude/aoi-monstros-valdoria-79ff30` |
| Base | `d0768e3` (o `3c7dd59` da instrumentação + a proposta). A branch estava em `50d3213`, o pai direto do `3c7dd59`: com a sua autorização, foi feito `git merge --ff-only d0768e3` só nesta branch (avanço rápido, sem commit de merge) |
| Outras branches e worktrees | não tocados |

## 2. Auditoria da replicação de monstros (Passo 2.1)

### 2.1 Mensagens

| Mensagem | Sentido | Canal | Antes | Agora |
|---|---|---|---|---|
| `_enemy_spawned` | servidor → cliente | confiável | a todos os prontos, no nascimento e no `_client_ready` (os ~380 de uma vez) | só a quem está perto: no nascimento (`EnemyInterest.offer`) ou quando entra no conjunto |
| `_enemy_snapshot` | servidor → cliente | `unreliable_ordered`, canal 2, 20/s | um pacote com **todos** os monstros vivos, igual para todos | **um por jogador**, só com as linhas do conjunto dele; conjunto vazio = sem pacote |
| `_enemy_hit_fx` | servidor → cliente | confiável | a todos | a quem tem o monstro |
| `_enemy_died` / `_enemy_guarded` / `_enemy_gone` | servidor → cliente | confiável | a todos | a quem tem o monstro; depois ele sai de todos os conjuntos |
| **`_enemy_unseen(ids)`** (novo) | servidor → cliente | confiável | não existia | monstros que **saíram** do conjunto (longe, teleporte) ou que o servidor apagou sem aviso: a réplica é apagada sem efeito |
| `_hit_enemy`, `_apply_status`, `_taunt_enemy` | cliente → servidor | confiável | sem mudança | sem mudança (a conferência continua no servidor: `HitGuard`, zona, alcance) |
| `_request_boss` | cliente → servidor | confiável | sem mudança | sem mudança (ver 6.3) |
| `_kill_reward`, `_you_were_hit/chilled/webbed`, `_shake` | servidor → cliente | – | por jogador | sem mudança |

### 2.2 Ciclo de vida no cliente

- **Criação:** só em `_enemy_spawned`. Se o `net_id` já existe em `Network.enemies`, ignora: é a proteção contra
  duplicata que já existia, e a AOI se apoia nela.
- **Atualização:** `_enemy_snapshot` aplica as linhas cujos ids o cliente tem e **ignora as que não tem**. Isso
  torna inofensivo um snapshot que chega antes do spawn ou depois do sumiço (canais diferentes, sem ordem entre
  si).
- **Monstro sem atualização:** antes não acontecia (todos vinham sempre). A réplica longe da câmera já ficava
  parada (`FAR_STILL` 60 m) e escondida (`FAR_HIDE` 110 m). Agora, fora do conjunto, ela é **apagada** pelo
  `_enemy_unseen`. O raio de entrada (120 m) fica acima do `FAR_HIDE`, então o monstro chega antes de aparecer.
- **Morte:** `_enemy_died` → `die_visual` (cacos e `queue_free`). Despawn: `_enemy_gone` → `gone_fx` e
  `queue_free`.
- **IDs:** `net_id` vem de um contador do servidor (`_next_enemy_id`) e **nunca é reaproveitado**. O respawn é um nó
  novo com id novo. Sair e voltar ao conjunto manda o spawn de novo **com o mesmo id**.

### 2.3 Teleporte, troca de mapa e reconexão

- Teleporte, carruagem e porta de dungeon são decididos no cliente. O servidor só percebe no próximo
  `_player_state`. A "zona" de rede continua `"world"` (os mapas estão todos na mesma cena).
- **Agora:** um salto de mais de `aoi_jump` (30 m, hipótese) entre dois estados, ou o primeiro estado depois de
  entrar no mundo, marca o jogador para **refazer o conjunto no mesmo quadro**. Ele recebe o `_enemy_unseen` do
  lugar velho e os spawns do novo.
- **Reconexão ou troca de personagem:** peer novo. `_drop_player` e `server_set_zone` esquecem o conjunto. O
  cliente montou um mundo novo (com `Network.enemies` vazio) e recebe de novo o que está perto.

### 2.4 Dependências com o combate (nenhuma lógica mudou)

| Sistema | Depende do que o cliente vê? | Observação |
|---|---|---|
| IA, aggro, perseguição (`_nearest_player`) | não | roda no servidor sobre as réplicas de todos os jogadores |
| Dano (`_hit_enemy`) | só o cliente acerta o que tem | o cliente só acerta a até `HitGuard.MAX_RANGE` (45 m), bem dentro dos 120 m |
| XP, loot, missão (`server_enemy_killed`) | não | pelos `contributors` e pelo grupo, como antes. O `_kill_reward` vai ao jogador |
| Respawn e spawn (`world._process`) | não | inalterados. O monstro novo é oferecido a quem está perto |
| Combate à distância | sim, por isso há o **combate pegajoso** | quem acertou o monstro (`contributors`), ou quem ele persegue, ataca ou caça cavando (`_tgt` + estado), o mantém até 220 m |
| Horda | sim | monstro da Horda fica com a equipe da partida (`horde_run.team`) até 220 m. A arena tem 31 m de raio |

## 3. Estrutura espacial (Passo 2.2)

`scripts/server/interest_grid.gd` (`InterestGrid`, puro):

- Uma célula quadrada de `cell` metros no plano x/z. A chave é `Vector2i(floor(x/cell), floor(z/cell))` num
  `Dictionary`, e a célula vazia é apagada. Funciona com as coordenadas de hoje (mapas a 800 m uns dos outros,
  Arena em z = −1000, dungeons em x = −800) **sem tamanho fixo de mundo e sem migrar mapa nenhum**.
- `put` (insere ou move; devolve se trocou de célula), `remove`, `candidates(p, r)` (células que tocam o
  quadrado do raio) e `within(p, r)`. Cada id fica em uma célula só (`_cell_of`), sem referência duplicada.
- As posições dos monstros são lidas **a 5 Hz** (no ciclo da AOI): isso é O(monstros) por ciclo, e não
  O(jogadores × monstros).

**A célula de 64 m foi mantida.** Com o raio de entrada de 120 m, a busca toca de 4 × 4 a 5 × 5 células, e a área
consultada fica umas 2,3 vezes maior que o círculo. Com 32 m seriam até 9 × 9 = 81 células por busca, para 1,8
vezes. Com 128 m seriam até 3 × 3 células, para 3,3 vezes. Com uns 40 a 100 monstros por mapa, as três dão conta.
64 m é o meio-termo, e o tempo medido do refresh está na seção 7.

## 4. Regra de relevância (Passo 2.3)

`scripts/server/enemy_interest.gd` (`EnemyInterest`, puro: ids, posições e peers, sem nós nem RPC).

| Parâmetro | Valor de partida | Argumento do servidor | Por quê |
|---|---|---|---|
| Célula | 64 m (hipótese) | `--aoi-cell=` | seção 3 |
| Entra a menos de | 120 m (hipótese) | `--aoi-enter=` | acima do `FAR_HIDE` (110 m) da réplica |
| Sai a mais de | 140 m (hipótese) | `--aoi-exit=` | histerese de 20 m: sem entra-e-sai na borda |
| Em combate, sai a mais de | 220 m (hipótese) | `--aoi-combat=` | luta à distância e fuga não fazem o monstro sumir |
| Refresh dos conjuntos | 5 Hz (hipótese) | `--aoi-hz=` | a 8,6 m/s (o máximo de hoje), são 1,7 m por ciclo |
| Salto = teleporte | 30 m (hipótese) | `--aoi-jump=` | refaz o conjunto no mesmo quadro |
| Desligar | – | `--aoi=off` | comportamento antigo, para comparar no mesmo build |
| Diagnóstico | – | `--aoi-debug` | imprime cada entrada e saída |

- **Distância:** no plano x/z.
- **Mapa e região:** os mapas ficam a 600 m ou mais uns dos outros, acima de qualquer raio, então a distância já
  os separa. **Não há regra de região.** No continente contíguo isso continua certo: os monstros da região vizinha
  perto da fronteira devem ser vistos.
- **Estado:** morto, despachado ou apagado sai na hora. Morto nunca entra. Dormindo entra normalmente (ele é
  visível no cliente).
- **Decisão só no servidor.** O cliente não manda nada da AOI.

## 5. Replicação (Passo 2.4)

Fluxo no servidor (`network.gd`):

```
_physics_process (60 Hz)
  ├─ a cada 1/aoi_hz s: _aoi_update(true)
  │     grade ← posição de cada monstro vivo
  │     para cada jogador pronto com posição: refresh → spawns de quem entrou, 1 _enemy_unseen com quem saiu
  ├─ se alguém saltou ou acabou de entrar: _aoi_update(false), só para ele
  └─ a cada 1/20 s: _send_enemy_snapshot_aoi
        cada linha é montada uma vez por envio (mesmo com vários jogadores vendo o monstro)
        cada jogador recebe só as linhas do conjunto dele
server_register_enemy → offer (quem está perto recebe já)
killed / guard / despawn → avisa quem tinha → untrack (sai de todos os conjuntos)
unregister (nó apagado sem aviso) → _enemy_unseen para quem ainda tinha
```

| Caso | Como é tratado |
|---|---|
| Entra na AOI | `_enemy_spawned` (confiável) e, em seguida, as linhas no snapshot dele |
| Dentro da AOI | linhas no snapshot por jogador, 20/s |
| Sai da AOI | um `_enemy_unseen` com todos os ids que saíram no ciclo; a réplica é apagada sem efeito |
| Morte e guarda | `_enemy_died` ou `_enemy_guarded` só para quem o tinha, e então sai de todos os conjuntos (sem sumiço depois da morte) |
| Despawn | `_enemy_gone` para quem o tinha, e sai dos conjuntos antes do `unregister` (sem mensagem dupla) |
| Respawn | nó novo, `net_id` novo: oferecido a quem está perto |
| Reentrada do monstro | spawn de novo com o mesmo id. O cliente já apagou o anterior, então não duplica |
| Reentrada do jogador | o mesmo refresh |
| Teleporte | salto de mais de 30 m: refaz no mesmo quadro |
| Reconexão | conjunto esquecido, e o peer novo recebe de novo o que está perto |
| Nó apagado sem aviso (fim da Horda, saída de cena) | `_enemy_unseen` a quem tinha. **Antes, a réplica ficava parada no cliente.** É uma correção que vem junto |

Garantias:

- **Sem duplicata:** cada conjunto é um `Dictionary`, e o cliente ignora um spawn de id que já tem.
- **Sem fantasma:** sair, teleportar, morrer, sumir ou ser apagado gera exatamente um aviso a quem tinha.
- **Servidor autoritativo:** o cliente não decide nada.
- **IDs consistentes:** os mesmos ids para todos os jogadores.
- **Combate independente da visibilidade dos outros:** a IA e o dano não olham os conjuntos.

## 6. Preservação do gameplay (Passo 2.5)

### 6.1 O que não mudou

IA, aggro, dano, combate, loot, respawn, spawn, buffs, grupo, dungeons, mapas, coordenadas e física: **nenhuma
linha foi alterada** nesses sistemas. Os arquivos tocados são `network.gd` (replicação), `server_metrics.gd`
(medição), dois scripts puros novos, testes e a ferramenta de benchmark.

### 6.2 Mudanças de protocolo

- RPC novo `_enemy_unseen`. O cliente e o servidor já têm de ter a mesma versão (o servidor recusa outra), então
  não há cliente antigo falando com o servidor novo.

### 6.3 Efeitos colaterais no cliente (identificados; nenhum muda regra)

| Onde | O que acontece agora | Impacto |
|---|---|---|
| `world._king_alive` (missão do Rei Goblin) | longe das ruínas, o cliente não vê o rei e pede `_request_boss` a cada 4 s | nenhum: o servidor ignora o pedido se o rei já existe. Custa 1 RPC pequeno a cada 4 s, só com a missão ativa |
| `dungeon_door.boss_alive` (portal da sala do chefe) | o portal fica "aberto" no cliente enquanto o chefe está fora da AOI | o portal fica dentro da sala, e quem está na sala vê o chefe (sala < 120 m). Visual só para quem está longe |
| `world._scan_boss`, `hud` (barra do chefe), `Music` | todos usam 40 a 60 m | dentro da AOI |
| Mira e habilidades (grupo `"enemies"`) | só acham monstros perto | todas têm alcance menor que 120 m |
| `village_guard` (flecha da guarda, visual) | só anima contra monstros na AOI | visual |

### 6.4 Testes que supunham o mundo inteiro

O `net_test` procura monstros em `Network.enemies` (o slime mais perto, o goblin dourado...). Em todos os casos o
jogador já está perto ou é levado para lá antes, então continuou funcionando. **Uma exceção:** no teste da Toupeira
(`_test_burrow`), a Ana ia para `Toupeira + 40 m em x`. Esse ponto fica fora da borda da Geleira, a Ana caía e voltava ao
ponto de nascimento da vila `(0, 0, 116)` (visto no log do servidor com `--aoi-debug`). Antes ela continuava
recebendo a Toupeira de lá. Com a AOI, a réplica sai, como deve. **O teste foi ajustado para se afastar 40 m em
direção ao centro da Geleira.** A conferência dele (a réplica emerge) não mudou.

## 7. Benchmark (Passo 2.7)

**Método:** o mesmo do Passo 1, com as mesmas ferramentas (`tools/net_bench/run_bench.ps1`, `bench_bot`,
`server_metrics.gd`), a mesma máquina (Ryzen 5 5500X3D, Windows 11, Godot 4.7.2, loopback), 20 s de aquecimento e
60 s de coleta, e uma execução por cenário. A base é o checkpoint `3c7dd59` (`docs/mundo/etapa2/resultados/`). Os
números novos estão em `resultados_passo2/`. As duas colunas da tabela-resumo (`resultados_passo2/tabela_resumo.txt`)
saem da mesma fórmula (`tools/net_bench/summarize.ps1`). Há também um A/B no mesmo build (`--aoi=off`).

### 7.1 Rede com 8 clientes reais (medido)

| Cenário | Saída por jogador (ENet ÷ prontos), base → AOI | Recebido pelo bot | Pacotes/s do bot | Monstros no cliente | Saída total do servidor | RTT do bot |
|---|---|---|---|---|---|---|
| `city` | 331 → **77 KB/s** (−77 %) | 338 → 77 KB/s | 361 → 201 | 377 → 77 | 1.957 → 595 KB/s | 35 → 23 ms |
| `combat` | 338 → **66 KB/s** (−81 %) | 337 → 66 KB/s | 382 → 163 | 372 → 65 | 2.306 → 382 KB/s | 35 → 23 ms |
| `dungeon` | 360 → **37 KB/s** (−90 %) | 354 → 36 KB/s | 363 → 140 | 396 → 33 | 2.097 → 209 KB/s | 42 → 23 ms |
| `region` | 349 → **95 KB/s** (−73 %) | 310 → 88 KB/s | 357 → 207 | 377 → 94 | 2.219 → 697 KB/s | 114 → 68 ms |
| `spread` | 366 → **87 KB/s** (−76 %) | 183 → 41 KB/s | 237 → 167 | 375 → 73 | 1.198 → 332 KB/s | 97 → 81 ms |
| A/B `city`, `--aoi=off` | 336 KB/s | 339 KB/s | 382 | 377 | 2.322 KB/s | 34 ms |

- **Por tipo de mensagem** (medido, payload): no `city`, o snapshot caiu de 1.873 KB/s (97,7 %) para 509 KB/s
  (86 %). O relay de jogadores não mudou de natureza (82 KB/s, 14 %, com 7,7 prontos em média contra 5,9 na base).
  O `_enemy_spawned` em regime fica entre 0,4 e 1,5 KB/s, e o `_enemy_unseen` entre 0,04 e 5,7 mensagens/s (a
  maior no `region`, onde os bots andam em círculo de 85 m).
- **Snapshot por jogador:** 33 a 94 linhas, de 1,5 a 4,1 KB (2 a 3 fragmentos do ENet), contra 16,4 a 17,4 KB (12 a
  13 fragmentos) antes.
- **Snapshots por segundo no bot:** 20/s em `city`, `combat` e `dungeon`. No `region` (18,9/s) e no `spread`
  (9,7/s) o servidor está em espiral de física, como na base (10,7/s). A AOI não resolve isso (seção 7.3).
- **O A/B no mesmo build** reproduz a base (336 contra 331 KB/s por jogador). Desligada, a AOI não muda nada.

### 7.2 Estabilidade dos clientes (medido)

Quedas no meio da execução (antes dos 40 s; as de 54 a 58 s são o servidor fechando no fim, como no Passo 1):

| | `city` | `combat` | `dungeon` | `region` | `spread` | Total |
|---|---|---|---|---|---|---|
| Base `3c7dd59` | 2 | 1 | 2 | 1 | 2 | **8** |
| AOI | 0 | 2 | 2 | 0 | 0 | **4** |
| A/B `--aoi=off` | 1 | | | | | |

**As quedas caíram, mas não acabaram.** Elas continuam aparecendo perto de t ≈ 8 s e t ≈ 31 a 36 s, com e sem
AOI, já com pacotes de 2 a 3 fragmentos. A suspeita do Passo 1 (o pacote de 12 fragmentos) **não explica tudo**.
A causa continua não isolada (suspeita: 9 processos do Godot disputando 6 núcleos e o cliente headless de medição).

### 7.3 CPU do servidor

Com bots reais (medido, inflado pela disputa com os 8 bots na mesma máquina), quadro médio e p99, base → AOI:
`city` 22,5/46,6 → 22,7/33,4 ms; `combat` 31,9/50,8 → 22,0/31,1; `dungeon` 27,1/45,0 → 20,7/30,7; `region`
34,8/56,8 → 35,2/50,8; `spread` 35,5/48,4 → 33,9/44,7. CPU do processo: 73 a 97 % de um núcleo nos dois. A
montagem do snapshot (todos os jogadores juntos) caiu de 1,8 a 2,3 ms para 0,5 a 1,5 ms por envio.

Custo da AOI (medido pelo coletor, `refresh_us` = um ciclo completo da AOI, a 5 Hz):

| Observadores | Refresh (ms por ciclo) | Montar os snapshots (ms por envio, a 20/s) | Estimativa: % de um núcleo |
|---|---|---|---|
| 0 (só a grade com ~380 monstros) | 0,50 | 0,006 | 0,3 % |
| 8 bots reais | 1,1 a 2,0 | 0,5 a 1,5 | 1 a 4 % |
| 8 sintéticos | 0,8 a 1,2 | 0,2 a 1,3 | 0,5 a 3 % |
| 20 sintéticos | 1,1 a 2,2 | 0,3 a 1,5 | 1 a 4 % |
| 50 sintéticos | 2,1 a 4,7 | 0,7 a 2,3 | 2 a 7 % |
| 100 sintéticos | 3,6 a 8,8 | 1,2 a 3,4 | 4 a 11 % |

(Nos sintéticos nada é mandado: falta o custo do `rpc_id`. O real deve ser maior.)

Quadro médio com carga sintética, base → AOI (ms, medido). **Sem espiral** (8 e 20 jogadores, fora do `region` com
20 e do `spread`), a diferença fica entre −3,6 e +0,5 ms: 8 `city` 12,2 → 11,2, 8 `combat` 13,1 → 11,4, 8 `region`
20,6 → 17,0, 20 `city` 15,8 → 15,7, 20 `dungeon` 17,5 → 16,9, **20 `combat` 16,0 → 16,5** (a única acima). **Com
50 e 100 jogadores**, a AOI soma de **1,1 a 9,6 ms** ao quadro (50 `spread` +1,1; 100 `combat` +6,7; 100 `region`
61,9 → 71,5, +9,6), num servidor que **já estava em espiral na base** (8 passos por quadro nos dois). Em espiral, o
quadro mistura vários passos de física, então essa diferença é um indicador, não o custo exato. **Com 20 no
`region`, a espiral continuou** (8,00 → 7,03 passos/quadro). Uma execução por cenário, sem medir a variação.

**A AOI não tira o gargalo de CPU.** Os monstros acordados e as réplicas de jogador continuam lá, como o Passo 1
previu: com 50 ou mais, tudo entra em espiral, com ou sem AOI.

**Tamanho da célula** (100 sintéticos no `spread`, uma execução de cada): refresh de 7,55 ms (32 m), **6,98 ms
(64 m)** e 7,23 ms (128 m). As diferenças são pequenas, e 64 m ficou como está.

### 7.4 Banda por jogador com mais jogadores

A AOI faz a banda de monstros **depender do lugar, não do total do mundo**. Payload que a AOI mandaria a cada
réplica sintética (medido como conta de bytes, sem ENet; o fator ENet/payload medido é 1,02):

| Cenário | Linhas por jogador | Payload de monstros por jogador (8 / 20 / 50 / 100 jogadores) |
|---|---|---|
| `dungeon` | 33 | 28,7 / 28,7 / 28,7 / 28,7 KB/s |
| `combat` | 54 a 56 | 46,9 / 46,5 / 46,8 / 48,1 KB/s |
| `spread` | 73 a 75 | 62,9 / 64,5 / 64,6 / 64,8 KB/s |
| `city` | 76 | 65,5 / 66,0 / 65,7 / 65,8 KB/s |
| `region` | 93 a 96 | 80,1 / 81,5 / 82,4 / 83,1 KB/s |

- Antes: 335 a 479 KB/s por jogador, crescendo com N (estimativa do Passo 1). Agora a parte dos monstros **fica
  constante com N**. O que cresce com N é o relay de jogadores, que esta fase não mexe.
- **Meta do Documento do Mundo (≤ 48 KB/s por jogador):** só a dungeon e o combate ficam nela, e isso só com os
  monstros. No `city`, os ~76 monstros a menos de 120 m são os dos campos em volta da cerca (eles não entram na
  vila, mas ficam no raio).
- Estimativa de total com 100 jogadores, só monstros: 100 × 28,7 a 83,1 KB/s ≈ 2,8 a 8,1 MB/s (MB = 1.048.576
  bytes, a unidade do Passo 1), contra 46,8 MB/s antes (estimativa do Passo 1, que somava o relay).
- **Isto não é teste com 100 jogadores.** As réplicas sintéticas não são peers: o número é a soma dos bytes que a
  AOI montaria para elas (snapshot medido de verdade; spawn contado com um tamanho fixo estimado de 60 + 8 bytes,
  abaixo dos ~116 bytes medidos com os bots, então essa parte está subestimada, mas o spawn é menos de 1 % do total;
  acerto e morte ficam de fora). Não passa pelo ENet nem por cliente nenhum.

### 7.5 Rajada de entrada (medido)

- Os spawns de monstro na entrada passaram de ~380 por jogador para os do raio (33 a 96), e o `_enemy_spawned`
  ficou entre 1,5 e 7,5 KB/s durante a entrada dos 8 bots.
- **A rajada de entrada que sobra não foi atribuída à AOI de monstros:** é um achado à parte, na seção 7.7.

### 7.7 Achado separado: tráfego não instrumentado na entrada dos jogadores (NÃO investigado)

**O achado (medido).** Nas amostras do aquecimento, enquanto os bots conectam, o servidor manda **cerca de 2,3 MB/s
pelo ENet sem nenhuma mensagem instrumentada**, com e sem a AOI:

| Execução | Amostra | Conectados | Prontos | Payload instrumentado | ENet medido | Pacotes/s | Quadro máx. |
|---|---|---|---|---|---|---|---|
| Base `real8_city` | t = 10 s | 2 | 0 | 0 KB/s | 2.119 KB/s | 1.570 | 223 ms |
| Base `real8_region` | t = 10 s | 2 | 0 | 0 KB/s | 2.332 KB/s | 1.728 | 196 ms |
| AOI `aoi_real8_city` | t = 10 s | 3 | 0 | 0 KB/s | 2.293 KB/s | 1.699 | 193 ms |
| AOI `aoi_real8_region` | t = 10 s | 3 | 0 | 0 KB/s | 2.249 KB/s | 1.667 | 193 ms |
| `--aoi=off` `off_real8_city` | t = 10 s | 3 | 0 | 0 KB/s | 2.295 KB/s | 1.702 | 210 ms |
| Base e AOI | t = 15 s | 4 a 6 | 1 ou 2 | 29 a 133 KB/s | 2.511 a 2.977 KB/s | 1.955 a 2.370 | 192 a 247 ms |

(KB = 1.024 bytes; os números vêm das linhas com `"warmup": true` dos `.jsonl`.)

**Contexto da medição.** São os mesmos 8 bots reais de antes, entrando um a cada 1,5 s. O valor sai do
`HOST_TOTAL_SENT_DATA` do ENet, numa janela de 5 s, em loopback, na mesma máquina, numa execução por cenário. O
"payload instrumentado" só cobre as mensagens com gancho do Passo 1 (monstros, relays e chat). **Na janela com
nenhum jogador pronto há de 2 a 3 conectados.** Com 4 a 6 conectados, já há 1 ou 2 prontos, e o tráfego não
instrumentado (ENet menos payload) continua entre 2.446 e 2.883 KB/s.

**O que se pode dizer.**
- O tráfego **aparece na mesma faixa na base, com a AOI e com `--aoi=off`**, e **antes de qualquer jogador estar pronto**,
  quando nenhum monstro é mandado a ninguém (o `_enemy_spawned` só sai para quem já está pronto). **Não vem da AOI
  de monstros.**
- O Passo 1 atribuiu a rajada de entrada aos ~380 `_enemy_spawned` de cada jogador. Essa explicação **não se
  sustenta como causa principal**. Os 380 spawns somariam uns 44 KB por jogador (estimativa: 380 × ~116 bytes, o
  tamanho médio medido), muito abaixo de 2,3 MB/s sustentados por 5 s.

**O que NÃO se sabe.**
- **A causa não foi isolada.** Login (`_register`, lista e seleção de personagem), carregamento do mundo
  (`_accepted`, `_client_ready` e os envios em volta), `Econ` (estado do personagem, itens esgotados), `Hub`,
  `Weather`, `Party`, `Social` e retransmissões do ENet são **hipóteses**, não conclusões. Nenhuma foi medida.
- Também não se sabe se o tráfego escala com o número de jogadores entrando juntos, nem se ele contribui para as
  quedas de bot da seção 7.2.

**Encaminhamento.** A investigação fica para uma **fase separada** (instrumentar as mensagens que o Passo 1 deixou
de fora). Nada disso foi investigado nem corrigido no Passo 2.

### 7.6 Memória

Working Set de 577 a 606 MB, igual à base (564 a 599 MB). A memória dos conjuntos e da grade é irrelevante perto
disso (estimativa: ~400 ids na grade e 8 conjuntos de até 115 ids).

## 8. Testes (Passo 2.6)

| Teste | Resultado |
|---|---|
| Unitários (`tests/unit/run.gd`) | **726 testes, 0 falhas** (707 de antes + 19 novos). As mensagens "Identifier not found: ItemDB/Network" são as mesmas do Passo 1, §12.4 |
| `test_interest_grid.gd` (novo, 6) | inserir e consultar, remover, cruzar células sem duplicar, coordenadas negativas (Arena, dungeons), a busca por células não perde ninguém do raio, altura ignorada |
| `test_enemy_interest.gd` (novo, 13) | os itens 1 a 14 pedidos (ver 8.1) |
| Multiplayer (`net_test`, servidor + Ana + Beto, como no CI) | **Ana 245 PASS, Beto 197 PASS, 0 falhas** (eram 240 e 196: +5 checagens da AOI). Uma execução anterior teve a falha de relógio do Beto (−3,0 s), a mesma conhecida e intermitente do Passo 1, §12.3 |
| Smoke mundo (solo) | **Intermitente, causa não isolada.** Neste worktree, 5 execuções: 3 com 852 PASS e 0 falhas, e 2 com 756 PASS e 32 falhas. Na base `d0768e3` (exportada com `git archive` para a pasta temporária), 3 execuções: 2 com 852 PASS e 0 falhas, e 1 com 851 PASS e 1 falha diferente ("cota de malha recebida"). Nas 2 que falharam, o jogador solo **morre** antes do teste do cajado, e a tela de morte (`pause_menu`, `mode = "death"`) prende as 32 checagens seguintes (cajado, cetro, escudo, Banquete). As duas foram de dia no jogo, mas forçando a mesma hora (`--clock-offset`), este worktree e a base passaram (852/0 cada): não é a hora. A AOI não roda no solo: todo o código novo do `network.gd` fica atrás de `is_server()` ou de `aoi != null`, e os monstros solo têm `net_id = 0`. Isso é análise do código, não prova; a falha não foi reproduzida na base. Nenhum teste foi alterado |
| Smoke sistemas (solo) | 312 PASS, 0 falhas |
| Vila (solo) | 65 PASS, 0 falhas |

### 8.1 Cobertura dos itens pedidos

| # | Item | Onde |
|---|---|---|
| 1, 2 | Perto recebe, longe não | `test_near_player_gets_relevant_far_does_not`; `net_test` "AOI (entrada)": 37 monstros, o mais longe a 119 m |
| 3, 4 | Entra e sai (histerese) | `test_enter_and_leave`, `test_rule_hysteresis` |
| 5 | Cruzar células | `test_crossing_cells_keeps_membership`, `test_crossing_cells_moves_reference` |
| 6, 7 | Em combate e perseguindo não somem | `test_combat_is_sticky`, `test_combat_of_one_player_does_not_hold_the_other` |
| 8 | Morte e despawn | `test_untrack_returns_viewers_and_cleans`; no `net_test`, os slimes mortos pelo servidor ("slime morreu em todos") |
| 9 | Respawn | `test_respawn_is_offered_to_nearby_only` |
| 10 | Reentrada sem duplicata | `test_reentry_is_single`; `net_test` "AOI (volta da Geleira)": 81 monstros, 0 repetidos |
| 11 | Teleporte sem fantasma | `test_teleport_leaves_no_ghosts`; `net_test` "AOI (teleporte para a Geleira)": 56 monstros, o mais longe a 108 m |
| 12 | Reconexão | `test_reconnect_resends`; `net_test` "AOI (reconexão)": 38 monstros, 0 inválidos |
| 13, 14 | Dois jogadores longe e perto | `test_two_players_far_and_near`; `net_test`: Ana e Beto lado a lado no grupo, alvo combinado por `net_id` |
| 15 | Os testes existentes | tabela acima. Um ajuste no `net_test` (seção 6.4) |

## 9. Problemas encontrados

1. **A instrumentação não estava nesta branch.** Resolvido com o avanço rápido autorizado (seção 1).
2. **O teste da Toupeira supunha replicação global** (seção 6.4). Achado com `--aoi-debug`; o teste foi ajustado.
3. **O snapshot ainda passa do MTU** com mais de uns 31 monstros por jogador (o Godot avisa "Sending 1640 bytes
   unreliably which is above the MTU"). Com 33 a 96 linhas, são 2 a 3 fragmentos. A quantização (roadmap, passo
   11) ou a taxa por distância resolvem isso. Não foi feito.
4. **A rajada de entrada não é explicada pelos monstros** (achado separado, seção 7.7, não investigado).
5. **As quedas de bot continuam**, em menor número (seção 7.2).
6. Scripts `.ps1` gravados sem BOM estragam o caminho com "Área" no PowerShell 5.1. Os desta etapa têm BOM.

## 10. Limitações

- `MAX_PLAYERS = 8` não mudou. Com 20, 50 e 100 jogadores, a banda é **conta de bytes** (sem ENet), e a CPU é
  medida com réplicas que não são peers (falta o custo do `rpc_id` por jogador).
- Bots e servidor na mesma máquina; loopback, sem latência nem perda de verdade; só Windows; uma execução por
  cenário.
- **Raios, célula, 5 Hz e 30 m são hipóteses.** Só a célula foi comparada (uma execução). O raio de 120 m não foi
  validado com jogador de verdade (pop-in, monstro à distância de arco).
- O refresh custa uns 63 µs por jogador por ciclo (estimativa a partir de 100 sintéticos no `city`). Com 100
  jogadores, isso passa de 4 % de um núcleo. Otimizações possíveis, não feitas: refazer só quando o jogador ou o
  monstro troca de célula, ou espaçar o refresh dos parados.
- Sem taxa por distância nem quantização (a proposta 4.3 e 4.7 fica para depois).
- O cliente longe do Rei Goblin com a missão ativa pede o rei a cada 4 s (seção 6.3). Inofensivo, mas é tráfego
  à toa.

## 11. Arquivos

| Arquivo | Situação |
|---|---|
| `scripts/server/interest_grid.gd` (+ `.uid`) | novo: grade espacial |
| `scripts/server/enemy_interest.gd` (+ `.uid`) | novo: regra e conjuntos por jogador |
| `scripts/autoload/network.gd` | modificado: AOI no spawn, no snapshot, no acerto, na morte, no sumiço, na zona e na saída; RPC `_enemy_unseen`; opções `--aoi*` |
| `scripts/server/server_metrics.gd` | modificado: ganchos da AOI (linhas por jogador, refresh, conjuntos, réplicas sintéticas como observadores) |
| `tests/unit/test_interest_grid.gd`, `tests/unit/test_enemy_interest.gd` (+ `.uid`) | novos |
| `tests/net_test.gd` | modificado: checagens `_check_aoi` e o ajuste do teste da Toupeira |
| `tools/net_bench/run_bench.ps1` | modificado: `-ExtraArgs` |
| `tools/net_bench/summarize.ps1` | novo: tabela-resumo |
| `docs/mundo/etapa2/PASSO_2_AOI_MONSTROS.md` | novo (este) |
| `docs/mundo/etapa2/resultados_passo2/` | novo: 107 arquivos, 1,4 MB de medições brutas e a tabela |
| `shaders/flame_channel/flame_smoke.gdshader.uid`, `tools/lightning_golem_demo.gd.uid`, `tools/loot_fx_shot.gd.uid` | gerados pela importação headless (como no Passo 1); não são desta etapa |

## 12. Revisão final antes do checkpoint

### 12.1 Correções feitas na revisão (só no Passo 2)

| # | Problema | Correção |
|---|---|---|
| 1 | Com a AOI, `_enemy_peers` devolvia o conjunto sem conferir a conexão. Por até um ciclo (200 ms), um acerto ou uma morte podia ir por `rpc_id` a um peer desconectando. O `_ready_peers` de antes tirava esse peer | `_aoi_live`: toda mensagem de monstro da AOI vai só a peers prontos e conectados (o mesmo filtro de antes) |
| 2 | Se o monstro já estivesse inválido ou morto ao entrar no conjunto, o id ficava no conjunto sem o cliente ter recebido o spawn | `_send_spawned` devolve `false` e o id sai do conjunto |
| 3 | O `refresh` repetia a regra em vez de usar `EnemyInterest.keep`, que é a função testada | o `refresh` chama `keep` (o resultado é o mesmo; agora a regra testada é a usada) |
| 4 | Uma posição finita mas absurda mandada por um cliente adulterado entrava na grade | observador fora de ±100 km (`AOI_MAX_COORD`) não tem conjunto. O mundo de hoje fica em ±1.100 m |
| 5 | O relatório arredondava alguns números a favor (quadro "igual ou abaixo", "2 a 10 ms", total para 100 jogadores) e não separava o achado da rajada | seções 7.3, 7.4 e 7.7 conferidas contra os brutos e corrigidas |

### 12.2 Pontos conferidos sem mudança

- **Grade:** cada id fica em uma célula, a célula vazia é apagada, e trocar de célula move a referência (testes).
- **Só no servidor:** o cliente só recebe; nenhum RPC do cliente mexe nos conjuntos.
- **`--aoi=off`:** usa os mesmos caminhos de antes (`send_zone_enemies` no `_client_ready`, `_ready_peers` em todas
  as mensagens, o snapshot inteiro), e a linha do snapshot é a mesma função. O A/B mediu 336 KB/s por jogador
  contra os 331 KB/s da base.
- **`--aoi-debug`:** só acrescenta `print`, sem mudar estado. Desligado, o custo é um `if` por mudança.
- **Combate, aggro, dano e respawn:** `_aoi_engaged` só **lê** `contributors`, `_tgt`, `state` e `horde_run.team`.
- **Limites conhecidos, não corrigidos:** a posição continua sendo do cliente (como antes; um cliente adulterado
  pode se teleportar para ver monstros, o que antes ele já via todos). Saltos repetidos forçam um refresh por quadro
  para aquele jogador, limitado a 60 por segundo (estimativa: uns 4 ms por segundo por jogador abusando).
- **O `net_test` agora supõe a AOI ligada:** as checagens "AOI (...)" falham com `--aoi=off`, de propósito.

**Aguardando a sua avaliação. A AOI de jogadores e o streaming não foram iniciados.**
