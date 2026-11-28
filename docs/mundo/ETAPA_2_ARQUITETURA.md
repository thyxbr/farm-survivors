# Ecos de Valdoria: Etapa 2, arquitetura de streaming e área de interesse

Data: 27/11/2026. Situação: **proposta para aprovação. Nada foi implementado.** Este documento só audita,
planeja e documenta. Nenhum mapa, cena, script, configuração, coordenada ou dado foi alterado para escrevê-lo.

Referências:
- `docs/mundo/DOCUMENTO_DO_MUNDO.md` (Etapa 0, aprovado em 27/11/2026). Ainda não está no Git: fica só no
  worktree `valdoria-world-document-e32cc2`. Foi lido, não alterado.
- `docs/mundo/etapa1/*.md` (Etapa 1, protótipo aprovado no teste manual). Ficam na branch
  `feature/valdoria-continent-prototype`, checkpoint `cead4ad`. Foram lidos, não alterados.

**Como ler os números:** valores marcados **(medido)** vêm de um arquivo de medição que já existe (Etapa 1 ou
`docs/desempenho/horda-2026-11-14.md`). Valores marcados **(estimativa)** foram calculados lendo o código.
Distâncias, taxas e tamanhos de célula marcados **(hipótese)** são pontos de partida que **precisam ser medidos**
antes de virar regra. Quando esta proposta foi escrita, nada da Etapa 2 tinha sido medido.

> **Atualização (27/11/2026, depois do Passo 1).** O texto abaixo é a proposta como foi escrita, antes de
> qualquer medição. O Passo 1 do roadmap (seção 11), a instrumentação, foi feito depois, no commit `3c7dd59`. O
> relatório dele é `docs/mundo/etapa2/PASSO_1_INSTRUMENTACAO.md`.
>
> - Lá estão os números medidos do servidor de hoje. Eles **confirmaram** a estimativa de banda da seção 2.4:
>   estimados ≈ 334 KB/s por jogador, medidos 331 a 366 KB/s, com o snapshot de monstros em 97,7 % dos bytes.
> - Eles também mostraram um limite de **CPU** que esta proposta não previa: a física dos monstros acordados e
>   a réplica de cada jogador no servidor. A AOI não resolve esse limite.
>
> As hipóteses deste documento (raios, taxas, tamanhos de célula e de setor) continuam **hipóteses**: nenhuma
> foi medida. Nada da AOI, do streaming ou da visibilidade social foi implementado. A seção 5.0 registra a
> diretriz de visibilidade social confirmada depois da proposta.

---

## 1. Estado atual

### 1.1 Isolamento desta etapa

| Item | Valor |
|---|---|
| Worktree | `D:\Projeto Godot\farm-survivors\.claude\worktrees\valdoria-architecture-streaming-f7c9b2` |
| Branch | `claude/valdoria-architecture-streaming-f7c9b2` (criada pelo app para esta sessão; ver a decisão P1 na seção 12) |
| HEAD de origem | `50d3213` (Versão 0.134.0 = `origin/main`, filho direto de `2f213d4`) |
| `main` local | `2f213d4`, um commit atrás da `origin/main`. Não foi tocada. |
| Estado inicial | Limpo (`git status` vazio) |
| Worktrees não tocados | documentação (`valdoria-world-document-e32cc2`), protótipo (`valdoria-continent-prototype-850364`, `cead4ad`), `feature/anime-semi-realistic-terrain`, `pivot-roguelite` e todos os outros |

O checkout principal (`D:\Projeto Godot\farm-survivors`, na `main`) tem arquivos não rastreados que já existiam
(`.agents/` e três `.uid`). Não são desta etapa e não foram mexidos.

### 1.2 O que a Etapa 0 e a Etapa 1 já decidiram e que esta etapa assume

- Continente de 3.072 × 3.072 m, nove células de 1.024 m, Vale no centro, −Z = norte (Documento do Mundo, D1).
- **Um único Terrain3D** para o continente (D4), com `region_size` 512: 36 regiões do Terrain3D, alinhadas às
  células (medido na Etapa 1).
- Dungeons, Arena e expedições na **Faixa de Interiores**, em z = +6.144, com acesso só por entradas (D5).
- **A área de interesse é pré-requisito** dos testes com 50 e 100 jogadores (aprovação 1.1, item 5).
- **O streaming precisa ser planejado** antes da expansão para nove regiões (aprovação 1.1, item 6).
- Recomendação da Etapa 1, ainda à espera da sua decisão: **opção B no servidor** (mapa de altura `.vhm` em
  `HeightMapShape3D`, sem GDExtension) e Terrain3D só no cliente.

Números da Etapa 1 que esta proposta usa:

| Medida (Etapa 1) | Valor |
|---|---|
| Terreno no servidor, opção B: tempo para ficar pronto | 0,4 s (medido) |
| Terreno no servidor, opção B: RAM a mais | +32 MB de Working Set (medido) |
| Terreno no cliente (36 regiões em disco) | 32 MB (medido) |
| VRAM do cliente, só terreno, texturas de teste | 1.818 MB (medido) |
| 20 corpos andando no servidor, física DEFAULT | 7,1 a 7,7 ms por quadro de física (medido) |
| 20 corpos andando no servidor, Jolt | 1,4 ms por quadro de física (medido) |
| Travessia completa do Vale ao canto NE correndo | 247,6 s para 2.118 m (medido) |

---

## 2. Auditoria do código

Tudo o que segue foi lido no código desta branch (`50d3213`). **Nenhum sistema de streaming, de área de interesse
ou de visibilidade social existe hoje.** Onde algo não existe, está escrito "não existe".

### 2.1 Visão geral

O jogo é um **servidor dedicado Godot headless** (`Network.start_server`, com `--server`) que roda **a mesma
cena do mundo** que o cliente (`scenes/world.tscn`, `scripts/world/world.gd`), sem a parte visual. Há uma só zona
de jogo, `"world"`, que contém o Vale, as três regiões de fora, as quatro dungeons e a Arena, todos montados ao
mesmo tempo em lugares diferentes da mesma cena 3D.

```
cliente ──_player_state (20/s, unreliable_ordered)──►  servidor (Network autoload)
        ◄─_player_state_relay (para todos da zona)────  │
        ◄─_enemy_snapshot (todos os monstros, 20/s)───  ├─ world.gd: todos os mapas, todos os monstros (IA)
        ◄─_enemy_spawned/_died/_gone (para todos)─────  ├─ Econ, Party, Social, Hub, Weather (estado)
        ──_hit_enemy / _apply_status (confiável)─────►  └─ CharacterService + SQLite (persistência)
```

### 2.2 Respostas às perguntas da Fase 1

| Pergunta | Como funciona hoje | Onde |
|---|---|---|
| **Como os mapas são carregados** | No boot do mundo, **todos** de uma vez, em etapas atrás da tela de carregamento: `_build_environment`, `_load_vale`, `_load_arena`, `_build_regions` (todo `Regions.ALL`), capim do Vale e das regiões (só cliente) e `_setup_enemies` (só servidor e solo). Cada mapa vem da sua cena `scenes/maps/<id>.tscn`, instanciada por `MapLoader.build`, que põe a raiz na origem da região, cria o chão (`ground.gd`: forma, morros, serra, colisão), assenta as peças no relevo e transforma cada nó de editor (`MapProp`, `MapLight`, `MapDecor`, `MapEntity`, `EnemySpawn`, `MapLandmark`, `MapGrassArea`, `MapDungeon`, `MapRiver`) no objeto de jogo. | `world.gd:156` `_ready`, `world.gd:1187` `_build_regions`, `map_loader.gd:10` `build`, `map_data.gd` `SCENES` |
| **Como os mapas são descarregados** | **Não são.** Só saem quando a cena do mundo inteira sai (logout, troca de cena). `world_closed` limpa `enemies` e `remote_players`. | `network.gd:1259` |
| **Como os jogadores são posicionados** | O cliente é dono da própria posição: `Player._local_process` move o `CharacterBody3D` e manda `send_player_state` 20 vezes por segundo. O servidor aceita a posição sem validar movimento e guarda em `Network.last_pos`. O ponto inicial vem de `Game.spawn_position` (o `world_pos` salvo) ou de `village_spawn` (0, 0,3, 116). | `player.gd:1987` `_net_send`, `network.gd:981` `_player_state` |
| **Como as posições globais funcionam** | Coordenadas absolutas de uma só cena. Cada região tem uma `origin` fixa (`Regions.DATA`) e o conteúdo da cena é local a ela. `Regions.region_at(pos)` acha o mapa por caixas (`half + 30`) e "fora de tudo" conta como Vale. `Regions.area_at` acha a subárea com nome (`MapRegion`). | `regions.gd` |
| **Como as posições são persistidas** | O cliente manda HP, MP, posição e giro por `Econ.report_vitals` a cada 120 s (`autosave_interval`), ao fechar a janela e quando morre (morto grava (0, 0,5, 116)). O servidor limita a ±10.000 (`MAX_COORD`) e grava `world_pos` em JSON no SQLite. A leitura passa por `CharState.from_dict`, que já tem migração por versão (`MAP_V`, `OLD_VILLAGE`). | `network.gd:1267`, `econ.gd:441`, `character_service.gd:317`, `char_state.gd:24` |
| **Como monstros são instanciados** | Só no servidor (e no solo). `MapLoader` transforma cada `EnemySpawn` em **entradas** (uma por monstro mantido) na lista `spawns` (Vale) ou `region_spawns`. `_setup_enemies` cria um nó `Enemy` (`CharacterBody3D`) para **cada entrada** no boot, menos os noturnos de dia e as vagas extras de dungeon. Cada `Enemy._ready` se registra em `Network.server_register_enemy`, que manda `_enemy_spawned` a todos os jogadores prontos. São uns **380 monstros mantidos** hoje (Documento do Mundo, 7.3). | `map_loader.gd:46`, `world.gd:556` `_setup_enemies`, `world.gd:570` `_spawn`, `network.gd:638` |
| **Como monstros são processados** | Cada `Enemy._physics_process` roda a 60 Hz. **Sono por distância:** monstro do mundo em `idle`/`wander`, no chão, sem chefe e sem jogador a menos de 60 m (`rules.json` `enemy_sleep_radius`) dorme. Confere a cada 0,5 s percorrendo **todos** os jogadores (`_player_within`). Dormindo, ainda entra no `_physics_process`, faz checagens de oclusão e distância e o `status.tick`, e sai antes da IA. Acordado, procura o alvo em **todos** os nós do grupo `players` (`_nearest_player`) e move com `move_and_slide` (que já pula o corpo parado no chão). O respawn é um laço em `world._process` sobre **todas** as entradas, todo quadro. **Não existe navegação** (`NavigationAgent`): a IA vai em linha reta com leash (`DUNGEON_LEASH` 24 m nas dungeons, arena do chefe). | `enemy.gd:669`, `enemy.gd:960` `should_sleep`, `enemy.gd:966` `_player_within`, `enemy.gd:976` `_nearest_player`, `world.gd:666` `_process` |
| **Como NPCs são instanciados** | **Localmente em cada máquina**, a partir das cenas: `MapEntity` vira NPC, ponto, estação ou porta pela fábrica `world.make_entity`. As construções da vila vêm de `VillageLayout`. Os andarilhos (`village_walker`) andam por caminhos fixos. **NPCs não são replicados**: cliente e servidor montam os mesmos nós das mesmas cenas. | `world.gd:1113` `make_entity`, `region_builder.gd` |
| **Como entidades são replicadas** | Por RPC do autoload `Network`, sem `MultiplayerSynchronizer` nem `MultiplayerSpawner`. Monstros: `_enemy_spawned` (confiável), `_enemy_snapshot` (11 floats por monstro, `unreliable_ordered`, 20/s), `_enemy_died`, `_enemy_gone`, `_enemy_guarded`, `_enemy_hit_fx`. Jogadores: `_player_joined`/`_player_left`, `_player_state_relay`, `_player_look_relay`, `_player_event_relay`, `_player_title`. Nós de coleta: `Econ._node_gone` e `_node_busy` para toda a zona `"world"`; os esgotados vão inteiros no `_client_ready`. Loot no chão: `PickupRegistry`, **só para o dono**. | `network.gd` (lista completa na seção 2.3) |
| **Como funciona a sincronização de jogadores** | Cliente → servidor: `_player_state` (posição, giro, velocidade, flags, combo, tempo de ataque) 20/s. Servidor → **todos os outros da mesma zona**: `_player_state_relay`, um RPC por par (emissor, receptor). Cada cliente cria um `Player` completo com `remote = true` para cada outro jogador, que interpola (`_remote_process`) e monta o visual (`KnightLook`). O visual (`_player_look_relay`) vai para **todos os peers**, de qualquer zona. | `network.gd:981`, `network.gd:1572` `_apply_remote_state`, `player.gd:2058` |
| **Como funciona a sincronização de monstros** | A IA roda só no servidor. O snapshot é montado **uma vez** com **todos** os monstros vivos e mandado **igual** para cada jogador pronto (`_ready_peers`). No cliente, o monstro é um `Enemy` com `puppet = true`, que interpola e anima. Longe da câmera, a réplica para (`FAR_STILL` 60 m) e some (`FAR_HIDE` 110 m), **mas continua recebendo os dados**. | `network.gd:719` `_send_enemy_snapshot`, `enemy.gd:910` `_update_far` |
| **Como a física funciona no servidor** | Física padrão do Godot (`DEFAULT`, o projeto não escolhe motor), 60 Hz, `Engine.max_fps = 60`. Os chãos de todos os mapas e as colisões de props são `StaticBody3D`. Os monstros são `CharacterBody3D` com `move_and_slide`. As réplicas dos jogadores no servidor são `Player` com `remote = true` (posição interpolada, sem simulação). Camadas: 1 world, 2 player, 3 enemies, 4 npc, 5 pickups. | `project.godot`, `ground.gd`, `world.gd:254` `prop` |
| **Como as dungeons são identificadas** | Por **posição**: `Regions.region_at(pos)` devolve `dg_*` quando a posição cai na caixa da dungeon. Elas são **compartilhadas** (não são instâncias): todo jogador que entra cai no mesmo lugar. `world._count_dungeon_players` conta quem está dentro a cada 2 s e `DungeonRules.population` aumenta monstros e ritmo com mais gente. | `regions.gd`, `world.gd:600`, `dungeon_rules.gd` |
| **Como o mapa e o minimapa são atualizados** | `MapCapture` tira uma "foto de cima" de cada mapa (círculo do `half`, resolução fixa) e o HUD desenha o jogador e os ícones por cima. O minimapa e o mapa-mundi filtram tudo por `Regions.region_at`. O atlas (`atlas_view.gd`, `MapRules`) supõe mapas redondos separados por mar. | `map_capture.gd`, `ui/map_view.gd`, `ui/atlas_view.gd`, `world/map_rules.gd` |
| **Como as mudanças de mapa são processadas** | **No cliente, por teleporte local**: carruagem e teleporte do mapa-mundi (`travel_to` → `_arrive`), portas de dungeon (`use_dungeon_door` → `_teleport`). O cliente escurece a tela, muda `player.global_position` e o próximo `_player_state` leva a posição nova ao servidor. O servidor só cobra a viagem (`op pay_travel`) e **não valida o destino**. A "zona" de rede **não muda**: continua `"world"`. | `world.gd:1251` a `1389` |
| **Como o servidor decide o que manda a cada cliente** | Pela **zona** e mais nada: `"loading"` (ainda carregando) ou `"world"`. `_ready_peers()` e `zone_peers("world")` dão **todos** os jogadores em Valdoria. **Não há filtro por distância, região ou grupo**, exceto o loot no chão (só o dono) e o estado do grupo (só os membros). A função `_enemy_peers(_e)` já recebe o monstro como parâmetro, mas não o usa: é o ponto natural de entrada da área de interesse. | `network.gd:534`, `network.gd:584`, `network.gd:653` |

### 2.3 Mapa das mensagens e de quem as recebe hoje

| Mensagem | Canal | Quem recebe hoje | Custo com N jogadores e M monstros |
|---|---|---|---|
| `_enemy_snapshot` | unreliable_ordered, canal 2, 20/s | todos os jogadores prontos | N × M × 44 bytes × 20/s |
| `_enemy_spawned` / `_died` / `_gone` / `_guarded` | confiável | todos os prontos | N por evento |
| `_enemy_hit_fx` | confiável | todos os prontos | N por acerto |
| `_player_state_relay` | unreliable_ordered, canal 1, 20/s | todos da mesma zona | N × (N − 1) × 20/s RPCs |
| `_player_event_relay` | confiável | todos da mesma zona | N − 1 por evento (efeitos de habilidade) |
| `_player_look_relay`, `_player_joined`, `_player_left`, `_player_zone`, `_player_title` | confiável | **todos os peers** | N por evento |
| `_chat_msg` | confiável | todos os prontos (chat global) | N por mensagem |
| `Econ._node_gone`, `_node_busy` | confiável | zona `"world"` | N por coleta |
| `Party._party_state` | confiável, 1/s | membros do grupo | só o grupo |
| `Social._friends` | confiável, a cada 5 s | cada jogador com amigos | 1 por jogador |
| loot (`PickupRegistry`) | confiável | só o dono | 1 |
| Horda (`_horde_*`) | confiável | equipe da Horda / fila | só a equipe |

### 2.4 Achados que mudam o plano

1. **`MAX_PLAYERS = 8`** (`network.gd:29`, passado a `ENetMultiplayerPeer.create_server`). O servidor recusa o
   nono jogador. **Os testes com 20, 50 e 100 jogadores precisam mudar esse limite primeiro.** É uma constante de
   configuração: mexer nela precisa da sua autorização (decisão P2).
2. **Snapshot de monstros sem filtro** (estimativa, já no Documento do Mundo 9.2): uns 380 monstros × 44 bytes
   ≈ 16,7 KB por pacote e ≈ 334 KB/s por jogador. O pacote é fragmentado pelo ENet. Com nove regiões (≈ 2.000
   monstros), ≈ 1,7 MB/s por jogador.
3. **Relay de jogadores todos-para-todos** (estimativa): com 100 jogadores, 100 × 99 × 20 ≈ 198 mil RPCs por
   segundo saindo do servidor. Cada RPC leva uns 48 bytes de dados (Vector3 + float + Vector3 + 2 int + float +
   id), mais o cabeçalho do RPC e do ENet.
4. **O servidor aceita a posição do cliente** sem validar velocidade ou destino. Teleporte e carruagem são
   decididos no cliente. Para o streaming e a área de interesse, o servidor **precisa saber** quando um jogador
   salta de lugar (seção 3.12). Hoje ele só "percebe" pelo próximo `_player_state`.
5. **As dungeons são compartilhadas**, com população que cresce com o número de jogadores dentro
   (`DungeonRules`). A regra de visibilidade social pedida (seção 5.4) muda isso de natureza (decisão P6).
6. **Os buffs de aliado do healer vão para qualquer jogador da zona dentro do raio** (`_request_ally_buff` →
   `HealRules.targets(zone_peers(...))`), não só para o grupo. A Cura mirada também mira qualquer jogador
   visível. Com a regra social, isso tem de passar a respeitar a visibilidade (seção 5.6).
7. **Os monstros escolhem o alvo entre todos os jogadores** (`_nearest_player`), estejam ou não visíveis para
   os outros. Com a regra social, um jogador vai ver um monstro lutando com alguém que ele não enxerga
   (seção 5.6).
8. **Não existem:** guildas de jogadores (o "rank da guilda" é a progressão de um NPC, `Game.guild_points`),
   comércio entre jogadores (`trade_item` é a loja de NPC), PvP, instâncias, navegação por NavMesh, streaming,
   áreas sociais nem canais de chat (o chat é global; há sussurro em `Social`).
9. **O Desafio da Horda é um só por servidor** (`horde_run` único, fila global com `_broadcast_lobby`). Com 50
   ou 100 jogadores isso vira gargalo de conteúdo, não de rede. Fica fora do escopo, registrado como risco.
10. **Os NPCs e os nós de coleta não são replicados.** São montados das cenas em cada máquina. Isso é bom para o
    streaming: eles podem ser carregados por setor no cliente sem mudar a rede.

---

## 3. Streaming

### 3.1 O que precisa de streaming e o que não precisa

A Etapa 1 mudou o tamanho do problema. O **terreno do continente inteiro cabe na memória** (32 MB em disco e
uns 160 MB a mais de RAM no servidor A, medidos; o Terrain3D já desenha por clipmap em volta da câmera). Então:

| Camada | Precisa de streaming? | Por quê |
|---|---|---|
| Relevo (Terrain3D, cliente) | **Não, na primeira versão** (hipótese) | 36 regiões cabem. O Terrain3D já limita o custo de desenho pela câmera. Reavaliar com as texturas finais (VRAM). |
| Colisão do relevo (cliente) | Não | `DYNAMIC_GAME` do Terrain3D já gera colisão em volta da câmera (medido na Etapa 1). |
| Colisão do relevo (servidor, opção B) | Não | O `.vhm` inteiro em 36 `HeightMapShape3D` custa +32 MB e 0,4 s (medido). |
| Props, árvores, casas e decoração (cliente) | **Sim** | É o que cresce com nove regiões de 880 m. Hoje há 780 árvores em 4 núcleos pequenos. |
| Capim e vegetação densa (cliente) | **Sim** | Já é a etapa mais demorada da montagem. |
| Luzes, partículas e enfeites (cliente) | **Sim** | Custo de GPU. |
| NPCs e pontos de interação (cliente) | **Sim** | Montados das cenas; podem entrar e sair por setor. |
| Colisão de props (servidor) | Não, no começo (hipótese) | São formas simples. Medir antes de dividir. |
| Monstros (servidor) | Sim, como **ativação** | Ver a seção 6. Não é carregar arquivo, é criar e destruir nós. |
| Entidades replicadas (cliente) | Sim, pela **área de interesse** | O servidor decide (seção 4). O cliente só obedece. |

**Recomendação:** o streaming do cliente é de **conteúdo** (props, capim, luzes, NPCs), em cima de um relevo que
fica inteiro carregado. Isso evita o problema mais difícil de um streaming de terreno, que é a emenda e a
colisão faltando debaixo do jogador.

### 3.2 Streaming por região (1.024 m)

Carregar a célula do jogador e as oito vizinhas.

- A favor: simples, combina com `Regions` e com o desenho do mundo.
- Contra: no centro de uma célula, o jogador carrega até 9 regiões inteiras, ou seja, **o continente todo**. Na
  borda de uma célula, troca três regiões de uma vez (pico de carga). A unidade é grande demais para o alcance
  da câmera (650 m).
- Veredito: **bom para dados lógicos** (música, clima, nome da região, regras de nível), **ruim para conteúdo
  visual**.

### 3.3 Streaming por subdivisão (setores)

Proposta: **setor de 256 m**, ou seja, cada célula tem 4 × 4 setores e o continente tem 12 × 12 = 144 setores
(hipótese). As fronteiras de célula (±512) e de região do Terrain3D (múltiplos de 512) caem em fronteiras de
setor.

- A favor: a troca é gradual (uma fileira de 3 a 5 setores por vez). O alcance fica próximo do da câmera. O
  conteúdo de cada setor pode ser medido e limitado (orçamento por setor).
- Contra: o conteúdo das cenas atuais é **um arquivo por mapa**. Dividir por setor exige ou dividir as cenas, ou
  indexar as peças de uma cena por setor na hora de montar (ver 3.13).
- Veredito: **recomendado para o conteúdo visual**. O tamanho de 256 m é uma hipótese: 128 m dá trocas menores e
  mais frequentes, 512 m coincide com as regiões do Terrain3D. Medir as três.

### 3.4 Distâncias de carregamento e descarregamento (todas hipóteses)

Por camada, medidas do jogador até a **borda** do setor (não até o centro):

| Camada | Carrega a menos de | Descarrega a mais de | Margem (histerese) | Base da hipótese |
|---|---|---|---|---|
| Props grandes, casas, árvores (malha) | 384 m | 512 m | 128 m | `visibility_range` atual dos props e a ideia de impostor depois de uns 250 m (Documento do Mundo, 9.1) |
| Impostores e marcos de horizonte (cone do Vulcão, Cumes, Farol) | sempre | nunca | – | São poucos e precisam ser vistos das passagens |
| Capim e arbustos | 160 m | 224 m | 64 m | O EnvV2 desenha capim até 140 m |
| Luzes e partículas de cenário | 128 m | 192 m | 64 m | Custo de GPU e o raio das luzes |
| NPCs e pontos de interação | 192 m | 256 m | 64 m | Nome e "!" de missão aparecem de perto |
| Colisão de props (cliente) | 128 m | 192 m | 64 m | Só importa perto do corpo |

O descarregamento só acontece depois de **10 s** fora da distância (hipótese), para quem anda em zigue-zague
perto da fronteira não ficar carregando e descarregando.

### 3.5 Margens de segurança

O jogador mais rápido hoje corre a **8,6 m/s** (`SPRINT_SPEED`). Não há montaria no código atual. Com a margem
de 128 m entre "carrega" e "está perto de precisar", o jogador leva uns **15 s** correndo para atravessá-la
(estimativa). É bastante tempo para carregar um setor espalhado em vários quadros. **A margem tem de ser
recalculada** se entrar montaria, dash longo ou qualquer movimento acima de uns 15 m/s (decisão P8).

Regra de orçamento: carregar no máximo **2 ms por quadro** de trabalho de streaming (meta já posta no Documento
do Mundo, 9.1), com a fila ordenada por distância. Os setores do anel mais próximo passam na frente.

### 3.6 Como evitar pop-in

1. **Carregar antes de ver:** a distância de carga (384 m) fica bem dentro do `far` da câmera (650 m), mas os
   props já têm `visibility_range` menor do que isso. O que surge longe aparece como impostor ou nem aparece.
2. **Fade por `visibility_range_*_margin`** (já usado pelo `MapLoader._set_range`) em vez de liga/desliga.
3. **Capim que cresce**: entra com densidade ou altura subindo em 0,5 s.
4. **Névoa de distância** por bioma, que esconde a borda do que está carregado.
5. **Nunca carregar o setor do jogador "por último"**: se o anel de perto não está pronto, o jogo trava a entrada
   (ver 3.7) em vez de mostrar um vazio.

### 3.7 Como evitar que o jogador alcance áreas descarregadas

- O **relevo e a colisão dele estão sempre lá** (3.1). O jogador nunca cai no vazio, mesmo se o conteúdo atrasar.
- O conteúdo com colisão (casas, muros) só é perigoso se atrasar perto. Regra: se um setor a menos de 64 m do
  jogador ainda não tem a colisão de props pronta, o carregamento dele passa para **síncrono** naquele quadro
  (pico curto em vez de atravessar uma parede).
- Teleporte e carruagem esperam (3.12).
- A borda do continente tem a colisão de segurança atrás da serra e do mar (Documento do Mundo, 5). A Etapa 1
  mediu que o Terrain3D não tem colisão no último metro das bordas +X e +Z: a parede de segurança tem de cobrir
  isso.

### 3.8 Como terrenos e colisões são carregados

| Lado | Relevo | Colisão do relevo | Colisão de props |
|---|---|---|---|
| Cliente | Terrain3D inteiro, desenhado por clipmap | Terrain3D `DYNAMIC_GAME` em volta da câmera (o `collision_mode` é definido **depois** do `add_child`, achado da Etapa 1) | Por setor (3.4) |
| Servidor | Não desenha | `.vhm` inteiro (opção B), se você aprovar a recomendação da Etapa 1 | Todas carregadas no boot no começo; dividir por setor só se a medição mostrar custo |

A altura que o servidor usa para pôr monstros no chão vem do `height_at()` interpolado do `.vhm`, nunca do
`Terrain3D.data.get_height()` (que não interpola; erro de até 34 cm medido na Etapa 1).

### 3.9 Ativação de objetos, NPCs e monstros

- **Objetos e NPCs (cliente):** entram com o setor. Os NPCs hoje não têm estado de rede. Os que têm estado
  (andarilhos, Papai Noel) seguem relógio ou caminho fixo, então podem nascer no ponto certo pela hora.
- **Nós de coleta (cliente):** entram com o setor e já vêm com o estado de esgotado do servidor (4.6).
- **Monstros:** **o cliente não cria monstro por conta própria.** Ele cria a réplica quando o servidor manda o
  `_enemy_spawned` porque o monstro entrou na área de interesse (seção 4). No servidor, a ativação é pela
  seção 6.

### 3.10 Transições entre regiões

Com um terreno só e streaming por setor, **atravessar uma fronteira não é um evento de carregamento**. O que
muda na fronteira são só os **dados lógicos** da região: nome no HUD, música, clima, bioma, regras de nível.
Isso já depende de `Regions.region_at`, que precisa ser reescrita como consulta à grade (Documento do Mundo,
7.2). Proposta: a região do jogador muda com **histerese de 16 m** (hipótese), para a música e o clima não
piscarem para quem anda em cima da linha.

### 3.11 Continuidade do terreno e memória

- **Continuidade:** garantida por construção (um Terrain3D só, D4). A Etapa 1 mediu zero quedas na travessia de
  14 km. O streaming de conteúdo não toca no relevo.
- **Memória (orçamento a medir):** relevo inteiro fixo; conteúdo limitado pelo número de setores carregados.
  Com raio de 384 m e setor de 256 m, o jogador carrega de 9 a 16 setores (estimativa), contra os 144 do
  continente. A meta do Documento do Mundo (RAM ≤ 3 GB, VRAM ≤ 3 GB) vale para o cliente cheio. A VRAM do relevo
  com texturas de teste já é 1,8 GB (medido): **as texturas finais do terreno são o maior risco de VRAM, não os
  props**.

### 3.12 Streaming com teleporte e carruagens

Hoje o cliente faz a viagem sozinho, com um fade de 0,4 s + 0,35 s + 0,5 s. A proposta mantém o fade e insere
uma espera:

```
cliente pede viagem ──► servidor cobra (pay_travel, já existe) e devolve o destino
   │                       └─► servidor marca o jogador como "em trânsito" (área de interesse congelada)
   ▼
fade para preto ──► pré-carrega os setores do destino (anel de perto primeiro)
   ──► espera a colisão do destino (o protótipo da Etapa 1 já faz isso)
   ──► move o jogador ──► manda a posição nova ──► servidor recalcula a área de interesse
   ──► chegam os spawns do destino ──► fade de volta
```

- Limite de espera (hipótese): 5 s. Passou disso, mostra a tela de carregamento curta.
- Os setores de origem só saem depois do fade de volta (sem "buraco" se a viagem falhar).
- A Faixa de Interiores (dungeons) é tratada como um **destino de teleporte**: as entradas declaradas carregam o
  interior e, na saída, voltam para a porta. O interior não fica carregado enquanto ninguém está nele (cliente).

### 3.13 Como dividir o conteúdo atual por setor sem refazer as cenas

Proposta de evolução gradual (para uma etapa futura):

1. Manter um arquivo de cena por região (como hoje, com as coordenadas locais da D3).
2. O `MapLoader` passa a **indexar** as peças de cada cena por setor na montagem, em vez de instanciar tudo. A
   leitura das cenas já existe (`MapData._scan`, `MapData.resource_nodes`).
3. Só depois, se o tempo de leitura das cenas inteiras pesar, gerar arquivos de setor "assados" a partir das
   cenas no build.

Isso **preserva os IDs de árvore** (`TREE_ID_BASE` + ordem nas cenas, `MapData.resource_nodes`): a ordem continua
vindo das cenas, não do setor.

---

## 4. Área de interesse

### 4.1 Princípios

1. **O servidor decide.** O cliente nunca pede para ver uma entidade e nunca escolhe o que recebe.
2. **Duas perguntas separadas:** "a entidade está perto?" (espacial, barata) e "este jogador pode vê-la?"
   (regras de contexto: grupo, área social, dungeon). A segunda só roda sobre o que passou pela primeira.
3. **Evolução do que existe:** `_enemy_peers(e)` e `zone_peers(zone)` viram consultas ao gerente de interesse.
   As regras ficam num arquivo puro, testável como `PartyRules` e `HitGuard`.

### 4.2 Grade espacial do servidor

- **Célula de interesse de 64 m** (hipótese; 48 × 48 = 2.304 células no continente, mais as vagas da Faixa de
  Interiores). Medir 32, 64 e 128 m.
- Cada entidade replicável (monstro, réplica de jogador, efeito persistente) é registrada na célula em que está.
  A troca de célula é conferida quando a entidade anda mais que alguns metros, não todo quadro.
- Cada jogador tem um **conjunto de interesse**: as células num raio dele. Recalculado a **5 Hz** (hipótese) ou
  quando ele troca de célula ou salta de lugar.
- Dentro de uma dungeon, a célula também carrega o **id da instância**, para duas instâncias no mesmo lugar não
  se enxergarem (ver 5.4).

### 4.3 Relevância por tipo de entidade (raios: hipóteses)

| Tipo | Entra a menos de | Sai a mais de | Regras de contexto | Taxa de atualização |
|---|---|---|---|---|
| Monstro comum | 120 m | 140 m | mesma instância | 20/s até 40 m; 10/s até 80 m; 5/s além (hipótese) |
| Monstro em combate com o jogador ou com o grupo dele | sempre, até 200 m | 220 m | "pegajoso": não sai enquanto o combate durar | 20/s |
| Chefe de mundo | 200 m | 240 m | mesma instância | 20/s até 80 m; 10/s além |
| Chefe de dungeon | a sala inteira (`arena` do chefe) | saiu da sala | mesma instância | 20/s |
| Jogador do mesmo grupo | sempre visível perto: 160 m | 180 m | grupo; além do raio, só posição a 2/s para o minimapa e o quadro do grupo | 20/s perto |
| Jogador fora do grupo | 120 m (80 m numa cidade cheia, hipótese) | +20 m | **regra social da seção 5** | 20/s até 30 m; 10/s até 80 m; 5/s além |
| NPC | não replicado | – | carregado por setor no cliente (3.9) | – |
| Nó de coleta | não replicado; o **estado** vai por setor | – | o esgotamento é avisado a quem tem o setor | evento |
| Loot no chão | só o dono (já é assim) | – | dono | evento |
| Efeito de habilidade de jogador (`_player_event`) | quem tem o emissor no conjunto | – | segue a visibilidade do emissor | evento |
| Número de dano e efeito de acerto (`_enemy_hit_fx`) | quem tem o monstro no conjunto | – | – | evento |
| Efeito de monstro (pedras, sopro, chuva ácida) | já vai dentro do snapshot (flags e sementes) | – | segue o monstro | junto do snapshot |
| Evento de mundo (chefe nasceu, Natal) | por região ou servidor inteiro, conforme o evento | – | definido por evento | evento |

O par "entra/sai" é a histerese. O raio de entrada dos monstros (120 m) fica acima do `FAR_HIDE` atual da
réplica (110 m): o cliente já recebe o monstro antes de mostrá-lo.

### 4.4 Fluxo por tick (proposta)

```
a cada 1/20 s (SEND_RATE):
  1. para cada célula com entidades que mudaram: monta as linhas do snapshot UMA vez (11 floats por monstro)
  2. para cada jogador:
       conjunto = células do raio (recalculado a 5 Hz ou ao trocar de célula / saltar)
       entraram = no conjunto agora e não antes  ──► _enemy_spawned / _player_joined_view (confiável)
       saíram   = antes e não agora (com histerese) ──► _enemy_gone_view / _player_left_view (confiável)
       snapshot = concatena as linhas das células do conjunto, respeitando a taxa por distância
       manda 1 pacote de monstros + 1 pacote com os jogadores visíveis (em vez de um RPC por par)
```

- Montar as linhas **por célula** evita repetir o mesmo trabalho por jogador quando vários estão juntos.
- Juntar os estados dos jogadores visíveis **num pacote só** troca N − 1 RPCs por um (estimativa de ganho no
  número de pacotes; o tamanho em bytes depende da quantização, 4.7).
- O spawn passa a ser **por jogador** e não mais "um anúncio para todos". Um monstro que nasce longe de todo
  mundo não gera tráfego nenhum.

### 4.5 Entidades em combate

- Quem acertou um monstro (`e.contributors`, já existe) e quem é alvo dele ficam com o monstro no conjunto
  enquanto durar o combate, até o limite de 200 m (hipótese). Isso evita o monstro sumir no meio de uma luta à
  distância (arco, magia de 45 m, `HitGuard.MAX_RANGE`).
- O fim do combate é o monstro voltar a `idle`/`return` ou passar 10 s sem acerto (hipótese).

### 4.6 Estado que não é posição

| Estado | Hoje | Proposta |
|---|---|---|
| Nós de coleta esgotados | todos no `_client_ready`; `_node_gone` para toda a zona | por setor: ao carregar o setor, o cliente recebe os esgotados dele; o `_node_gone` vai para quem tem o setor no conjunto |
| Visual dos jogadores (`look`) | para todos os peers sempre que muda | só para quem tem o jogador no conjunto; quem entra recebe o `look` junto do spawn |
| Título do jogador | para todos | igual ao `look` |
| Chat | global | continua global (decisão P7) |
| Grupo, amigos, Horda | já são por destinatário | não mudam |

### 4.7 Tamanho dos pacotes (proposta, a medir)

- O snapshot de monstros usa 11 `float32` (44 bytes). Quantizar posição relativa à célula (`int16`), giro
  (`uint8`), vida em fração (`uint16`) e estado (`uint8`) deixaria a linha com uns 16 a 20 bytes (estimativa).
  É uma mudança de protocolo: só depois de medir o ganho da área de interesse sozinha.
- Limite por pacote (hipótese): ficar abaixo de uns 1.200 bytes para não fragmentar no ENet. Com 44 bytes por
  linha, isso cabe uns 27 monstros. Acima disso, dividir em pacotes ou baixar a taxa dos distantes.

### 4.8 Estimativa de banda com a área de interesse (estimativa, NÃO MEDIDA)

| Caso | Hoje (estimativa) | Com área de interesse (estimativa) |
|---|---|---|
| Jogador sozinho numa região com 30 monstros perto e 2.000 no continente | ≈ 1,7 MB/s | 30 × 44 B × 20/s ≈ 26 KB/s |
| Jogador num grupo de 5 em combate, 40 monstros perto | ≈ 1,7 MB/s | ≈ 35 KB/s de monstros + 4 × 48 B × 20/s ≈ 4 KB/s de jogadores |
| 100 jogadores na mesma cidade, todos visíveis (área social) | ≈ 99 × 48 B × 20/s ≈ 95 KB/s só de jogadores | **o mesmo, se todos estiverem a menos de 30 m**; cai com a taxa por distância e a quantização |

O pior caso de banda com a área de interesse é **a cidade cheia**, não o mundo aberto. A meta do Documento do
Mundo é ≤ 48 KB/s por jogador. A taxa por distância, o raio menor na cidade (80 m) e a quantização são as três
alavancas, nessa ordem. **Tudo isto precisa ser medido** (seção 7).

---

## 5. Visibilidade social

### 5.0 Diretriz arquitetural (registrada; não implementada)

A regra abaixo foi confirmada pelo usuário depois da proposta. Ela vale como **diretriz para uma etapa futura**.
**Nada disso existe no código hoje:** o servidor manda a posição de todo jogador para todos os outros da zona
`"world"` (seção 2.3).

| Lugar | Quem cada jogador vê | Observação |
|---|---|---|
| **Cidades e vilas** (área social) | Os outros jogadores **dentro da mesma área social**, respeitando a área de interesse (raio da seção 4.3) | Podem se ver, interagir e conversar |
| **Mundo aberto** | **Só o próprio personagem e os integrantes do grupo atual** | Jogadores fora do grupo **não são replicados nem renderizados** |
| **Dungeons** | Os integrantes do grupo e as entidades da instância | Seção 5.4 (depende da decisão P6) |

Regras:
1. **A decisão é do servidor.** O cliente nunca escolhe quem vê. Ele só recebe o que o servidor manda (seção 4.1).
2. **A visibilidade de grupo não depende de lugar:** vale na cidade, no mundo aberto e na dungeon.
3. **A área de interesse vale sempre:** mesmo na cidade ou no grupo, quem está longe demais não é mandado.
4. **No mundo aberto, a regra é estrita:** jogador fora do grupo não é visível. As exceções da seção 5.7 (área
   de evento, GM) são **propostas que ainda não foram aprovadas**. Qualquer exceção que deixe um jogador fora do
   grupo visível no mundo aberto precisa de aprovação explícita.
5. As seções 5.1 a 5.8 detalham **como** essa diretriz pode ser implementada. São propostas e hipóteses, não
   resultados.

### 5.1 A regra pedida, escrita como função

```
visível(A, B) =
      mesma_instância(A, B)
  E   perto(A, B)                      # área de interesse (4.3)
  E ( mesmo_grupo(A, B)                # vale em qualquer lugar
      OU mesma_área_social(A, B)       # cidade ou vila: os dois dentro da MESMA área
      OU exceção(A, B) )               # lista fechada, ver 5.7
```

- A relação é **simétrica**: se A vê B, B vê A. Isso evita "eu te vejo e você não me vê", que quebra comércio,
  cura e conversa.
- Quem calcula é o servidor, com a posição (`last_pos`), o grupo (`Party.book`) e a área social do jogador.

### 5.2 Áreas sociais (cidades e vilas)

- **Não existem hoje.** O mais próximo é `VillageWard.ZONES` (a cerca da vila de Valdoria e a Horta), que já
  define onde os monstros não perseguem. Proposta: um nó de editor novo, `MapSocialArea` (retângulo ou polígono,
  como o `MapRegion`), uma por vila: Valdoria, Posto do Brejo, Posto de Bolgar, Acampamento de Kael e as vilas
  das regiões novas.
- **Limites bem definidos:** a área social deve coincidir com algo visível no mundo (cerca, muralha, portão,
  ponte). A borda da área social de Valdoria pode ser a mesma de `VillageWard` para começar.
- **Histerese:** entra ao cruzar a borda; sai a 8 m (hipótese) para fora dela. Sem isso, quem para no portão
  pisca para todo mundo.
- **Uma área social é uma "sala":** quem está dentro de Valdoria vê quem está dentro de Valdoria, até o raio de
  interesse (4.3).

### 5.3 Mundo aberto

- Jogadores sem grupo em comum **não são replicados** um para o outro: não chega o `_player_state_relay`, o
  `look`, o `_player_event_relay` nem o spawn da réplica. Isso economiza rede, CPU (sem o `Player` remoto no
  cliente) e GPU (sem o modelo, o rig e os efeitos).
- Membros do grupo continuam visíveis em qualquer lugar (dentro do raio de interesse), e fora do raio continuam
  no quadro do grupo e no minimapa, com posição a 2/s (4.3).
- **Borda da cidade:** A está dentro da vila e B está fora, os dois sem grupo. Nenhum vê o outro. Quem sai pelo
  portão "some" para quem ficou. Mitigação: fade de 0,3 s na saída da réplica e um portão de verdade em cada
  área social, para a troca acontecer num lugar previsível.

### 5.4 Dungeons

Hoje as dungeons são **compartilhadas** (2.4, achado 5). A regra pedida ("visibilidade dos membros do grupo")
só fica coerente se a dungeon for **instanciada por grupo**. Duas opções:

| | Opção D-A: dungeon compartilhada, visibilidade por grupo | Opção D-B: dungeon instanciada por grupo |
|---|---|---|
| Monstros | os mesmos para todos | uma cópia por instância |
| Quem se vê | só o grupo, mas os outros grupos lutam nos mesmos monstros | só o grupo |
| Problema | dois grupos invisíveis disputando o mesmo chefe: o chefe "luta com o ar", o loot e o abate dependem de quem bateu primeiro, e a `DungeonRules.population` conta jogadores que o grupo não vê | mais monstros ativos no servidor (um conjunto por instância ocupada) |
| Mudança | pequena | média: id de instância nos monstros, nas réplicas e na área de interesse; vagas na Faixa de Interiores |
| Recomendação | – | **Recomendada**, com um teto de instâncias por dungeon (hipótese: 8) |

Dentro da dungeon instanciada, a regra é: todos os membros do grupo dentro da instância se veem; os monstros e o
chefe da instância vão para todos dela; eventos do chefe (fases, gatilhos, portal de saída, `MapLoader._boss_portals`)
valem para a instância inteira. Jogador sem grupo que entra abre uma instância só dele.

**A Faixa de Interiores já tem espaço para isso** (vagas de 1.024 m; uma instância pode ocupar uma subvaga ou uma
vaga própria). A decisão é sua (P6).

### 5.5 Transições

| Transição | O que o servidor faz | Cuidado |
|---|---|---|
| **Entrar numa área social** | marca a área; o conjunto de A passa a incluir quem está na área e perto | numa vila cheia, entram dezenas de réplicas de uma vez: **espalhar os spawns** (no máximo uns 5 por tick, hipótese) e começar pelos mais próximos |
| **Sair da área social** | tira a área (com histerese); some quem não é do grupo | fade de saída das réplicas |
| **Criar grupo / entrar no grupo** | os membros passam a se ver na hora (spawn com o `look` completo) | o convite (`Party.request_invite_name`) hoje aceita nome digitado; em mundo aberto, quem convida não vê o convidado: o convite por nome, pela lista de amigos ou de dentro da vila continua necessário |
| **Sair do grupo / ser expulso / grupo desfeito** | quem não divide mais área social some | quem estava lutando junto perde a visão no meio da luta: aceitável, mas o monstro continua pegajoso para cada um (4.5) |
| **Entrar na dungeon** | troca a instância; limpa o conjunto e manda o da instância | junto com o fade da porta (3.12) |
| **Sair da dungeon** | volta para a instância do continente | igual |
| **Teleporte e carruagem** | congela o conjunto durante o trânsito; recalcula na chegada | 3.12 |
| **Mudança de região** | nada muda na visibilidade (o critério é grupo e área social, não região) | – |
| **Reconexão** | conjunto do zero, como um login: spawn de tudo o que é visível no ponto salvo | o grupo hoje é perdido na queda (`Party.server_peer_gone`); decidir se ele sobrevive alguns segundos (P9) |
| **Morte** | a réplica caída continua visível para quem já a via (o grupo precisa ver o corpo) | – |
| **Ressurreição** | hoje volta para `VILLAGE_SPAWN` ou para a porta da dungeon: é um salto de lugar, tratado como teleporte | quem renasce na vila entra na área social de Valdoria |

### 5.6 Impactos nos sistemas

| Sistema | Existe hoje? | Impacto da regra social | Proposta |
|---|---|---|---|
| **Guildas de jogadores** | Não (o "rank da guilda" é de NPC) | Quando existir, "mesma guilda" pode virar uma exceção opcional de visibilidade | Fora do escopo. Deixar o ponto de extensão `exceção(A, B)` |
| **Comércio entre jogadores** | Não | Só pode acontecer entre jogadores visíveis | Comércio só dentro de área social ou no grupo |
| **Chat** | Global, com sussurro (`Social`) | Não depende da visibilidade. Com 100 jogadores, o chat global fica barulhento | Canais: global, local (área social), grupo e sussurro (P7) |
| **PvE e kill steal** | Monstros compartilhados, loot e XP por quem acertou (`contributors`) | **Um monstro pode lutar com alguém que eu não vejo**: parece lutar com o ar, e a vida dele cai sozinha | Monstro "marcado": em combate com quem você não vê, mostra uma placa "em combate" e não aceita acerto de quem não está no grupo dos que já acertaram, até sair de combate (P10). Sem isso, a regra social gera disputa invisível |
| **Combate (alvo dos monstros)** | Alvo = jogador mais perto, entre todos | Continua: o monstro não deve ignorar alguém por visibilidade, senão vira imunidade | Sem mudança na IA. O efeito visual vem da marcação acima |
| **Buffs e curas de aliado** | Qualquer jogador da zona no raio | Curar e bufar quem você não vê é estranho e abre abuso | `HealRules.targets` e `PartyShieldRules.targets` passam a receber o conjunto de **visíveis**, não `zone_peers` |
| **Debuffs de área** | Os de monstro são do servidor; os de jogador vão no monstro | Sem efeito | – |
| **PvP** | Não existe | Com PvP, "invisível" vira impossível de atacar ou injusto | Se um dia existir, PvP só em zona marcada, onde todos se veem (área social "de combate") |
| **Eventos e chefes de mundo** | Rei Goblin por missão, Natal | Num evento, ver os outros participantes faz parte da graça | Áreas de evento podem ser **áreas sociais temporárias** (a exceção da regra) |
| **NPCs** | Locais | Sem efeito | – |
| **Missões** | Por ID, contagem por jogador; o abate conta para o grupo perto (`PartyRules.SHARE_RANGE` 45 m) | Sem efeito na lógica. "Ajudar um desconhecido" deixa de existir no mundo aberto | – |
| **Interações sociais** | Lista de amigos mostra região; convite de grupo por nome | O convite e a amizade não dependem de ver | Manter por nome e pela lista de amigos |
| **Desafio da Horda** | Fila global, convite para todos | Convidar quem não se vê | A fila passa a ser do grupo ou da área social (Portal da Horda fica dentro da vila) |
| **Número de "X chegou ao servidor"** | Avisa todo mundo | Com 100 jogadores vira ruído | Avisar só amigos e grupo |

### 5.7 Exceções (lista fechada, proposta)

**Nenhuma destas exceções foi aprovada.** A diretriz da seção 5.0 vale sem exceções até você decidir cada uma.

1. Áreas de evento marcadas pelo servidor (chefe de mundo, festa de Natal).
2. GM/admin (`players[id].admin`) para moderação, invisível para os outros.
3. Futuras: guilda, PvP. Cada exceção nova é uma decisão.

### 5.8 Ganho esperado

O ganho de rede da regra social no mundo aberto é grande só quando **muitos jogadores sem grupo estão perto uns
dos outros fora das cidades** (estimativa). Em mundo espalhado, a área de interesse por distância já corta quase
tudo. O ganho de **CPU e GPU do cliente** (sem o `Player` remoto, o `KnightLook` e os efeitos de habilidades de
estranhos) é o mais certo, e precisa ser medido (seção 7, cenários C5 e C6).

---

## 6. Monstros e entidades

### 6.1 Hoje

- ≈ 380 nós `Enemy` criados no boot do servidor, todos na árvore, todos com `_physics_process` (estimativa pela
  contagem das cenas).
- Sono por distância de 60 m, conferido a cada 0,5 s com um laço sobre **todos** os jogadores, por monstro.
- Respawn por timer em `world._process`, laço sobre **todas** as entradas todo quadro.
- Sem persistência de monstros (reiniciar o servidor recria tudo do zero). As dungeons ajustam a população pelos
  jogadores dentro.
- Sem navegação: linha reta, leash e arena.
- Medido: com a horda cheia, `move_and_slide` foi o maior custo de script dos monstros (6,3 → 5,1 ms) e a
  física DEFAULT custa uns 280 µs por corpo e por tick (Etapa 1).

### 6.2 Três estados de existência (proposta)

| Estado | Existe nó? | Roda o quê | Quando |
|---|---|---|---|
| **Adormecido** (dormant) | **Não.** Só a entrada de spawn (dados) | Nada. O tempo de respawn é calculado na hora de acordar (`respawn_at`) | Nenhum jogador a menos de 220 m (hipótese) há mais de 30 s, e o monstro em casa com vida cheia |
| **Dormindo** (asleep, já existe) | Sim | Só a conferência de distância, barata | Jogador a menos de 220 m, mas a mais de 60 m |
| **Ativo** | Sim | IA, física, snapshot | Jogador a menos de 60 m (`enemy_sleep_radius`), em combate, ou chefe |

- **Materializar** (adormecido → dormindo) quando um jogador chega a 160 m (hipótese) da entrada. O nó nasce no
  ponto da entrada e, se a entrada estava morta, só nasce se o `respawn_at` já passou.
- **Desmaterializar** (dormindo → adormecido) só para monstro **fora de combate, em casa e com vida cheia**. Um
  monstro ferido fica até voltar a ficar inteiro (como `_heal_home` já faz), para ninguém "curar" um monstro
  andando para longe e voltando.
- O raio de materializar (160 m) fica acima do raio de interesse do cliente (120 m), para o monstro já existir no
  servidor antes de algum cliente precisar dele.
- **Nunca desmaterializar:** chefes vivos, monstros de evento, monstros da Horda e de instâncias ocupadas.
- Com nove regiões e ≈ 2.000 monstros mantidos (estimativa do Documento do Mundo), a quantidade de nós depende de
  quantas áreas têm jogador perto, e não do tamanho do mundo.

### 6.3 Células de processamento

- Usar a **mesma grade de 64 m da área de interesse** (4.2) para três coisas: o registro dos monstros, a busca do
  alvo e a ativação.
- `_player_within` e `_nearest_player` passam a olhar só as células vizinhas, e não todos os jogadores. Com 100
  jogadores e 300 monstros acordados, isso troca 30 mil distâncias por conferência por umas poucas (estimativa).
- O respawn sai do laço por quadro e vira uma fila ordenada por `respawn_at`, por célula.
- **Não recomendo dividir o servidor em vários processos agora.** Um processo com grade dá conta do que se pode
  prever para 100 jogadores (estimativa; medir na seção 7). A grade deixa o caminho aberto para dividir por região
  no futuro, se a medição mostrar que um núcleo não basta.

### 6.4 Taxa de IA por distância (hipótese)

| Distância do jogador mais próximo | IA | Física |
|---|---|---|
| até 40 m ou em combate | todo tick (60 Hz) | todo tick |
| 40 a 60 m (acordado, passeando) | a cada 3 ticks (20 Hz) | todo tick, se estiver se mexendo |
| além de 60 m | dorme (já existe) | não roda |

### 6.5 Navegação

- Hoje não há NavMesh. Num relevo de verdade (até uns 30° na estrada, 50° nas encostas que bloqueiam), a IA em
  linha reta pode prender monstros em encostas (risco R19 do Documento do Mundo, não testado na Etapa 1).
- Proposta: **manter a navegação simples** (direção + leash + arena) e acrescentar uma conferência de inclinação
  pelo `.vhm` (evita andar para uma encosta acima do limite). NavMesh por setor só se o teste com monstros num
  relevo real mostrar que precisa (P11).

### 6.6 Persistência e respawn

- Monstros continuam **sem persistência entre reinícios** (como hoje). Só os timers de chefes de mundo e de
  eventos podem precisar sobreviver a um deploy (decisão futura, fora do escopo).
- O respawn usa o tempo do servidor (`respawn_at`), e não um contador que só anda com o nó vivo. Isso faz o
  respawn de uma área "adormecida" funcionar do mesmo jeito que o de uma área com jogadores.
- O `_any_player_near(s.pos, 25.0)` (não nascer na cara do jogador) continua, mas com a grade.

### 6.7 Replicação e distribuição de carga

- Replicação: pela área de interesse (seção 4). Um monstro ativo sem nenhum jogador interessado não manda nada.
- Distribuição: espalhar as conferências pelos quadros (o jogo já faz isso com `_sleep_t = randf()`), limitar
  quantos monstros materializam por tick (hipótese: 10) e limitar quantos spawns de rede saem por tick por
  jogador (hipótese: 8).

### 6.8 Para 50 e 100 jogadores (sem presumir resultado)

Ordem do que tende a pesar, a confirmar na medição:
1. Rede: snapshot e relay (já estimado como o maior problema, 2.4).
2. Física dos monstros acordados: depende de quantos estão acordados. A Etapa 1 mediu que o Jolt divide o custo
   por uns 6,5 (P3 do relatório da Etapa 1, ainda pendente).
3. Laços O(jogadores × monstros) da IA: resolvidos pela grade.
4. Gravação no SQLite e autosave: 100 jogadores a cada 120 s (estimativa: < 1 gravação por segundo; medir).

---

## 7. Cenários de carga

**Nada aqui foi executado.** São o desenho dos testes e os critérios.

### 7.1 Pré-requisitos

1. `MAX_PLAYERS` acima de 8 (P2). Sem isso, nenhum cenário com 20 ou mais roda.
2. **Bot sem mundo:** um cliente headless que conecta, autentica, entra com um personagem de teste, anda por uma
   rota e manda `_player_state`, sem montar o cenário. Vários bots por processo. Já proposto no Documento do
   Mundo (9.3). Não existe.
3. **Instrumentação no servidor** (a mais do `--netstats` de hoje): bytes e pacotes por segundo por peer (pelas
   estatísticas do ENet), entidades no conjunto de cada peer, monstros ativos/dormindo/adormecidos, tempo por
   tick separado em IA, física, área de interesse e envio.
4. **Cliente observador:** um cliente real com janela, medindo quadro, draw calls e réplicas visíveis.
5. Personagens de teste criados por um script, num banco separado (`--db=`), nunca no banco de produção.

### 7.2 Cenários

Cada um: 2 min de aquecimento, 10 min de coleta, amostra a cada 5 s (como o Documento do Mundo, 9.3). Os que
dependem da área de interesse só rodam depois dela.

| # | Jogadores | Distribuição | Grupos | Estressa | Antes da área de interesse? |
|---|---|---|---|---|---|
| C0 | 0 | – | – | linha de base (monstros, física ociosa) | sim |
| C1 | 20 | todos na praça de Valdoria | sem grupo | relay de jogadores, área social | sim (linha de base de hoje) |
| C2 | 20 | espalhados pelas regiões atuais | sem grupo | snapshot de monstros | sim |
| C3 | 20 | 4 grupos de 5 lutando em 4 lugares | grupos | combate, XP de grupo | sim |
| C4 | 50 | todos na cidade central | sem grupo | pior caso da área social | não |
| C5 | 50 | espalhados pelas regiões | sem grupo | ganho da regra social | não |
| C6 | 50 | mesma região, fora da cidade | metade em grupos de 5 | regra social e combate perto | não |
| C7 | 50 | 10 grupos de 5 em dungeons (instâncias, se D-B) | grupos | instâncias, chefes | não |
| C8 | 100 | cidade central | sem grupo | pior caso de banda | não |
| C9 | 100 | espalhados | misto | caso normal de 100 | não |
| C10 | 100 | mesma região, todos no mesmo chefe de mundo | grupos de 5 | pior caso de CPU | não |
| C11 | 100 | atravessando a mesma passagem (P1) ida e volta | misto | troca de célula, ativação de monstros, histerese | não |
| C12 | 100 | teleporte e carruagem em rajada (10 por segundo) | misto | trânsito, recálculo de conjunto | não |
| C13 | 0 → 100 → 0 em 60 s | entrando e saindo | – | login, SQLite, limpeza | não |
| C14 | 50 | entrando e saindo da cidade em ondas | sem grupo | spawn em massa de réplicas | não |

### 7.3 O que medir

| Métrica | Onde | Como |
|---|---|---|
| CPU por núcleo do servidor | sistema | contador do sistema operacional ou `docker stats` |
| RAM do servidor | sistema e Godot | Working Set e `MEMORY_STATIC` (como na Etapa 1) |
| Tempo por tick (média, p99, máximo) | servidor | `TIME_PROCESS` e `TIME_PHYSICS_PROCESS` (já no `--netstats`) + tempo de cada fase |
| Picos de carga | servidor | quadros acima de 16,7 ms e de 33 ms, e a duração seguida |
| Entidades ativas | servidor | monstros ativos, dormindo, adormecidos; réplicas de jogadores |
| Entidades replicadas | servidor | tamanho do conjunto de cada peer (média, máximo) |
| Rede: bytes/s de saída e entrada por peer e total | servidor | estatísticas do ENet por peer |
| Quantidade de pacotes por segundo | servidor | idem, e quantos passam de 1.200 bytes |
| Latência | bot e observador | ida e volta por RPC de eco (não existe; criar no bot) |
| FPS do cliente | observador | média, p99, draw calls, réplicas visíveis |
| Tempo de spawn em massa | observador | quadro mais lento ao entrar na cidade cheia |

### 7.4 Critérios (metas do Documento do Mundo, seção 9.2)

- Servidor: process + physics ≤ 8 ms em média e p99 ≤ 12 ms; nenhum quadro acima de 33 ms por mais de 1 s.
- Saída por jogador ≤ 48 KB/s; total com 100 jogadores ≤ 5 MB/s; entrada por jogador ≤ 8 KB/s.
- RAM do servidor ≤ 2 GB.
- Cliente observador: ≤ 20 ms por quadro com 50 jogadores à vista.
- Um cenário passa se todas as metas valem durante os 10 minutos.

As metas continuam sendo **metas de desenvolvimento** (o PC de referência não está confirmado, aprovação 1.1,
item 8).

---

## 8. Arquitetura proposta

### 8.1 Componentes

| Componente | Novo ou existente | Lado | Responsabilidade |
|---|---|---|---|
| `WorldGrid` | **novo, puro** | os dois | Conversões: posição ↔ célula do continente (1.024 m), setor (256 m), célula de interesse (64 m), vaga da Faixa de Interiores. Substitui a lógica de caixas de `Regions.region_at` |
| `SpatialIndex` | **novo** | servidor | Registro das entidades por célula de 64 m; consulta "quem está nas células em volta" |
| `InterestRules` | **novo, puro** | servidor | Raios, histerese, taxas e as regras de contexto (instância, grupo, área social, exceções). Testável sem rede, como `PartyRules` |
| `InterestManager` | **novo** | servidor | Mantém o conjunto de cada peer, gera as listas "entrou/saiu" e as linhas de snapshot por célula |
| `SocialAreas` | **novo, puro** | os dois | Lê os `MapSocialArea` das cenas (como `MapData` lê os `MapRegion`); diz em que área social a posição está, com histerese |
| `MapSocialArea` | **novo nó de editor** | cenas | Limite de cidade ou vila |
| `EntityActivation` | **novo** | servidor | Materializa e desmaterializa monstros por célula; fila de respawn por `respawn_at` |
| `ContentStreamer` | **novo** | cliente | Fila de setores: carrega e descarrega props, capim, luzes, NPCs e nós de coleta, com orçamento por quadro |
| `TransitGate` | **novo** | os dois | Viagem com espera: servidor autoriza e marca trânsito, cliente pré-carrega e confirma a chegada |
| `Network` | existente | os dois | Passa a perguntar ao `InterestManager` em vez de `_ready_peers`/`zone_peers` nas mensagens da seção 2.3 |
| `world.gd` / `MapLoader` | existente | os dois | Passa a indexar as peças por setor (3.13) em vez de instanciar tudo |
| `Enemy` | existente | servidor | Usa o `SpatialIndex` para alvo e sono; ganha taxa de IA por distância |
| `HealRules`, `PartyShieldRules` | existente | servidor | Recebem o conjunto de visíveis |
| `Regions` | existente | os dois | Delega a `WorldGrid` a pergunta "em que região estou" |

### 8.2 Fluxo de dados

```
              ┌────────────────────────── SERVIDOR ───────────────────────────┐
 _player_state│                                                               │
 ────────────►│ last_pos ─► SpatialIndex ◄─ Enemy (registro por célula)       │
              │                │                    ▲                         │
              │                ▼                    │ materializa/desmaterializa
              │        InterestManager ◄── InterestRules (raios, histerese,   │
              │          │  (por peer)      grupo: Party.book,                │
              │          │                  área social: SocialAreas,         │
              │          │                  instância)                        │
              │          ├─► entrou/saiu ─► _enemy_spawned / _gone (por peer) │
              │          ├─► snapshot por peer (linhas por célula)            │
              │          └─► estados de jogadores visíveis (1 pacote)         │
              │ EntityActivation ◄── SpatialIndex (jogadores por célula)      │
              └───────────────────────────────────────────────────────────────┘
              ┌────────────────────────── CLIENTE ────────────────────────────┐
              │ posição do jogador ─► ContentStreamer ─► setores (props, capim,│
              │                                            NPCs, nós de coleta)│
              │ réplicas: só o que o servidor mandou                          │
              │ TransitGate: viagem = fade + pré-carga + confirmação          │
              └───────────────────────────────────────────────────────────────┘
```

### 8.3 Dependências

- `InterestRules` depende de `PartyBook` (grupos, já existe), de `SocialAreas` e de `WorldGrid`. Não depende de
  autoload (para os testes; ver a memória do projeto sobre o runner de testes não chamar funções estáticas de
  autoloads).
- `InterestManager` depende de `SpatialIndex` e de `Network.players`.
- `ContentStreamer` depende do índice por setor do `MapLoader` e do `Terrain3D` (para a altura), mas **não da
  rede**.
- `EntityActivation` depende do `SpatialIndex` e das entradas de spawn do `MapLoader`.
- A área de interesse **não depende** do Terrain3D, do EnvV2 nem da migração para o continente: pode ser feita e
  medida **no mundo atual**, com os 4 mapas e as 4 dungeons de hoje.

### 8.4 O que precisa ser modificado no futuro

`network.gd` (destinatários de cada mensagem, snapshot por peer, `MAX_PLAYERS`), `enemy.gd` (alvo e sono pela
grade, taxa de IA), `world.gd` (spawn por ativação, respawn por fila, montagem por setor), `map_loader.gd`
(índice por setor), `regions.gd` (região pela grade), `heal_rules.gd` e `party_shield_rules.gd` (visíveis),
`econ.gd` (esgotados por setor), `party.gd` (convites e estado com visibilidade), os HUDs de mapa e minimapa
(região pela grade, já previsto na migração), e os testes de regras e o `net_test`.

### 8.5 O que deve continuar independente

- **Persistência** (`CharacterService`, SQLite, `CharState`): não muda com a área de interesse. A migração de
  `world_pos` é da migração do continente, não desta arquitetura.
- **Regras de combate, loot, XP e missões** (`CharRules`, `PartyRules`, `LootRules`, `HitGuard`): a recompensa
  continua por quem acertou e pelo grupo. A visibilidade não entra nelas, só nos alvos de buff e cura.
- **Econ, Hub, Weather, Social**: continuam mandando estado por destinatário, como já fazem.
- **Horda**: fica na Arena e no seu próprio fluxo. Só a fila muda de "global" para "grupo/área social" (P12).
- **EnvV2 e Terrain3D**: o streaming de conteúdo deve funcionar com e sem o EnvV2.

### 8.6 Alternativas avaliadas

| Alternativa | Por que não agora |
|---|---|
| `MultiplayerSynchronizer` com `public_visibility = false` e `set_visibility_for` por peer | Troca o protocolo inteiro de RPC por nós sincronizados; cada monstro vira um nó de rede; o snapshot compacto de hoje é mais barato. Grande refatoração sem ganho provado |
| Área de interesse por região (1.024 m) em vez de grade | Simples, mas na borda manda a região vizinha inteira ou corta monstros a 1 m de distância |
| Vários processos de servidor por região (zone servers) | Resolve CPU, não rede; exige handoff de jogador, persistência compartilhada e um proxy. Só se a medição mostrar que um processo não aguenta 100 |
| Streaming de terreno por região do Terrain3D | O terreno inteiro cabe (medido). Complexidade sem necessidade agora |
| Monstros por instância para cada jogador (phasing total) | Multiplica a CPU por jogador; resolve a "luta com o ar", mas a marcação de monstro (5.6) resolve mais barato |

### 8.7 Ordem de implementação

Ver o roadmap (seção 11).

---

## 9. Dependências

### 9.1 Decisões e etapas anteriores

| Depende de | Situação | Bloqueia |
|---|---|---|
| Aprovação deste documento | pendente | tudo |
| `MAX_PLAYERS` acima de 8 (P2) | pendente | os cenários com 20+ |
| Bot sem mundo | não existe | os cenários com 20+ |
| Opção B no servidor (Etapa 1) | recomendação pendente | a altura dos monstros no continente, não a área de interesse |
| Jolt (Etapa 1) | pendente | não bloqueia; muda o resultado de CPU |
| Teste em Linux e Docker (Etapa 1) | PENDENTE (sem Docker/WSL nesta máquina) | a medição no servidor de verdade |
| Ordem de junção com o EnvV2 e com o `pivot-roguelite` (Documento do Mundo, R14, R15) | pendente | o streaming de conteúdo do cliente (mexe em `map_loader.gd` e `world.gd`, os mesmos do EnvV2) |
| Migração das coordenadas para o continente | não autorizada | o streaming por setor no continente; **não** a área de interesse |

### 9.2 Dependências entre os componentes novos

```
WorldGrid ──► SpatialIndex ──► InterestManager ──► Network (destinatários)
    │              │                 ▲
    │              └──► EntityActivation
    │                                │
    └──► SocialAreas ──► InterestRules
    └──► ContentStreamer ──► TransitGate
```

---

## 10. Riscos

| # | Risco | Gravidade | Mitigação |
|---|---|---|---|
| A1 | Mudar quem recebe cada mensagem quebra algo que dependia de "todo mundo recebe" (barra de chefe, `_scan_boss`, missão do Rei Goblin, Horda) | Alta | Fazer por tipo de mensagem, um de cada vez, com o `net_test` e o smoke a cada passo; manter o modo antigo atrás de uma opção até medir |
| A2 | Spawn em massa de réplicas de jogadores ao entrar numa cidade cheia trava o cliente (`Player` + `KnightLook` são pesados) | Alta | Spawns espalhados por quadro (5.5); medir o custo de uma réplica; cenário C14 |
| A3 | A regra social gera disputa invisível por monstros e chefes | Alta | Marcação de monstro (P10) e dungeons instanciadas (P6) |
| A4 | A histerese mal calibrada faz réplicas e monstros piscarem nas bordas | Média | Raios de entrada e saída separados, tempo mínimo fora antes de sair; medir no C11 |
| A5 | O servidor aceita a posição do cliente: um cliente adulterado se teleporta e "puxa" a área de interesse para qualquer lugar | Média | Limite de velocidade simples no servidor e o `TransitGate` (viagem autorizada pelo servidor). Validação completa de movimento fica fora do escopo |
| A6 | Desmaterializar monstros muda o comportamento de respawn que os jogadores conhecem | Média | Respawn por `respawn_at` dá o mesmo tempo; teste unitário comparando os dois |
| A7 | O streaming de conteúdo do cliente conflita com o EnvV2 (os mesmos arquivos) | Média | Decidir a ordem de junção antes (9.1) |
| A8 | Pacotes acima de 1.200 bytes fragmentam e se perdem juntos | Média | Dividir o snapshot e baixar a taxa dos distantes (4.7) |
| A9 | A grade e a área de interesse custam mais CPU do que poupam com poucos jogadores | Baixa | Medir C0 a C3 antes e depois; o custo é proporcional ao que é replicado |
| A10 | Dungeons instanciadas multiplicam os monstros ativos | Média | Teto de instâncias por dungeon (5.4) |
| A11 | A Horda única por servidor vira gargalo com 50+ jogadores | Média | Conteúdo, não técnica; registrado para depois (P12) |
| A12 | Sem medição em Linux/Docker, os números do Windows podem não valer no servidor real | Média | Rodar os cenários no Docker assim que houver ambiente (Etapa 1, pendente) |
| A13 | VRAM das texturas finais do Terrain3D (1,8 GB só com texturas de teste) | Média | Medir com as texturas finais antes de decidir streaming de terreno |

---

## 11. Roadmap de implementação

Cada passo é uma entrega separada, com autorização própria, testável e reversível. **A ordem prioriza o maior
ganho com a menor mudança** e não depende da migração para o continente até o passo 9.

| Passo | Entrega | Muda o comportamento? | Depende de | Como validar |
|---|---|---|---|---|
| 1 | **Instrumentação**: bytes e pacotes por peer, contadores de entidades, tempo por fase no `--netstats`. **Concluído** (`3c7dd59`, `docs/mundo/etapa2/PASSO_1_INSTRUMENTACAO.md`) | Não | – | Rodar o servidor e ler o log |
| 2 | **Bot sem mundo** e **`MAX_PLAYERS` configurável** (P2) | Não para o jogador | 1 | C0 a C3 com o código de hoje = **linha de base medida** |
| 3 | `WorldGrid` + `SpatialIndex` + `InterestRules` puros, com testes unitários | Não | – | Testes unitários |
| 4 | **Área de interesse dos monstros**: `_enemy_peers(e)`, snapshot por peer, spawn/gone por peer | Sim (rede) | 3 | `net_test`, smoke, C0 a C3 comparados com o passo 2 |
| 5 | **Área de interesse dos jogadores por distância**: relay, eventos, `look` e título por conjunto; pacote único de estados | Sim (rede) | 4 | Idem + observador |
| 6 | **Grade na IA**: alvo, sono e respawn pela grade | Sim (servidor) | 3 | Testes de regra + C3 |
| 7 | **Monstros adormecidos** (materializar e desmaterializar) | Sim (servidor) | 6 | Teste de respawn equivalente; RAM e CPU no C2 |
| 8 | **Regra social** (`MapSocialArea`, grupo, exceções), atrás de uma opção do servidor; alvos de buff e cura pelos visíveis; marcação de monstro (P10) | Sim (jogo) | 5, decisões P4 a P10 | C4 a C6 com a opção ligada e desligada |
| 9 | **Streaming de conteúdo do cliente** por setor + `TransitGate` | Sim (cliente) | migração do continente, ordem do EnvV2 | Travessia, teleportes, C11 e C12 |
| 10 | **Dungeons instanciadas** (se D-B aprovada) | Sim (jogo) | 8, Faixa de Interiores | C7 |
| 11 | Quantização do snapshot (se a medição mostrar necessidade) | Sim (protocolo) | 4, 5 | C8 |
| 12 | Cenários de 50 e 100 jogadores (C4 a C14), no Windows e depois no Docker | Não | 2 a 8 | Critérios da seção 7.4 |

Os passos 1 a 7 podem ser feitos e medidos **no mundo de hoje**, antes de qualquer migração de mapa. Isso
cumpre o requisito aprovado (área de interesse antes dos testes com 50 e 100) sem esperar o continente.

---

## 12. Decisões que precisam da sua aprovação

| # | Decisão | Recomendação |
|---|---|---|
| P1 | **Nome da branch desta etapa.** O app criou o worktree com a branch `claude/valdoria-architecture-streaming-f7c9b2` a partir da `origin/main` (`50d3213`). A branch sugerida, `feature/valdoria-world-architecture`, **não foi criada** para não deixar uma branch extra sem uso. Posso criá-la a partir deste HEAD com `git switch -c`, se você quiser (como foi feito na Etapa 1). | Criar `feature/valdoria-world-architecture` antes do primeiro commit |
| P2 | Tornar `MAX_PLAYERS` (hoje 8) configurável por argumento ou variável de ambiente, para os testes | Sim, mantendo 8 como padrão em produção até os testes passarem |
| P3 | Aprovar a arquitetura da seção 8 (grade de 64 m, `InterestManager`, snapshot por peer) como base | Sim |
| P4 | Regra social. **A diretriz foi confirmada** (seção 5.0: área social na cidade, só o grupo no mundo aberto, decisão no servidor). **Falta decidir a implementação:** a função da seção 5.1, a simetria e quando fazer | Implementar atrás de uma opção do servidor, para medir com e sem |
| P5 | Os limites das áreas sociais: começar com a cerca de `VillageWard` em Valdoria e um `MapSocialArea` por vila | Sim |
| P6 | Dungeons: **D-A** (compartilhadas, visibilidade por grupo) ou **D-B** (instanciadas por grupo) | D-B, com teto de instâncias |
| P7 | Chat com canais (global, local, grupo, sussurro) ou continuar só global | Canais, começando pelo local e o de grupo |
| P8 | Montaria ou movimento acima de 15 m/s no futuro? Muda as margens do streaming | Avisar antes de criar; hoje o máximo é 8,6 m/s |
| P9 | Reconexão: o grupo sobrevive a uma queda por alguns segundos (hipótese: 60 s)? | Sim |
| P10 | Marcação de monstro em combate (quem não está no grupo de quem acertou primeiro não acerta até o fim do combate) | Sim, se a regra social for aprovada |
| P11 | Navegação: manter linha reta + conferência de inclinação, e só fazer NavMesh se o teste pedir | Sim |
| P12 | Fila do Desafio da Horda por grupo ou área social (em vez de global) | Sim, junto com a regra social |
| P13 | Fazer os passos 1 a 7 do roadmap no mundo atual, antes da migração para o continente | Sim |
| P14 | Tamanhos iniciais para medir: setor de 256 m, célula de interesse de 64 m, raios da tabela 4.3 | Sim, como hipóteses, com as alternativas da seção 3.3 e 4.2 medidas juntas |

**Aguardando a sua aprovação antes de qualquer implementação.**
