# Overlay de revisão de VFX

A arte conceitual fica parada por cima da gravação do efeito, no mesmo quadro, para apontar o erro exato
("falta azul-escuro no meio do orbe") em vez de pedir "um orbe melhor". Método tirado do vídeo da YorusDevs
sobre efeitos estilizados; a ferramenta foi escrita aqui (`overlay.py`, só numpy e Pillow).

## Rodada

1. Grave o efeito do mesmo ângulo da arte (o laboratório tem uma câmera para isso):

   ```
   godot --path . --fixed-fps 60 --resolution 1280x720 res://tools/astral_lab.tscn -- --view=concept --seq=<pasta>
   ```

2. Ache o quadro que corresponde ao momento da arte e marque o mesmo ponto e o mesmo comprimento nas duas
   imagens (o centro e a largura do orbe, por exemplo). Se não souber os números, rode sem âncoras, abra o
   visualizador, use **Realinhar** (2 cliques na arte e 2 no quadro) e copie as âncoras que ele mostra.

3. Gere o visualizador e as medidas:

   ```
   python -I tools/vfx_review/overlay.py --concept conceito_carga.png --frames <pasta> --key 56 \
       --art-anchor X Y L --film-anchor X Y L --out revisao.html --report revisao.json
   ```

4. No visualizador: **mistura** com a arte a 50% e o efeito tocando embaixo; **diferenças** mostra, em cor
   cheia, o tom que a arte pede onde o jogo tem outro; **só efeito** confere se as formas de dentro se mexem
   com a câmera parada. Conserte uma coisa por vez, grave de novo da mesma câmera e compare no mesmo quadro.
   Confira também um quadro antes e um depois do quadro-chave: a correção de um quadro pode sumir no seguinte.

A tabela de cobertura conta só os pixels de efeito (cor saturada ou quase branco); o cenário cinza fica de fora,
na arte e no quadro, pela mesma regra.
