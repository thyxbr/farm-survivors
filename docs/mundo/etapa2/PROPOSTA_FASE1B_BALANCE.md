# Etapa 2, Passo 4, Fase 1B: proposta técnica (itens-base e compressão do `_balance`)

Data: 28/11/2026. Situação: **proposta, aguardando a sua avaliação.** Nada foi implementado. Nenhum arquivo de
código, teste ou dado foi alterado. O único arquivo novo é este relatório.

Como ler: **(medido)** vem de uma execução real neste worktree (script fora do repositório, seção 2, ou dos
benchmarks da Fase 1). **(código)** foi lido no fonte. **(cálculo)** é uma conta sobre valores medidos.
**(estimativa)** depende de uma suposição, que vai indicada. **(hipótese)** não foi verificada.

---

## 1. Resumo

- **Itens-base sem nenhuma mudança no cliente nem no RPC.**
  - Basta o servidor mandar a tabela `items` só com os 309 itens-base, e não com os 2.401 expandidos. O cliente
    já reexpande tudo o que recebe (`Balance.apply` → `BalanceTables.from_dict` → `_expand`).
  - Medido: o resultado é **idêntico byte a byte** ao do servidor em 9 condições, inclusive com tabelas faltando e
    multiplicadores alterados.
  - O payload cai de **2.049.200 para 357.272 bytes (−82,6 %)**.
- **A compressão precisa de mudança de protocolo.** O argumento passa a ser `PackedByteArray`, e isso exige um RPC
  novo ou outro tipo de argumento.
  - O zstd do Godot 4.7.2 **não aceita `decompress_dynamic`** (medido: erro do motor). É preciso mandar o tamanho
    descomprimido junto.
  - Itens-base + zstd = **65.890 bytes (−96,8 %)**.
- **Recomendação:**
  - **Fase 1B-a (itens-base):** recomendada. Mexe só no servidor, não muda o protocolo, tem risco baixo e dá a
    maior parte do ganho.
  - **Fase 1B-b (zstd, com RPC novo):** opcional e separada. Dá mais −291 KB por conexão. Vale só se o tráfego de
    entrada ainda pesar depois da 1B-a.

## 2. Ambiente e método

| Item | Valor |
|---|---|
| Worktree | `D:\Projeto Godot\farm-survivors\.claude\worktrees\aoi-monstros-valdoria-79ff30` |
| Branch / HEAD | `claude/aoi-monstros-valdoria-79ff30` / `6641578f575b20995892e58976f0f2f5d3a321c4` (início e fim) |
| Fase 1 | presente e sem mudanças: `econ.gd` com o SHA-256 `0a743f57…` do encerramento, `network.gd` só com o comentário |
| `git status` | `M econ.gd`, `M network.gd`, o relatório da Fase 1, os três `.uid` (preservados) e este arquivo novo |
| Medição | `p1b_measure.gd` na pasta da sessão (fora do repositório), rodado com `godot --headless --path <worktree> -s <script>`, Godot 4.7.2 mono, Ryzen 5 5500X3D, **3 execuções × 5 rodadas**. Só lê `res://data/balance` e o código. Não grava nada |
| Zstd | nível padrão do motor: o `project.godot` não define `compression/formats/zstd/*`, e o projeto não usa compressão em nenhum lugar (`grep compress scripts/`: nada) |

Os tempos são de um script isolado, sem o servidor carregado. Dentro do servidor carregado, a Fase 1 mediu valores iguais ou
até ~1,6 vez maiores nos mesmos passos: `to_dict` + `encode` deram de ~75 a 137 ms lá, contra 74 a 87 ms aqui.

## 3. Diagnóstico do fluxo atual (código, com a Fase 1)

| Lado | Passo | Onde |
|---|---|---|
| Servidor | `Balance._init` → `BalanceTables.load_dir` lê os 23 JSON, decodifica e roda o `_expand` (309 → 2.401 itens). Medido: 47 ms | `balance.gd:23`, `balance_tables.gd` |
| Servidor | no `_register`, `Econ.server_send_balance(id)` → `_balance.rpc_id(peer, _balance_wire())` | `network.gd:372`, `econ.gd` |
| Servidor | `_balance_wire()`: na primeira vez, `encode(to_dict())` (as tabelas expandidas), guardado em cache por identidade da instância | `econ.gd:674` |
| Servidor | o `rpc_id` serializa o `Dictionary` (Variant) e o ENet o fragmenta, **a cada conexão** | motor |
| Cliente | `_balance(tables: Dictionary)` → `Balance.apply(BalanceTables.decode(tables), true)` | `econ.gd:1005-1007` |
| Cliente | `apply`: `from_dict` (cópia funda de cada tabela + `_expand`), `from_server = true`, `_populate` e `changed.emit` | `balance.gd:30-34`, `balance_tables.gd:52-57` |

**O ponto que viabiliza a 1B-a (código):**
- `from_dict` sempre roda o `_expand`.
- `ItemQuality.expand` (`item_quality.gd:82`) começa copiando **só os itens-base** (`base(id) == id`) e refaz todas
  as variantes de qualidade e de afixo a partir deles, com `recipes` e `progression`.
- **Hoje o cliente já descarta as 2.092 variantes recebidas e as refaz.** Mandá-las é puro desperdício.

**A expansão é pura (código):**
- não usa RNG, relógio, autoload nem estado global;
- depende só de `items`, `recipes` (estação, `out`, `level`) e `progression` (`quality_mult`, `craft_affix`);
- os números usam `roundi`, `maxi` e `float("%.3f" % x)`, que são deterministas.

## 4. Alternativas

### A. Itens-base, mesmo RPC (Fase 1B-a)

- **Servidor:** o payload em cache passa a ser `encode(tabelas com items filtrado por base(id) == id)`. O resto
  das tabelas fica igual. `Balance.tables` do servidor **continua expandido**, porque é a autoridade.
- **Cliente:** **nenhuma mudança.** O `from_dict` reexpande.
- **RPC e protocolo:** a mesma assinatura (`_balance(tables: Dictionary)`) e o mesmo formato (o `Dictionary`
  codificado). Só a tabela `items` chega menor. Um cliente de qualquer versão com o `from_dict` atual entende o
  payload.
- **Salvaguarda proposta:** ao montar o cache (uma vez por processo), o servidor confere que
  `from_dict(decode(payload))` dá os mesmos bytes que `Balance.tables`. Se não der, manda o payload cheio, como
  hoje, e avisa no log. Custo: uma vez só, ~60 a 110 ms (estimativa: `from_dict` + `encode` + `var_to_bytes`
  medidos à parte).

### B. Zstd do payload atual

- **Servidor:** `var_to_bytes(payload).compress(FileAccess.COMPRESSION_ZSTD)`, uma vez por processo, no cache da
  Fase 1.
- **Cliente:** `data.decompress(tamanho, COMPRESSION_ZSTD)` → `bytes_to_var` → o caminho de hoje.
- **Protocolo:** muda. Há três jeitos:
  1. **RPC novo** em `Econ`, por exemplo `_balance_z(raw_size: int, data: PackedByteArray)`, mantendo o
     `_balance` atual como caminho de reserva. É o que eu recomendo para a 1B-b.
  2. **Trocar o tipo do argumento** do `_balance` para `PackedByteArray` (ou sem tipo). Um cliente com o código
     antigo receberia um erro de tipo.
  3. **Envelope dentro do `Dictionary`**, por exemplo `{"$zstd": bytes, "n": tamanho}`, mantendo a assinatura.
     **Não recomendo:** um cliente com o código antigo aplicaria esse dicionário como tabelas, em silêncio.
- **O tamanho descomprimido tem de ir junto:** `decompress_dynamic` não aceita zstd no Godot 4.7.2 (medido:
  "Dynamic decompression is only supported with gzip, DEFLATE, and …"). Deflate e gzip aceitam e comprimem quase
  igual, mas são mais lentos para comprimir (seção 5.1).

### C. Itens-base + zstd (Fase 1B-b, sobre a A)

O mesmo da B, aplicado ao payload da A.

### D. Compressão do próprio ENet (`ENetConnection.compress(COMPRESS_ZSTD)`), descartada

- Comprime **cada datagrama** separado, e isso vale para todo o tráfego (snapshot, relay, chat), não só para as
  tabelas.
- Medido, como aproximação: zstd em blocos de 1.380 B do payload atual dá **744.418 B (−64 %)**, bem pior que os
  137.071 B de comprimir o payload inteiro.
- Precisa estar ligada **nos dois lados antes de conectar**. Um cliente de versão antiga não conseguiria nem
  receber a mensagem "atualize o jogo" (`_rejected`), que hoje funciona justamente porque o transporte é igual.

### E. Hash de versão (Fase 2)

Fora do escopo desta proposta.

## 5. Medições e estimativas

### 5.1 Tamanho do payload (medido; determinístico, igual nas 3 execuções)

| Payload | Bytes (`var_to_bytes`) | vs. hoje | Fragmentos de ~1.380 B (cálculo) |
|---|---|---|---|
| Hoje (Fase 1): tabelas expandidas | **2.049.200** | – | ~1.485 |
| A: itens-base | **357.272** | **−82,6 %** | ~259 |
| B: zstd do atual | 137.071 | −93,3 % | ~100 |
| **C: itens-base + zstd** | **65.890** | **−96,8 %** | ~48 |
| C com deflate / gzip | 64.969 / 64.981 | −96,8 % | ~48 |
| D: zstd por datagrama (aproximação) | 744.418 | −63,7 % | – |

- A tabela `items` sozinha: 1.831.860 B expandida → 139.932 B só com a base (medido).
- O SHA-256 do payload atual (`7ec3a40a…`) é o mesmo que os clientes receberam na Fase 1.

### 5.2 Equivalência da expansão (medido)

Para cada condição, comparei os bytes de `encode(to_dict())` das tabelas do servidor com os das tabelas que o
cliente teria depois de receber o payload:
- pelo caminho de hoje (payload cheio);
- pelo payload só com a base;
- pelo payload só com a base depois de `var_to_bytes` / `bytes_to_var`, que é a serialização do RPC;
- pelo payload só com a base depois de zstd e volta.

| Condição | Itens no servidor | Os 4 caminhos iguais ao servidor? |
|---|---|---|
| Dados atuais | 2.401 | **sim** |
| `progression` sem `quality_mult` | 309 | sim |
| `progression` sem `craft_affix` | 553 | sim |
| Sem `progression` | 309 | sim |
| Sem `recipes` | 309 | sim |
| `quality_mult` só com "fina" | 1.663 | sim |
| Multiplicadores "quebrados" (1,1234567 / 1,9876543) | 2.401 | sim |
| `items` vazio | 0 | sim |
| Um id com `@` no JSON-base | 2.401 | sim (o `_expand` já descarta esse id hoje, e o filtro também) |

Também medido:
- **Idempotência:** `expand(expand(x)) == expand(x)`, byte a byte.
- **Ordem:** as chaves de `items` no cliente saem na mesma ordem que no servidor. O `Dictionary` do Godot guarda a
  ordem de inserção, e a ordem é a das receitas, igual nos dois lados.

**Ainda não verificado:**
- outra plataforma (o servidor de produção roda em Linux/Docker);
- o efeito de outro `ItemQuality.expand`, ou seja, de cliente e servidor com código diferente na mesma versão.

### 5.3 CPU no servidor (medido; mín.–máx. das 15 rodadas)

| Passo | Hoje (Fase 1) | A | C |
|---|---|---|---|
| Montar o payload (uma vez por processo) | `encode(to_dict())` 74 a 87 ms | 31 a 46 ms | 31 a 46 ms + zstd **1,0 a 1,3 ms** |
| **Serialização do RPC, por conexão** (`var_to_bytes` do argumento, como aproximação) | **18,9 a 22,0 ms** | **3,5 a 3,8 ms** | **0,005 a 0,07 ms** (cópia de `PackedByteArray`) |
| Salvaguarda de equivalência (uma vez por processo) | – | ~60 a 110 ms (estimativa) | igual |

- Na Fase 1, o `rpc_id` mediu de 19 a 42 ms por conexão no servidor carregado (medido), porque inclui o
  enfileiramento dos ~1.485 fragmentos. Com A e C, esse custo cai na proporção dos fragmentos *(estimativa)*.
- **A 1B-b (C) é a primeira a eliminar de fato a serialização por conexão**, porque o argumento vira bytes prontos.
  É a "possível otimização futura" do relatório da Fase 1.

### 5.4 CPU no cliente por conexão (medido; sem o `_populate`, que é igual nos dois)

| Passo | Hoje | A | C |
|---|---|---|---|
| Desserialização do RPC (`bytes_to_var`, como aproximação) | 16,7 a 23,6 ms | ~3,5 a 4 ms (estimativa: proporcional) | 2,5 a 3,9 ms |
| Descompressão zstd | – | – | **0,3 a 0,5 ms** |
| `BalanceTables.decode` | 57 a 68 ms | ~9 a 11 ms | 9,3 a 10,6 ms |
| `from_dict` (cópia funda + `_expand`) | 37 a 45 ms | ~26 a 28 ms | 25,6 a 28,1 ms |
| **Total** | **116 a 125 ms** | **~40 a 43 ms** (estimativa) | **38 a 43 ms** |

- A coluna A sai das medidas de C sem a descompressão, porque o `Dictionary` é o mesmo *(estimativa)*.
- O `_expand` sozinho custa de 26 a 28 ms. Hoje ele já roda no cliente, sobre as 2.401 entradas, e continua rodando.
- Na Fase 1, o `Balance.apply` inteiro (com o `_populate`) mediu de 133 a 252 ms por cópia nos bots (medido). A
  queda esperada é de ~75 a 85 ms por conexão *(estimativa)*.

### 5.5 Tráfego e tempo de transferência por conexão

| | Hoje (Fase 1) | A | C |
|---|---|---|---|
| Payload de tabelas | 2.049.200 B (medido) | 357.272 B (medido) | 65.890 B (medido) |
| ENet por peer antes do READY | **2,18 a 2,72 MB (medido na Fase 1)** | ~0,5 a 1,0 MB *(estimativa: payload × 1,04–1,12 + o resíduo de 0,13 a 0,6 MB medido na Fase 1)* | ~0,2 a 0,7 MB *(estimativa, dominada pelo resíduo)* |
| 8 jogadores entrando | 21,7 MB (medido) | ~4 a 8 MB *(estimativa)* | ~2 a 6 MB *(estimativa)* |
| Transferência a 10 Mbit/s | ~1,6 s *(cálculo)* | ~0,29 s *(cálculo)* | ~0,05 s *(cálculo)* |

O resíduo (snapshots de quem já está READY, `_char_list`, `_econ_res`, cabeçalhos) não muda com a 1B. Com a C, ele
passa a ser a maior parte do tráfego de entrada.

### 5.6 Memória (cálculo)

- **Servidor:** hoje o cache guarda o `Dictionary` codificado das tabelas expandidas (~2 MB em Variant). Com A, é
  o `Dictionary` da base (~0,36 MB). Com C, basta guardar o `PackedByteArray` de 66 KB e o tamanho.
- **Cliente:** com C, um buffer transitório de 357 KB descomprimido, liberado depois do `apply`.

## 6. Riscos e compatibilidade

| Risco | A | C (1B-b) |
|---|---|---|
| Cliente e servidor com `ItemQuality.expand` diferente na **mesma** versão (builds locais de dev: o `config/version` só muda no merge para a main) | o cliente reexpande com o código dele. Hoje isso **já acontece**, porque o `from_dict` refaz as variantes | igual |
| Cliente de versão diferente | recusado no `_register` antes das tabelas (código). Sem mudança | igual |
| Cliente com o código antigo e a mesma versão (dev) | **funciona**: entende o payload | com RPC novo, **erro de RPC** e o cliente não recebe as tabelas. Com envelope, aplicaria tabelas erradas em silêncio (por isso o envelope é rejeitado) |
| Mudança na numeração das RPCs do `Econ` | não há | RPC novo muda os ids de método do `Econ`. A versão igual já é exigida, e o `_register` fica no `Network`, então a mensagem "atualize o jogo" continua funcionando (código) |
| Payload inválido | igual a hoje (`_decode_tag` avisa) | `decompress` devolve vazio com erro e `bytes_to_var` devolve `Nil` (os dois medidos, seção 7) |
| Bomba de descompressão | – | o tamanho declarado limita o buffer. É preciso conferir um teto antes de descomprimir (proposta: ≤ 16 MB) |
| Fluxo de login, reconexão, troca de personagem e segundo login | **sem mudança**: um envio por conexão no `_register` (Fase 1) | igual |
| Recarga ao vivo (não existe) | o cache se refaz pela identidade da instância (Fase 1) | igual |
| Lado do servidor (autoridade) | `Balance.tables` continua expandido. Só o payload muda | igual |

## 7. Tratamento de falhas (para a 1B-b)

Comportamento das APIs, medido no Godot 4.7.2:
- `decompress` com o tamanho errado (−1 byte), com bytes aleatórios ou com dados truncados devolve um
  `PackedByteArray` **vazio** e imprime um erro do motor;
- `bytes_to_var` com bytes inválidos devolve `Nil` e imprime `ERR_INVALID_DATA`;
- `decompress_dynamic` com zstd falha sempre.

Sequência proposta no cliente:
1. Recusar se `raw_size <= 0` ou `> 16 MB`, ou se `data` estiver vazio.
2. `u := data.decompress(raw_size, ZSTD)`. Recusar se `u.size() != raw_size`.
3. `v = bytes_to_var(u)` (sem objetos, que é o padrão). Recusar se não for `Dictionary` ou se faltar
   `items`/`recipes`/`progression`.
4. Só então `Balance.apply(BalanceTables.decode(v), true)`.
5. **Em caso de falha** (decisão sua):
   - **(a) recomendado:** manter as tabelas locais da versão (`from_server = false`), dar `push_error` e seguir. Na
     produção, com a mesma versão, os dados são os mesmos, e o servidor continua decidindo tudo;
   - **(b)** desconectar com "Falha ao receber os dados do servidor". É mais seguro para a interface e mais duro
     para o jogador.
6. No servidor: se a compressão falhar ao montar o cache, mandar pelo `_balance` atual (`Dictionary`) e avisar no
   log.

## 8. Plano de implementação (para quando for autorizado; nada foi feito)

**Fase 1B-a (itens-base):**
1. `scripts/balance/balance_tables.gd`: uma função pura, por exemplo `static func wire_tables(bt) -> Dictionary`,
   com a cópia das tabelas e `items` filtrado por `ItemQuality.base(id) == id`, mas só quando o `_expand` se aplica
   (há `items` e `recipes`).
2. `scripts/autoload/econ.gd`: o `_balance_wire()` passa a montar `encode(wire_tables(Balance.tables))`, com a
   salvaguarda de equivalência e o caminho de reserva do payload cheio. A invalidação por identidade continua.
3. `tests/unit/test_balance.gd`: testes novos de equivalência (os 9 casos da seção 5.2), porque `BalanceTables` e
   `ItemQuality` são puros e rodam no runner sem autoload.
4. Sem mudança no cliente, no RPC, no `network.gd` nem nos dados.

**Fase 1B-b (zstd), só depois de avaliar a 1B-a:**
1. `econ.gd`: RPC novo `_balance_z(raw_size: int, data: PackedByteArray)`. O cache passa a guardar os bytes
   comprimidos e o tamanho. O `_balance` atual continua como reserva.
2. Cliente: a sequência da seção 7.
3. Testes unitários do envelope: ida e volta, tamanho errado, truncado, lixo, teto.

## 9. Plano de testes (antes de autorizar cada fase)

| Teste | O que conferir | 1B-a | 1B-b |
|---|---|---|---|
| Unitários (`tests/unit/run.gd`) | os casos de equivalência da seção 5.2. Para a 1B-b, também falhas de descompressão e teto | ✔ | ✔ |
| Equivalência no cliente real | no net_test, comparar uma impressão digital das tabelas aplicadas com a do servidor: ou o `server_send_balance` manda o SHA no log de teste, ou o cliente confere quantidade de itens e valores de algumas variantes (`iron_sword@fina~urso` etc.) | ✔ | ✔ |
| Smoke `mundo` e `sistemas` | loja, fabricação com qualidade e afixo, encantamento (inclusive "sem tabela enchant") | ✔ | ✔ |
| net_test do CI, 3 vezes | login, seleção, entrada, coleta, estados, XP de grupo | ✔ | ✔ |
| net_test com `--relogin` no Beto (README) | segundo login da mesma conta: 1 envio por conexão, cache reaproveitado | ✔ | ✔ |
| Troca de personagem e reconexão | já cobertas pelo net_test (`rejoin`, `_test_reconnect_keeps_state`) | ✔ | ✔ |
| Benchmark `run_bench.ps1 -Scenario city -Duration 40 -Warmup 5 -ExtraArgs "--metrics-interval=1"` | 1, 2 e 8 bots com AOI e 1 bot com `--aoi=off`: bytes por peer, pacotes, pico de quadro e tempo das tabelas até o estado inicial | ✔ | ✔ |
| Servidor no Linux (Docker ou CI) | equivalência entre plataformas: o mesmo SHA do payload e das tabelas reexpandidas | ✔ | ✔ |
| Tabela malformada ou payload corrompido | o cliente cai no caminho de falha escolhido (seção 7) | – | ✔ |
| Cliente com o código antigo e a mesma versão (dev) | A funciona; 1B-b falha com um erro claro | ✔ | ✔ |
| Volta ao solo depois do online | `reload_local` continua restaurando as tabelas da versão | ✔ | ✔ |

## 10. Recomendação

1. **Fazer a Fase 1B-a (itens-base).**
   - O ganho é o maior: −82,6 % do payload, −83 % da serialização do RPC por conexão e ~−65 % do processamento das
     tabelas no cliente (medido e estimado nas seções 5.3 e 5.4).
   - O risco é o menor: a mudança é só no servidor, o protocolo não muda, e o cliente já refaz as variantes hoje.
   - A equivalência foi medida em 9 condições e ainda tem a salvaguarda em tempo de execução.
2. **Deixar a Fase 1B-b (zstd) para depois da medição da 1B-a.**
   - Ela tira mais ~291 KB por conexão e zera a serialização do RPC, mas muda o protocolo e pede um caminho de
     falha novo.
   - Faz sentido se o tráfego de entrada ainda pesar com muitos jogadores entrando juntos, ou num link lento.
   - Com zstd, usar um RPC novo com o tamanho explícito. Não usar envelope dentro do `Dictionary`.
3. **Não usar** a compressão do ENet (alternativa D).

## 11. Critérios objetivos para aprovar ou rejeitar

**Aprovar a 1B-a se, ao mesmo tempo:**
- os unitários continuarem com 0 falhas, com os testes novos de equivalência passando (bytes idênticos nos 9
  casos);
- as tabelas aplicadas no cliente real tiverem a **mesma impressão digital** que as do servidor (net_test), no
  Windows e no Linux;
- smoke `mundo` e `sistemas`, net_test (3 vezes) e `--relogin` passarem sem falha nova. Uma falha intermitente
  conhecida só conta depois de repetir;
- o benchmark com 1 bot medir **≤ 1,0 MB de ENet por peer** antes do READY (hoje são 2,23 MB) e o payload de
  tabelas for **≤ 400 KB**;
- o pico de quadro do servidor na entrada não piorar em relação à Fase 1 (132 / 186 / 130 / 126 ms nos 4 cenários);
- não houver mudança de assinatura do RPC nem de código do cliente.

**Rejeitar ou voltar atrás se:**
- qualquer diferença de bytes entre as tabelas do servidor e as reexpandidas, em qualquer plataforma;
- algum consumidor (loja, fabricação, tooltips, encantamento, seleção de classe) mostrar dados diferentes;
- a salvaguarda cair no caminho de reserva com os dados atuais.

**Para a 1B-b, também:**
- payload ≤ 80 KB e serialização do RPC por conexão ≤ 1 ms no servidor;
- todos os casos de falha (tamanho errado, truncado, lixo, acima do teto) caírem no caminho escolhido, sem travar
  e sem aplicar tabelas parciais;
- o cliente com o código antigo e a mesma versão falhar com um erro claro, nunca com tabelas erradas em silêncio.

## 12. Limitações desta proposta

- **Tempos de um script isolado**, não dentro do servidor ou do cliente carregados. Os valores reais podem ser
  maiores (seção 2).
- **O `_populate` e o `Balance.changed` não foram medidos** (são iguais em todas as alternativas).
- **Os números de ENet para A e C são estimativas.** Só um benchmark com o código mudado os confirma.
- **Equivalência só no Windows.**
- **Deflate e gzip:** não medi o tempo de descompressão. Eles comprimem praticamente igual ao zstd na base (~65 KB)
  e aceitariam `decompress_dynamic`.
- **O RPC real não foi exercitado com `PackedByteArray`:** a aproximação foi `var_to_bytes`.

## 13. Arquivos

| Arquivo | Situação |
|---|---|
| `docs/mundo/etapa2/PROPOSTA_FASE1B_BALANCE.md` | **novo** (esta proposta), não rastreado |
| `scripts/autoload/econ.gd`, `scripts/autoload/network.gd`, `docs/mundo/etapa2/PASSO_4B_FASE1_BALANCE_UNICO.md` | Fase 1, **sem alteração** nesta etapa (SHA-256 conferido no início e no fim) |
| Os três `.uid` não rastreados | preservados |
| Script de medição e logs | na pasta da sessão, fora do repositório |

**Aguardando a sua avaliação. Nada da Fase 1B foi implementado.**
