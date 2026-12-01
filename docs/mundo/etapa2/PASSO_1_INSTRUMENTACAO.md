# Etapa 2, Passo 1: instrumentação e métricas do servidor atual

Data: 27/11/2026. Situação: **concluído, aguardando a sua avaliação.** Não houve commit, push, merge nem rebase.
O Passo 2 **não** foi iniciado.

Escopo autorizado: medir o servidor como ele é hoje. **Não** foram feitos: AOI, streaming, mudança de replicação,
visibilidade social, IA de monstros, regras de grupo, buffs ou dungeons, mapas, cenas, coordenadas,
`project.godot` nem `MAX_PLAYERS` (continua 8).

Como ler: **(medido)** vem de um arquivo em `resultados/`. **(estimativa)** é uma conta feita a partir de um
valor medido. **(suspeita)** é uma explicação que não foi isolada.

---

## 1. Isolamento

| Item | Valor |
|---|---|
| Worktree | `D:\Projeto Godot\farm-survivors\.claude\worktrees\valdoria-architecture-streaming-f7c9b2` |
| Branch | `claude/valdoria-architecture-streaming-f7c9b2` (a mesma da proposta; nenhuma outra foi usada) |
| HEAD | `50d3213` (sem commits novos) |
| `main` | `2f213d4` (não tocada) |
| `pivot-roguelite` | `d9d2559` (não tocada) |
| `feature/anime-semi-realistic-terrain` | `46c3187` (não tocada) |
| `feature/valdoria-continent-prototype` | `cead4ad` (não tocada) |

## 2. O que foi implementado

### 2.1 Coletor de métricas do servidor (`scripts/server/server_metrics.gd`, novo)

Só existe com `--metrics=<arquivo.jsonl>`. **Sem a opção, o `Network` nem cria o nó**, e o jogo roda igual.
A cada 5 s (`--metrics-interval`), grava uma linha JSON com:

- **Jogadores:** reais (conectados e prontos), sintéticos, por mapa (`Regions.region_at`) e por região com nome
  (`Regions.area_at`).
- **Monstros:** registrados, vivos, acordados, dormindo, por estado e por mapa, e acordados por mapa.
- **Entidades replicadas por jogador:** linhas do snapshot e jogadores da zona.
- **Mensagens:** contagem e bytes de payload por tipo, por segundo e por peer. Também as mensagens recebidas
  (`player_state`, `player_event`).
- **ENet, medido pelo host:** bytes e pacotes enviados e recebidos por segundo.
- **Snapshot:** linhas, bytes, fragmentos (MTU de 1.392) e tempo para montar.
- **Tempo:** `process` e `physics` (média, p50, p99, máximo), intervalo real entre quadros, quadros acima de
  33 ms e passos de física por quadro.
- **Memória:** `static` e pico, objetos, nós, objetos de física ativos e pares de colisão.
- **Por peer:** RTT e perda (`ENetPacketPeer`).

No fim (`--metrics-duration`, com o aquecimento `--metrics-warmup` fora das contas), grava um resumo e fecha o
servidor. O resumo traz também a **estimativa de banda para 8, 20, 50 e 100 jogadores** com o código de hoje,
calculada a partir dos tamanhos medidos.

### 2.2 Ganchos no `Network` (`scripts/autoload/network.gd`, +52 −5 linhas)

- `var metrics: Node = null`. Ele é criado em `start_server` só com `--metrics=`. O cliente e o solo nunca o
  criam.
- Nos envios a monstros, a lista `_enemy_peers(e)` passa a ser guardada em `to`. É a mesma chamada, feita uma
  vez, como antes.
- Nos relays (estado, evento, visual e chat), a lista `to` só é preenchida com `if metrics:`. Sem a opção, fica um
  `Array` vazio por chamada.
- Depois de cada laço vem `if metrics: metrics.sent_args(...)`. **Os RPCs, os argumentos, a ordem e quem recebe
  não mudaram.** A prova A/B está na seção 12.2.
- Mensagens instrumentadas: `_enemy_snapshot` (com o tempo de montagem), `_enemy_spawned`, `_enemy_died`,
  `_enemy_guarded`, `_enemy_gone`, `_enemy_hit_fx`, `_player_state_relay`, `_player_event_relay`,
  `_player_look_relay` e `_chat_msg`.
- **Não instrumentadas:** Econ, Party, Social, Hub, Weather e Horda. O que elas mandam aparece no total do ENet e
  não por tipo. A conferência abaixo mostra que é pouco: o ENet medido dá 1,02 × o payload instrumentado.

### 2.3 Carga sintética (no mesmo coletor)

Opções: `--bench-synth=N --bench-scenario=spread|region|city|combat|dungeon`.

- Cria N réplicas `Player` remotas no servidor, **as mesmas que ele cria para quem conecta**. Elas andam em
  círculos pelo cenário, com o estado a 20/s.
- Nos cenários de combate, cada réplica bate (`Enemy.take_damage`) no monstro mais perto a cada 1 s.
- **Não são peers:** não mandam nem recebem pacotes, não ganham XP nem loot e não aparecem em `Network.players`.
- **Só ligam num servidor de teste (`--test`).** Sem `--test`, o coletor avisa e desliga a carga sintética.
- Servem para medir a **CPU** com mais de 8 jogadores sem mexer no `MAX_PLAYERS`.
- `--bench-synth-probe` desliga o script das réplicas. É a sonda que separa o custo do `Player` remoto (seção 5.3).

### 2.4 Cliente de medição (`tools/net_bench/bench_bot.gd`, `bench_bot_launcher.gd`, `bench_bot.tscn`, novos)

- É o cliente de verdade, headless. Loga numa conta de teste, entra no mundo, vai para o cenário e anda (e
  bate, no combate).
- Grava o que **recebeu**: bytes e pacotes do ENet, snapshots por segundo, monstros e jogadores replicados, RTT,
  fps e tempo de quadro.
- Só move o próprio personagem, e fica imune para não morrer no meio da medição.

### 2.5 Cenários e scripts de execução

| Arquivo | Função |
|---|---|
| `scripts/server/bench_scenarios.gd` | Pontos de cada cenário, os mesmos para os bots e para os sintéticos |
| `tools/net_bench/run_bench.ps1` | Roda um cenário: servidor, bots, CPU e RAM do processo medidos de fora a cada 5 s |
| `tools/net_bench/seed_accounts.ps1` | Cria um banco-modelo com as contas `Bench0..7` (o servidor só aceita 3 cadastros por IP por processo, `AccountStore.REGISTER_MAX`) |

Os cenários usam só coordenadas que já existem:

| Cenário | Onde | O que distingue |
|---|---|---|
| `spread` | 5 pontos no Vale + Pântano, Geleira e Vulcão | Jogadores **distribuídos pelo mundo** |
| `region` | Vale fora da vila, raio de 85 m | **Concentrados na mesma região** |
| `city` | Dentro da cerca da vila (`VillageWard`) | **Cidade** (os monstros não entram) |
| `combat` | Toca dos Goblins, batendo | **Combate contra grupos de monstros** |
| `dungeon` | Covil das Raízes (`dg_bosque`), batendo | **Dungeon** |

---

## 3. Ambiente e método

| Item | Valor |
|---|---|
| Máquina | AMD Ryzen 5 5500X3D (6 núcleos / 12 threads), 31,9 GB, Windows 11, a mesma da Etapa 1 |
| Godot | 4.7.2 mono, headless, física `DEFAULT` (sem Jolt), `Engine.max_fps = 60` no servidor |
| Rede | Loopback (127.0.0.1): **sem latência nem perda de verdade** |
| Por cenário | 20 s de aquecimento, depois 60 s de coleta a cada 5 s. Banco SQLite descartável por cenário. Uma execução por cenário (sem repetição) |
| Matriz | 26 cenários: base sem jogadores; 8 bots reais × 5 cenários; sintéticos 8, 20, 50 e 100 × 5 cenários; mais a sonda |
| Brutos | `docs/mundo/etapa2/resultados/` (um `.jsonl` por cenário, `_proc.csv` com CPU e RAM, `_bot<i>.json` por bot e `tabela_resumo.txt`) |

**Como o tempo foi lido:** o monitor `TIME_PHYSICS_PROCESS` do Godot dá o tempo de **um passo** de física. Isso
foi deduzido comparando com o intervalo real dos quadros e com os passos contados por quadro. Quando um passo
mais o `process` passa de 16,7 ms, o motor roda vários passos por quadro, até o máximo de 8. A partir daí a
simulação fica **mais lenta que o tempo real**. É a "espiral de física" que o relatório da Horda de 14/11 já
tinha descrito no cliente. A coluna "passos/quadro" mostra isso: 1,00 = em dia; 8,00 = travado no limite.

---

## 4. Resultados

### 4.1 Rede: clientes reais (medido, até 8 conexões)

| Cenário | Jogadores prontos (média) | Saída total do servidor (ENet) | Pacotes/s saindo | Saída por jogador (ENet ÷ jogadores) | Bot: recebido | Bot: pacotes/s | Bot: monstros replicados | RTT do bot |
|---|---|---|---|---|---|---|---|---|
| `city` | 6 | 1.957 KB/s | 2.113 | 331 KB/s | 338 KB/s | 361 | 377 | 35 ms |
| `combat` | 7 | 2.306 KB/s | 2.630 | 338 KB/s | 337 KB/s | 382 | 372 | 35 ms |
| `dungeon` | 6 | 2.097 KB/s | 2.164 | 360 KB/s | 354 KB/s | 363 | 396 | 42 ms |
| `region` | 6 | 2.219 KB/s | 2.549 | 349 KB/s | 310 KB/s | 357 | 377 | **114 ms** |
| `spread` | 3 | 1.198 KB/s | 1.531 | 366 KB/s | 183 KB/s | 237 | 375 | **97 ms** |

Detalhes medidos:

- **Snapshot de monstros:** 16,4 a 17,4 KB por pacote, **12 ou 13 fragmentos** do ENet, 20 vezes por segundo,
  sempre com **todos** os 372 a 396 monstros vivos, em qualquer cenário.
- **O snapshot é 97,7 % dos bytes enviados** (no `city`: 1.918 KB/s de snapshot, 44 KB/s de relay de jogadores
  e 0,1 KB/s de visual).
- **Conferência do instrumento:** o ENet medido dá 1,018 a 1,024 × o payload estimado pelo coletor. A estimativa
  de cabeçalho por RPC (8 bytes) está correta dentro de uns 2 %.
- **Relay de jogadores:** 555 a 808 RPCs por segundo com 6 ou 7 jogadores, que é o N × (N − 1) × 20 esperado.
- **Entrada de jogadores:** cada um que entra recebe os ~380 `_enemy_spawned` de uma vez. Na fase de entrada, o
  servidor mandou **2 a 3 MB/s** com 0 a 3 jogadores prontos, e os quadros chegaram a **150–200 ms** (teste
  `try2`, e `quadro_max` de 168 e 199 ms nos cenários `city` e `region`).
- O bot recebe menos que a média no `spread` e no `region` porque **o servidor estava em espiral** e mandava menos
  snapshots por segundo. Ver a seção 4.2.

**Limitação (medido):** em cada execução, de **1 a 3 dos 8 bots** perderam a conexão no meio
("Conexão com o servidor perdida"), em t ≈ 6 a 9 s ou em t ≈ 35 s. Os que caíram perto de t ≈ 54 s são o
servidor fechando no fim. A média de prontos foi de 6 a 7 (3 no `spread`). A causa **não foi isolada**
*(suspeita: pacotes não confiáveis de 16 KB em 12 fragmentos, a espiral do servidor e 9 processos do Godot
disputando 6 núcleos)*. **Isso, por si, é um achado:** mesmo com 8 jogadores locais a conexão não ficou estável.

### 4.2 CPU do servidor: carga sintética (medido, sem rede, sem bots disputando a CPU)

Tempo de **um passo de física** (ms), `process` por quadro (ms), passos por quadro e monstros acordados:

| Jogadores | `city` | `combat` | `dungeon` | `region` | `spread` |
|---|---|---|---|---|---|
| 0 (base) | 3,84 · 4,29 · **1,00** · 6 acordados | | | | |
| 8 | 7,0 · 5,1 · **1,00** · 19 | 8,3 · 4,8 · **1,00** · 17 | 8,5 · 4,3 · **1,00** · 38 | 15,2 · 5,4 · **1,02** · 94 | 26,2 · 6,5 · **8,00** · 237 |
| 20 | 10,9 · 4,9 · **1,00** · 20 | 11,1 · 4,9 · **1,00** · 18 | 12,9 · 4,6 · **1,01** · 38 | 23,6 · 5,6 · **8,00** · 114 | 34,2 · 6,5 · **8,00** · 244 |
| 50 | 20,4 · 7,2 · **7,97** · 22 | 20,5 · 5,2 · **7,98** · 17 | 23,3 · 5,1 · **8,00** · 38 | 35,1 · 6,3 · **8,00** · 119 | 54,9 · 7,4 · **8,00** · 250 |
| 100 | 36,5 · 7,8 · **8,00** · 22 | 35,1 · 6,2 · **8,00** · 17 | 39,0 · 6,7 · **8,00** · 38 | 55,4 · 6,5 · **8,00** · 119 | 88,0 · 8,7 · **8,00** · 253 |

Outras medidas:

| Medida | Valor |
|---|---|
| CPU do processo, base sem jogadores | 34 % de um núcleo |
| CPU do processo, em espiral | **100 % de um núcleo** (o servidor é limitado pela thread principal) |
| Intervalo real entre quadros em espiral | 135 ms (50, `city`) a 669 ms (100, `spread`); a simulação anda a uma fração do tempo real |
| Memória `static` | 390 MB na base, 413 MB com 100 sintéticos (≈ 0,2 MB por réplica) |
| Working Set do processo | 571 a 599 MB |
| Montar o snapshot | 1,1 a 1,5 ms (sintético) e 1,8 a 2,3 ms (com bots) por snapshot, 20 por segundo: 2 a 5 % de um núcleo |
| Custo do próprio gerador sintético | 0,09 ms (8) a 1,1 ms (100) por passo, já incluído no tempo de física acima |
| Nós na cena do servidor | ≈ 26 mil |

### 4.3 Custo por jogador e por monstro (estimativa a partir das medições acima)

| Fonte do custo, por passo de física | Valor | Como foi obtido |
|---|---|---|
| Mundo parado (380 monstros, quase todos dormindo) | **3,8 ms** | Base sem jogadores |
| Cada **monstro acordado** | **≈ 0,09 ms** | 8 sintéticos: 19 → 237 acordados, 7,0 → 26,2 ms |
| Cada **réplica de jogador** no servidor | **≈ 0,33 ms** | `city` (quase nenhum monstro acorda): 8 → 100 jogadores, 7,0 → 36,5 ms |
| ... dela, o **script do `Player` remoto** | **≈ 0,24 ms** | Sonda: com o script das réplicas desligado, 100 no `city` deu **12,9 ms** contra 36,5 ms |
| ... e o resto (monstros conferindo jogadores, gerador) | ≈ 0,08 ms | 12,9 ms − 3,8 ms da base − 1,0 ms do gerador, ÷ 100 |

O orçamento de um passo é de uns **11 a 12 ms**, para sobrar espaço ao `process` dentro dos 16,7 ms.

### 4.4 Comparação entre cenários

| Cenário | O que pesa | Observado |
|---|---|---|
| **Cidade** | Só as réplicas de jogador: os monstros não entram na vila | Em dia com 20 jogadores (medido); em espiral com 50 (medido). O limite fica em **uns 25 jogadores** *(estimativa: 8 + (11,5 − 7,0) ÷ 0,33 ≈ 22 a 25)*. Pior cenário de **banda** por causa do relay N × (N − 1) |
| **Combate** | Poucos monstros acordados (o acampamento é pequeno): 17 a 34 | Igual à cidade na CPU. O combate em si não custa mais que andar perto dos monstros |
| **Dungeon** | Acorda a dungeon inteira (38 monstros, área compacta) | Um pouco acima da cidade |
| **Mesma região** | Acorda uns 95 a 120 monstros do Vale | **Espiral a partir de uns 10 jogadores** (com 8: 1,02 passos; com 20: 8) |
| **Distribuídos** | Acorda **todos** os mapas (≈ 240 a 250 monstros) | **Espiral com 8 jogadores**, sintéticos ou reais |

**Para 20, 50 e 100 jogadores:** só os cenários concentrados com 20 jogadores (cidade, combate, dungeon) ficaram
em dia. **Com 50 e com 100, todos os cenários entraram em espiral.**

### 4.5 Estimativa de banda para 20, 50 e 100 com o código de hoje (estimativa)

Calculada pelo coletor com os tamanhos medidos (snapshot de ~16,6 KB e relay de ~80 bytes a 20/s) e calibrada
pelo ENet (fator de 1,02).

| Jogadores | Por jogador | Total do servidor | Relays de jogador por segundo | Meta do Documento do Mundo |
|---|---|---|---|---|
| 8 | 335 KB/s | 2,6 MB/s | 1.120 | 48 KB/s por jogador; 5 MB/s no total |
| 20 | 354 KB/s | 6,9 MB/s | 7.600 | |
| 50 | 401 KB/s | 19,6 MB/s | 49.000 | |
| 100 | 479 KB/s | **46,8 MB/s** | **198.000** | |

**Já com 8 jogadores, a banda por jogador fica uns 7 vezes acima da meta** (medido: 331 a 366 KB/s).

---

## 5. Principais gargalos (em ordem)

1. **Rede: o snapshot de monstros mandado inteiro a todos** (medido). É 97,7 % dos bytes, vai em 12 ou 13
   fragmentos e não depende de onde o jogador está: o bot dentro da vila recebe os monstros do Vulcão. É o maior
   problema de banda e a suspeita principal das quedas de conexão.
2. **CPU: a física dos monstros acordados** (medido: ≈ 0,09 ms por monstro por passo). Jogadores espalhados
   acordam o mundo inteiro, e **8 jogadores espalhados já põem o servidor em espiral**. A área de interesse não
   resolve isso: o monstro acordado custa a mesma coisa sendo replicado ou não.
3. **CPU: a réplica de cada jogador no servidor** (medido: ≈ 0,33 ms por jogador por passo, dos quais ≈ 0,24 ms
   são o script do `Player` remoto). Com 100 jogadores, as réplicas sozinhas custam uns 33 ms por passo, 3 vezes
   o orçamento, **mesmo sem nenhum monstro acordado**. A área de interesse também não resolve isso.
4. **Entrada de jogadores:** cada um que entra recebe ~380 spawns de uma vez (2 a 3 MB/s e quadros de 150 a
   200 ms medidos). Com mais gente entrando junto, isso se repete.
5. **Relay de jogadores todos-para-todos:** pequeno em bytes hoje (44 KB/s com 6 jogadores), mas cresce com
   N² (198 mil RPCs por segundo estimados com 100 jogadores).
6. **Thread única:** em espiral, o processo fica em 100 % de um núcleo e o resto da máquina ociosa.

## 6. O que deve receber AOI primeiro

1. **Primeiro: os monstros**, ou seja, o snapshot por peer e o spawn/gone por peer (Passo 4 do roadmap). É
   97,7 % da banda e resolve também a rajada de entrada: quem entra recebe os monstros perto, não os 380. A função
   `_enemy_peers(e)` já é o ponto de entrada.
2. **Depois: o relay de jogadores e os eventos** (Passo 5), por causa do crescimento N².
3. **O `look` e o chat** não precisam de prioridade (menos de 0,1 % dos bytes medidos).

**Importante:** a AOI resolve a **rede**, não a **CPU**. Para 50 e 100 jogadores, as medições mostram que é
preciso também, fora do escopo da AOI:
- **avaliar o Jolt** (a Etapa 1 mediu que ele divide o custo de física dos corpos por uns 6,5);
- **uma réplica de jogador mais leve no servidor** (hoje é o `Player` completo, a 0,24 ms de script por passo);
- **e, depois, os monstros adormecidos** da proposta (Passo 7), que tiram do processamento as áreas sem ninguém.

Essas três são decisões suas e não foram tocadas.

## 7. Limitações desta medição

- **`MAX_PLAYERS = 8` não foi alterado.** A rede real foi medida com até 8 conexões (6 a 7 prontas em média). Os
  números de 20, 50 e 100 são **CPU medida com réplicas sintéticas** e **banda estimada** pelos tamanhos medidos.
- **As réplicas sintéticas não são peers.** Ficam de fora o custo de receber 20 `_player_state` por segundo de
  cada jogador e o custo de mandar os RPCs e o snapshot a N peers. O custo real com N jogadores deve ser
  **maior** que o medido aqui. As réplicas também não têm o visual equipado.
- **Bots e servidor rodaram na mesma máquina.** A CPU dos cenários com bots está inflada pela disputa (9
  processos do Godot em 6 núcleos). Por isso a CPU foi lida dos cenários sintéticos.
- **Loopback:** sem latência nem perda de verdade. O RTT de 35 a 114 ms veio do servidor ocupado, não da rede.
- **Windows apenas.** Linux e Docker continuam PENDENTES (a Etapa 1 também não tinha ambiente).
- **Uma execução por cenário**, sem medir a variação entre execuções.
- **Quedas de bots** (seção 4.1): a causa não foi isolada.
- **Fora da medição:** uso da CPU por thread, alocação de memória por quadro e tempo de gravação do SQLite.

## 8. Proposta para uma etapa posterior: o limite de 8 jogadores

Tornar o limite configurável por argumento (`--max-players=N`), com **8 como padrão**. Isso deixa produção igual e
permite os testes reais com 20 ou mais. Precisa de autorização. Também seria necessário:
- um bot sem mundo (o cliente completo pesa uns 500 MB e disputa a CPU: 100 cabem só em várias máquinas);
- o banco-modelo de contas (`seed_accounts.ps1`), já pronto.

## 9. Como repetir

```powershell
$G = "C:\Users\Diego\OneDrive\Área de Trabalho\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe"
```

```powershell
& .\tools\net_bench\seed_accounts.ps1 -Godot $G -DbPath $env:TEMP\bench_template.db -Count 8
```

```powershell
& .\tools\net_bench\run_bench.ps1 -Godot $G -OutDir $env:TEMP\bench -Name real8_city -Scenario city -Bots 8 -TemplateDb $env:TEMP\bench_template.db
```

```powershell
& .\tools\net_bench\run_bench.ps1 -Godot $G -OutDir $env:TEMP\bench -Name syn50_spread -Scenario spread -Synth 50
```

Antes da primeira execução num worktree novo, é preciso importar o projeto (`--headless --import`, uns 90 s).

## 10. Verificação

| Teste | Resultado |
|---|---|
| Unitários (`tests/unit/run.gd`) | **707 testes, 0 falhas**, antes e depois da revisão. O runner imprime erros de compilação que não vêm desta etapa (seção 12.4) |
| Multiplayer (`net_test`, servidor + Ana + Beto, igual ao CI) | 1ª execução: Ana passou; Beto teve 1 falha de relógio (−3,0 s, seção 12.3). 2ª execução: as duas passaram. **3ª execução, depois da revisão: as duas passaram, 0 falhas** (Ana 240 PASS, Beto 196 PASS) |

## 11. Arquivos

| Arquivo | Situação |
|---|---|
| `scripts/autoload/network.gd` | **modificado** (+52 −5): ganchos `if metrics:`, sem mudar quem recebe o quê |
| `scripts/server/server_metrics.gd` (+ `.uid`) | novo |
| `scripts/server/bench_scenarios.gd` (+ `.uid`) | novo |
| `tools/net_bench/bench_bot.gd`, `bench_bot_launcher.gd`, `bench_bot.tscn` (+ `.uid`) | novos |
| `tools/net_bench/run_bench.ps1`, `seed_accounts.ps1` | novos |
| `docs/mundo/etapa2/PASSO_1_INSTRUMENTACAO.md` | novo (este) |
| `docs/mundo/etapa2/resultados/` | novo (94 arquivos, 1,2 MB de medições brutas) |
| `docs/mundo/ETAPA_2_ARQUITETURA.md` | proposta da Etapa 2, anterior ao Passo 1; não foi alterada e **fica fora do commit do Passo 1** |
| `shaders/flame_channel/flame_smoke.gdshader.uid`, `tools/lightning_golem_demo.gd.uid`, `tools/loot_fx_shot.gd.uid` | gerados pela importação headless para arquivos que já existiam (como na Etapa 1); não são desta etapa e não foram apagados |

Bancos de teste, logs e execuções intermediárias ficaram na pasta temporária da sessão, fora do repositório.

---

## 12. Revisão do checkpoint (antes do commit)

### 12.1 O que a revisão corrigiu (só no Passo 1)

| # | Problema | Correção |
|---|---|---|
| 1 | Sem `--metrics=`, os relays ainda montavam a lista `to` de destinatários (trabalho a mais, sem efeito na rede) | `to.append(pid)` só com `if metrics:` |
| 2 | A carga sintética podia ser ligada num servidor de produção (`--metrics= --bench-synth=N`) e atrair monstros de verdade | Passa a exigir `--test`; sem ele, avisa e desliga |
| 3 | O comentário do coletor dizia "physics por quadro" | Corrigido para "por passo", com uma nota sobre as aproximações (`RPC_OVERHEAD`, `ENET_MTU`) |
| 4 | `run_bench.ps1` podia deixar processos de bot órfãos se o servidor fechasse antes | Encerra só os bots desta execução (mesma porta) |
| 5 | `run_bench.ps1` e `seed_accounts.ps1` estavam em UTF-8 sem BOM. O PowerShell 5.1 lê esses arquivos como ANSI e estraga os acentos das mensagens | Gravados em UTF-8 com BOM; sintaxe conferida pelo parser do PowerShell (0 erros) |
| 6 | `resultados/tabela_resumo.txt` tinha acentos estragados e vírgula decimal em duas colunas | Acentos e números corrigidos; nenhum valor mudou |

### 12.2 Desligada por padrão: prova A/B (medido)

Os mesmos 2 clientes de medição, no cenário `city` por 30 s, contra o servidor sem e com `--metrics=`:

| Servidor | Linhas `[metrics]` no log | Recebido por cliente | Pacotes/s | Snapshots/s | Monstros / jogadores replicados |
|---|---|---|---|---|---|
| **sem** `--metrics=` | **0** | 335,1 e 334,5 KB/s | 284,1 e 283,5 | 20,0 e 20,0 | 380 / 1 |
| **com** `--metrics=` | 12 | 334,6 e 334,6 KB/s | 283,7 e 283,6 | 20,0 e 20,0 | 380 / 1 |

A diferença fica abaixo de 0,2 %, dentro do ruído. **O envio e o recebimento de pacotes não mudam.**

### 12.3 A falha de relógio do `net_test` (analisada; o teste não foi alterado)

- **A verificação:** `tests/net_test.gd` compara `Weather.now()` com `Time.get_unix_time_from_system() +
  --expect-clock-offset` e exige uma diferença abaixo de 3,0 s.
- **O que foi medido nas 4 execuções:** Ana −2,1, −0,8 e −1,1 s; Beto −3,0 (falhou), −2,9 e −1,1 s. **A diferença
  é sempre negativa** (o cliente fica atrás do servidor) e varia com a carga da máquina.
- **Por que ela existe** (pelo código de `scripts/autoload/weather.gd`):
  1. O servidor manda `_sys()` no `server_send_clock`, logo antes do `_accepted`. O cliente soma só **meio RTT**
     do ENet. Se o pacote espera na fila enquanto o cliente está num quadro longo (headless, carregando), esse
     tempo não é descontado e o relógio do cliente fica atrasado.
  2. `Weather.now()` devolve `_clock`, que só é atualizado no `_process`. Logo depois de um quadro longo, o valor
     pode estar velho.
  - Nenhuma das duas foi isolada com medição. As duas dão erro negativo que cresce com a máquina ocupada, que é
    o que se viu.
- **Não vem do Passo 1:** `weather.gd` e `net_test.gd` não foram alterados, o servidor do `net_test` roda sem
  `--metrics=`, e a falha apareceu com a máquina mais carregada. Passou nas outras três execuções.
- **Recomendação (não feita, precisa da sua decisão):** medir o atraso de entrega do `_server_clock` ou reenviar
  o relógio depois do mundo carregado, em vez de aumentar a tolerância.

### 12.4 O erro de compilação em `test_ui_theme.gd` (documentado; o teste não foi alterado)

- **O que o runner imprime** (`tests/unit/run.gd`, com `-s`):
  - `Identifier not found: ItemDB` em `scripts/ui/item_slot.gd:65`, o que derruba `paper_ink.gd` → `ui_theme.gd`
    → `test_ui_theme.gd` ("Failed to compile depended scripts");
  - `Identifier not found: Network` em `scripts/autoload/sfx.gd:106`;
  - `Identifier not found: ItemDB` em `scripts/fx_epic.gd:264`.
- **Causa:** o runner (`-s`) não carrega os autoloads, então um script que cita `ItemDB` ou `Network` pelo nome
  não compila na primeira carga. A memória do projeto já registra esse limite.
- **Efeito:** os 5 testes de `test_ui_theme.gd` aparecem como `ok` em seguida, e o total fica **707 testes, 0
  falhas**. O erro é só uma mensagem de carga.
- **Não vem do Passo 1:** nenhum desses arquivos foi alterado (`git diff 50d3213` vazio para `scripts/ui/`,
  `tests/`, `sfx.gd` e `fx_epic.gd`). As mesmas 9 mensagens aparecem antes e depois da revisão.

### 12.5 Arquivos acidentais, gerados e dados sensíveis

- **Fora do commit:**
  - os três `.uid` gerados pela importação para arquivos antigos (`flame_smoke.gdshader.uid`,
    `lightning_golem_demo.gd.uid`, `loot_fx_shot.gd.uid`);
  - `docs/mundo/ETAPA_2_ARQUITETURA.md`, que é da proposta, não do Passo 1;
  - bancos `.db`, logs e as execuções de teste (`try`, `try2`, `ab`), que ficaram na pasta temporária.
- **Dentro do commit:** os `.uid` dos scripts novos. O projeto versiona os `.uid`.
- **Medições:** 94 arquivos, 1,2 MB, que são os 27 `.jsonl`, os 26 `_proc.csv`, os 40 `_bot*.json` e a tabela.
- **Dados sensíveis:** procurei por caminhos de usuário, nome, e-mail, token, senha e `Bearer` e não achei
  nada. Os únicos nomes são das contas de teste `Bench0..7`; os peers são ids aleatórios do ENet.
- **Credenciais de teste no código:** a senha fixa `bench-1234` das contas dos bots, só para bancos
  descartáveis, como a `TEST_PASS` do `net_test`.

**Aguardando a sua avaliação. O Passo 2 não foi iniciado.**
