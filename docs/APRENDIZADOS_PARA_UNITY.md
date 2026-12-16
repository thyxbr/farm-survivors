# Aprendizados do Ecos de Valdoria para um jogo em Unity

Manual prático do que aprendemos construindo o Ecos de Valdoria (RPG em Godot 4.7, modelos feitos por script
no Blender, visual toon "desenhado", efeitos em malha 3D). Foi escrito para ser entregue ao Claude num projeto
novo em Unity, um **jogo de fábrica**, para não perder nada do que custou rodadas para descobrir.

Cada regra vem com o **porquê** (o erro que ela corrigiu). Números são os que estão no código ou foram medidos;
quando algo é só leitura ou palpite, está marcado como tal. O que é específico de RPG está marcado **[RPG]**:
leia como exemplo do princípio, não como regra para a fábrica.

Os caminhos citados são deste repositório (`C:\Games\godot-3d`), relativos à raiz. O Orbe Astral (habilidade do
cajado na tecla 5) está em `scripts/player/abilities/astral_orb_abilities.gd`, `scripts/vfx/astral_orb/`,
`shaders/astral_orb/` e `tools/astral_lab.gd`. Abra o arquivo quando precisar do detalhe; o texto aqui basta para
refazer as técnicas.

---

## Sumário

0. Como usar este documento no projeto Unity
1. As 25 regras em uma página
2. Processo de trabalho com o Claude
3. Blender por script
4. Do Blender para a Unity (exportação)
5. Estilo toon
6. VFX
7. Desempenho
8. Adaptando para o jogo de fábrica
9. Checklists
10. Mapa de arquivos de referência neste repositório

---

## 0. Como usar este documento no projeto Unity

1. Copie este arquivo para o repositório novo, por exemplo `docs/APRENDIZADOS_PARA_UNITY.md`.
2. No `CLAUDE.md` da raiz do projeto Unity, aponte para ele. Sugestão de texto:

   ```markdown
   ## Arte, modelos e VFX
   Antes de modelar no Blender, mexer em shader, material, iluminação ou efeito visual, leia
   docs/APRENDIZADOS_PARA_UNITY.md (seções 1, 2 e a seção do assunto). Siga as regras de lá; quando uma regra
   não servir para este jogo, diga qual e por quê antes de ignorar.
   Comandos que o usuário vai rodar: sintaxe PowerShell (`& "C:/caminho/exe" args`).
   ```

3. Copie também, se quiser ponto de partida de código:
   - `tools/blender/build_assets.py` (helpers `mat`, `part`, `export`), `tools/blender/preview_single.py`
     (folha de vistas), trechos de `tools/blender/gear.py` (`g_smooth_mesh`, `g_curved_tube`, `cel_paint`,
     `g_loose_world`) e `tools/blender/armory.py` (`tones`, `cel`, `loose_parts`);
   - os shaders do Orbe Astral em `shaders/astral_orb/` e os geradores em
     `scripts/vfx/astral_orb/` (são GDScript/Godot Shading Language, servem de
     especificação para portar);
   - `tools/vfx_review/overlay.py` (funciona igual, é só Python com numpy e Pillow).
4. Crie as memórias equivalentes no projeto novo à medida que as regras forem confirmadas lá. Muitas regras daqui
   nasceram como memória de uma sessão ("o usuário rejeitou X porque Y").

---

## 1. As 25 regras em uma página

**Processo**
1. Toda peça ou efeito tem um **laboratório** (cena de teste) que pose e ilumine como o jogo, com câmera do jogo,
   de lado e de perto, e que grave PNG/GIF por linha de comando.
2. **Compare lado a lado com a referência em toda rodada**, na mesma vista e no mesmo quadro. Olhar só o render
   engana: ele parece bom sozinho.
3. **Uma peça por rodada**, aprovada antes da próxima. Antes de um conjunto novo, mostre uma folha de direção
   (referência + 2-3 exemplos de jogos) e espere o ok.
4. **Medir em vez de chutar**: posição, direção, raio, tempo e custo saem de números impressos, não do olho.
5. **Revise você mesmo antes de mostrar**: 6 vistas (frente, 3/4, lado, costas, e as poses que movem), zoom nas
   junções. Achou defeito, corrija e fotografe de novo.
6. **Sem testes durante a implementação**; antes do PR só o teste dirigido aos arquivos mudados; suíte cheia só
   quando pedirem. Trabalho visual se confere com captura, não com suíte.
7. **Worktree separada** por tarefa longa (outras sessões trocam de branch no mesmo checkout). `git fetch`
   antes de medir ou abrir branch.
8. Prompt de imagem: **um bloco completo por imagem**, pronto para colar. Nunca "base + trechos para trocar".
9. Peça orgânica/esculpida: **gere a malha base por IA** (imagem para 3D) cedo, em vez de insistir em código.

**Modelagem**
10. **Nada solto**: toda peça toca outra; o build imprime as peças soltas e você confere antes de mostrar.
    Membros nascem dentro de uma massa de junta enterrada no corpo, com o pivô por dentro.
11. **Superfícies curvas e lisas** (anéis de 16-32 pontos, sombreado liso com aresta viva acima de ~48°);
    tubos de 6-12 lados facetados foram rejeitados como "quadrados".
12. **Pinte depois de posicionar** (a pintura cel depende da normal no lugar final).
13. Detalhe que precisa ler na câmera do jogo é **grosso**: faixas de 1-3 cm de largura e 5-10 mm de altura,
    nunca tubos de 2-3 mm.
14. A cor no jogo sai **mais clara e saturada** que o hex: escolha o albedo olhando a captura, e tire saturação
    de vermelho/laranja.

**Estilo**
15. Toon = **2 tons de luz (ou 3 nas peças pintadas) com corte seco**, sombra **fria/azulada**, sombra projetada
    mais funda que a de forma. Sem SSAO.
16. Contorno por **casca invertida** com normais suavizadas, ~5,5 mm, crescendo 5% por metro, cor escura
    azulada (não preto), sem contorno em peças menores que 7 cm e cortado a ~36 m.
17. Material com sufixo `_flat` = **sem sombra de forma** (a pintura já traz luz e sombra).

**VFX**
18. Tudo o que fica **em pé ou voa é malha 3D** pintada como desenho; pintura plana só no que é **chão**.
19. Três tons chapados por efeito (claro, cor saturada, escuro da cor), corte duro, **traço por casca invertida**.
20. Some por **erosão de borda para dentro** (ruído + fresnel), nunca por transparência.
21. O que "ferve" anda em **passos de 12 fps** (boil), como animação 2D.
22. Impacto forte = **1 quadro escuro + 2 claros**, contados em quadros, não em segundos.
23. Fumaça = **uma malha só de 70-150 caroços** com normal puxada para o envelope; nunca poucas bolas.
24. Fios de energia/água = tubo pronto ao longo de uma curva; o shader mostra **um trecho gordo na cabeça que
    afina até o rabo**.
25. **Nenhuma malha é montada durante o efeito**: variações prontas, giradas/escaladas; rastro montado uma vez
    no caminho conhecido; aquecimento na carga. Meça por fase (CPU, GPU, draw calls, triângulos).

---

## 2. Processo de trabalho com o Claude

### 2.1 Laboratório por asset ou efeito

**O que é.** Uma cena só para aquilo, aberta por linha de comando, com flags para câmera, pose, quadro e
gravação. Exemplos neste repositório:

| Laboratório | Para quê | Flags úteis |
|---|---|---|
| `tools/look_shot.tscn` | equipamento vestido no herói | `fem`, `run`, `wait=<s>`, `bust|torso|waist|legs|hands|head`, `back|3q|side` |
| `tools/monster_lab.tscn` | animação de monstros | `--kind=<id> --mode=walk|idle|attack --focus=Head --zoom=0.8 --glb=<modelo>` |
| `tools/vfx_lab.tscn` | golpes e efeitos de arma | `--vfxtip` (imprime a ponta da lâmina por quadro), `--vfxseq=<pasta>` |
| `tools/astral_lab.tscn` | Orbe Astral | `--view=concept|behind|side|top|impact`, `--seq=<pasta>`, `--frames=N`, `--bench=N` |
| `tools/toon_shot.gd` / `tools/toon_cost.gd` | estilo toon antes/depois; custo numa multidão | `goblin saida.png 3q merge`, `80 toon merge move` |
| `tools/weapon_pose_shot.tscn` | arma na mão, poses do combo | `montante otimiza|pontas` |

**Por quê.** O jogo inteiro é lento de abrir e mistura coisas; o laboratório mostra só o que importa e grava sempre
do mesmo jeito, então uma rodada é comparável com a anterior.

**Regras que custaram caro:**
- **O laboratório tem que posar como o jogo.** O laboratório de golpes pulava uma etapa da animação
  (`hold_weapon_upright`), então a lâmina vista lá não era a do jogo, e o corte saiu no sentido errado. Use o
  mesmo código de animação, a mesma suavização (`1 - exp(-14 * delta)`) e a mesma ordem de chamadas.
- **Confira também na câmera do jogo e em todos os casos reais.** O efeito de encantamento foi ajustado em close
  de espada e no jogo não aparecia no cetro: nascia no eixo da arma, dentro de uma arma grossa, e tamanhos de
  close viravam 1-2 px. Na câmera de jogo 1 px ≈ 1 cm.
- **Grave de lado, rente ao chão.** Um efeito pintado num quad virado para a câmera parece certo atrás do jogador
  e denuncia o truque de lado.
- **Luz fixa nas capturas**: o jogo tinha relógio real; as fotos usam `--hora=12 --weather=sol` para a luz não
  mudar entre rodadas. Personagem de teste em nível alto para não morrer na foto **[RPG]**.
- Quadros com tempo fixo: `--fixed-fps 60` grava sempre os mesmos quadros (repetível, comparável).
- Câmera lenta e GIF: animação rápida (batida de asa a ~18 Hz) some em GIF por aliasing; grave também em câmera
  lenta.

**Na Unity.** Uma cena por laboratório em `Assets/Labs/`, com um `MonoBehaviour` que lê
`System.Environment.GetCommandLineArgs()` (argumentos depois de um marcador seu, ex. `--lab`). Rode:

```powershell
& "C:/Program Files/Unity/Hub/Editor/<versão>/Editor/Unity.exe" -projectPath . -batchmode `
  -executeMethod Labs.Cli.Run -logFile lab.log -- --lab=smoke --view=side --seq=C:/tmp/seq --frames=120
```

- Em `-batchmode` sem `-nographics` a placa de vídeo continua ativa e dá para renderizar. Capture com
  `Camera.Render()` num `RenderTexture` + `Texture2D.ReadPixels` + `EncodeToPNG` (o `ScreenCapture` depende de
  janela).
- Tempo fixo: `Time.captureFramerate = 60` faz o mesmo que o `--fixed-fps 60` do Godot.
- Alternativa: um Player de desenvolvimento (build) com os mesmos argumentos, que mede mais perto do jogo real.

### 2.2 Capturas, folhas e GIFs

- **Folha lado a lado**: recorte da referência + vistas do jogo **na mesma altura** (um script com
  `arquivo@x0,y0,x1,y1` montava as tiras). Para equipamento: frente, 3/4, lado, costas, braços abertos, corrida.
- **Folha de vistas no Blender** antes do jogo (`preview_single.py`, seção 3.8): frente, 3/4 e costas em
  câmera ortográfica; `silhouette` mostra só a silhueta preta; imprime `TRIS`.
- **GIF para movimento**, sempre de lado, 3/4 e frente. Monstros: mostrar GIF antes de pedir opinião.
- **Sequência numerada** (`000.png`, `001.png`...) para conferir efeito quadro a quadro e para o overlay (6.12).
- Zoom com PIL nas junções e nas pontas; o render inteiro esconde erros de 1 cm.
- **Mapa de pesos**: pinte cada vértice com a cor do osso dominante e marque os pivôs numa vista de lado.
  Confira também combinações de grupos por vértice (ex.: `PernaD+MãoD` = erro), não só o dominante.

### 2.3 Comparar com a referência em toda rodada

**Por quê.** O primeiro Elmo do Dragão foi reprovado como "bem ruim": inventei uma placa que a ficha não tinha,
fiz espinhos retos onde a ficha tinha curvos e deixei cor chapada onde a ficha era pintada. Tudo isso aparecia na
comparação lado a lado, que eu não tinha feito.

- Amplie a referência **antes** de modelar cada peça e liste o que ela tem. Não adicione partes que ela não tem.
- Recorte cada painel ampliado (5x a 12x), meça em pixels, converta para metros pela altura conhecida e escreva os
  números no cabeçalho do script. Só depois disso as peças convergiram; antes eram rodadas de palpite.
- Câmera ortográfica nas conferências, como numa ficha de conceito.
- Guarde cada versão (`v1`...`v7`): voltar a uma tentativa descartada custa uma cópia.
- Pare quando a diferença que sobra é de desenho, não de medida.
- **Conferências extras que acharam defeitos**: a ficha por baixo do modelo e o inverso; os traços pretos da ficha
  por cima do render; um mapa de luz/sombra (normais x tons da ficha) que achou placas com faces invertidas.
- Para VFX existe a versão medida disso: o overlay da arte a 50% (6.12).

### 2.4 Uma peça por rodada, direção antes

- Uma peça por rodada no começo, com a folha de comparação; depois que o processo da peça está validado, o resto do
  conjunto pode vir junto.
- Antes de um conjunto novo: folha de direção com a referência e 2-3 jogos que acertam o estilo, lista por peça,
  espera o ok. Isso salvou o "Cavaleiro Cósmico", que tinha sido rejeitado com frisos finos.
- Quando o usuário diz só "quero ajustes" ou clica "ajustar" sem detalhe, **pergunte qual peça e em que
  direção** (maior/menor, mais/menos), com uma pergunta curta de múltipla escolha.
- Feedback com medida ("barra 4 cm, 25% mais escura") funciona muito melhor que adjetivo ("mais bonito").
- O que já tem identidade própria aprovada não se troca para caber no novo: crie item/peça nova.

### 2.5 Medir em vez de chutar

Casos reais:
- **Direção de golpe**: medir a ponta da lâmina por quadro (`--vfxtip`: x = esquerda do personagem, y = cima,
  z = frente; ângulo `atan2(x, z)` crescendo = anti-horário visto de cima). Receitas definidas por "de onde para
  onde" (vetores), nunca por flags de rotação/espelho, para a direção não virar em silêncio.
- Arco maior que ~150°: dê eixo + ângulo explicitamente; "do vetor A ao B" pega o caminho mais curto, e o golpe
  de cima para baixo passou por baixo do corpo. Confira um ponto intermediário medido.
- Corte cujo plano contém a direção da câmera vira uma linha fina: incline ~20° e anote o porquê.
- **Forma errada no Blender**: imprimir pontos e raios (linhas `DBG` temporárias) e corrigir a causa. Ex.: a
  ombreira abria como dragona porque uma fileira era puxada para o raio do peito.
- **Posição sobre malha existente**: medir na própria malha (bbox da mão na altura certa, `find_nearest`).
- **Pivôs em malha de IA**: fatias horizontais a cada 5 cm (centro de cada fatia) ou, quando a fatia vira dezenas de
  lascas, um mapa de ocupação em ASCII por faixa de altura (células de 2,5 cm) e vistas ortográficas com grade de
  5 cm atrás.
- **Custo**: bancada por fase (7.2), contagens estáveis antes de tempos ruidosos.

### 2.6 Testes só quando precisa

**Por quê.** Cada implementação gastava 10-15 min rodando a suíte local inteira, até para mudanças simples; o CI
já roda tudo em todo PR.

- Durante a implementação: **nenhum teste**. Visual se confere com captura.
- Antes do PR, pelos arquivos mudados: só docs/modelos → nada; regras puras → compilação + unitários; gameplay →
  + teste de jogo; rede → + multiplayer.
- Suíte cheia local só quando o usuário pedir ou para reproduzir falha do CI.
- **Testes intermitentes conhecidos**: rode 2-3 vezes e compare com o commit anterior antes de culpar a mudança.
  Sessões paralelas que usam a mesma pasta de dados de usuário quebram testes uma vez (na Unity:
  `Application.persistentDataPath` é por projeto+empresa, compartilhado entre worktrees do mesmo projeto).
- Um runner de testes "verde" pode esconder um arquivo de teste que nem compilou. Confira o log por erros de
  script/compilação, não só o código de saída.
- Depois de qualquer otimização, rode os testes de jogo: otimização mexe em tempos e estados.

### 2.7 Sessões paralelas, worktrees e versões

- Outras sessões do Claude trocam de branch no mesmo checkout no meio da sua tarefa. Para trabalho longo:
  `git worktree add ../<projeto>-<nome> -b <branch> origin/main`. Nunca `git stash` no checkout compartilhado.
  Não ponha worktrees dentro de `.claude/`.
- O `main` local ficou 100+ commits atrás do `origin`. Antes de medir, perfilar ou abrir branch:
  `git fetch origin` e `git log --oneline HEAD..origin/main | wc -l`; branch a partir de `origin/main`.
- Depois de puxar muita coisa, o cache do motor fica velho (no Godot: `--import`). **Na Unity** o equivalente é a
  reimportação da pasta `Library/`: cada worktree nova tem `Library/` própria e a primeira abertura demora;
  rode `Unity.exe -batchmode -projectPath <wt> -quit` antes de testes, e avise o usuário que o editor vai
  reimportar.
- Versão automática pelo CI no merge, para dois PRs paralelos não pegarem o mesmo número. Apague a branch
  (local e remota) depois do merge. PRs empilhados: retargete o próximo para `main` **antes** de apagar a base.
- `gh pr merge --auto` sem regra de checks obrigatórios faz merge na hora: para "merge quando passar",
  `gh pr checks <n> --watch` em segundo plano e só então merge.
- Processos de teste: encerre só o que você iniciou (pelo PID), nunca todos os executáveis do motor (o usuário
  está com o editor aberto).

### 2.8 Prompts de geração de imagem

**Regra do usuário.** Um bloco de código **completo por imagem**, autossuficiente, mesmo repetindo texto. Ele
copia e cola direto no gerador (Gemini / Nano Banana). "Prompt base + trechos para trocar" foi recusado: dá
trabalho e abre espaço para erro.

**Estrutura em blocos** (resumida do vídeo da YorusDevs sobre VFX estilizado, com nossas adaptações). Escreva o
prompt em seções numeradas, nesta ordem:

1. **Referência de estilo**: a imagem anexa serve só para o traço e o cenário; não copiar forma, cor nem câmera.
2. **Forma por material**: água, fumaça, poeira e gás têm contorno arredondado; só o que for descrito como
   afiado fica pontudo. "Captura de um efeito em tempo real, congelado no auge."
3. **Escala**: tamanho em relação a algo conhecido (uma pessoa em pé, uma máquina).
4. **O que se move**: a ponta, os pedaços arrancados, o vento, o chão iluminado.
5. **Três tons**: branco no núcleo, uma cor saturada e um tom escuro dela, com cortes de "tinta"; cada forma é um
   preenchimento chapado, como papel recortado.
6. **Visual anime**: sem gradiente dentro das formas, sem aerógrafo, névoa, ruído ou realismo; formas grandes e
   simples em profundidades diferentes; assimétricas, nada espelhado nem espaçado por igual.
7. **Câmera e chão**: viewport de editor, chão cinza com grade clara, câmera ~35° acima, efeito de ponta a ponta.
8. **Luz e o que fica de fora**: o chão perto pega a cor do efeito; nada de personagens, cenário ou interface.
9. **Proibições**: desenhar só o descrito; nada de anéis no chão, "swooshes", traços de velocidade, faíscas ou
   brilho que não foram pedidos (o gerador inventa esses extras).
10. **Irregularidade**: poeira mais grossa de um lado, nunca um círculo certinho; design original, sem texto,
    runas, caveiras ou rostos.

Peça a arte em **3 momentos** (carga, auge, impacto); o auge é o mais útil.

**Fichas que viram modelo 3D:** só a peça, sem corpo nem manequim; vistas ortográficas alinhadas (frente, lado,
costas) com **"wide empty white space between them"**; no lado, a frente da peça aponta para a esquerda da
imagem; pose neutra para criaturas (patas afastadas, boca fechada, cauda longe do corpo); anexe a ficha anterior
como referência de desenho. O gerador falha em vista de perfil de objetos finos (espadas): peça frente e costas
deitadas na horizontal. Para objetos ornamentados/épicos, descreva construção em camadas, quebras de silhueta,
canais de brilho e gemas; nunca copie uma peça de outro jogo, só traços de estilo.

**Texturas de VFX:** branco/cinza sobre **preto puro (#000000)**, assim uma imagem serve para qualquer cor (o
shader tinge). Um prompt completo por textura.

**Ícones:** um prompt de estilo colado antes do primeiro ícone; os seguintes na mesma conversa começando com
"Same style, same framing and lighting as the previous icon. Subject: ...". Fundo liso quando o ícone vai ser
recortado. Exemplo real em `docs/ICONES_PROMPTS.md` **[RPG nos assuntos, válido no método]**.

### 2.9 Referências em GIF e vídeo

- GIF anexado no chat chega como **um quadro parado**, e imagens anexadas chegam reduzidas (2048x512 virou
  1024x254). Leia o original na pasta Downloads (os `.gif`/`.mp4` mais novos), confirme pelo tamanho e primeiro
  quadro, monte uma folha numerada de quadros e diga ao usuário qual arquivo usou. Quando a resolução importa,
  peça para salvar a imagem na pasta do projeto.
- **Vídeo do YouTube quadro a quadro sem baixar**: no navegador embutido, pause, rode
  `document.querySelector('video').currentTime = t`, espere o evento `seeked` e faça uma captura ampliada da área
  do player. Repita com `t` em passos de 1/30 s ou 1/60 s. Foi assim que descobrimos que a fumaça do vídeo de
  referência era um volume de dezenas de caroços, não bolas, e que o impacto usava 1 quadro escuro e 2 claros.
- realtimevfx.com é um fórum Discourse: `/search.json?q=<palavra> in:title order:likes` e `/t/<id>.json`
  funcionam a partir da página.

### 2.10 Imagem para 3D local (Hunyuan3D)

Pipeline montado fora do repositório em `D:\ia3d` (C: tem pouco espaço). Detalhes: `tools/ia3d/LEIAME.md` e
`docs/EQUIPAMENTO_POR_IA.md`.

| Etapa | Ferramenta | Tempo |
|---|---|---|
| Vistas | ficha (frente, lado, costas) recortada em `frente.png`, `lado.png`, `costas.png`, fundo liso | segundos |
| Malha | `gerar.py` (Hunyuan3D-2mv) | ~95 s, ~800 mil faces, uma ilha fechada |
| Redução | só a maior peça, ~40 mil faces | segundos |
| Pintura | `pintar.py` (textura do Hunyuan3D-2, 2048 px) | 1-2 min por peça (~25 min sem cache), pico 11,6 GB de VRAM |
| Base | script Blender: redução com UV, giro, cortes, limpeza | segundos |
| Jogo | builder posiciona, faz pele ou prende no pivô, exporta | — |

- GPU AMD RX 9070 XT (16 GB): PyTorch dos pacotes ROCm da AMD para Windows (só Python 3.12). TRELLIS exige CUDA.
  A única parte CUDA da pintura (`custom_rasterizer`) foi trocada por uma versão em PyTorch puro.
- Fixar versões: `transformers<5`, `diffusers<0.36`, `huggingface_hub<1`. `onnxruntime` (remoção de fundo) junto
  com o torch ROCm no mesmo processo dá violação de acesso: rode a remoção de fundo num subprocesso.
- Pesos baixados com `local_dir` (os symlinks do cache do Hugging Face falham no Windows).

**O que deu certo e errado:**
- **A pintura da IA vai direto para o jogo** (material `_flat`, sem AO nem cel paint, textura em JPEG). Pintar por
  regras de geometria e projetar as vistas do conceito ficou pior (manchas, cor fora do lugar).
- **Confira as vistas entre si antes de gerar.** Detalhe assimétrico do lado trocado na vista de costas gerou uma
  ombreira com dois chifres. Espelhar a vista de costas resolveu.
- **Olhe a malha bruta em cinza (4 vistas) antes de pintar.** O gerador inventa placas soltas (o fundo escuro da
  vista de costas virou um disco), lascas, segundo chifre. Confira que "a maior peça" é a certa.
- Coisas finas a IA não faz bem (asas de inseto, cordas, traços finos): planeje fazê-las por código.
- Mãos/partes que o jogo troca de pose não vêm da IA (a IA faz uma pose só).
- Peças em tubo encaixadas pelo **vão de dentro**, não pela caixa da peça inteira (senão o corpo aparece entre as
  peças).
- Peças orgânicas (rostos, cabeças de bicho, emblemas): três rodadas de rosto feito por código foram reprovadas;
  a malha gerada como base, encaixada por silhueta (escala + deslocamento que maximizam a sobreposição com a
  máscara da vista de lado: deu 90%) e completada por script resolveu.
- **Na fábrica**: serve para peças "esculpidas" (estátuas, mascotes, ornamentos). Máquinas de linhas retas
  continuam melhores por código (seção 3).

### 2.11 Comunicação com o usuário

- Comandos que o usuário roda: **PowerShell**, com `&` antes de exe entre aspas. Uma linha estilo bash com caminho
  entre aspas falhou com "Token inesperado".
- Relatórios de desempenho: cada achado marcado **MEDIDO** (com número e como) ou **SUSPEITA** (com motivo). Sem
  meta combinada, não diga "dentro da meta"; pergunte a meta ou escreva "SEM META".
- Mostre o antes e depois na mesma posição e câmera.
- Quando algo não foi verificado, diga.

---

## 3. Blender por script

### 3.1 Por que código e como o pipeline é organizado

Todos os modelos do jogo saem de scripts Python rodados no Blender em segundo plano. Nenhum `.blend` é fonte de
asset do jogo (só bases de malha de IA ficam em `.blend`).

- **Repetível**: refazer um asset é rodar de novo; a diferença entre versões é um diff de texto.
- **Medível**: números no código (alturas, raios, folgas), não cliques.
- **Revisável pelo Claude**: ele lê e altera texto; ele não vê o viewport sem captura.

Organização:

| Peça | Papel |
|---|---|
| `build_assets.py` | helpers `mat()` (Principled com cor/rough/metal/emissão), `empty()` (pivô), `part()` (cubo, cilindro, cone, ico, esfera, já transformado, com `seg`, `jitter`, `smooth`), `export()`; registro `BUILDERS`; variável `ASSETS=a,b` filtra o que gera |
| Um arquivo por família | `characters.py`, `props.py`, `buildings.py`, `trees.py`, `armory.py` (armas), `gear.py` (equipamento), `monsters.py` |
| Novo asset | uma função `build_<nome>()` que usa os helpers e termina em `export("<nome>")`, registrada |
| Saída | relativa ao próprio script (`os.path.dirname(__file__)`), para funcionar em worktrees |

### 3.2 Rodar sempre pela linha de comando

```bash
B="C:/Program Files/Blender Foundation/Blender 5.2/blender.exe"
ASSETS=caldeira,esteira "$B" --background --factory-startup --python tools/blender/build_assets.py > build.log 2>&1
grep -E "^EXPORT|^LOOSE|^TRIS|Error|Traceback" build.log
```

- **Não exporte pelo Blender MCP**: exportar glTF de uma cena não ativa derrubou o Blender (violação de acesso) e
  a conexão caiu. O MCP serve para inspecionar e experimentar; o que vai para o jogo vai para o script.
- O script usa `bpy.context.scene` quando `bpy.app.background`; senão cria uma cena própria, para não tocar a cena
  do usuário.
- A saída é longa (uma linha `PART` por peça): grave em log e leia só as linhas que importam. Num crash nativo não
  há Traceback; a última linha `PART` diz em que peça travou.
- No Windows, `python - <<EOF` com acento no texto falha (stdin cp1252): escreva scripts em arquivo.
- Edição de arquivos de texto do motor via Python no Windows: abra com `newline=''` na leitura e na escrita, ou
  todas as linhas viram CRLF.

### 3.3 Convenções

- **Metros**, Blender Z para cima, **frente = -Y**, pés/base em Z = 0, origem no chão.
- Pivôs como **empties** com nomes fixos que o código do jogo usa (no RPG: `LegL/LegR/Body/Head/ArmL/ArmR`,
  `KneeL/ElbowL`...). O jogo animava girando esses nós por código, sem armature. Malha abaixo do joelho fica
  pendurada no pivô do joelho.
- Na fábrica: pivôs para tudo que se move (`Rotor`, `Piston`, `Door`, `Belt`), e empties-marcadores para pontos
  de encaixe (`In_0`, `Out_0`, `Smoke_0`), como o empty `Tip` das armas marcava a ponta para o rastro.
- **Prefixe helpers** de arquivos grandes (`g_` em `gear.py`): arquivos carregados depois redefiniam `band`,
  `spline`, `plate`, `gem` e quebravam peças antigas.
- Material com nome terminado em `_flat` = pintura já traz luz e sombra (o jogo não soma sombra de forma).
  Prefixos de material podem ter significado (no RPG, `t1_`/`t2_` eram tingidos com a cor do item: peças que não
  deviam tingir precisaram de outro prefixo). Documente os prefixos que o código usa.
- Uma peça com o mesmo nome do alvo de junção trocou materiais: nomes únicos.
- Junte num objeto as peças com o mesmo pivô e material que nunca são escondidas separadamente (draw calls).

### 3.4 Malhas lisas e curvas

**Por quê.** O primeiro manto de arquimago foi chamado de "muito feio": quadrado, ombros "como uma tábua". Os
helpers antigos (`loft`, saias de 8-12 lados) davam o visual em blocos. O chapéu refeito com anéis de 32 pontos ao
longo de uma spline e sombreado liso foi aprovado.

- `g_smooth_mesh(rings)`: liga anéis de pontos (mesmo número de pontos por anel); tampa opcional; `thick` para
  espessura (solidify); `outward=True` em cascas fechadas, senão as normais viram e o que está dentro aparece.
- `g_curved_tube(path, radii, sides=24)`: anéis perpendiculares a um caminho com **transporte paralelo** (o lado
  de referência é reprojetado a cada ponto: `side = (side - t*dot(side,t)).normalized()`), para o tubo não torcer.
- `g_smooth(objs, angle=48)`: sombreado liso em tudo, com aresta viva só onde as faces dobram mais que 48°
  (`set_sharp_from_angle`). Bordas de placas, barras e fivelas continuam secas.
- Tubo de 8 lados e tronco de 12 colunas bastam se o sombreado for liso; 16 colunas não mudaram a captura.
- Chapas recortadas (estrela, runa, logotipo): prisma montado à mão a partir do contorno 2D; `solidify` estoura
  vértices em contornos côncavos (as runas viraram barras de metros).
- Membro de uma peça só pela articulação (sem emenda de sombreado no joelho/cotovelo); "rolos" em vez de dobras de
  tecido.
- Tiras assentadas numa superfície: desenhe o caminho perto da peça e cole cada vértice no ponto mais próximo
  (`BVHTree.find_nearest`). A BVH tirada do bmesh precisa de `normal_update()` antes. O caminho precisa de pontos
  onde a superfície vira, senão atravessa por dentro.
- Projetar de fora para dentro numa casca grossa: `find_nearest` a partir de um ponto **por fora** (de dentro ele
  pega a face interna).
- Mãos e formas que precisam parecer "uma pele só": tubos fundidos por remalha de voxels e alisados
  (`skin_union`); tubos separados, por mais redondos, leem como peças encaixadas.

**Exceção:** rocha e cristal querem facetas (poucos lados + aresta viva ~35°). Liso é para tecido, metal
moldado, corpo.

### 3.5 Tudo conectado

**Por quê.** "Garanta que na modelagem tudo esteja conectado": gemas flutuando, orbe solto num anel, braço de
golem começando na borda do tronco. Peça solta lê como modelo quebrado, mesmo quando era "flutuação mágica".

- `loose_parts(asset)` (`armory.py`): agrupa as peças que se tocam (BVH `overlap` ou `find_nearest` a 2 mm) e
  imprime `LOOSE <asset>: <peças>` ou `CONNECTED <asset>`. Roda em todo `finish()`. Grep `LOOSE` antes de mostrar.
- `g_loose_world` faz o mesmo em coordenadas do mundo (peças em espaços diferentes acusavam falso positivo).
- **"Encostar" não basta**: o golem passava como `CONNECTED` mas o braço lia como pilar separado e deslizava ao
  girar. Membro nasce **dentro** de uma massa de junta (ombro/quadril) enterrada no corpo, com o pivô dentro do
  corpo, e uma bola de junta cobre a dobra.
- Joias sentam num assento ou são presas por garras. Cílio a 5,5 mm da pele contou como solto: a primeira ponta da
  tira entra na pele.
- Num par esquerda/direita é normal aparecer o lado direito separado; qualquer outra coisa é defeito.
- **Na fábrica**: cano encosta no flange, flange na máquina; esteira apoiada em pés; parafusos meio enterrados.

### 3.6 Pintura cel por vértice

Dois jeitos usados:

**`tones(c)` + `cel()` (armas, `armory.py`)**: cada face recebe um de três tons conforme a normal em relação a uma
luz pintada `CEL = normalize(-0.6, -0.35, 0.72)` (esquerda, um pouco à frente, de cima). Limiares: `d < 0` sombra,
`d < 0.58` base, senão luz. Tons:

```python
def tones(c):  # c em sRGB
    h, s, v = rgb_to_hsv(c)
    if s < 0.08:   # cinzas
        sombra = hsv(0.66, 0.16, v*0.6)                  # cinza azulado
        luz    = hsv(0.12, 0.05, min(1, v*1.17 + 0.08))
    else:
        sombra = hsv(hue_to(h, 0.74, 0.10), min(1, s*1.08 + 0.06), v*0.6)   # puxa 10% para o roxo
        luz    = hsv(hue_to(h, 0.14, 0.07), s*0.78, min(1, v*1.17 + 0.08))  # puxa 7% para o amarelo
    return sombra, c, luz
```

Sombra fria e arroxeada, luz quente: é o que faz parecer pintura de anime.

**`cel_paint` (equipamento, `gear.py`)**: tons multiplicadores `CEL_HI (1,1,1)`, `CEL_MID (0.7,0.68,0.76)`,
`CEL_SHADE (0.38,0.34,0.54)`; duas luzes, `(-0.45, ∓0.65, 0.6)`, uma pela frente e outra por trás, para a peça
ficar pintada igual de frente e de costas. Limiar alto 0,7, médio 0,3. Face com AO assado < 0,45 vai para a
sombra (fundo de dobras). Só materiais `_flat` são pintados.

Regras:
- **Pinte depois de posicionar.** `cel()` usa a normal no momento da chamada; pintar antes de girar deixou um
  braço do arco claro e o outro escuro.
- **Sem emissão em peças pequenas** (olhos, chamas, gelo): saem brancas no toon. Use camadas de cor (laranja por
  fora, amarelo por dentro) para parecer brilho.
- Relevo pequeno vira blocos com 3 tons: superfície lisa ou frisos finos com folga.
- **AO assado por vértice, não por canto**: com sombreado liso, cada face ficava com um tom (xadrez). Faça a média
  por vértice (`bake_ao`: Cycles, 48 amostras, AO para cor de vértice, depois média por vértice, gama e piso).
- Detalhe virado para a frente da peça quase não aparece se a câmera vê de lado; ponha o detalhe onde a câmera
  olha.

### 3.7 Detalhe que lê na câmera do jogo

- Ouro/friso como **peça**: faixa chanfrada de 1-3 cm de largura e 5-10 mm de altura (`cz_strip`), nunca tubo de
  2-3 mm (`g_pipe`), que não lê e foi rejeitado como "muito ruim".
- Hierarquia: a peça mais importante é a maior; camadas de baixo em tom mais escuro.
- **Desenho em linha sobre superfícies lisas** (curvas, losangos vazados, fileiras de pontos copiados da
  referência) agradou muito ("deixa um charme"): traços finos com espessura, mais finos nas pontas
  (`stroke/almond/dots`). Em superfícies lisas grandes, faça mais disso.
- Detalhe pequeno é geometria ou decalque (tira projetada a 1 mm), não textura. Decalques em camadas a 1 mm um do
  outro, todas as faces viradas para fora (`recalc_face_normals` numa tira solta vira ao acaso).
- Brilho ("sheen") em placas inteiras escurece o metal: só em frisos.
- Superfície com luz própria (céu pintado, tela) precisa de sombra fingida (oclusão + ângulo), senão as dobras
  somem.
- **Bíblia low-poly** (`docs/PROMPT_LOWPOLY.md`): silhueta legível em preto; 70% formas grandes, 25% médias, 5%
  pequenas; chanfro de 1-2 cm em toda aresta visível com tom mais claro; props "gordinhos" (espessuras 1,5-2x o
  real); cilindros de 8 lados (pequenos) a 10-12 (grandes), nunca 16+; leve inclinação de 2-4° para tirar o ar de
  CAD; nada flutua, nada atravessa, camadas com folga de 1-1,5 cm.

### 3.8 Folhas de conferência

`preview_single.py -- <nome> <saida.png> [silhouette] [small] [big|huge]`:
- importa o GLB três vezes (0°, 43°, 180°), câmera **ortográfica** de frente, Workbench (rápido, sem Cycles);
- `small` = 900x573 para iterar forma (imagem ~4x mais barata de ler); sem `small` = 1650x1050 para cor e detalhe;
- `silhouette` = só preto no branco (teste da silhueta);
- `big`/`huge` afastam as vistas e abrem a câmera para coisas de 2,5 m e 4,5 m;
- imprime `TRIS <nome> <n>`.

Close-ups com outro script (centro, zoom, giro das cópias). Para um asset grande de fábrica, faça uma variante
com 6 vistas (frente, 3/4, lado, costas, topo, 3/4 de cima, que é a câmera típica de jogo de fábrica).

### 3.9 Malha de IA: limpeza

- **Solde vértices duplicados das emendas de UV antes do Decimate** (senão abre frestas); Decimate com
  `delimit={'UV'}`. 40 mil → 16 mil faces.
- Textura reduzida para 1024 px e exportada em JPEG (GLB 768 KB; em PNG 3,6 MB).
- A imagem embutida no GLB grava os bytes originais em `save()`/`pack()`: copie os pixels para uma imagem nova antes
  de salvar, senão a redução e os decalques somem.
- Ao tirar texturas, **tire as ligações de Metallic/Roughness/Normal**: glTF sem fator = metal 1,0, e o toon
  deixava a peça escura e brilhante.
- Tampa "reta" do corte vem abaulada: remova por normal + profundidade, não por plano exato.
- Complete o que falta girando o meio-perfil da borda do corte em volta do eixo.
- Pasta com `.blend` de base dentro do projeto do motor: o Godot parava o import inteiro. **Na Unity**, a Unity
  tenta importar `.blend` (chama o Blender) e falha ou demora: deixe bases e referências **fora de `Assets/`** ou em
  pasta terminada em `~` (ex.: `Assets/Refs~/`), que a Unity ignora.

### 3.10 Pele, pivôs e animação

- **Rígido x pele**: peça que gira inteira (ombreira, braço de robô, porta, pá) fica 100% num pivô/osso; o que
  dobra (tecido, mangueira, criatura) vai com pele.
- **Pesos por regra, não automáticos**, e **toda regra de região precisa de limite ao longo do eixo do membro**:
  a regra do quadril pegou as mãos que pendiam na mesma altura e elas viraram tiras esticadas.
- Mistura de junta ao longo do eixo (±3 a ±6 cm na junta), não por distância a um ponto: em membro grosso a pele
  fica toda fora do raio e a junta vira corte seco, dobrando para dentro e mostrando o contorno pelo vão.
- Cadeia (corpo em gomos): só vizinhos dividem vértice; um osso a cada gomo e meio para a onda sair lisa; onda pela
  direção absoluta de cada gomo e giro = diferença para o pai (não acumula na ponta).
- Ossos com o mesmo nome dos pivôs no mesmo arquivo foram renomeados pelo importador (`Body_2`): use sufixo
  (`<pivô>_skin`).
- Animação que convenceu **[criaturas, mas o princípio vale para máquinas]**: mais ossos (perna em 2-3 partes, IK
  no pé apoiado); cadência não rápida; **antecipação que move o corpo para trás e para baixo** antes do bote (inclinar
  o nariz foi rejeitado); ciclos parados pelo relógio da animação, não pelo tempo real. Na fábrica: um pistão
  recua antes de bater; uma prensa sobe devagar e desce rápido.

### 3.11 Orçamentos que usamos

| Coisa | Triângulos |
|---|---|
| Personagem completo **[RPG]** | 4-6 mil (rosto ~2,5 mil nos NPCs lisos) |
| Prop low-poly | 50-600 |
| Árvore | 300-1 200 |
| Monstro de IA com pele | 8-20 mil (14 mil numa horda ficou "a vigiar") |
| Caroço de fumaça | 320 por caroço (nuvem de 150 caroços = 48 mil) |

Contagem de **nós/objetos** pesa mais que triângulos (seção 7).

---

## 4. Do Blender para a Unity (exportação)

### 4.1 FBX ou glTF

| | FBX | glTF/GLB |
|---|---|---|
| Suporte na Unity | nativo, sem pacote | pacote **glTFast** (`com.unity.cloud.gltfast`) |
| Empties/hierarquia | sim (viram GameObjects vazios) | sim |
| Cor por vértice | sim | sim |
| Normais customizadas (liso + aresta viva) | sim, se exportar normais | sim |
| Animações | sim, várias tomadas (clips) | sim |
| Materiais | vira material padrão; você troca | glTFast cria materiais próprios (shader glTF) |
| Recomendação | **FBX para tudo que vai para a cena**, com materiais trocados por um pós-processador | glTF quando quiser carregar em tempo de execução |

O projeto Godot usava GLB (`export_scene.gltf`, `export_format='GLB'`, `export_yup=True`, `export_apply=True`,
sem câmeras/luzes, animações só quando pedidas, `export_vertex_color='ACTIVE'` no equipamento).

### 4.2 Eixos e escala

- Blender: Z para cima, destro, 1 unidade = 1 m. Unity: **Y para cima, canhoto, 1 unidade = 1 m, frente = +Z**.
- Exportador FBX do Blender com `axis_forward='-Z'`, `axis_up='Y'`: o +Y do Blender vai para -Z do FBX, então a
  **frente -Y do Blender chega como +Z (frente) na Unity**. A convenção "frente = -Y" deste projeto continua
  servindo.
- Aplique escala e rotação nos objetos antes (`Ctrl+A` ou `transform_apply`) ou monte a malha já no lugar (os
  helpers daqui transformam o bmesh, então os objetos já saem com escala 1).
- `apply_scale_options='FBX_SCALE_ALL'` + `bake_space_transform=True` ("Apply Transform", marcado como
  experimental) evitam os famosos `Rotation X = -90` e `Scale = 100` na Unity. Com armature, teste: "Apply
  Transform" às vezes mexe na orientação dos ossos; se der problema, desligue e use "Bake Axis Conversion" no
  importador da Unity.
- **Meça na primeira exportação** (regra 4): exporte um "asset de teste" com um cubo de 1 m, uma seta para a
  frente (-Y), um empty filho e um osso, e confira na Unity: tamanho 1, seta apontando +Z, rotação 0, escala 1.
  Só então exporte o resto.

### 4.3 Script de exportação FBX (ponto de partida)

```python
def export_fbx(fname, anim=False):
    vl = scn.view_layers[0]
    vl.update()
    for o in scn.objects:
        o.select_set(True, view_layer=vl)
    bpy.ops.export_scene.fbx(
        filepath=OUT + fname + ".fbx",
        use_selection=True,
        object_types={'EMPTY', 'MESH', 'ARMATURE'},
        apply_unit_scale=True,
        apply_scale_options='FBX_SCALE_ALL',
        axis_forward='-Z', axis_up='Y',
        bake_space_transform=True,          # "Apply Transform"
        use_mesh_modifiers=True,
        mesh_smooth_type='FACE',            # exporta as normais/arestas vivas
        colors_type='SRGB',                 # cor por vértice (pintura cel)
        add_leaf_bones=False,
        use_armature_deform_only=True,
        bake_anim=anim,
        bake_anim_use_nla_strips=anim,      # cada faixa NLA vira um clip
        bake_anim_use_all_actions=False,
        path_mode='COPY', embed_textures=False)
```

Os nomes dos parâmetros são da API do Blender 4.x/5.x; confira com `help(bpy.ops.export_scene.fbx)` na versão
instalada (não verifiquei a 5.2 para este texto).

### 4.4 Importador da Unity

- **Model**: Scale Factor 1, Convert Units ligado; "Bake Axis Conversion" se não usar "Apply Transform".
- **Normals**: Import (as arestas vivas a 48° vêm do Blender). Se recalcular, use Smoothing Angle 48.
- **Mesh Compression**: Off em malhas com cor por vértice importante; **Read/Write** só se o código ler a malha
  (gerar casca de contorno em tempo de execução, por exemplo).
- **Materials**: crie e atribua por um `AssetPostprocessor` (abaixo), não à mão.
- **Rig**: Generic para máquinas e criaturas; None para estáticos.
- **Animation**: um clip por faixa NLA; marque Loop Time nos ciclos.
- Automatize com um `AssetPostprocessor` (`OnPreprocessModel` para as opções, `OnPostprocessModel` para trocar
  materiais por sufixo e gerar dados extras como as normais suavizadas do contorno, seção 5.4). É o equivalente
  do `ToonLook.apply` do Godot, só que na importação em vez de em tempo de execução.

### 4.5 Materiais e cores

- Cor por vértice: o URP/Lit padrão **não lê** cor por vértice. Use o shader toon próprio (seção 5) que multiplica
  `albedo * vertexColor`.
- **Espaço de cor**: com o projeto em Linear, cor por vértice chega como gravada. Os tons da pintura cel foram
  gravados em sRGB (`color_srgb`); converta no shader (`SRGBToLinear`) ou exporte linear. Confira com uma captura.
- Propriedades de cor enviadas por código: `SetColor` converte sRGB para linear sozinho no espaço Linear;
  `SetVector` não converte (no Godot fazíamos `srgb_to_linear` à mão na função `v()`).
- Convenção `_flat`: no pós-processador, material terminado em `_flat` recebe o toon com a sombra de forma
  desligada (palavra-chave ou propriedade `_NoForm = 1`).
- Emissão por textura: o toon precisa multiplicar pela textura de emissão (no Godot, uma espada inteira saiu branca
  porque o shader usava só a cor de emissão).
- Metal no toon fica quase branco: escureça o albedo proporcional ao metálico (`albedo *= 1 - 0.35 * metallic`).
  Corte fixo em 0,5 deixou de fora malhas com metallic perto de 0,5 (o bug da armadura branca).

### 4.6 O que muda de cada passo Godot para Unity

| No Godot (este projeto) | Na Unity |
|---|---|
| `build_assets.py` exporta GLB para `assets/models` | mesmo script, `export_fbx` para `Assets/Art/Models` (ou fora e copiado) |
| `.gdignore` em pastas com `.blend` e referências | pasta fora de `Assets/` ou com `~` no fim |
| `--import` depois de puxar | reimportação da `Library/` (abrir em batchmode e sair) |
| `ToonLook.apply` em tempo de execução lê `StandardMaterial3D` | `AssetPostprocessor` troca materiais na importação |
| Casca de contorno gerada e cacheada por malha | normais suavizadas gravadas num canal UV na importação |
| `look_shot.tscn -- <args>` | cena de laboratório + `-executeMethod` + captura por `RenderTexture` |
| `--fixed-fps 60` | `Time.captureFramerate = 60` |
| Pivôs animados por código (`rotation`) | o mesmo (`transform.localRotation`) ou clips no Animator |
| `PivotSkin` faz ossos seguirem pivôs | `ParentConstraint` ou copiar transformações num `LateUpdate` |
| `MultiMeshInstance3D` (vegetação) | GPU instancing / `Graphics.RenderMeshInstanced` |
| `extra_cull_margin` | aumentar `mesh.bounds` (ou `Renderer.localBounds`) |
| `visibility_range_end` | LOD Group com nível vazio, ou culling por distância por camada |

---

## 5. Estilo toon

### 5.1 O que é o estilo e por que funcionou

O usuário aprovou o toon porque "parece desenhado, principalmente nas sombras". Ingredientes (`docs/ESTILO_TOON.md`,
`assets/shaders/toon_light.gdshaderinc`):

| Ingrediente | Valor que usamos |
|---|---|
| Corte da luz | `smoothstep(threshold - softness, threshold + softness, N·L)`, `threshold = 0.22`, `softness = 0.015` |
| Sombra de forma fria | a face em sombra recebe a luz × `shade_tint = (0.40, 0.38, 0.55)` |
| Sombra projetada | atenuação do sol por `smoothstep(0.3, 0.7, atten)`; dentro dela, `cast_tint = (0.16, 0.16, 0.27)` (mais funda que a de forma) |
| Ganho | face acesa recebe a luz inteira, sem cosseno: `light_gain = 0.68` (0,72 nos personagens) para as cores claras não estourarem |
| Metal | albedo × `(1 - 0.35 × metallic)`; brilho em faixa dura `step(0.965, N·H)` × `gloss`, só com metallic > 0,55 |
| Rosto/peça pintada | `no_form`: sem sombra de forma, só a projetada |

Resultado medido: a sombra de forma fica em ~53% do tom aceso e a projetada em ~34%.

**Usar a luz do jogo, não uma luz própria do shader**: o shader troca só o corte; cor e intensidade vêm do sol, da
contraluz e do ambiente. Por isso personagem e cenário não destoam.

**Ambiente ajustado para o toon** (cada ajuste escolhido por captura comparada, mesma posição e câmera, em todos os
climas):

| O quê | Antes | Toon | Por quê |
|---|---|---|---|
| SSAO | ligado | **desligado** | halo cinza nos pés e nas juntas: mancha sobre cor chapada |
| Névoa: densidade | 0.002 | 0.0008 | lavava o fundo; véu azul leve |
| Névoa: cor | cinza + cor do céu | (0.62, 0.74, 0.92) | distância azulada, não cinza |
| Ambiente | 0.7 | 0.5 | ambiente somado por igual aproxima luz e sombra |
| Sol | 1.45 | 1.6 | repõe o brilho só nas faces acesas |
| Contraluz | 0.4 | 0.3 | no toon ela acende faces inteiras do lado da sombra |
| Saturação | 1.05 | 1.15 | cor cheia |
| Borrão da sombra do sol | 1.6 | 0.6 | degrau sobre borrão largo saía pontilhado |

Tempo fechado mais brando no toon (o estilo depende do sol): sol perde 45% (não 62%), névoa extra x0,55.

Terreno: o ruído de cor contínuo virou **3 degraus** e as transições (grama → mato → rocha) viraram corte seco. A
"serra em degradê" era a cor, não a luz.

### 5.2 Paleta e cor

- Cada material: 3 tons (base, sombra com valor -15 a -20% puxando para frio, luz +10% puxando para quente).
- 60/30/10 (principal, neutro de apoio, acento). Materiais vizinhos diferem em **valor** (≥15%), não só em matiz.
  Contraste vem de valor antes de matiz.
- Nunca preto puro nem branco puro (valor mínimo ~8%, máximo ~92%); brancos quebrados. Contorno cinza-azulado
  escuro, não preto.
- Saturação 55-80%; **o jogo satura**: tire saturação do hex quando a captura mostrar laranja/vermelho vivo.
- Roughness 0,8-1,0 em quase tudo; metal só onde é metal.
- Efeitos de inimigos com identidade invertida (miolo escuro, borda acesa) e do jogador com miolo claro **[RPG]**.
  Na fábrica: falha/perigo com miolo escuro e borda vermelha; produção normal com miolo claro.

### 5.3 Contorno por casca invertida

| Regra | Número/motivo |
|---|---|
| Cópia da malha, faces de trás (`cull front`), empurrada pela normal, sem luz | o padrão |
| **Normais suavizadas** na casca (média das faces por posição) | com faces chapadas a casca abre frestas nas arestas |
| Largura | **5,5 mm**, crescendo 5% por metro de distância (`width * (1 + d * 0.05)`); 11 mm transformava rosto em borrão |
| Peças pequenas sem contorno | abaixo de **7 cm** a casca engole a peça |
| Distância | casca não desenhada além de **36 m** (a 25 m o traço já tem 1/4 de px em 720p) |
| Cor | (0.10, 0.08, 0.13): escura azulada |
| Custo | o custo era de **nós**, não de triângulos: 59 cascas por goblin. Cascas de peças irmãs juntadas numa malha só: 59 → 7 |
| Cenário | só toon, sem contorno (decisão do usuário); contorno em personagens |
| Translúcido | corpo grava profundidade (`depth_draw_always`); casca no passe transparente, desenhada depois; o teste de profundidade deixa só a silhueta |

### 5.4 Como fazer na Unity (URP)

**Shader toon em HLSL (forward, luz principal + adicionais).** Esboço; ajuste os nomes de propriedade:

```hlsl
// Pass "UniversalForward"
#pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
#pragma multi_compile _ _ADDITIONAL_LIGHTS
#pragma multi_compile_fragment _ _SHADOWS_SOFT
#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

float3 _ShadeTint;   // (0.40, 0.38, 0.55)
float3 _CastTint;    // (0.16, 0.16, 0.27)
float  _LightGain;   // começar em ~0.7 e recalibrar por captura (o Godot dividia por PI)
float  _Threshold;   // 0.22
float  _Softness;    // 0.015
float  _NoForm;      // 1 nos materiais _flat
float  _Gloss;

float3 ToonLight(float3 albedo, float3 nWS, float3 pWS, float3 vWS)
{
    Light L = GetMainLight(TransformWorldToShadowCoord(pWS));
    float ndl  = dot(nWS, L.direction);
    float lit  = _NoForm > 0.5 ? 1.0 : smoothstep(_Threshold - _Softness, _Threshold + _Softness, ndl);
    float cast = smoothstep(0.3, 0.7, L.shadowAttenuation);   // degrau largo: sombra suave sem granulado
    float3 tint = lerp(_CastTint, lerp(_ShadeTint, 1.0, lit), cast);
    float3 col = albedo * tint * L.color * _LightGain;
    float h = saturate(dot(nWS, normalize(L.direction + vWS)));
    col += step(0.965, h) * lit * cast * _Gloss * L.color;
    // luzes adicionais: mesmo corte, sem sombra projetada (laço GetAdditionalLightsCount / GetAdditionalLight)
    col += albedo * SampleSH(nWS);   // ambiente (baixo, ver 5.1)
    return col;
}
```

- Em **Shader Graph**: nó Custom Function com o mesmo código (arquivo `.hlsl`), saída num Unlit Graph (para o URP
  não somar a luz dele). As palavras-chave de sombra precisam estar declaradas no grafo (Keywords) ou o
  `GetMainLight` volta sem sombra.
- `albedo = _BaseColor * tex * SRGBToLinear(vertexColor) * (1 - 0.35 * _Metallic)`.

**Contorno, duas opções:**

1. Segundo passe no mesmo shader (`Tags { "LightMode" = "SRPDefaultUnlit" }`, `Cull Front`), que o URP desenha
   junto do passe principal:

   ```hlsl
   // vértice do passe de contorno
   float3 n = input.smoothNormalOS;           // TEXCOORD3, gravado na importação
   float3 pVS = TransformWorldToView(TransformObjectToWorld(input.positionOS));
   float w = _OutlineWidth * (1 + length(pVS) * 0.05);   // 0.0055 m, +5%/m
   float3 pOS = input.positionOS + n * w / _ObjectScale;  // divida pela escala se o objeto for escalado
   output.positionCS = TransformObjectToHClip(pOS);
   // fragmento: return _OutlineColor;  (0.10, 0.08, 0.13)
   ```

2. Renderer Feature **Render Objects** com um material de contorno, filtrado por camada (`Layer = Outlined`).
   Separa o contorno do material e permite ligar/desligar por opção de vídeo.

- **Normais suavizadas para o contorno**: no `AssetPostprocessor.OnPostprocessModel`, para cada malha agrupe
  vértices por posição (arredondada), some as normais das faces vizinhas, normalize e grave num canal UV livre
  (ex.: `mesh.SetUVs(3, smooth)`). Isso substitui o cache de cascas do `ToonLook`.
- Sem contorno em peças < 7 cm: decida no pós-processador pelo `bounds` e marque com outro material/camada.
- Distância: LOD Group cujo último nível não tem o renderer de contorno, ou `cullingMask`/camada por distância.
- Muitas peças: junte as malhas que se movem juntas (`Mesh.CombineMeshes` por pivô, uma submalha por material),
  como o `EnemyModel` fez (seção 7).

**Pós-processo (Volume do URP)**: SSAO desligado (Renderer Feature fora), Color Adjustments com saturação acima
do neutro, névoa linear/exponencial leve e azulada, sombra do sol com filtro curto. Recalibre cada valor por
captura antes/depois: os números do Godot são ponto de partida, não alvo.

**Translúcido toon** (vidro, tanque de líquido, gosma): o corpo grava profundidade e vai antes; a casca fica na
fila transparente depois (`Queue = Transparent+1`), e o teste de profundidade deixa só a silhueta. Borda mais opaca
e escura perto da silhueta (espessura da gota), usando uma normal suave calculada, não a da face. Limite conhecido:
efeito transparente desenhado depois some atrás do corpo em vez de aparecer por dentro.

**Material alterado por código**: no Godot o toon era cópia do material, e mexer no original depois não mudava
nada (sem erro). Na Unity a mesma armadilha existe com `renderer.material` (cria instância) x `sharedMaterial`.
Regra: quem muda cor em tempo de execução (máquina aquecendo, terra regada) muda o material que está de fato no
renderer, ou um `MaterialPropertyBlock` (seção 6.10).

**Opções de vídeo**: "estilo desenhado" e "contorno" ligáveis no menu; desligar o contorno vale na hora (todas as
cascas numa camada/grupo).

---

## 6. VFX

### 6.0 Princípios (o que o usuário aprovou e rejeitou)

| Regra | Por quê |
|---|---|
| **Em pé ou voando = malha 3D**; pintura plana só no chão | "é nítido que é png e não está em 3d, quem vê de lado nota". Câmera baixa em terceira pessoa denuncia quad. **Na fábrica** a câmera costuma ser alta e inclinada: billboards duram mais, mas qualquer câmera livre vai pegá-los de lado. Grave de lado antes de decidir |
| **Forma desenhada sai de imagem pintada ou de malha, não de ruído** | rodadas de efeitos só de código (ruído, fitas, partículas) foram "planos", "linha em PNG". Texturas pintadas por IA (branco no preto) resolveram |
| **Fogo, fumaça, poeira = arredondado** | explosões em lascas pontudas: "muito pontudos e não parece fumaça" |
| **Gelo ≠ fumaça** | bolhas brancas/azuis no gelo "parecem sabão". Gelo = cristais facetados + fiapos rasteiros |
| **Pontas e lascas** só para rocha e energia cortante | aprovadas nos golpes de espada e no terremoto |
| **Área no chão ganha um desenho no chão** | pedido explícito: círculo/selo temático sob a área |
| **Direção medida** | corte no sentido contrário da lâmina foi pego pelo usuário (2.5) |
| **Some por erosão**, não por transparência | transparência num toon chapado vira "fantasma" lavado; buracos com borda de tinta leem como desenho |
| **Três tons por efeito** | branco no núcleo, uma cor saturada, um tom escuro dela; a paleta é parâmetro, o mesmo efeito serve para qualquer cor |
| **Várias camadas** no efeito principal | o orbe "simples" foi rejeitado: casca + casca interna + fios + halo + brilhos + chão aceso |
| **Antecipação e peso** | a carga cresce e "enche"; a poeira dura mais que a luz; impacto com quadros de contraste |

### 6.1 Malha toon de 3 tons com traço por casca invertida

**O que é.** Qualquer forma 3D (esfera, pedra, lasca, arco) com um material sem luz do motor (`unshaded`) que pinta
três tons chapados pela direção da normal em relação a uma luz fixa, mais um segundo passe de casca invertida em
tom escuro. Arquivos: `shaders/astral_orb/astral_toon.gdshader` + `astral_ink.gdshader`;
`shaders/worm/worm_facet.gdshader` (facetado), `worm_blob.gdshader` (liso) + `worm_ink.gdshader`.

**Por quê.** Efeitos são lidos como desenho; a luz da cena mudava o efeito de um lugar para outro e escurecia o
lado de trás. Luz fixa garante sempre os mesmos três tons.

**Como (a lógica).**

```glsl
// fragmento (Godot: NORMAL está em espaço de VISTA, então a luz é fixa na tela)
float l = dot(normalize(NORMAL), normalize(vec3(-0.45, 0.6, 0.65)));
vec3 col = mix(shade, mid, step(-0.1, l));   // abaixo de -0.1: sombra
col = mix(col, core, step(0.55, l));         // acima de 0.55: claro
ALBEDO = col * (1.0 + glow);

// passe de traço: cull_front, mesma deformação de vértice do passe principal, mais
VERTEX += NORMAL * width / escala_do_objeto;   // width = 0.035-0.045 m
ALBEDO = shade * 0.45;
```

- Facetado (rocha, cristal): normais chapadas; cada face um tom, e os tons trocam quando a câmera gira (é um sólido
  de verdade). Cristal ganha um risco de brilho nas faces claras.
- Liso (gosma, energia): normais suaves; um ponto de brilho opcional `step(0.955, N·H_fixo)`.
- Os parâmetros por instância (`core`, `mid`, `shade`, `erode`, `seed`, `boil`, `glow`) são **compartilhados pelos
  dois passes** (no Godot pelo mesmo `instance_index`).

**Na Unity.**
- Shader HLSL com dois passes (`UniversalForward` com `Cull Back` e `SRPDefaultUnlit` com `Cull Front`), ambos sem
  luz. A normal em espaço de vista: `float3 nVS = TransformWorldToViewDir(normalWS)` (no Godot a normal de
  fragmento já era de vista). Para luz fixa no mundo (como na fumaça) use a normal de mundo e uma direção de mundo.
- Os parâmetros por instância via `MaterialPropertyBlock` valem para todos os passes do renderer: o "compartilhar
  entre passes" sai de graça.

### 6.2 Erosão de borda para dentro, pesada pelo fresnel

**O que é.** O efeito some abrindo buracos irregulares que começam na silhueta e só no fim chegam ao meio, com
uma faixa escura fina na borda do buraco.

**Por quê.** Buraco abrindo no meio da forma mostrava o avesso escuro do traço como mancha. Começar pela borda
(onde o fresnel é alto) lê como um desenho se desfazendo.

**Como.**

```glsl
float n = fbm(pos_objeto * hole_scale + vec3(seed*17, boil*0.7, seed*5));   // hole_scale ~2.2
float fres = 1.0 - abs(dot(N, V));
float cut = erode*1.25 - 0.12 + (fres - 0.55) * 0.9 * min(erode*2.5, 1.0);
if (n < cut) discard;
col = mix(shade, col, step(cut + 0.05, n) + step(erode, 0.001));  // borda de tinta de 0.05
// no passe de traço: descarte com cut + 0.04 (o traço some um pouco antes do miolo:
// nunca sobra contorno solto em volta de um buraco)
```

- `erode` vai de 0 (inteira) a 1 (sumiu). O peso do fresnel entra aos poucos (`min(erode*2.5, 1)`), então no
  começo nada abre no meio.
- Ruído em **espaço do objeto**, para os buracos acompanharem a forma quando ela gira ou escala.
- `fbm = 0.6*noise(p) + 0.3*noise(p*2.03+7.1) + 0.1*noise(p*4.1+3.3)` (value noise 3D com hash barato:
  `shaders/astral_orb/astral_noise.gdshaderinc`).

**Na Unity.** `clip(n - cut)` no fragmento dos dois passes; `positionOS` passado do vértice. Como é `clip`, o
material fica na fila de opacos com alpha clip (sem custo de ordenação transparente).

### 6.3 "Boil" a 12 fps

**O que é.** Tudo o que treme, gira ou ferve anda em degraus de 1/12 s: `boil = floor(t * 12)`. A superfície
desloca pela normal com ruído indexado por `boil`, os desenhos giram em passos, as nuvens mudam de forma em passos.

**Por quê.** Movimento liso a 60 fps lê como CG; animação desenhada é redesenhada em "dois" ou "três". Os degraus
dão a sensação de quadro a quadro.

**Como.**
```glsl
// vértice (o mesmo nos dois passes, senão o traço descola)
VERTEX += NORMAL * 0.05 * (noise(VERTEX*2.5 + vec3(seed*13, boil*3, 0)) - 0.5);
// giro de um desenho em passos
spin = boil / 12.0 * velocidade;
```
- O movimento de **posição** (o orbe voando, a poeira rolando) continua liso; só a "fervura" da forma e o giro de
  desenho vão em passos.

**Na Unity.** `_Boil` como propriedade por instância, escrita pelo script (`Mathf.Floor(t * 12f)`), ou calculada
no shader com `floor(_Time.y * 12)` quando todas as instâncias podem compartilhar o relógio (mais barato: nenhuma
escrita por quadro). Some `seed` para não ferverem iguais.

### 6.4 Quadros de impacto: 1 escuro + 2 claros

**O que é.** No estouro: quadro 0 = silhueta cheia no tom escuro e a cena escurecida (brilho do ambiente 0,35);
quadros 1 e 2 = bola branca sem luz e a cena clareada (1,5); quadro 3 em diante = normal. Visto no vídeo de
referência (Grand Blast) e aplicado no Orbe Astral.

**Por quê.** Dá o "soco" do impacto de anime; sem isso o estouro começava mole.

**Como.** Contado em **quadros desenhados**, não em segundos (`_frame == 0`, `_frame <= 2`). O efeito chama um
gancho (`impact_frame_hook(-1 | +1 | 0)`) e quem tem a cena (o laboratório, ou o jogo) escurece ou clareia o
ambiente. A cúpula de fumaça só aparece a partir do quadro 1.

**Na Unity.** Contador próprio incrementado em `Update` (não `Time`). O escurecer/clarear por um `Volume` local
com peso 1 por um quadro (Color Adjustments → Post Exposure, ex. -1,5 e +0,6) ou mudando intensidade da luz
principal e do ambiente. Cuidado: a 144 fps três quadros duram 21 ms; se ficar curto demais, conte em "quadros de
60 Hz" (`Mathf.FloorToInt(t * 60)`), decisão a tomar olhando a gravação.

### 6.5 Fumaça como uma malha de caroços (SmokeCluster)

**O que é.** Cada nuvem é **uma malha só** com 70-150 caroços arredondados distribuídos num cúmulo; a vida inteira
(crescer, subir, soltar fiapos, esfriar de energia para fumaça) acontece no shader. Arquivos:
`scripts/vfx/astral_orb/smoke_cluster.gd` e `shaders/astral_orb/smoke_cluster.gdshader`.

**Por quê.** Fumaça de poucas esferas toon foi rejeitada: "parece que é várias bolas tentando simular uma fumaça".
Cada esfera com luz e contorno próprios lê como bola separada. A fumaça do vídeo é um volume de dezenas de caroços
com a luz correndo pela massa inteira, topo claro, base escura, sem contorno. Caroços facetados e normais só por
caroço também foram testados: **pareciam pedra**.

**Como a malha é montada (uma vez, em cache por forma+quantidade+semente):**

1. **Caroço base**: icosaedro subdividido 2 vezes (320 triângulos; a faixa de luz precisa de superfície redonda),
   6 variações tortas: achatamento aleatório (x, z em 0,9-1,1; y em 0,82-1,0) e uma bossa suave
   `1 + 0.09*sin(3.1x + var)*cos(2.7z - 0.5var)` (redondo e torto, não amassado).
2. **Blocos do cúmulo** (centro, raio). `dome`: um central (r 0,62) + 5 em anel (a 0,5 do centro, r 0,36-0,5)
   + 4 em cima (r 0,34-0,44). `puff` (poeira): achatado, 1 grande + 3 em volta. `wisp` (fiapo): 2 blocos.
3. **Caroços**: para cada um, escolha um bloco, uma direção aleatória e uma profundidade
   `depth = rand^0.35` (mais caroços perto da casca, que é o que se vê; alguns por dentro para não abrir buraco).
   Centro = `bloco.c + dir * bloco.r * depth * 0.85`; tamanho = `bloco.r * lerp(0.6, 0.34, depth) * rand(0.7, 1.3)`.
4. **Dados por vértice**: centro do caroço (xyz) + sorteio (w) num canal extra; oclusão em R
   (`0.2 + 0.75*altura_relativa + 0.1*fora + 0.06*normal_local.y`: base mais escura); "o quanto está para fora" em G.
5. **A normal é a chave**:
   `normal = normalize(env * 0.78 + normal_do_caroço * 0.19 + normal_da_face * 0.03)`, onde `env` é o gradiente
   da **união suave** dos blocos:
   ```
   campo(p) = -k * log( Σ exp( -(|p - c_i| - r_i) / k ) ),  k = 0.35
   env(p)   = normalize( gradiente por diferenças centrais, e = 0.02 )
   ```
   Assim a luz corre pela nuvem inteira e cada caroço só ganha um pouco de relevo.

**Como o shader anima (`age` de 0 a 1):**

| Fase | Conta |
|---|---|
| Inflar (de dentro para fora) | `g = smoothstep(0,1, clamp((age - outer*grow_time*0.6 - r*0.04)/grow_time, 0, 1))` |
| Soltar (os de fora primeiro; todos até o fim, o miolo por último) | `t_det = detach_at + (1-outer)*max(0.68-detach_at, 0) + r*0.06`; `k = clamp((age - t_det)/0.26)`; `shrink = 1 - smoothstep(k)` |
| Ferver | tamanho do caroço × `(0.86 + 0.28*noise(c*3.1 + boil))`, mais um tremor pela normal |
| Subir e alargar | `corpo = c*(1 + spread*age) + up*rise*age*(0.6 + 0.4*outer)` |
| Fiapos soltos derivam | `+ (dir_para_fora*0.5 + up*0.45) * k * (0.6 + r*0.6)` |
| Esfriar (de fora para dentro) | `heat = clamp((cool_at + (1-outer)*0.25 - age)/0.12)` mistura energia → fumaça |
| Luz | sol fixo no **mundo** (topo claro, base escura); `l -= step(ao, 0.3)*0.5`; borda da faixa ondulada `±0.06` por ruído |
| Tons | fumaça: sombra < -0.12 < meio < 0.38 < luz; energia: escuro < -0.25 < meio < 0.3 < claro; energia × (1 + heat*0.35) |
| Sem contorno | a forma vem do valor (topo claro, base escura) |

Valores usados no Orbe Astral:

| Nuvem | Forma, caroços | Vida | cool_at | rise | spread | detach_at | grow_time |
|---|---|---|---|---|---|---|---|
| Cúpula do estouro | dome, 150 | 1,7 s | 0,2 | 0,85 | 0,35 | 0,28 | 0,06 |
| Coluna que continua subindo (aparece em 0,12 s) | dome, 110 | 1,9 s | 0,12 | 1,6 | 0,25 | 0,3 | 0,1 |
| 10 tufos de poeira rasteira (mais grossos de um lado) | puff, 75 | 1,3-1,7 s | -1 (já é fumaça) | 0,7 | 0,8 | 0,3 | 0,1 |
| Fiapos soltos do rastro | wisp, 18 | curta | 0,35 | 0,4 | 0,3 | 0,15 | 0,15 |

Paletas (sRGB): fumaça `(0.62,0.67,0.78) / (0.36,0.40,0.52) / (0.14,0.15,0.25)`; poeira cinza puxada para o azul do
efeito e mais escura que as bolhas de energia ("não vira algodão").

**Na Unity.**
- Gere a malha uma vez (editor ou carga) com o **Mesh API de vértices crus**:

  ```csharp
  [StructLayout(LayoutKind.Sequential)]
  struct SmokeVertex { public float3 pos; public float3 nrm; public Color32 aoOuter; public float4 lump; }

  var layout = new[] {
      new VertexAttributeDescriptor(VertexAttribute.Position,  VertexAttributeFormat.Float32, 3),
      new VertexAttributeDescriptor(VertexAttribute.Normal,    VertexAttributeFormat.Float32, 3),
      new VertexAttributeDescriptor(VertexAttribute.Color,     VertexAttributeFormat.UNorm8,  4), // R=ao, G=outer
      new VertexAttributeDescriptor(VertexAttribute.TexCoord2, VertexAttributeFormat.Float32, 4), // CUSTOM0
  };
  mesh.SetVertexBufferParams(verts.Length, layout);
  mesh.SetVertexBufferData(verts, 0, 0, verts.Length);       // NativeArray<SmokeVertex>
  mesh.SetIndexBufferParams(verts.Length, IndexFormat.UInt32);
  mesh.SetIndexBufferData(indices, 0, 0, indices.Length);
  mesh.SetSubMesh(0, new SubMeshDescriptor(0, indices.Length), MeshUpdateFlags.DontRecalculateBounds);
  mesh.bounds = new Bounds(Vector3.up, Vector3.one * 8f);    // o shader move tudo: bounds largos
  ```

  Para gerar muitas variações rápido, `Mesh.AllocateWritableMeshData` + um Job com Burst. O `CUSTOM0` do Godot
  vira `TEXCOORD2` (float4) no HLSL.
- Shader sem luz do URP, vértice com as contas acima, `age`/`boil`/paletas por `MaterialPropertyBlock`.
- Atenção à ordem de triângulos: o Godot quer horário visto de fora; a Unity também usa horário como frente,
  mas o exportador/conversão pode inverter. Confira com `Cull Back` numa captura.
- Pense numa pool: as 4+3+5+6 variações usadas pelo Orbe são construídas no `prewarm` e reaproveitadas.

### 6.6 Fios de água e energia (WaterRibbon)

**O que é.** Um tubo fino de 6 lados ao longo de uma curva 3D. `UV.x` = posição ao longo (0..1), `UV.y` = volta,
e cada vértice sabe o centro do tubo naquele ponto (`CUSTOM0.xyz`). O shader mostra **só um trecho** que corre pela
curva: cabeça gorda e redonda, afinando até o rabo. Arquivos: `scripts/vfx/astral_orb/water_ribbon.gd`,
`shaders/astral_orb/water_ribbon.gdshader`.

**Por quê.** O orbe "simples demais" ganhou carga com fios de água enchendo e rastro de fios torcidos no voo. Fitas
planas e linhas foram rejeitadas antes como "linha em PNG"; o tubo é 3D e lê de qualquer lado.

**Como (vértice):**
```glsl
float tail = head - len;
float s = clamp((UV.x - tail) / len, 0, 1);              // 0 rabo .. 1 cabeça
float inside = step(tail, UV.x) * step(UV.x, head);
float w = inside * pow(s, 0.7) * (1 - smoothstep(0.82, 1.0, s)) * width * fade;  // gota
VERTEX = c + (VERTEX - c) * w;                            // encolhe o anel até o centro
```
- Fragmento: `discard` se `w < 0.02`; tracejado com `fract(UV.x * dash) > 0.55`; tons pelo fresnel
  `f = |N·V|`: borda escura abaixo de 0,25, corpo, miolo claro acima de 0,72 (só onde o tubo é grosso, w > 0,45).
- Animação no script: `head = (1 - (1 - u)^1.6) * (1 + len)` com `u = t/vida` (corre e desacelera no fim, passa do
  fim levando o rabo junto).
- O tubo usa **referencial transportado** ao longo da curva (sem torção brusca).
- **Famílias com 10 variações prontas**, cada fio novo só gira/escala uma: `wrap` (arco em volta de uma esfera de
  raio 1, arco de 2,2-4,2 rad, leve espiral; corre na superfície do orbe, ~70 por segundo com o orbe cheio),
  `spiral` (da origem a (0,1,0), 0,7-1,5 voltas alternando sentido; sobe em volta do mago até o orbe, mais e mais
  grossos conforme enche), `splash` (sai para o lado e curva para trás; 12 no arranque).
- **Rastro do voo**: o caminho inteiro é conhecido no lançamento, então os fios são montados **uma vez** ao longo
  do arco (49 pontos) e o shader mostra só o trecho atrás do orbe (`len = 0.45` do caminho). Fios: um central
  (raio 0,42 do orbe), três hélices torcidas (raios 0,12/0,10/0,09; 3,5/3,5/-2,6 voltas; afastamento 1,1-1,4) e
  duas linhas tracejadas paralelas (20 e 16 traços, afastamento 1,9-2,1), como riscos de velocidade.

**Na Unity.**
- Malha do tubo com Mesh API (posição, normal, UV0 = (u, volta), UV2 = centro float4).
- Instâncias por variação + `transform` (girar/escalar a malha pronta) e `head` por `MaterialPropertyBlock`.
- **Alternativa**: o `LineRenderer`/`TrailRenderer` é fita plana virada para a câmera; serve para riscos muito
  finos e distantes, não para o fio gordo que precisa ser 3D. Para curvas de esteira/cano fixas (seção 8) o
  Spline package da Unity (`com.unity.splines`) dá a curva, e o tubo é gerado do mesmo jeito.

### 6.7 O orbe em camadas e a carga (referência de composição)

O Orbe Astral é o exemplo mais completo. Composição **[a habilidade é RPG, a receita de camadas vale para qualquer
núcleo de energia]**:

- miolo branco sem luz (×1,6 de brilho);
- **casca** (`orb_shell`): ruído 3D girando em passos, manchas alongadas no sentido do giro; acima de `gap = 0.66`
  abre buraco (o miolo branco aparece por trás); abaixo de 0,3 vira corte azul-escuro; fresnel acima de 0,62 vira
  crista clara (a luz vai para a beira, o escuro fica no meio, como na arte);
- **casca interna** girando ao contrário, mais buracos (profundidade);
- **halo** aditivo um pouco maior: brilho só na borda em faixa dura `step(0.78 + wob, fresnel)`, tremendo em passos;
- traço de fora: esfera um pouco maior, só as costas, azul-escuro;
- **cristas** em arco em eixos tortos girando a velocidades diferentes, aparecendo conforme o orbe cresce (as de
  fora por último);
- brilhos em estrela pipocando (~14 por segundo, de frente para a câmera);
- luz pontual azul proporcional ao crescimento;
- chão aceso embaixo (6.8).
- Linha do tempo: carga 0,8 s, solta em 0,9 s, voo 0,55 s em arco de 2 m, estouro de 2,6 s. O orbe cheio começou
  com 0,55 m de raio; **o usuário pediu maior** ("ele vai carregando, podia ficar um pouco maior") e foi para
  0,8 m. Maior assim ele cobria o alto da tela na câmera do jogo: a câmera recua 2,2 m durante a carga.
- Pedras e lascas em pleno dia: a paleta de pedra escura do laboratório (cinza-azulado 0,16-0,62) virou manchas
  pretas no chão iluminado do jogo; foi clareada (0,34-0,82). **Confira a paleta na luz do jogo, não só no cenário
  cinza do laboratório.**
- Na carga: pedrinhas do chão levitam girando e caem no arremesso (14, de 0,1-0,2 m; de longe as menores sumiam).
- No voo: leque de respingos no arranque, rastro (6.6), meio-anéis de vento perpendiculares ao voo que abrem e
  ficam para trás, pedaços que se soltam da cauda (fiapos de fumaça quentes que esfriam).
- No estouro: quadros de impacto (6.4), cúpula + coluna (6.5), 14 riscos curtos (0,12-0,2 s), 10 tufos de poeira,
  30 lascas de pedra (gravidade 16 m/s², 20 sobem retas, 10 voam para os lados), anel de choque, marca de
  rachaduras, luz de energia 9 apagando em 0,3 s. **A poeira dura mais que a luz**: é o que dá peso.

### 6.8 Pintura no chão (decalques)

**O que é.** O que é deitado no chão pode ser pintura plana num quad. Três modos num shader
(`shaders/astral_orb/astral_ground.gdshader`), aditivo, sem luz, sem gravar profundidade:

- **mode 0, chão aceso**: disco de dois tons com borda dura e irregular (ruído pelo ângulo + `boil`);
- **mode 1, anel de choque**: faixa que corre para fora, **mais grossa de um lado** (`0.55 + 0.45*sin(ângulo +
  seed)`) e rasgada por ruído (`step(0.32, ruído)`), com uma linha mais clara na frente;
- **mode 2, marca de impacto**: textura de rachaduras clara-no-preto tingida, só as linhas (`step(0.55, c)`),
  apagando da borda para o meio.

Outros desenhos de chão do jogo: selo de gelo, círculo de runas, telegrafia de área (`shaders/fx_frost_sigil`,
`fx_rune_circle`, `fx_telegraph`, `fx_cone_telegraph`).

**Assentar no terreno** (`scripts/vfx/ground_fit.gd`): lance alguns raios para baixo em volta do ponto, ajuste o
plano que melhor passa pelos pontos, **descarte o ponto mais longe enquanto houver algum a mais de 0,18 m do plano**
(um raio que caiu numa pedra ou degrau não inclina o desenho) e, se o plano for mais íngreme que normal.y < 0,8
(~37°) ou houver menos de 4 pontos, deixe reto na altura mediana.

**Na Unity.** URP **Decal Projector** (Renderer Feature "Decal") para o que precisa seguir relevo; quad aditivo
para o que é rápido e plano. Os três modos portam direto para um shader sem luz com `Blend One One`.

### 6.9 Texturas pintadas

**O que é.** Imagens geradas por IA, **branco/cinza em preto puro**, tingidas no shader. Reaproveitáveis:
`assets/vfx/sword_vortex/fumaca_folha.png` (flipbook 4x4 de baforadas), `fumaca_faixa.png` (faixa de fumaça que
repete), `fumaca_fiapo.png` (fiapo pingando), `clarao.png` (clarão), `assets/vfx/slash_layers/corte_faixa.png`
(faixa de corte), `assets/vfx/worm/chao_rachado.png` (rachaduras).

**Por quê.** Forma pintada (bolhas de fumaça, línguas rasgadas de um corte, raios de clarão) não sai de ruído; o
código só anima e posiciona.

- Clarão curto (~0,2 s): **uma imagem animada por código** (escala, giro, duas cópias giradas), não flipbook.
- Corte segue a lâmina de verdade (rastro preso no cabo/ponta), não um anel fixo; giro precisa de hélice (a lâmina
  sobe por volta) para ter profundidade.
- No vídeo de referência: máscara (branco mostra, preto esconde) + flipbooks separados para **segurar** (96
  quadros), **início e fim** (80) e **desmanche** (48), com uma máscara manchada deslizando para corroer as bordas.
- **Limite**: desde a regra 6.0, pintura vale para chão e para camadas sobre malha 3D, não para o que fica em pé.

**Na Unity.** Textura com Alpha Source = From Gray Scale (ou use só o canal R) e Wrap = Clamp; flipbook no
Particle System (Texture Sheet Animation) ou por `floor(t * fps)` no shader.

### 6.10 Mapa de tradução Godot → Unity para VFX

| Godot (este projeto) | Unity URP |
|---|---|
| `shader_type spatial; render_mode unshaded` | shader HLSL próprio ou Unlit Shader Graph |
| `cull_back` / `cull_front` / `cull_disabled` | `Cull Back` / `Cull Front` / `Cull Off` |
| `blend_add`, `depth_draw_never` | `Blend One One`, `ZWrite Off`, fila Transparent |
| `shadows_disabled` no material / `cast_shadow = OFF` no nó | sem passe `ShadowCaster`; `renderer.shadowCastingMode = Off` |
| `material.next_pass` (traço) | segundo `Pass` (`LightMode = SRPDefaultUnlit`) ou Render Objects |
| `instance uniform` + `set_instance_shader_parameter` | `MaterialPropertyBlock` + `renderer.SetPropertyBlock`, ou propriedades por instância (`UNITY_INSTANCING_BUFFER` / instancing de DOTS) |
| `CUSTOM0` (RGBA float) | `TEXCOORD2` (UV canal 2, float4) |
| `COLOR` por vértice | `COLOR` (`VertexAttribute.Color`) |
| `UV` | `TEXCOORD0` |
| `NORMAL` no fragmento (espaço de vista) | `TransformWorldToViewDir(normalWS)` |
| `VIEW` (do fragmento para a câmera, vista) | `normalize(GetWorldSpaceViewDir(positionWS))` em mundo |
| `MODEL_MATRIX[0].xyz` (escala) | `length(GetObjectToWorldMatrix()._m00_m10_m20)` |
| `TIME` | `_Time.y` |
| `discard` | `clip(x)` ou `discard` |
| `SurfaceTool` / `ArrayMesh.add_surface_from_arrays` | `Mesh` API (`SetVertexBufferParams`/`SetVertexBufferData` com `NativeArray`) ou `MeshData` + Jobs |
| `extra_cull_margin` | `mesh.bounds` maior |
| `OmniLight3D` do efeito | Point Light (no URP, conte o limite de luzes por objeto) |
| `Environment.adjustment_brightness` (impact frame) | `Volume` com Color Adjustments (Post Exposure) |
| `.gdshaderinc` | `.hlsl` incluído |
| `Color.srgb_to_linear()` antes de `set_instance_shader_parameter` | `SetColor` já converte; `SetVector` não |

**Sobre `MaterialPropertyBlock`.** Renderers com bloco de propriedades saem do SRP Batcher e vão pelo caminho
comum. Para dezenas de peças de efeito isso é aceitável; para centenas (fumaça de muitas chaminés, fios em muitas
esteiras), prefira: (a) instancing com propriedades por instância e `Graphics.RenderMeshInstanced`, ou (b) um
relógio no próprio shader (`_Time`) e uma semente vinda do vértice ou da posição, para não escrever nada por
quadro. **Meça** (seção 7) antes de escolher; confirme o comportamento na versão do URP do projeto.

### 6.11 Quando usar VFX Graph ou Particle System

| Use partículas (VFX Graph na GPU / Particle System na CPU) | Use malha toon como aqui |
|---|---|
| Muitas coisas pequenas e iguais: faíscas, pó fino, gotas, brasas, vapor ao longe | Formas grandes que precisam ler como **desenho de um volume** (nuvem, explosão, núcleo de energia) |
| Comportamento físico simples (gravidade, colisão com chão, vento) | Formas que precisam de silhueta, três tons pela normal e traço |
| Fluxo contínuo e longo (chaminé que fuma o jogo todo) com custo baixo | Efeito que a câmera vê de lado e de perto |
| Quantidade que varia com o jogo (centenas de emissores) | Eventos pontuais (explosão de uma máquina, impacto) |

Combinação boa: **partícula que emite malhas** (Particle System com Render Mode = Mesh, ou VFX Graph com Output
Mesh) usando o material toon 6.1, para lascas e pedrinhas; e o SmokeCluster (uma malha por nuvem) para o volume
principal. O Particle System passa dados por partícula para o shader via **Custom Vertex Streams** (ex.: `age`,
semente), o que substitui o `MaterialPropertyBlock` em massa.

### 6.12 Revisão por overlay da arte conceitual

**O que é.** A arte conceitual fica **parada por cima da gravação do efeito, no mesmo quadro**, para apontar o erro
exato ("falta azul-escuro no meio do orbe") em vez de pedir "um orbe melhor". Ferramenta:
`tools/vfx_review/overlay.py` (só numpy e Pillow) e o `LEIAME.md` ao lado.

**Como.**
1. Grave o efeito do **mesmo ângulo da arte** (o laboratório tem câmera `concept`, ~35° acima, de lado),
   `--fixed-fps 60`, sequência numerada.
2. Ache o quadro que corresponde ao momento da arte. Marque **um ponto e um comprimento** em cada imagem (ex.:
   centro e diâmetro do orbe): o registro é **uma escala e uma translação**, sem girar nem esticar.
3. `python -I overlay.py --concept arte.png --frames <pasta> --key 56 --art-anchor X Y L --film-anchor X Y L
   --out revisao.html --report revisao.json`
4. No visualizador HTML (abre pausado no quadro-chave): **lado a lado**, **mistura** (arte a 50% parada, efeito
   tocando embaixo), **cortina** (arraste), **só efeito** (o que mudou desde o 1º quadro, confere se as formas de
   dentro se mexem com a câmera parada) e **diferenças** (em cor cheia, o tom que a arte pede onde o jogo tem
   outro). Botão "Realinhar": 2 cliques na arte e 2 no quadro, mostra as âncoras para a linha de comando.
5. **Tabela de cobertura**: quanto da área do efeito é de cada tom da paleta, na arte e no quadro. Pixel de efeito =
   saturação > 0,32 e valor > 0,18, ou valor > 0,9 (o cenário cinza fica de fora pela mesma regra nas duas
   imagens). Cada pixel vai para o tom mais próximo (distância RGB com peso perceptual √(0,3; 0,59; 0,11)).
6. Conserte **uma coisa por vez**, grave de novo da mesma câmera, compare no mesmo quadro, e confira também um
   quadro antes e um depois (a correção de um quadro pode sumir no seguinte).

**Na Unity.** O script é independente de motor: só precisa da pasta de PNGs numerados que o laboratório Unity
grava (2.1).

### 6.13 Estudar um vídeo de referência

1. Assista inteiro uma vez; depois pare nos momentos-chave e passe **quadro a quadro** (2.9).
2. Escreva o que cada camada é e quando entra/sai, em tempos ("cúpula aparece no quadro 1, poeira dura mais que a
   luz"). Descreva a **forma 3D**, não só a cor: foi assim que a fumaça de "bolas" virou caroços com luz da massa.
3. Separe o que é textura e o que é forma ("as texturas e máscaras servem para o raio e o chão; a fumaça vem da
   forma 3D").
4. Resuma com suas palavras; não copie prompts ou textos da tela.
5. Transforme em lista de diferenças do seu efeito e ataque uma por rodada (6.12).

---

## 7. Desempenho

### 7.1 Nunca montar malha durante o efeito

Medido no Orbe Astral (laboratório, RX 9070 XT, 1600x900, 10 lançamentos):

| Problema | Antes | Depois | O que mudou |
|---|---|---|---|
| Voo | ~8,8 ms só do efeito | +1,4 ms | rastro **montado uma vez** ao longo do caminho conhecido; shader mostra o trecho |
| Cada fio de água | montava a própria malha | só gira/escala | **10 variações prontas** por família |
| Início da carga | travava ~12 ms | ~3 ms | materiais **compartilhados** (eram criados a cada lançamento); arcos do orbe prontos |
| Criação do orbe | 10,9-14 ms | 1,4-1,9 ms | idem |
| Pior quadro da carga | 113-133 ms | 7,4 ms | **`prewarm()`** monta todas as malhas e nuvens e um orbe+estouro fora da tela aquece os shaders antes de usar |

Resultado final por fase (média / pior quadro):

| Fase | Quadro | Acima da base | GPU média | Draw calls | Triângulos a mais (pico) |
|---|---|---|---|---|---|
| Base (mago parado) | 2,58 / 7,1 ms | — | 0,50 ms | 167 | — |
| Carga | 3,27 / 7,4 ms | +0,7 ms | 0,55 ms | +21 | +19 mil |
| Voo | 3,96 / 11,3 ms | +1,4 ms | 0,61 ms | +49 | +100 mil |
| Estouro | 3,07 / 10,5 ms | +0,5 ms | 0,66 ms | +8 (pico +47) | +384 mil |

- **O peso estava todo na CPU**; a GPU quase não sentiu.
- Triângulos no estouro chegam a 625 mil no pico (as nuvens de caroços). Na placa do usuário passa sem custo
  visível; **em placa fraca é o primeiro ponto a vigiar** (menos caroços por nuvem, LOD). Não medido em placa fraca.
- Limite da medição: laboratório, um lançamento por vez, sem mapa real nem outros jogadores.

**Na Unity.**
- Faça o "prewarm" na carga da cena: gere malhas/pools e **aqueça shaders** (`ShaderVariantCollection.WarmUp`, ou o
  recurso de rastrear e pré-compilar estados de pipeline da versão da Unity em uso) desenhando o efeito uma vez fora
  da câmera.
- Pool de GameObjects de efeito (nunca `Instantiate`/`Destroy` por lançamento em efeito frequente).
- Materiais compartilhados; nunca `renderer.material` (cria cópia) em código que roda por lançamento.

### 7.2 Bancada por fase

**O que é.** Um modo do laboratório (`--bench=N`, `tools/astral_lab.gd`) que tira vsync e limite de
FPS, prepara tudo, espera os shaders, mede **3 s sem efeito (base)** e depois N lançamentos, separando os quadros
por fase (carga, voo, estouro). Para cada fase imprime média e pior quadro de: tempo do quadro, CPU de
renderização, GPU, draw calls, triângulos, objetos desenhados e nós na cena.

**Por quê.** "Está pesado?" só se responde com número por fase e comparado à base. O pior quadro conta tanto quanto
a média (engasgos).

**Na Unity (esboço).**

```csharp
// Ative Player Settings > Frame Timing Stats. Rode num Player de desenvolvimento ou no editor.
ProfilerRecorder drawCalls = ProfilerRecorder.StartNew(ProfilerCategory.Render, "Draw Calls Count");
ProfilerRecorder tris      = ProfilerRecorder.StartNew(ProfilerCategory.Render, "Triangles Count");
ProfilerRecorder batches   = ProfilerRecorder.StartNew(ProfilerCategory.Render, "Batches Count");
FrameTiming[] ft = new FrameTiming[1];

void Update() {
    FrameTimingManager.CaptureFrameTimings();
    if (FrameTimingManager.GetLatestTimings(1, ft) > 0) {
        Acc(phase, "cpu_ms", ft[0].cpuFrameTime);
        Acc(phase, "gpu_ms", ft[0].gpuFrameTime);
    }
    Acc(phase, "frame_ms", Time.unscaledDeltaTime * 1000f);
    Acc(phase, "draw_calls", drawCalls.LastValue);
    Acc(phase, "tris", tris.LastValue);
}
// QualitySettings.vSyncCount = 0; Application.targetFrameRate = -1; base de 3 s; N lançamentos; imprime média/pior.
```

Os nomes dos contadores e a disponibilidade fora do editor variam entre versões: confira na documentação da versão
do projeto (não verifiquei para este texto).

### 7.3 Lições de desempenho do jogo inteiro

- **Contagens são estáveis, tempos são ruidosos.** Duas rodadas iguais da horda diferiram até 60% no tempo
  (partida sorteada, máquina dividida com outras sessões). Rode antes/depois **alternado** (antes, depois, antes,
  depois) e reporte contagens junto.
- **Muitas peças por entidade custam caro.** Cada goblin tinha 102 malhas soltas; com 90 inimigos o passo de física
  custava 12-17 ms, o motor entrava numa **espiral** (mais passos para alcançar o relógio, até o teto de 8 por
  quadro) e o quadro ficava em 91-97 ms. Juntando as peças irmãs por pivô (uma malha por grupo animado, uma
  submalha por material): 7 malhas por goblin, quadro **23-25 ms**, passos por quadro 5,3 → 1,4, nós na cena
  14,6 mil → 7,8 mil, draw calls 3,7 mil → 2,4 mil.
- **Contorno**: o custo era de nós (cascas por peça), não de triângulos; juntar as cascas zerou a diferença.
- Escrever um valor só quando ele muda (o "flash" de dano percorria todas as peças de todos os inimigos a cada
  passo: 2,7 ms).
- Números de dano que apagam mexendo em `modulate` refaziam a malha do texto a cada quadro; apagar pela
  transparência da instância resolveu. Na Unity: animar cor de `TextMeshPro` refaz a malha de vértices; prefira um
  parâmetro de material/instância.
- ~96 rajadas de partículas por segundo, cada uma criando malha e gradiente novos: cache do recurso; recomendação
  aberta de um emissor reaproveitado por cor.
- A primeira aparição de cada malha calculava a casca (até 33 ms uma vez): pré-calcule na tela de carga.
- Sombra em luz de efeito: nunca (luzes pontuais de efeito sem sombra).
- Recomendação não aplicada: motor de física mais rápido (Jolt no Godot) para multidões com `move_and_slide`. Na
  Unity, multidões grandes pedem movimento sem física por entidade (ou ECS/Jobs).
- **Medido x suspeita**: cada achado com número e método ou marcado como suspeita; suspeitas descartadas também
  entram no relatório (ex.: interpolação de física, cópia de material por inimigo).

---

## 8. Adaptando para o jogo de fábrica

Exemplos de onde cada lição entra. São ideias de aplicação, não decisões de design do jogo novo.

### 8.1 Máquinas toon feitas no Blender por script

- Um `build_<máquina>()` por máquina, helpers comuns (`part`, `g_smooth_mesh`, `g_curved_tube`, chapa recortada),
  `export_fbx` (4.3). Variável `ASSETS=` para gerar só o que mudou.
- Pivôs nomeados para o que se move (`Rotor`, `Piston`, `Arm`, `Door`) e empties de encaixe (`In_0`, `Out_0`,
  `Smoke_0`, `Spark_0`), lidos pelo código do jogo como as pontas de arma eram.
- `loose_parts` em todo build: cano encosta no flange, flange na carcaça; parafusos e rebites meio enterrados;
  nada flutuando.
- Silhueta primeiro (teste `silhouette`): cada máquina reconhecível em preto de cima e de 3/4.
- Chanfro de 1-2 cm com tom mais claro nas arestas; cilindros de 8-12 lados com sombreado liso + aresta viva a 48°;
  proporções "gordinhas" (chapas e canos 1,5-2x mais grossos que o real) para ler na câmera alta.
- Detalhe grosso: faixas de advertência e frisos como peças de 1-3 cm, não linhas finas. Desenho em linha sobre
  chapas lisas (setas, números de série estilizados, padrões) no espírito do "line-art" aprovado.
- Pintura cel por vértice (`tones`/`cel_paint`), **depois de posicionar**; materiais `_flat` para o que já vem
  pintado. Metal escurecido no toon (4.5).
- Peças pequenas brilhantes (LEDs, visores) pintadas em camadas de cor, sem emissão (emissão em peça pequena
  estoura em branco).
- Movimento com antecipação: pistão recua antes de bater, prensa sobe devagar e desce rápido; ciclos pelo relógio
  da animação da máquina, não pelo tempo real (pausa e velocidade do jogo continuam funcionando).
- Muitas máquinas iguais: junte as peças estáticas de cada máquina numa malha por material e use instancing; deixe
  soltas só as peças que se movem (lição dos 102 pedaços do goblin, 7.3).

### 8.2 Fumaça de chaminé com SmokeCluster

- Cada baforada = uma nuvem `puff` ou `dome` pequena (40-75 caroços) que nasce na boca da chaminé (empty
  `Smoke_0`), sobe (`rise` alto, ~1,2-1,6), alarga (`spread` 0,3-0,5) e solta os caroços de fora primeiro.
- `cool_at` negativo = já nasce fumaça (chaminé comum); positivo = nasce quente (fornalha, explosão) e esfria.
- Paleta por máquina (fumaça escura de carvão, vapor branco-azulado, fumaça colorida de química), sempre 3 tons,
  base mais escura, sem contorno.
- Custo: uma chaminé fumando o jogo todo é fluxo contínuo. Pool de 3-5 nuvens por chaminé reaproveitadas em
  ciclo; menos caroços e LOD de longe; com centenas de chaminés, avalie partículas emitindo malhas de caroço com o
  mesmo shader (6.11) e **meça** (7.2).
- Vapor de pouco volume (válvula de alívio, cano quente) pode ser só partícula: lembre que "pálido e redondo" no
  frio virou "sabão" no RPG; confira como lê.

### 8.3 Fios de água e energia em esteiras, canos e linhas de força

- **Linha de força / cabo energizado**: tubo pronto ao longo do cabo (a curva é conhecida, como o caminho do voo) e
  o shader corre um ou vários trechos (`head` avançando, `len` curto, `dash` para pulsos). Nenhuma malha nova por
  pulso.
- **Cano com fluido**: o tubo do fluxo dentro de um cano transparente ou nas junções expostas; trecho longo com
  `dash` para mostrar sentido e vazão (velocidade do `head` = vazão).
- **Esteira**: fios de "fluxo" sobre itens especiais, ou as hélices torcidas do rastro para teletransporte/entrega
  rápida.
- Respingos (`splash`) em vazamentos e saídas de cano; espirais (`spiral`) para um tanque enchendo ou um
  carregador de energia acumulando (a "carga que enche" do orbe).
- Paleta de 3 tons por tipo de fluido/energia; miolo claro só onde o tubo é grosso.

### 8.4 Desenhos e decalques no chão

- Área de efeito de uma máquina (raio de uma torre, alcance de um coletor) como **desenho no chão** no estilo do
  selo/telegrafia, não um círculo genérico.
- Chão aceso por um forno ou reator (mode 0), anel de choque de uma prensa pesada ou de uma explosão (mode 1),
  marcas de queimado/rachado após uma falha (mode 2, apagando devagar).
- Decalques que seguem relevo com o Decal Projector; quad aditivo com `GroundFit` (descartar pontos a mais de
  0,18 m do plano) quando o terreno for irregular.
- **Fluxo "preparar e confirmar"** **[veio de habilidades miradas do RPG]**: a tecla prepara e mostra a área/fantasma
  seguindo o cursor dentro do alcance, **clique esquerdo confirma**, **direito cancela**; recurso gasto só na
  confirmação. O usuário aprovou e pediu para reutilizar. Encaixa na colocação de construções.

### 8.5 Quadros de impacto em quebras de máquina

- Máquina que quebra ou explode: quadro escuro (silhueta da máquina no tom escuro + cena escurecida), 2 quadros
  claros, depois a nuvem de caroços quente que esfria, lascas de metal (malha toon facetada, gravidade), poeira
  rasteira que dura mais que a luz, marca no chão.
- Reserve para eventos raros e importantes; impacto forte demais em toda máquina vira ruído (leitura minha, não
  testado).
- Erosão de borda para dentro para peças que somem (máquina desmontada, item consumido), em vez de fade.

### 8.6 Itens e recursos na esteira

- Itens são muitos e pequenos: malha toon de poucos triângulos, contorno só se forem maiores que ~7 cm na tela de
  jogo (ou contorno desligado de longe), instancing.
- Leitura de longe vem de **valor e silhueta**: cada recurso com valor diferente dos vizinhos (≥15%), não só matiz.
- Ícones de itens gerados pelo método da seção 2.8 (prompt de estilo + "Same style... Subject:").

### 8.7 Cenário

- Terreno em faixas de cor chapadas (3 degraus), transições secas; névoa leve azulada; SSAO desligado.
- Cenário com toon, sem contorno (decisão que funcionou no RPG); contorno nas máquinas e personagens.
- Vegetação em instancing com cor por instância.

---

## 9. Checklists

### 9.1 Antes de começar uma tarefa visual
- [ ] `git fetch`; worktree própria se a tarefa for longa ou houver outra sessão.
- [ ] Referência em resolução cheia (arquivo original, não o anexo reduzido do chat).
- [ ] Folha de direção aprovada para conjunto novo.
- [ ] Laboratório da peça/efeito existe (câmera do jogo, de lado, de perto, gravação por linha de comando).

### 9.2 Modelo no Blender
- [ ] Medidas da referência no cabeçalho do script (px → m).
- [ ] Malha lisa por anéis onde é tecido/metal moldado; facetas só em rocha/cristal.
- [ ] Build sem `LOOSE` inesperado; membros nascendo dentro de massas de junta, pivô por dentro.
- [ ] Pintura cel depois de posicionar; sem emissão em peça pequena; AO por vértice.
- [ ] Detalhes grossos o bastante para a câmera do jogo (faixas ≥ 1 cm).
- [ ] Folha de vistas (`small` para forma, cheia para cor) + silhueta + `TRIS` dentro do orçamento.
- [ ] Autorevisão em 6 vistas e nas poses que movem; zoom nas junções; versão salva.

### 9.3 Exportação e Unity
- [ ] Asset de teste conferido uma vez: 1 m = 1 unidade, frente -Y → +Z, rotação 0, escala 1.
- [ ] FBX com Apply Transform/escala FBX All, empties e armature certos, NLA → clips.
- [ ] `AssetPostprocessor` aplica toon por sufixo (`_flat`), grava normais suavizadas para o contorno.
- [ ] Cor por vértice convertida de sRGB onde precisa; metal escurecido.
- [ ] Captura no jogo (luz fixa) lado a lado com a referência.

### 9.4 Efeito visual
- [ ] Arte conceitual em 3 momentos (prompt em 10 blocos, um bloco completo por imagem).
- [ ] Em pé/voando = malha 3D; chão = pintura.
- [ ] 3 tons + traço; erosão de borda para dentro; boil a 12 fps.
- [ ] Direção e tempos medidos na animação real.
- [ ] Gravado de frente, de lado (rente ao chão), na câmera do jogo e de perto; GIF também em câmera lenta se for
      rápido.
- [ ] Overlay da arte a 50% no quadro-chave + tabela de cobertura de tons; um conserto por rodada.
- [ ] Nenhuma malha montada durante o efeito; `prewarm` na carga; materiais compartilhados; pool.
- [ ] Bancada por fase (base, cada fase): CPU, GPU, draw calls, triângulos, objetos; média e pior quadro.

### 9.5 Antes do PR
- [ ] Só os testes dirigidos aos arquivos mudados (nada se forem só arte/docs).
- [ ] Relatório: o que foi medido (com número) e o que é suspeita; o que não foi verificado.
- [ ] Não mexer em versão manualmente se o CI numera; merge só depois dos checks; apagar a branch depois.

---

## 10. Mapa de arquivos de referência neste repositório

| Assunto | Arquivo |
|---|---|
| Estilo toon, números, custo do contorno | `docs/ESTILO_TOON.md` |
| Luz em dois tons (shader) | `assets/shaders/toon_light.gdshaderinc` |
| Contorno por casca | `assets/shaders/toon_outline.gdshader` |
| Estudo de personagem anime por código, método de trabalho | `docs/ESTUDO_PERSONAGEM_ANIME.md` |
| Bíblia low-poly e prompt de pedido de modelo | `docs/PROMPT_LOWPOLY.md` |
| Guia de estilo dos personagens | `tools/blender/STYLE.md` |
| Pipeline Blender (comandos, convenções) | `.claude/skills/references/godot-3d-pipeline.md`, `.claude/skills/modelar/SKILL.md` |
| Helpers base e export | `tools/blender/build_assets.py` |
| `tones`, `cel`, `loose_parts` | `tools/blender/armory.py` |
| `g_smooth_mesh`, `g_curved_tube`, `g_smooth`, `bake_ao`, `cel_paint`, `g_loose_world`, `g_plate` | `tools/blender/gear.py` |
| Folha de vistas | `tools/blender/preview_single.py` |
| Imagem para 3D | `docs/EQUIPAMENTO_POR_IA.md`, `tools/ia3d/LEIAME.md`, `.claude/skills/equipamento-ia/SKILL.md` |
| Prompts de ícones | `docs/ICONES_PROMPTS.md` |
| Relatório de desempenho da horda | `docs/desempenho/horda-2026-11-14.md`, `.claude/skills/perf-profile/SKILL.md` |
| Quando rodar testes | `.claude/skills/smoke-check/SKILL.md` |
| Kit de efeitos "desenhados" (golpes, baforadas, cristais, selos) | `scripts/vfx/fx_toon.gd`, `shaders/fx_*.gdshader` |
| Efeitos facetados/lisos com traço | `scripts/vfx/worm/`, `shaders/worm/` |
| Assentar desenho no chão | `scripts/vfx/ground_fit.gd` |
| Texturas pintadas reaproveitáveis | `assets/vfx/sword_vortex/`, `assets/vfx/slash_layers/`, `assets/vfx/worm/` |
| Orbe Astral (toon, erosão, boil, impacto, chão) | `scripts/vfx/astral_orb/astral_orb_fx.gd`, `shaders/astral_orb/*.gdshader` |
| Fumaça em caroços | `scripts/vfx/astral_orb/smoke_cluster.gd`, `shaders/astral_orb/smoke_cluster.gdshader` |
| Fios de água/energia | `scripts/vfx/astral_orb/water_ribbon.gd`, `shaders/astral_orb/water_ribbon.gdshader` |
| Laboratório e bancada | `tools/astral_lab.gd` |
| Overlay de revisão | `tools/vfx_review/overlay.py`, `LEIAME.md` |
