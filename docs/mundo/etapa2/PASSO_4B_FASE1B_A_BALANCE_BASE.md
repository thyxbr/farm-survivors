# Etapa 2, Passo 4B, Fase 1B-a: `_balance` só com os itens-base

Data: 28/11/2026. Situação: **implementado e testado, aguardando a sua avaliação.** Não houve staging, commit,
push, merge, rebase nem cherry-pick. A Fase 1B-b (zstd) **não** foi feita.

Como ler: **(medido)** vem de uma execução real neste worktree. **(código)** foi lido no fonte. **(cálculo)** é uma
conta sobre valores medidos. **(estimativa)** depende de uma suposição, que vai indicada.

---

## 1. Objetivo

- Mandar no `_balance` a tabela `items` só com os 309 itens-base, sem as 2.092 variantes de qualidade e de afixo.
- Deixar o cliente refazer as variantes no `from_dict`, como ele já faz hoje.
- Conferir, uma vez por processo, que a reexpansão dá exatamente as tabelas do servidor. Se não der, mandar as
  tabelas inteiras, como na Fase 1.
- Sem mudar o RPC, o protocolo, o cliente ou o fluxo de login.

## 2. Implementação

### 2.1 Arquivos

| Arquivo | Mudança |
|---|---|
| `scripts/balance/balance_tables.gd` | 4 funções estáticas puras: `base_tables`, `wire_matches`, `balance_wire`, `pick_wire` |
| `scripts/autoload/econ.gd` | o `_balance_wire()` da Fase 1 passa a montar o cache com `BalanceTables.balance_wire(Balance.tables)`; comentários atualizados |
| `tests/unit/test_balance.gd` | 3 testes novos: `test_base_wire_current_data`, `test_base_wire_edge_cases`, `test_base_wire_fallback` |
| `docs/mundo/etapa2/PASSO_4B_FASE1B_A_BALANCE_BASE.md` | este relatório (novo) |

Não mudaram:
- **na rede:** o RPC `_balance(tables: Dictionary)`, com assinatura, anotações e lado do cliente iguais. Também
  `network.gd` (fica só o comentário da Fase 1), `_register`, `_enter_world`, o login, a reconexão e o segundo
  login;
- **nas tabelas e no jogo:** `ItemQuality`, `Balance`, os dados, a AOI e o gameplay.

### 2.2 Como funciona (código)

| Função | O que faz |
|---|---|
| `base_tables(bt)` | cópia funda das tabelas (decodificadas) com `items` filtrado por `ItemQuality.base(id) == id`. Só filtra quando há `items` **e** `recipes`, que é a mesma condição em que o `_expand` roda. As outras 22 tabelas vão inteiras |
| `wire_matches(bt, wire)` | **(corrigida, seção 10)** `_same_on_client(encode(bt.to_dict()), wire)`: o cliente fica com o mesmo resultado recebendo `wire` e recebendo o payload completo da Fase 1 |
| `balance_wire(bt)` | `pick_wire(bt, encode(base_tables(bt)))` |
| `pick_wire(bt, reduced)` | monta `full = encode(bt.to_dict())` (o payload da Fase 1). Devolve `reduced` se `_same_on_client(full, reduced)`; senão `push_warning` e devolve esse mesmo `full` |
| `_same_on_client(full, reduced)` | **(nova, seção 10)** `var_to_bytes(from_dict(decode(full))._tables) == var_to_bytes(from_dict(decode(reduced))._tables)`: os dois resultados depois do processamento do cliente (`decode` + `from_dict`, que expande), byte a byte, inclusive tipos e ordem das chaves |

A primeira versão desta fase comparava o resultado do cliente com as tabelas **do servidor**. A auditoria final
mostrou que isso derrubava a otimização sem necessidade com cores e vetores de alta precisão. Foi corrigido na
seção 10: agora a comparação é entre os dois caminhos de transmissão, como foi pedido.

**Cache (Fase 1, mantido):**
- mesmo `_balance_wire_cache` e mesmo `_balance_wire_src`, com invalidação pela identidade da instância de
  `Balance.tables`;
- a montagem e a conferência rodam só no primeiro `_register` do processo, ou quando a instância muda;
- as outras conexões reaproveitam o mesmo `Dictionary` (medido: de 4 a 10 µs).

## 3. Testes

Godot 4.7.2 mono, Windows 11, Ryzen 5 5500X3D, headless. A bateria final rodou sobre o código final, sem a
instrumentação temporária (seção 6).
- Dois comentários do `econ.gd` (quebra de linha e o nome da função no comentário do campo) foram corrigidos
  enquanto a primeira execução dos unitários ainda rodava.
- O smoke, os net_test e o `--relogin` começaram depois, já com o arquivo final.
- Os unitários foram repetidos sobre o arquivo final, com o SHA-256 conferido, e deram o mesmo resultado.

| Teste | Resultado |
|---|---|
| Unitários (`tests/unit/run.gd`) | **729 testes, 0 falharam, 23.798 verificações** (antes: 726 e 23.403). Duas execuções sobre o código final. Os 10 `SCRIPT ERROR` de sempre aparecem **idênticos, linha a linha, aos do HEAD limpo** (comparados com a cópia `git archive` da auditoria). Os 4 avisos com a pilha de `test_base_wire_fallback` são os `push_warning` esperados dos 4 casos de reserva |
| Equivalência nos 9 casos de borda da proposta | **passou** (`test_base_wire_edge_cases`): ver a seção 3.1 |
| Reserva (fallback) | **passou** (`test_base_wire_fallback`): ver a seção 3.2 |
| Smoke `mundo` | **OK (0 falhas)** |
| Smoke `sistemas` | **OK (0 falhas)** |
| net_test do CI, 3 execuções | **3 de 3 OK**: Ana 245 / 0 e Beto 197 / 0 em todas, iguais à Fase 1. Nenhum servidor registrou o aviso de reserva (`WARNING: Balance`): a base foi usada |
| net_test com `--relogin` no Beto (README) | **OK**: Ana 245 / 0 e Beto 202 / 0. "segunda conexão com o mesmo token derruba a primeira", "aviso de conta aberta em outro lugar", "segunda conexão entrou na vila (OK)" e "token inválido é recusado", todos `PASS`. O servidor registrou `derrubando o peer …` e a recusa do token inválido |

### 3.1 Equivalência (testes unitários, medido)

Para cada caso, o servidor é montado como o `load_dir` (da base, com o `_expand`) depois de alterar a base. O teste
confere 5 coisas:
1. `wire_matches` é verdadeiro;
2. o cliente com a base é igual, byte a byte, ao cliente com as tabelas inteiras (o critério literal);
3. o cliente com a base é igual, byte a byte, ao servidor;
4. `balance_wire` dá ao cliente as tabelas do servidor;
5. `balance_wire` manda a base, sem cair na reserva.

"Cliente" aqui é o `var_to_bytes`/`bytes_to_var` do RPC seguido de `from_dict(decode(...))`.

| Caso | Resultado |
|---|---|
| Dados atuais (2.401 itens no servidor, 309 no payload) | as 5 conferências OK; o payload tem ≤ 400 KB; só ids base; as outras 22 tabelas iguais às codificadas de hoje |
| `progression` sem `quality_mult` | OK |
| `progression` sem `craft_affix` | OK |
| Sem `progression` | OK |
| Sem `recipes` | OK |
| `quality_mult` só com "fina" | OK |
| Multiplicadores quebrados (1,1234567 / 1,9876543) | OK |
| `items` vazio | OK |
| Id com `@` no JSON-base (com `quality_mult`) | OK: o `_expand` já descarta esse id no servidor, e a base também |
| Extra: só uma tabela, sem `items` nem `recipes` | OK: nada é filtrado |

### 3.2 Reserva (testes unitários, medido)

| Caso | Resultado |
|---|---|
| Payload reduzido sem um item-base | `wire_matches` falso; `pick_wire` devolve exatamente os bytes de `encode(bt.to_dict())`; o cliente fica igual ao servidor |
| Payload reduzido com `iron_sword` a 1 de ouro a mais | igual |
| Payload reduzido sem uma receita | igual |
| **Caso real, sem adulterar:** sem `quality_mult` e com um id `fake@fina` no JSON-base | o `_expand` não roda, então o servidor guarda o id, e a base o tiraria. A conferência pega, `balance_wire` manda as tabelas inteiras (com `fake@fina`), e o cliente fica igual ao servidor |

## 4. Benchmark e tráfego

`tools/net_bench/run_bench.ps1 -Scenario city -Bots 1 -Duration 40 -Warmup 5 -ExtraArgs "--metrics-interval=1"`,
com banco descartável copiado do banco-modelo, tudo fora do repositório. **Duas execuções de cada lado, na mesma
sessão e na mesma máquina:**
- "Fase 1": o código aprovado com os contadores temporários;
- "1B-a": o código desta fase com os mesmos contadores.

### 4.1 1 bot, AOI ligada (medido)

| Medida | Fase 1 (r1 / r2) | 1B-a (r1 / r2) | Diferença |
|---|---|---|---|
| **Payload do `_balance`** (bytes recebidos no cliente) | 2.049.200 / 2.049.200 | **357.272 / 357.272** | **−82,6 %** |
| Itens no payload | 2.401 | **309** | – |
| **ENet por peer na janela de entrada** | 2,09 / 2,23 MB | **0,39 / 0,40 MB** | **−81 a −82 %** |
| Pacotes na janela | 1.527 / 1.630 | **374 / 385** | −76 % |
| Pico de envio | 2.032 / 1.554 KB/s | 358 / 357 KB/s | – |
| Janela de entrada | 4,1 / 4,0 s | 4,1 / 4,1 s | igual: é dominada pelo carregamento de Valdoria no cliente |
| **Pico de quadro do servidor na entrada** (`wall.max`) | 119,8 / 116,8 ms | **111,7 / 123,9 ms** | dentro do ruído; ver a seção 4.3 |
| Servidor, primeira conexão do processo: montagem do payload | 82,3 / 77,8 ms (`encode`) | 99,8 / 99,8 ms (base + `encode` + conferência) | +18 a +22 ms, uma vez por processo |
| **Servidor, serialização do RPC** (`rpc_id`) por conexão | 18,6 / 17,3 ms | **3,4 / 3,8 ms** | **−80 %** |
| Servidor, primeiro `_register` no total (montagem + RPC) | 100,9 / 95,1 ms | 103,2 / 103,6 ms | +2 a +8 ms |
| Cliente: `Balance.apply` | 101 / 109 ms | **46 / 47 ms** | **−55 %** |
| Cliente: do `_balance` recebido ao `_econ_res(0)` | 254 / 278 ms | **144 / 172 ms** | −38 a −43 % |
| **Tabelas finais no cliente** (SHA-256 de `var_to_bytes(Balance.tables.to_dict())`) | `53f9b126baa88178` | **`53f9b126baa88178`**, com 2.401 itens | **idênticas** |

- **Comparação com a Fase 1 aprovada:** o relatório dela mediu 2,23 MB por peer e 132 ms de pico com 1 bot. A
  1B-a fica em 0,39 a 0,40 MB e 112 a 124 ms.
- **A "Fase 1" da tabela foi medida de novo aqui**, para comparar na mesma sessão. Os valores bateram com os do
  relatório da Fase 1 (2,09 a 2,23 MB).
- **O que sobra do tráfego de entrada:** ~0,03 a 0,04 MB de resíduo (`_char_list`, `_econ_res`, `_accepted`,
  cabeçalhos), além do payload (cálculo).

### 4.2 Tabelas finais no cliente real

- O cliente de medição registrou o SHA-256 das tabelas **depois** do `Balance.apply`: `53f9b126baa88178` em
  **todos os 44 clientes medidos**:
  - 2 da Fase 1 com 1 bot e 2 da 1B-a com 1 bot;
  - 24 da 1B-a com 8 bots (3 execuções) e 16 da cópia da Fase 1 com 8 bots (2 execuções).
- É o mesmo SHA das tabelas do servidor calculado offline (`load_dir`).
- **O conteúdo final é idêntico, byte a byte, ao da Fase 1.**

### 4.3 Picos de quadro

- **Com 1 bot**, o pico de entrada é o quadro do primeiro `_register`, que paga a montagem uma vez por processo:
  - antes: `encode` + RPC, de 95 a 101 ms;
  - agora: base + `encode` + conferência + RPC, de 103 a 104 ms.
- A conferência custa mais, e o RPC custa menos. O pico ficou de 112 a 124 ms, contra 117 a 120 ms na mesma
  sessão e 132 ms no relatório da Fase 1.
- **A diferença está dentro do ruído de duas execuções.** Não há melhora no pico com 1 bot. A melhora está nas
  conexões seguintes, que só pagam o RPC: de 17 a 19 ms → de 3,4 a 3,8 ms (medido com 1 bot) e de 6,8 a 10,1 ms
  (medido com 8 bots, servidor mais carregado).

### 4.4 8 bots: execuções não comparáveis nesta sessão (medido)

Rodei a 1B-a com 8 bots 3 vezes, além do pedido, para ver o reaproveitamento do cache com várias entradas. **Nas
três houve quedas de bot** (o servidor registrou de 1 a 4 "saiu" pouco depois do `loading -> world`), e a janela
"todos READY" nunca fechou.

Para não atribuir isso à mudança sem prova, montei uma cópia da **Fase 1** fora do repositório (`git archive` do
HEAD, mais o `econ.gd`/`network.gd` da Fase 1 com os mesmos contadores) e rodei 8 bots 2 vezes, na mesma sessão:

| Execução | Código | Bots que saíram antes do fim | Chegaram ao mundo |
|---|---|---|---|
| f1ba_b8 | 1B-a | 3 | 7 |
| f1ba_b8_r2 | 1B-a | 4 | 8 |
| f1ba_b8_r3 | 1B-a | 1 | 7 |
| f1copy_b8_r1 | **Fase 1** | **4** | **4** |
| f1copy_b8_r2 | **Fase 1** | **6** | **4** |

- **A Fase 1 caiu tanto quanto a 1B-a, ou mais.** As quedas desta sessão não vêm da 1B-a. É a queda intermitente
  de `bench_bot` já registrada nos Passos 1 e 2, que hoje apareceu com força. As execuções de 8 bots da Fase 1,
  feitas mais cedo, não tiveram nenhuma.
- Não havia processo do Godot sobrando, e a CPU estava em 14 % entre as execuções.
- **Com 8 bots, os números de tráfego e de pico desta sessão não servem para comparar.**
- O que dá para usar dessas execuções (medido):
  - 1 `miss` e 7 `hit` por processo, com hits de 4 a 10 µs;
  - payload de 357.272 B e SHA final `53f9b126…` em todos os bots que receberam;
  - RPC por conexão de 6,8 a 10,1 ms;
  - `Balance.apply` de 61 a 83 ms no cliente;
  - a montagem com a conferência levou 180 ms no primeiro `_register`, com 8 processos de bot subindo ao mesmo
    tempo.

## 5. Critérios de aceitação

| Critério | Resultado |
|---|---|
| Equivalência byte a byte das tabelas finais | **atendido**: unitários (9 casos de borda, mais dados atuais) e o SHA das tabelas aplicadas no cliente real |
| Payload ≤ 400 KB | **atendido**: 357.272 B (348,9 KiB) |
| ENet ≤ 1 MB por peer com 1 bot | **atendido**: 0,39 / 0,40 MB |
| Nenhum pico de quadro pior que os da Fase 1 | **Com a primeira versão da validação:** atendido com 1 bot, dentro do ruído (112 / 124 ms, contra 117 / 120 ms na mesma sessão e 132 ms no relatório da Fase 1). **Com a validação corrigida (seção 10): NÃO atendido.** 304 / 273 ms com 1 bot, porque a validação passou a custar de 251 a 274 ms no primeiro `_register` do processo. Com 8 bots não foi possível comparar (seção 4.4) |
| Nenhuma regressão nos testes de rede, login e reconexão | **atendido**: net_test 3 de 3 e `--relogin` com os mesmos totais de PASS da Fase 1 e 0 FAIL; troca de personagem e reconexão estão dentro do net_test |
| Reserva comprovadamente funcional | **atendido** (unitários): 3 payloads adulterados e 1 caso real, sem adulterar, caem na reserva e dão ao cliente as tabelas do servidor |

## 6. Instrumentação temporária

- **O que foi:** linhas `# TMP-4B` em `scripts/autoload/econ.gd`:
  - no servidor, relógio em volta do `_balance_wire()` e do `rpc_id`, hit/miss e quantidade de itens;
  - no cliente, tamanho e SHA do payload recebido, duração do `apply`, quantidade de itens e SHA das tabelas
    finais, mais o horário do `_econ_res(0)`.
- **Como saiu:** a instrumentação substituiu 2 linhas originais. Por isso a remoção foi feita por um script na
  pasta da sessão, que devolve essas linhas. Testado a seco sobre a Fase 1, ele reproduziu o arquivo com o mesmo
  SHA-256 (`0a743f57…`).
- **Removida:** `grep -rn "TMP-4B" scripts/ tests/ tools/` não encontra nada.
- **Fora do repositório:** os scripts, logs, bancos e as cópias temporárias (`head_copy`, `f1_copy`) ficaram na
  pasta da sessão.

## 7. Diferenças em relação à Fase 1

| | Fase 1 | Fase 1B-a |
|---|---|---|
| Envios por conexão | 1, no `_register` | igual |
| Cache | por identidade de `Balance.tables` | igual |
| Payload | tabelas inteiras, 2.049.200 B | `items` só com a base, **357.272 B** |
| Montagem (uma vez por processo) | `encode`, ~78 a 82 ms | base + `encode` + conferência, ~100 ms (1 bot) |
| Serialização do RPC por conexão | ~17 a 19 ms | **~3,4 a 3,8 ms** |
| Cliente | reexpande as 2.401 entradas recebidas | reexpande a partir das 309 (o mesmo código) |
| Reserva | – | tabelas inteiras se a conferência falhar |
| RPC, protocolo e código do cliente | – | **sem mudança** |

## 8. Limitações

- **Benchmark só com 1 bot comparável:** duas execuções de cada lado. Com 8 bots, a sessão teve quedas de bot nas
  duas versões (seção 4.4).
- **Equivalência só no Windows.** O servidor de produção roda em Linux/Docker. A conferência em tempo de execução
  cobre isso no servidor: se der diferente lá, ele cai na reserva. Mas cliente e servidor em plataformas
  diferentes não foram comparados.
- **A serialização do RPC continua por conexão** (de 3,4 a 10 ms). Eliminá-la é da 1B-b, não autorizada.
- **O primeiro `_register` do processo** paga a montagem com a conferência:
  - na primeira versão, de ~100 ms (1 bot) a 180 ms (8 bots subindo juntos);
  - **com a validação corrigida, de 251 a 274 ms** (script) e picos de quadro de 273 a 304 ms (1 bot). Ver a
    seção 10.5.
- **A conferência é de uma vez por processo** e compara com as tabelas do servidor. Um cliente com outro código de
  `ItemQuality.expand` na mesma versão (build local de dev) reexpandiria com o código dele. Isso também já
  acontece hoje, porque o `from_dict` refaz as variantes.
- **Não testados nesta fase**, e sem mudança no caminho: queda real do servidor, volta ao solo depois do online e
  cliente de outra versão.

## 9. Conclusão

- **Com a primeira versão da validação, os critérios de aceitação foram atendidos** (seção 5), com duas
  ressalvas: o pico de quadro só pôde ser comparado com 1 bot, e a equivalência foi verificada só no Windows.
- **Com a validação corrigida** (seção 10), o critério do pico de quadro **deixou de ser atendido** com 1 bot.
  Está documentado e aguarda a sua decisão.
- **Efeito medido com 1 bot:**
  - payload: 2.049.200 → 357.272 B (−82,6 %);
  - ENet por peer: 2,09 a 2,23 → 0,39 a 0,40 MB;
  - RPC por conexão no servidor: ~18 → ~3,6 ms;
  - `Balance.apply` no cliente: ~105 → ~47 ms.
- **As tabelas finais no cliente são as mesmas**, byte a byte (SHA `53f9b126…`).
- **Sem mudança** no RPC, no protocolo, no código do cliente ou no fluxo de login.
- **A reserva funciona** e foi exercitada nos testes unitários, inclusive num caso real sem adulteração.
- **Fica pendente:** repetir os 8 bots numa sessão sem as quedas de `bench_bot` (as duas versões caíram nesta) e
  verificar a equivalência no Linux.

## 10. Correção da validação (`wire_matches`), depois da auditoria final

### 10.1 Problema

- **A primeira versão comparava com o servidor:** `wire_matches` comparava o resultado do cliente com as tabelas
  internas do servidor.
- **O `encode` já perde precisão:** ele arredonda os componentes de `Color`, `Vector2` e `Vector3` a 4 casas, e
  isso já acontece hoje, no payload completo da Fase 1.
- **Consequência:** uma cor ou um vetor com mais casas, em **qualquer** tabela, deixava o cliente diferente do
  servidor nos dois caminhos. A validação então caía na reserva sem necessidade, de 357 KB para 2 MB, e o único
  sinal era um aviso no log.
- **Não havia dado errado:** a reserva é o comportamento da Fase 1. Os dados atuais não tinham esse caso.

### 10.2 Correção (código)

Só em `scripts/balance/balance_tables.gd`:
- `wire_matches(bt, wire)` passa a comparar o resultado do cliente recebendo `wire` com o resultado do cliente
  recebendo o payload completo da Fase 1 (`encode(bt.to_dict())`);
- `pick_wire` monta o payload completo uma vez e o usa nas duas coisas: na comparação e como reserva;
- `_same_on_client(full, reduced)` aplica nos dois o mesmo processamento do cliente (`decode` + `from_dict`, que
  expande) e compara byte a byte.

**Não mudaram:**
- `base_tables`, o RPC, o código do cliente, o login, a reconexão e a AOI;
- o cache da Fase 1. No `econ.gd` mudou **só o comentário** do `_balance_wire()`, que dizia "conferida contra
  Balance.tables".

**Por que a transmissão do RPC fica de fora:** o `var_to_bytes`/`bytes_to_var` do RPC não altera o `Dictionary`.
Os testes conferem isso, porque o helper `_client_bytes` passa pelos dois.

### 10.3 Testes novos (permanentes) e os de antes

| Teste | O que confere | Resultado |
|---|---|---|
| `test_base_wire_high_precision` (novo) | cor (6 casas) num item-base; `Vector3` (7 casas) num item-base; `Vector2` num item-base; cor fora de `items` (`enemies.slime`); vetor fora de `items` (`progression`); e tudo junto. Em cada caso: o payload completo já arredonda (ou seja, a versão antiga cairia na reserva), o cliente fica igual nos dois caminhos, `wire_matches` é verdadeiro, **vai a base, sem reserva**, payload ≤ 400 KB e cliente igual ao da Fase 1. Também: a variante `iron_sword@fina` sai no cliente com o mesmo vetor do caminho completo | **passou** |
| `test_base_wire_fallback_is_phase1_payload` (novo) | com cores de alta precisão nos dados, uma diferença **real** no reduzido (falta `iron_sword`; preço +1) cai na reserva. A reserva é **byte a byte** o payload completo da Fase 1 e leva as variantes, ou seja, nada filtrado pela metade. O cliente fica como na Fase 1. O caso real sem adulterar (sem `quality_mult` e com id com `@`) também manda o payload da Fase 1. `pick_wire` não mexe no reduzido nem nas tabelas | **passou** |
| `test_base_wire_current_data`, `test_base_wire_edge_cases` (os 9 casos), `test_base_wire_fallback` | **sem mudança**. Continuam conferindo inclusive que o cliente fica igual ao **servidor** nesses casos | **passaram** |

### 10.4 Resultados (código final)

| Teste | Resultado |
|---|---|
| Unitários | **731 testes, 0 falharam, 23.844 verificações**. Os 10 `SCRIPT ERROR` e os 2 `Migrations: v1 falhou` são os mesmos do HEAD limpo (os `SCRIPT ERROR`, linha a linha) |
| Smoke `mundo` e `sistemas` | **OK (0 falhas)** |
| net_test | **5 de 6 OK**. A execução 2 teve 3 + 6 falhas de réplica e sincronia; ver abaixo |
| net_test com `--relogin` | **OK**: Ana 245 / 0 e Beto 202 / 0, com os 5 checks do relogin `PASS` |
| Reserva em produção | nenhum servidor dos testes registrou o aviso de reserva |
| Payload nos dados atuais | **357.272 B**, igual ao de antes da correção (medido no script e no benchmark) |
| Depois da bateria | só a quebra de linha de um comentário no `econ.gd` mudou. Nenhuma linha de código. `balance_tables.gd` e `test_balance.gd` estão com os mesmos SHA-256 que foram testados |

**A falha intermitente do net_test (execução 2):**
- **O que falhou:** a Ana não viu o Beto na barreira "praca" (`["Ana"]`). As outras 8 falhas vêm em cascata: réplica, emote, equipamento, corpo, título e chat.
- **Por que não é da correção:**
  - o log do servidor mostra o Beto mandando `sync:praca` **antes** de a Ana entrar no servidor (linha 16, e a Ana
    só entra na linha 20). Nas execuções que passaram, o aviso sai depois da entrada da Ana;
  - é uma corrida de tempo do próprio teste: quem entra depois não recebe o aviso de chat da barreira;
  - as tabelas não participam disso. O custo novo cai na primeira conexão do processo, que é a do Beto: isso o
    atrasaria, não o adiantaria.
- **Conclusão:** classificada como intermitente, **não atribuída** à correção. Nas 3 execuções repetidas em
  seguida, todas passaram.

### 10.5 Custo da correção e efeito no pico de quadro (medido)

| Medida | Primeira versão (1B-a) | Validação corrigida |
|---|---|---|
| `balance_wire` nos dados atuais (script fora do repositório, 5 rodadas) | 108 a 121 ms | **251 a 274 ms** |
| A diferença vem de | – | `encode` completo, de 70 a 77 ms, e a simulação do cliente com o payload completo, de 109 a 123 ms, que o critério exige |
| ENet por peer, 1 bot (2 execuções) | 0,39 / 0,40 MB | 0,39 / 0,40 MB |
| Pacotes na janela | 374 / 385 | 377 / 390 |
| **Pico de quadro na entrada, 1 bot** | 112 / 124 ms | **304 / 273 ms** |
| Fase 1 (referência) | 117 / 120 ms (mesma sessão); 132 ms (relatório) | – |

- **O custo é de uma vez por processo**, no primeiro `_register`, dentro do cache, como antes. As conexões
  seguintes não pagam nada (a montagem não se repete).
- **Mesmo assim, o critério "nenhum pico pior que os da Fase 1" deixa de ser atendido** com 1 bot: a primeira
  entrada de cada processo do servidor passa a ter um quadro de ~0,3 s.
- **Opções (não implementadas; precisam da sua decisão):**
  1. **Montar o cache quando o servidor sobe**, antes de qualquer jogador. Isso tira o custo de todas as entradas e
     vale também para a montagem da Fase 1. Mexe no momento em que o cache é montado, que foi restringido nesta
     correção.
  2. **Aceitar** ~0,3 s uma vez por processo do servidor.
  3. Comparar só a tabela `items` dos dois resultados. As outras 22 tabelas são iguais por construção. Economiza
     pouco, porque o custo está em decodificar e expandir os itens do payload completo *(estimativa, não medida)*.
  4. Voltar à primeira versão, mais barata, que tem o risco médio da auditoria.

### 10.6 Revisão independente da correção

| Ponto | Verificação |
|---|---|
| Critério pedido | `_same_on_client` compara os dois caminhos depois do mesmo processamento do cliente (`decode` + `from_dict`), byte a byte, e não toca nas tabelas internas do servidor |
| A reserva é a Fase 1 | `pick_wire` devolve o mesmo `full = encode(bt.to_dict())` usado na comparação. O `decode` e o `from_dict` não alteram a entrada: `decode` monta dicionários novos e `from_dict` faz `duplicate(true)`. Teste: bytes idênticos ao `encode(bt.to_dict())` |
| Sem efeito colateral | teste: `bt` e o reduzido iguais antes e depois do `pick_wire` |
| Determinismo | as mesmas entradas dão os mesmos bytes (`var_to_bytes` em ordem de inserção) |
| Diferença real ainda cai na reserva | testes: item faltando, preço diferente, receita a menos e o caso real com id com `@` |
| Alta precisão não cai na reserva | testes: 6 combinações de cor e vetor, em itens e fora deles |
| Cache, RPC, cliente, login e AOI | **sem mudança** (o `econ.gd` mudou só no comentário) |
| Ponto fraco | o custo da validação dobrou (seção 10.5). **Resolvido na seção 11**, levando o preparo para a subida do servidor |

## 11. Preparo do cache na subida do servidor

### 11.1 Investigação (código)

| Pergunta | Resposta |
|---|---|
| Onde `Balance.tables` é carregado | `Balance._init` (`balance.gd:23`). O `Balance` é o primeiro autoload, antes do `Network` e do `Econ` no `project.godot`, e o `_init` roda antes de qualquer `_ready` |
| Quando o servidor passa a aceitar conexões | `Network.start_server()`, chamado por `call_deferred` no `_ready` do `Network`, ou seja, depois dos `_ready` de todos os autoloads, inclusive o `Econ`. A porta UDP só abre em `peer.create_server(port, MAX_PLAYERS)`, perto do fim. Antes dela sobe a API HTTP de login, que não envolve o `_balance` |
| Ponto seguro | dentro do `start_server`, **logo antes de criar o `ENetMultiplayerPeer`**: as tabelas estão carregadas, o banco e o `CharacterService` já existem, e não há socket UDP |
| Alguém conecta durante o preparo? | **Não.** A chamada é síncrona na thread principal, antes de o socket UDP existir. Um `_register` só chega por ENet |
| Como saber que está pronto | `_balance_wire_src == Balance.tables` (a identidade da Fase 1). O `_register` continua chamando `_balance_wire()`, que só reaproveita. Se a instância trocar, ele refaz como antes |

Não foi preciso mudar o fluxo de inicialização. São só quatro linhas novas antes da abertura da porta.

### 11.2 Implementação

- **`scripts/autoload/econ.gd`:** `server_prepare_balance() -> Dictionary`, que chama o `_balance_wire()`. O cache,
  a validação, a reserva e a invalidação não mudaram.
- **`scripts/autoload/network.gd`:** no `start_server`, antes de `ENetMultiplayerPeer.new()`, chama
  `Econ.server_prepare_balance()` e registra no log:
  `[server] tabelas para a rede prontas em <ms> ms (<n> de <total> itens no payload)`.
  - Com a base: "309 de 2401".
  - Com a reserva: o total, como "310 de 310", mais o aviso do `pick_wire`.
- **Não mudaram:** o RPC `_balance`, o cliente, o protocolo, o `_register`, a reconexão, a AOI, `balance_tables.gd`
  e `test_balance.gd`.

### 11.3 Testes (código final, sem a instrumentação)

| Teste | Resultado |
|---|---|
| Unitários | **731 testes, 0 falharam, 23.844 verificações** (2 execuções) |
| Smoke `mundo` e `sistemas` | **OK (0 falhas)** |
| net_test, 3 execuções | **3 de 3 OK** (Ana 245 / 0, Beto 197 / 0) |
| net_test com `--relogin` | **OK** (Ana 245 / 0, Beto 202 / 0, os 5 checks do relogin `PASS`) |
| Aviso de reserva com os dados atuais | nenhum, em nenhuma subida |

Uma execução extra do net_test, com contadores temporários, teve 1 falha no Beto: "mesma estação do servidor
(verão)".
- **O check:** compara a estação no relógio do mundo do cliente com a estação no horário real.
- **Por que pode falhar sozinho:** nesse relógio, o cliente fica de 2,2 a 2,5 s atrás em todas as execuções desde a
  Fase 1, e uma estação dura 1.020 s (`SeasonRules.LENGTH`). Se a troca de estação cai nessa janela, o check
  falha.
- **Hipótese, não verificada:** o log não tem horário para confirmar o cruzamento. O caminho do relógio
  (`_server_clock` no `_enter_world`) não mudou. Nas 4 execuções limpas seguintes, não se repetiu.

### 11.4 Verificações com contadores temporários (medido; removidos depois)

| Verificação | Evidência |
|---|---|
| Preparo na subida, antes de qualquer conexão | no log, a montagem (`build`) e a linha "tabelas para a rede prontas" vêm **antes** do "ouvindo em UDP" e de todo "na seleção" |
| O primeiro e os demais `_register` não montam nem validam | net_test: **5 de 5 `_register` com `cache=hit`**, inclusive o primeiro (Beto). A verificação levou de 3 a 8 µs e o RPC de 5 a 8 ms. Só 1 `build` por processo, na subida |
| Nenhum envio duplicado | 5 conexões, 5 envios, nenhum no `_enter_world` (Fase 1) |
| **Reserva durante o preparo** | cópia do worktree fora do repositório (`fb_copy`), com `progression.json` sem `quality_mult` e um `fake@fina` no `items.json`: na subida, o aviso de reserva e "310 de 310 itens"; o primeiro `_register` foi `cache=hit` com 310 itens. O cliente ficou com 310 itens e SHA final `46c7fd602407ba75`, **igual** ao das tabelas do servidor com esses dados |
| Tabelas finais do cliente com os dados atuais | idênticas (SHA `53f9b126…`), como na seção 4.2 |

A instrumentação saiu pelo mesmo script da seção 6, testado a seco antes. Os SHA-256 dos quatro arquivos de código
voltaram aos registrados antes de inseri-la, e `grep -rn "TMP-4B"` não encontra nada.

### 11.5 Antes e depois (medido, 1 bot, AOI ligada, 2 execuções de cada)

"Antes" é a validação corrigida da seção 10, com a montagem no primeiro `_register`. "Depois" é com o preparo na
subida.

| Medida | Antes | Depois |
|---|---|---|
| **Tempo a mais na subida do servidor** | 0 (o custo ia para o primeiro login) | **256 a 316 ms** (8 subidas: os 2 benchmarks, os 4 net_test limpos, a execução com contadores e a cópia da reserva: 261, 268, 316, 264, 256, 257, 313 e 270 ms) |
| **Pico de quadro na amostra do primeiro `_register` e envio das tabelas** | **304 / 273 ms** | **33 / 61 ms** |
| Pico de quadro de toda a janela de entrada | 304 / 273 ms | 33 / 126 ms. Os 126 ms da execução 2 são da amostra t=8, quando o jogador fica pronto (`loading -> world`), e não do envio das tabelas |
| Primeiro `_register`: montagem + validação | ~250 a 275 ms (seção 10.5) | **0**: `cache=hit`, de 3 a 8 µs |
| ENet por peer na entrada | 0,39 / 0,40 MB | 0,37 / 0,47 MB. A execução 2 teve uma janela que incluiu mais tráfego depois do READY |
| Payload | 357.272 B | **357.272 B** (309 itens) |

**Sobre os critérios de aceitação desta etapa:**
- **Nenhuma validação perdida:** atendido. É a mesma `pick_wire`, com a comparação corrigida da seção 10.
- **Nenhum envio duplicado:** atendido.
- **Nenhuma conexão antes de o cache estar pronto:** atendido. O preparo é síncrono e vem antes do socket UDP.
- **Nenhum pico de 273 a 304 ms no primeiro login por causa do cache:** atendido. A amostra do envio caiu para 33 e
  61 ms.
- **Reserva da Fase 1 funcionando:** atendido. Unitários, mais a subida real com dados que a acionam.
- **Tabelas finais do cliente idênticas:** atendido.
- **Nenhuma regressão nos testes existentes:** atendido.

**Limitações:**
- A subida do servidor ficou de 256 a 316 ms mais longa.
- O pico de entrada com 1 bot (amostra do READY) não foi isolado.
- Com 8 bots, a comparação continua pendente (seção 4.4).

**Aguardando a sua avaliação. A Fase 1B-b não foi iniciada.**
