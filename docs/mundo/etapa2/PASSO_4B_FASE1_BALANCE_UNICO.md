# Etapa 2, Passo 4B, Fase 1: `Econ._balance` uma vez por conexão, com payload em cache

Data: 28/11/2026. Situação: **implementado e testado, aguardando a sua avaliação.** Não houve staging, commit,
push, merge, rebase nem cherry-pick. A Fase 1B (sem expansão + zstd) e a Fase 2 (hash) **não** foram feitas.

Como ler: **(medido)** vem de uma execução real neste worktree. **(cálculo)** é uma conta sobre valores medidos.
**(código)** foi lido no fonte. **(estimativa)** depende de uma suposição, que vai indicada.

---

## 1. Objetivo

- Manter o envio de `Econ._balance` no `_register`.
- Tirar o segundo envio, redundante, do `_enter_world`.
- Montar o payload do `_balance` uma vez só, reaproveitá-lo entre conexões e refazê-lo se a instância de
  `Balance.tables` mudar.
- Não mudar o protocolo, a assinatura do RPC nem o formato das tabelas.

## 2. Diagnóstico anterior (Passos 3 e 4A)

- O `_balance` tem **2.049.200 bytes** serializados e ia **duas vezes por conexão** (no `_register` e no
  `_enter_world`), o que dava ~4,1 MB por peer antes do READY (Passo 3).
- As duas cópias eram idênticas byte a byte, e o `_register` sempre vem antes do `_enter_world` na mesma conexão.
  Nenhum consumidor dependia da segunda cópia (Passo 4A).
- Cada cópia era montada do zero: `to_dict()` (cópia funda) + `BalanceTables.encode` das 2.401 entradas, de
  72 a 85 ms medidos num script isolado (Passo 4A).

## 3. Implementação

### 3.1 Arquivos modificados

| Arquivo | Mudança |
|---|---|
| `scripts/autoload/econ.gd` | campos `_balance_wire_cache` / `_balance_wire_src`; função privada `_balance_wire()`; `server_send_balance` usa o cache; `server_send_initial` não manda mais o `_balance`; comentários atualizados |
| `scripts/autoload/network.gd` | só o comentário do `_enter_world` (linha ~433), que dizia que as tabelas iam ali |
| `docs/mundo/etapa2/PASSO_4B_FASE1_BALANCE_UNICO.md` | este relatório (novo) |

Não mudaram: o RPC `_balance` (assinatura, `reliable`, `call_remote`), o lado do cliente, `_register`,
`_enter_world` (a não ser o comentário), `_char_list`, `_accepted`, `BalanceTables`, `Balance`, os dados, a AOI e os
testes.

### 3.2 Como o cache funciona (código)

```gdscript
var _balance_wire_cache: Dictionary = {}
var _balance_wire_src: BalanceTables = null

func server_send_balance(peer: int) -> void:
	_balance.rpc_id(peer, _balance_wire())

func _balance_wire() -> Dictionary:
	if _balance_wire_src != Balance.tables:
		_balance_wire_cache = BalanceTables.encode(Balance.tables.to_dict()) as Dictionary
		_balance_wire_src = Balance.tables
	return _balance_wire_cache
```

- **Formato:** o argumento continua sendo `BalanceTables.encode(Balance.tables.to_dict())`, a mesma expressão de
  antes, só que avaliada uma vez.
- **Montagem lazy:** o primeiro `_register` do processo paga a montagem (uns 80 a 130 ms). Os outros recebem o
  mesmo `Dictionary` (de 3 a 14 µs medidos para a verificação).
- **O payload é tratado como imutável depois de montado:** o `Dictionary` em cache não deve ser modificado, porque
  é reenviado a cada conexão. Isso é uma convenção, não uma proteção: nada no código impede a escrita. Hoje ele só
  é lido pelo `rpc_id`, e o cliente recebe a sua própria cópia, desserializada. O comentário de `_balance_wire()`
  diz isso (ajustado no encerramento; antes dizia "Ninguém pode alterá-lo").

### 3.3 Invalidação

- `_balance_wire_src` guarda uma **referência forte** à instância de `Balance.tables` que gerou o payload. Se o
  `Balance` trocar de instância (`Balance.apply` ou `Balance.reload_local`, que fazem `tables = ...`), a comparação
  falha e o payload é refeito no próximo envio.
- A referência forte evita um falso acerto: a instância antiga não é liberada, então uma nova nunca reaproveita o
  mesmo endereço.
- **O que não é detectado:** uma mudança feita **dentro** da mesma instância (`BalanceTables.set_table`). Hoje só
  os testes unitários chamam `set_table`, em instâncias próprias, e o servidor nunca muda `Balance.tables` depois
  de iniciar (Passo 4A, seção 3.1). Quem criar uma recarga ao vivo precisa trocar a instância (como o `apply`
  já faz) e mandar as tabelas de novo aos peers conectados.

### 3.4 Construção do payload × serialização interna do RPC

| | O que é | Na Fase 1 |
|---|---|---|
| 1. **Construção do payload** | `Balance.tables.to_dict()` + `BalanceTables.encode(...)` | **reaproveitada pelo cache**: uma vez por processo do servidor (ou por troca de instância), não mais por conexão |
| 2. **Serialização interna do RPC** | o `rpc_id` do Godot converte o `Dictionary` em bytes de Variant e o fragmenta no ENet | **continua a cada envio, uma vez por conexão**. Medido: de 19 a 42 ms por envio, igual a antes (seção 5.3) |
| 3. **Possível otimização futura** | mandar bytes já serializados (`PackedByteArray`, eventualmente comprimidos) | **não implementada**: muda o tipo do argumento ou pede um RPC novo, o que está fora do escopo. Pode ser estudada à parte, junto da Fase 1B |

**A serialização interna do RPC não foi eliminada.** Ela caiu pela metade por conexão só porque agora há um
envio em vez de dois.

## 4. Testes

Godot 4.7.2 mono, Windows 11, Ryzen 5 5500X3D, headless. A bateria final rodou **sobre o código final, já sem a
instrumentação temporária**.

| Teste | Comando | Resultado |
|---|---|---|
| Unitários | `godot --headless --path . -s tests/unit/run.gd` | **726 testes, 0 falharam, 23.403 verificações** (medido, 2 execuções: uma com a instrumentação temporária, outra com o código final). Aparecem 10 `SCRIPT ERROR: Identifier not found: ItemDB/Network`, nas duas execuções, em arquivos sem relação com a mudança (`fx_epic.gd`, `item_slot.gd`, `bow_aura.gd`, `ui_theme.gd`, `paper_ink.gd` e testes de UI/áudio). Nenhum é do `econ.gd`. **Comprovado anterior à mudança** (auditoria final): uma cópia limpa do HEAD `6641578` (`git archive`, fora do repositório) dá os mesmos 726/0 e os mesmos 10 erros, idênticos linha a linha. É o limite conhecido do runner sem autoloads |
| Smoke do mundo | `res://scenes/world.tscn -- --smoketest --smoke-part=mundo` | **OK (0 falhas)** |
| Smoke de sistemas | `--smoketest --smoke-part=sistemas` | **OK (0 falhas)** |
| net_test (servidor + Ana + Beto, como no CI) | o mesmo do `deploy.yml`, portas 7790/8790, banco descartável | **3 de 3 execuções OK**: Ana 245 PASS / 0 FAIL e Beto 197 PASS / 0 FAIL em todas (1 com a instrumentação, 2 com o código final). Não houve falha intermitente nesta rodada. A linha "o jogador morreu" do Beto é informativa e aparece nas três |
| net_test com `--relogin` (segundo login da mesma conta) | o mesmo do CI, com `--relogin` no Beto, como no `README.md` (seção 4.2) | **2 de 2 execuções válidas OK**: Ana 245 / 0 e Beto **202** / 0 (os 197 de antes mais os 5 checks do relogin). Uma com o código final, outra com contadores temporários. Uma terceira tentativa não vale como resultado: o meu script de execução montou errado os argumentos do Beto, ele nem iniciou e a Ana falhou esperando o segundo jogador |

### 4.1 Verificações específicas (medido, com a instrumentação temporária da seção 6)

| Verificação | Evidência |
|---|---|
| O 1º envio, no `_register`, continua | os bots e o net_test receberam o `_balance` em toda conexão. A seleção, a criação e a entrada passaram |
| O 2º envio, no `_enter_world`, saiu | 0 envios com `where=enter_world` no servidor. Cada bot registrou **1** `_balance` recebido (antes: 2) |
| O conteúdo recebido é idêntico | o cliente mediu `var_to_bytes` do argumento recebido: **2.049.200 bytes, SHA-256 `7ec3a40aef53c442…`** em todas as cópias, antes e depois (24 cópias antes e 12 depois nos bots, mais 5 no net_test) |
| O cache é reaproveitado entre conexões | por processo do servidor: **1 `miss`** (a primeira conexão) e **`hit`** em todas as outras (7 hits com 8 bots, 4 no net_test) |
| `to_dict()` e `encode()` não se repetem por conexão | uma só linha `build` por processo do servidor. Os hits levam de 3 a 14 µs |
| Troca de personagem | net_test: `AnaSel` entrou com o herói, chamou `Network.rejoin()`, abriu uma **conexão nova** (peer 617672799), recebeu **1** `_balance` (cache `hit`) e a lista da conta. Todos os checks "trocar de personagem: …" passaram |
| Reconexão | net_test `_test_reconnect_keeps_state`: a Ana saiu e entrou de novo (peer 869256185), recebeu **1** `_balance` (`hit`) e ficou com o mesmo personagem, ouro, inventário e posição. Os checks passaram |
| Rejoin, no geral | 5 conexões no net_test (Beto, AnaSel, AnaSel de novo, Ana, Ana de novo) = **5 envios**, um por conexão, nenhuma conexão sem tabelas |
| Entrada no mundo | os 8 bots em todos os cenários chegaram a `loading -> world`. O net_test passou inteiro |
| Consumidores das tabelas | smoke (loja, fabricação, encantamento, classes), net_test (coleta via `WorldHarvest.node_def(Balance.tables…)`, estados, XP de grupo, Horda) e unitários, tudo verde |

### 4.2 Segundo login da mesma conta (`--relogin`, encerramento)

**Como o projeto habilita o teste (código):**
- `tests/net_test.gd` (cabeçalho, linhas 8 e 9): "`--relogin`: no fim, abre uma segunda conexão (outro processo,
  mesmo token) e espera esta ser derrubada". `--token=T` é o modo do segundo processo.
- Com `--relogin`, o `_test_second_login_kicks_first` (`net_test.gd:1412`) abre outro processo do Godot com
  `OS.create_process(..., "--nettest=…", "--name=<mesma conta>", "--token=<mesmo token>")`. O segundo processo
  pula o cadastro e o login (`second := token != ""`), entra com o mesmo token, confere que há só uma sessão da
  conta no servidor e grava `OK` em `user://nettest_<nome>_2.result`. O primeiro espera ser derrubado e ler o `OK`.
- `--relogin` também roda o `_test_bad_token` (token inválido recusado) antes de entrar.
- O `README.md` (seção Multiplayer) põe o `--relogin` no Beto. **São duas conexões reais da mesma conta**, em dois
  processos.

**Comando usado** (o do `deploy.yml`, com `--relogin` no Beto, como no README):

```
godot --headless --path . -- --server --port=7790 --http-port=8790 --db=<banco novo> --test --clock-offset=2500
godot --headless --path . -- --nettest=127.0.0.1:7790 --auth-url=http://127.0.0.1:8790 --peers=2 --name=Ana --horde=lead --expect-clock-offset=2500
godot --headless --path . -- --nettest=127.0.0.1:7790 --auth-url=http://127.0.0.1:8790 --peers=2 --name=Beto --horde=join --expect-clock-offset=2500 --relogin
```

**Resultado (medido):** os itens 1, 2, 3 e 6 e os peers citados vêm da execução com o código final. Os itens 4 e 5
vêm da execução com os contadores temporários, que tem outros números de peer e o mesmo fluxo.

| Verificação | Evidência |
|---|---|
| 1. A primeira conexão entra normalmente | `Beto na seleção` → `entrou com Beto` → `loading -> world` (peer 1663157750). O Beto fez todos os testes do mundo antes do relogin |
| 2. A segunda conexão da mesma conta é aceita | `Beto entrou de novo (peer 1677621875): derrubando o peer 1663157750` → `na seleção` → `entrou com` → `loading -> world`. Checks `PASS`: "abriu a segunda conexão" e "segunda conexão entrou na vila (OK)". O segundo processo também conferiu "só uma sessão da conta no servidor" (ele grava `OK` só se tudo passar) |
| 3. A primeira conexão recebe a rejeição esperada | `PASS` "segunda conexão com o mesmo token derruba a primeira" e "aviso de conta aberta em outro lugar (Sua conta entrou no jogo em outro lugar. Esta conexão foi encerrada.)" |
| 4. A segunda conexão recebe as tabelas uma única vez, no `_register` | com contadores temporários no servidor (seção 6): **1** `send` para o peer da segunda conexão, logo depois do `na seleção`. Nenhum envio no `_enter_world` |
| 5. O cache é reaproveitado, sem montagem nova | o envio da segunda conexão foi `cache=hit`. No processo inteiro: **6 conexões aceitas, 6 envios, 1 `build`** (só na primeira) |
| 6. O fluxo não fica preso | as duas conexões chegaram a `loading -> world`. Os dois clientes saíram com `NETTEST OK (0 falhas)` |
| Extra: token inválido | `recusado peer …: token inválido ou expirado`, **sem nenhum envio de tabelas** para esse peer. `PASS` "token inválido é recusado" |

O comportamento de login não foi alterado para o teste.

## 5. Benchmarks antes e depois

`tools/net_bench/run_bench.ps1 -Scenario city -Duration 40 -Warmup 5 -ExtraArgs "--metrics-interval=1"`, uma
execução por cenário, banco descartável copiado de um banco-modelo (`seed_accounts.ps1`), tudo na pasta da sessão,
fora do repositório. "Antes" = HEAD `6641578` com a instrumentação temporária. "Depois" = o código da Fase 1 com a
mesma instrumentação. A instrumentação só lê relógios e imprime, então pesa igual nos dois lados.

**Janela de entrada:** da primeira amostra com bytes do ENet até a amostra em que todos os bots estão READY
(resolução de 1 s), o mesmo critério do Passo 3.

### 5.1 ENet na janela de entrada (medido)

| Cenário | Bytes por peer, antes → depois | Total | Pacotes | Pico | Janela |
|---|---|---|---|---|---|
| 1 bot, AOI ligada | **4,21 → 2,23 MB (−47 %)** | 4,21 → 2,23 MB | 3.123 → 1.627 | 1.585 → 1.501 KB/s | 6,1 → 4,1 s |
| 2 bots, AOI ligada | **4,38 → 2,18 MB (−50 %)** | 8,76 → 4,35 MB | 6.528 → 3.381 | 4.107 → 2.014 KB/s | 8,1 → 7,1 s |
| 8 bots, AOI ligada | **4,96 → 2,72 MB (−45 %)** | 39,66 → 21,72 MB | 33.160 → 21.327 | 4.370 → 2.477 KB/s | 18,4 → 19,3 s |
| 1 bot, `--aoi=off` | **4,29 → 2,66 MB (−38 %)** | 4,29 → 2,66 MB | 3.461 → 2.334 | 2.017 → 1.301 KB/s | 5,2 → 5,1 s |

- **Comparação com o Passo 3:** o "antes" (4,21 a 4,96 MB por peer) bate com os 4,25 a 4,58 MB (AOI ligada) e os
  4,50 a 4,81 MB (`--aoi=off`) daquele relatório.
- **A queda esperada** era de 2.049.200 B por peer (cálculo). Com 1 e 2 bots, a queda medida foi de 1,98 e 2,20 MB.
  Com 8 bots e com `--aoi=off`, a parte de "depois" inclui proporcionalmente mais snapshot para quem já está
  READY dentro da janela, por isso o valor por peer fica acima de 2,05 MB e a redução parece menor.
- **A janela com 8 bots não encolheu.** Ela é dominada pelo espaçamento de 1,5 s entre os bots
  (`run_bench.ps1`) e pelo carregamento de Valdoria no cliente, não pela transferência.

### 5.2 Quantidade de envios de `_balance` (medido)

| Cenário | Antes | Depois |
|---|---|---|
| 1 bot | 2 | **1** |
| 2 bots | 4 | **2** |
| 8 bots | 16 | **8** |
| 1 bot, `--aoi=off` | 2 | **1** |
| net_test (5 conexões) | 10 (cálculo: 2 × 5) | **5** (medido) |

### 5.3 Tempo de CPU no servidor (medido com `Time.get_ticks_usec`)

| Medida | Antes (por cópia, 2 por conexão) | Depois |
|---|---|---|
| `to_dict()` | 12,2 a 20,6 ms | 13,8 a 20,0 ms, **uma vez por processo**; 0 nas outras conexões |
| `encode()` | 62,5 a 117,1 ms | 65,6 a 102,8 ms, **uma vez por processo**; 0 nas outras conexões |
| `_balance_wire()` num acerto do cache | – | **3 a 14 µs** |
| **Serialização interna do RPC** (duração do `rpc_id`) | 17,2 a 39,3 ms | 19,0 a 42,0 ms (bench) / 22,7 a 34,4 ms (net_test): **igual, continua por envio** |
| Total por conexão (montagem + RPC) | **197 a 333 ms** (medido: soma de `to_dict` + `encode` + `rpc_id` das duas cópias de cada uma das 12 conexões dos bots) | primeira conexão do processo: ~105 a 165 ms. **As outras: ~19 a 42 ms**, só o RPC |

- O `rpc_id` mede a serialização de Variant do argumento e o enfileiramento dos fragmentos no ENet. Os dois não
  foram separados, e a transmissão real acontece depois, no `poll` do ENet.
- Os tempos variam com a carga do quadro: os maiores são das execuções com vários bots ativos.

### 5.4 Picos de quadro do servidor (`frame_ms.wall.max`, medido)

| Cenário | Pico na janela de entrada, antes → depois | Pico depois do READY, antes → depois |
|---|---|---|
| 1 bot | 142 → 132 ms | 119 → 91 ms |
| 2 bots | 192 → 186 ms | 83 → 33 ms |
| 8 bots | **272 → 130 ms** | 79 → 38 ms |
| 1 bot, `--aoi=off` | 134 → 126 ms | 100 → 34 ms |

- Com 8 bots o pico de entrada caiu pela metade: deixaram de existir 15 montagens de ~100 ms. Com 1 e 2 bots ele
  quase não muda, porque o primeiro `_register` ainda paga a montagem (~85 a 130 ms) e há outros custos na
  entrada (carga e criação do personagem).
- **Os picos depois do READY não devem ser atribuídos à mudança.** Nada nesse trecho mudou. É ruído de uma
  execução por cenário, e um único quadro lento muda o máximo.

### 5.5 Tempo de entrada no mundo, no cliente (medido)

Do 1º `_balance` recebido até o `_econ_res(0)` (o estado inicial do `_enter_world`), no relógio do bot. Inclui a
seleção automática e a criação do personagem e, no "antes", a 2ª cópia (transferência mais ~140 a 250 ms de
`Balance.apply`).

| Cenário | Antes | Depois |
|---|---|---|
| 1 bot | 1.347 ms | **274 ms** |
| 2 bots | 1.602 / 1.371 ms | **303 / 289 ms** |
| 8 bots (média; mín.–máx.) | 2.067 ms (1.758–2.324) | **305 ms (229–356)** |
| 1 bot, `--aoi=off` | 1.219 ms | **229 ms** |

- **`Balance.apply` no cliente, por cópia:** de 133 a 252 ms (medido). Agora roda uma vez por conexão, antes
  eram duas.
- O tempo total até o READY também inclui o carregamento de Valdoria, que não mudou e não foi isolado.

## 6. Instrumentação temporária

- **O que foi:** linhas marcadas com `# TMP-4B` em `scripts/autoload/econ.gd`:
  - no servidor, relógio e `print` em volta da montagem, do `encode` e do `rpc_id`, mais hit/miss do cache;
  - no cliente, `print` no `_balance` recebido (horário, duração do `apply`, tamanho e SHA-256 de
    `var_to_bytes` do argumento) e no `_econ_res(0)`.
- **No encerramento (teste `--relogin`):** só no servidor, duas linhas `# TMP-4B` com `print`: uma no
  `server_send_balance` (peer e hit/miss) e outra no `_balance_wire()` quando monta (`build`). Sem relógio e sem
  mudança de lógica.
- **Removida, nas duas vezes:** `grep -rn "TMP-4B" scripts/ tests/ tools/` não encontra nada. No encerramento, o
  SHA-256 do `econ.gd` depois da remoção é igual ao de antes da instrumentação (`0a743f57…`). O `git diff` final
  só tem o cache, a remoção do 2º envio e os comentários.
- **Arquivos temporários:** os scripts de análise e de net_test, os bancos, os logs e os `.jsonl` ficaram na pasta
  da sessão (`%TEMP%\claude\…\scratchpad`), **fora do repositório**. Nenhum arquivo temporário foi criado no
  worktree.

## 7. Limitações

- **Uma execução por cenário** de benchmark, em loopback, na mesma máquina. Sem latência nem perda reais.
- **A serialização interna do RPC foi medida como a duração do `rpc_id`**, que inclui também o enfileiramento no
  ENet.
- **A janela de entrada tem resolução de 1 s** (amostras do `server_metrics`). O tempo de entrada no cliente foi
  medido entre dois eventos do `Econ`, não da tela de login até o READY.
- **O cenário de 4 bots** do Passo 3 não foi repetido: o pedido era de 1, 2 e 8 com a AOI e 1 sem ela.
- **Não foi testado** um servidor com JSON diferente do cliente na mesma versão (a razão de o envio existir). O
  caminho do cliente (`_balance` → `Balance.apply`) não mudou, e o conteúdo enviado é idêntico byte a byte.
- **Segundo login (seção 4.2), testado com limites:**
  - o teste usa **o mesmo token** nas duas conexões. Um login novo de outra máquina (token novo pela API HTTP)
    passa pela mesma regra de "uma sessão por conta" do `_register`, mas não foi executado;
  - a saída do segundo processo não é capturada (`OS.create_process`). O resultado dele vem do arquivo `OK` e do
    log do servidor;
  - a configuração do CI (`deploy.yml`) **não** liga o `--relogin`, então o CI não cobre esse caminho.
- **Ainda não testados:**
  - reconexão depois de uma queda real (`_on_server_disconnected`). O net_test só cobre sair e entrar de novo;
  - volta ao solo depois do online (`start_solo` → `reload_local`);
  - cliente de versão diferente (`_rejected` sem tabelas);
  - os caminhos acima não mudaram nesta fase.
- Só o Windows (o net_test do CI roda no Linux).

## 8. Riscos remanescentes

- **Recarga ao vivo das tabelas (não existe hoje):** quem criar uma precisa trocar a instância de `Balance.tables`
  (o cache se refaz sozinho) **e** mandar o `_balance` de novo aos peers já conectados. Uma mudança feita dentro
  da mesma instância (`set_table`) não invalida o cache.
- **Mutação do `Dictionary` em cache:** se algum código do servidor alterar o retorno de `_balance_wire()`, as
  conexões seguintes recebem o dado alterado. Hoje só o `server_send_balance` o lê.
- **Mutação de `Balance.tables` dentro da mesma instância:** o cache congela o estado do primeiro envio. Antes,
  cada envio relia o estado atual. A auditoria final não achou nenhum caminho de escrita no servidor:
  - nenhuma escrita direta, nem métodos que alteram, sobre `get_table(...)` ou sobre as variáveis estáticas que o
    `_populate` repovoa (`ItemDB.ITEMS` e as outras);
  - `set_table` só aparece em testes unitários, sempre em instâncias próprias;
  - nenhuma das 154 variáveis locais que recebem uma tabela por referência é escrita nas 60 linhas seguintes.
  - **Limite:** uma escrita feita dentro de uma função que recebe a subtabela como parâmetro não é pega por essa
    busca estática. O risco é baixo.
- **Primeira conexão do processo:** ainda paga a montagem (~85 a 130 ms) dentro do `_register`. Montar o cache
  ao subir o servidor tiraria isso da primeira entrada, mas mexeria no início do servidor, então ficou fora.
- **Memória:** o payload em cache (~2 MB de Variant) fica vivo o tempo todo no servidor, mais a instância antiga
  de `BalanceTables` se ela for trocada. É desprezível para o servidor.

## 9. Conclusão

- **Cada conexão agora recebe as tabelas uma única vez**, no `_register`, no mesmo formato e com os mesmos bytes
  de antes. Troca de personagem, reconexão, rejoin e o segundo login da mesma conta abrem conexão nova e recebem a
  sua cópia (seção 4.2).
- **O payload é montado uma vez por processo** e reaproveitado. `to_dict()` e `encode()` saíram do caminho de
  cada conexão (de 75 a 137 ms × 2 → 0, a não ser na primeira).
- **Efeito medido:**
  - de 38 a 50 % menos bytes do ENet por peer na entrada, e metade dos envios;
  - o pico de quadro com 8 bots entrando caiu de 272 para 130 ms;
  - no cliente, entre as tabelas e o estado inicial: de 1,22 a 2,32 s antes (2,07 s é a média com 8 bots, não o
    máximo) → de 0,23 a 0,36 s depois.
- **A serialização interna do RPC continua por envio**, de 19 a 42 ms por conexão. Ela não foi tocada.
- Os próximos ganhos grandes (itens sem expansão + zstd, que levaria a ~66 KB; hash de versão) são da Fase 1B e
  da Fase 2, **não iniciadas**.

**Aguardando a sua avaliação. A próxima fase não foi iniciada.**
