"""Overlay de revisão de VFX: arte conceitual parada sobre a gravação do efeito.

Método: registra a arte na gravação com UMA translação e UMA escala (um ponto e um comprimento em cada imagem,
sem girar nem esticar), mantém a arte parada enquanto o efeito toca embaixo, e mede onde as formas e as cores
diferem. Feito para os quadros que os laboratórios gravam com `--seq=<pasta>` (PNG 000.png, 001.png...).

Uso:
  python -I tools/vfx_review/overlay.py --concept arte.png --frames <pasta> --key 98 \
      --art-anchor 812 540 300 --film-anchor 905 410 180 --out revisao.html

  --art-anchor X Y L   ponto na arte (px, a partir do canto de cima à esquerda) e um comprimento L nela
  --film-anchor X Y L  o mesmo ponto e o mesmo comprimento no quadro gravado
                       (ex.: o centro do orbe e o diâmetro dele). Sem âncoras, a arte é esticada no quadro todo.
  --key N              quadro que corresponde ao momento da arte (o visualizador abre nele)
  --start/--count      trecho dos quadros a incluir (padrão: todos)
  --palette            tons a medir, hex separados por vírgula, na ordem claro→escuro
                       (padrão: branco, azul saturado, azul-escuro do Orbe Astral)
  --names              nomes dos tons, separados por vírgula
  --region X Y W H     região do quadro (px do quadro) onde medir; padrão: onde a arte registrada cobre
  --width W            largura das prévias no HTML (padrão 900)
  --report arq.json    também grava as medidas em JSON

O visualizador abre pausado no quadro-chave. Modos: lado a lado, mistura (arte a 50% por cima, parada),
cortina (arraste para comparar a borda), só efeito (o que mudou desde o 1º quadro) e diferenças (pixels cujo tom
da paleta não bate com o da arte). Também dá para realinhar clicando dois pontos na arte e os mesmos no quadro
(botão "Realinhar"); ele mostra as âncoras novas para repetir na linha de comando.
A tabela de cobertura diz quanto da área do efeito é de cada tom, na arte e no quadro — é o número que se usa
para dizer "falta azul-escuro na borda" em vez de "melhora o orbe".
"""
import argparse
import base64
import io
import json
import os
import sys

import numpy as np
from PIL import Image

DEFAULT_PALETTE = "#f2fbff,#2e9eff,#0a1a6b"
DEFAULT_NAMES = "branco,azul,azul-escuro"


def parse():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--concept", required=True)
    ap.add_argument("--frames", required=True)
    ap.add_argument("--key", type=int, default=0)
    ap.add_argument("--start", type=int, default=0)
    ap.add_argument("--count", type=int, default=0)
    ap.add_argument("--art-anchor", type=float, nargs=3)
    ap.add_argument("--film-anchor", type=float, nargs=3)
    ap.add_argument("--palette", default=DEFAULT_PALETTE)
    ap.add_argument("--names", default=DEFAULT_NAMES)
    ap.add_argument("--region", type=int, nargs=4)
    ap.add_argument("--width", type=int, default=900)
    ap.add_argument("--out", required=True)
    ap.add_argument("--report")
    return ap.parse_args()


def hex_rgb(h):
    h = h.strip().lstrip("#")
    return [int(h[i:i + 2], 16) for i in (0, 2, 4)]


def to_hsv(rgb):
    """rgb uint8 HxWx3 -> s, v em 0..1"""
    f = rgb.astype(np.float32) / 255.0
    mx = f.max(axis=2)
    mn = f.min(axis=2)
    s = np.where(mx > 1e-5, (mx - mn) / np.maximum(mx, 1e-5), 0.0)
    return s, mx


def effect_mask(rgb):
    """Pixels que são efeito, não cenário cinza: cor saturada ou quase branco. Mesma regra na arte e no quadro."""
    s, v = to_hsv(rgb)
    return ((s > 0.32) & (v > 0.18)) | (v > 0.9)


def classify(rgb, pal):
    """Índice do tom da paleta mais próximo de cada pixel (distância em RGB com peso perceptual)."""
    f = rgb.astype(np.float32)
    w = np.array([0.3, 0.59, 0.11], np.float32) ** 0.5
    d = [(((f - np.array(p, np.float32)) * w) ** 2).sum(axis=2) for p in pal]
    return np.argmin(np.stack(d, axis=0), axis=0)


def coverage(rgb, mask, pal):
    cls = classify(rgb, pal)
    n = int(mask.sum())
    if n == 0:
        return [0.0] * len(pal), 0
    return [round(100.0 * float(((cls == i) & mask).sum()) / n, 1) for i in range(len(pal))], n


def register(concept, film_size, art_anchor, film_anchor):
    """Arte -> espaço do quadro: uma escala e uma translação. Devolve RGBA do tamanho do quadro e a transformação."""
    fw, fh = film_size
    if art_anchor and film_anchor:
        s = film_anchor[2] / art_anchor[2]
        tx = film_anchor[0] - art_anchor[0] * s
        ty = film_anchor[1] - art_anchor[1] * s
    else:
        s = min(fw / concept.width, fh / concept.height)
        tx = (fw - concept.width * s) / 2
        ty = (fh - concept.height * s) / 2
    big = concept.convert("RGBA").resize((max(1, round(concept.width * s)), max(1, round(concept.height * s))),
                                         Image.LANCZOS)
    canvas = Image.new("RGBA", (fw, fh), (0, 0, 0, 0))
    canvas.paste(big, (round(tx), round(ty)), big)   # aceita deslocamento negativo (arte maior que o quadro)
    return canvas, {"s": s, "tx": tx, "ty": ty}


def b64(img, fmt="JPEG", q=82):
    buf = io.BytesIO()
    if fmt == "JPEG":
        img.convert("RGB").save(buf, "JPEG", quality=q)
    else:
        img.save(buf, fmt)
    return base64.b64encode(buf.getvalue()).decode("ascii")


def main():
    a = parse()
    names = sorted(f for f in os.listdir(a.frames) if f.lower().endswith(".png"))
    if not names:
        sys.exit("nenhum PNG em " + a.frames)
    names = names[a.start:a.start + a.count] if a.count else names[a.start:]
    first = Image.open(os.path.join(a.frames, names[0])).convert("RGB")
    fw, fh = first.size
    concept = Image.open(a.concept)
    reg, tf = register(concept, (fw, fh), a.art_anchor, a.film_anchor)
    reg_rgb = np.asarray(reg.convert("RGB"))
    reg_a = np.asarray(reg)[:, :, 3] > 0
    pal = [hex_rgb(h) for h in a.palette.split(",")]
    tone_names = [n.strip() for n in a.names.split(",")]
    tone_names += ["tom %d" % i for i in range(len(tone_names), len(pal))]

    if a.region:
        x, y, w, h = a.region
        region = np.zeros((fh, fw), bool)
        region[max(0, y):y + h, max(0, x):x + w] = True
    else:
        region = reg_a
    art_mask = effect_mask(reg_rgb) & region
    art_cov, art_n = coverage(reg_rgb, art_mask, pal)

    scale = a.width / fw
    pw, ph = a.width, round(fh * scale)
    plate = np.asarray(first).astype(np.int16)
    key_local = min(max(a.key - a.start, 0), len(names) - 1)
    series = []
    frames_b64 = []
    effect_b64 = []
    diff_b64 = []
    art_cls = classify(reg_rgb, pal)
    pal_np = np.array(pal, np.uint8)
    for i, n in enumerate(names):
        im = Image.open(os.path.join(a.frames, n)).convert("RGB")
        rgb = np.asarray(im)
        m = effect_mask(rgb) & region
        cov, cnt = coverage(rgb, m, pal)
        both = m | art_mask
        overlap = float((m & art_mask).sum()) / max(1, int(both.sum()))
        # pixels que mudaram desde o 1º quadro (o efeito sozinho)
        changed = (np.abs(rgb.astype(np.int16) - plate).max(axis=2) > 10)
        series.append({"frame": a.start + i, "cover": cov, "pixels": cnt, "overlap": round(100 * overlap, 1),
                       "changed": round(100.0 * float(changed.mean()), 2)})
        frames_b64.append(b64(im.resize((pw, ph), Image.BILINEAR)))
        eff = np.where(changed[:, :, None], rgb, 0).astype(np.uint8)
        effect_b64.append(b64(Image.fromarray(eff).resize((pw, ph), Image.BILINEAR)))
        # diferenças: onde os dois têm efeito e o tom não bate -> o tom que a ARTE pede, em cheio; onde só um tem
        # efeito -> magenta (sobra no jogo) ou amarelo (falta no jogo); onde bate -> cinza apagado
        cls = classify(rgb, pal)
        out = (rgb * 0.25).astype(np.uint8)
        mism = m & art_mask & (cls != art_cls)
        out[mism] = pal_np[art_cls[mism]]
        out[m & ~art_mask] = (255, 0, 200)
        out[art_mask & ~m] = (255, 220, 0)
        diff_b64.append(b64(Image.fromarray(out).resize((pw, ph), Image.NEAREST)))

    data = {
        "w": pw, "h": ph, "filmW": fw, "filmH": fh, "key": key_local, "start": a.start,
        "frames": frames_b64, "effect": effect_b64, "diff": diff_b64,
        "concept": b64(concept.convert("RGBA"), "PNG"), "conceptW": concept.width, "conceptH": concept.height,
        "tf": tf, "names": tone_names, "palette": ["#%02x%02x%02x" % tuple(p) for p in pal],
        "art": art_cov, "series": series,
        "anchors": {"art": a.art_anchor, "film": a.film_anchor},
    }
    report = {"concept": a.concept, "frames": a.frames, "key": a.key, "registration": tf, "tones": tone_names,
              "art_cover": art_cov, "art_pixels": art_n, "key_frame": series[key_local], "series": series}
    if a.report:
        with open(a.report, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=1)
    html = TEMPLATE.replace("/*DATA*/", "const D = " + json.dumps(data) + ";")
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(html)
    k = series[key_local]
    print("quadro-chave %d  sobreposição %.1f%%" % (k["frame"], k["overlap"]))
    for i, t in enumerate(tone_names):
        print("  %-12s arte %5.1f%%   jogo %5.1f%%" % (t, art_cov[i], k["cover"][i]))
    print("visualizador:", os.path.abspath(a.out))


TEMPLATE = r"""<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8"><title>Overlay de revisão de VFX</title>
<style>
:root{--bg:#16181d;--panel:#20232a;--ink:#e8eaf0;--mute:#9aa0ad;--acc:#5fb4ff}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.45 system-ui,Segoe UI,sans-serif}
header{padding:10px 16px;display:flex;gap:14px;align-items:center;flex-wrap:wrap;background:var(--panel)}
h1{font-size:15px;margin:0 12px 0 0;font-weight:600}
button,select{background:#2c3039;color:var(--ink);border:1px solid #3a3f4b;border-radius:6px;padding:5px 10px;font:inherit;cursor:pointer}
button.on{background:var(--acc);color:#071525;border-color:var(--acc)}
input[type=range]{accent-color:var(--acc)}
main{display:flex;gap:16px;padding:14px 16px;flex-wrap:wrap;align-items:flex-start}
.stage{position:relative;line-height:0}.stage canvas{border-radius:6px;background:#000}
.side{display:flex;gap:8px}
aside{min-width:300px;flex:1;max-width:460px}
table{border-collapse:collapse;width:100%;margin:6px 0 14px}td,th{padding:4px 6px;border-bottom:1px solid #2e323b;text-align:right}
th:first-child,td:first-child{text-align:left}.sw{display:inline-block;width:12px;height:12px;border-radius:3px;margin-right:6px;vertical-align:-1px;border:1px solid #0006}
.hint{color:var(--mute);font-size:12.5px}.bad{color:#ff8a8a}.ok{color:#8be59b}
#chart{width:100%;height:150px;background:#1b1e24;border-radius:6px}
.legend span{margin-right:12px}
code{background:#2a2e37;padding:1px 5px;border-radius:4px}
</style></head><body>
<header>
 <h1>Overlay de revisão</h1>
 <span id="modes"></span>
 <button id="play">▶ tocar</button><button id="prev">◀</button><button id="next">▶</button>
 <button id="tokey">quadro-chave</button>
 <label>vel. <select id="speed"><option value="1">1×</option><option value="0.5">0,5×</option><option value="0.25">0,25×</option></select></label>
 <label>quadro <input id="scrub" type="range" min="0" value="0"> <b id="fno"></b></label>
 <label id="opl">arte <input id="op" type="range" min="0" max="100" value="50"> <b id="opv">50%</b></label>
 <button id="realign">Realinhar</button>
</header>
<main>
 <div class="stage" id="stage"></div>
 <aside>
  <div id="cov"></div>
  <canvas id="chart"></canvas>
  <p class="legend hint" id="lg"></p>
  <p class="hint" id="modehint"></p>
  <p class="hint" id="aligninfo"></p>
 </aside>
</main>
<script>
/*DATA*/
const MODES=[["lado","lado a lado"],["mistura","mistura"],["cortina","cortina"],["efeito","só efeito"],["dif","diferenças"]];
const HINT={lado:"A arte (registrada no mesmo enquadramento) à esquerda e o quadro à direita.",
 mistura:"A arte fica parada por cima, com a opacidade do controle (50% = o método do vídeo), e o efeito toca embaixo.",
 cortina:"Arraste no quadro: à esquerda da linha a arte, à direita o jogo. Bom para conferir borda e silhueta.",
 efeito:"Só o que mudou desde o 1º quadro (o cenário some). Com a câmera parada, mostra se as formas de dentro se mexem.",
 dif:"Cinza apagado = tom bate com a arte. Em cor cheia = o tom que a ARTE pede ali e o jogo não tem. Magenta = efeito no jogo onde a arte não tem; amarelo = a arte tem e o jogo não."};
let mode="mistura",cur=D.key,playing=false,wipe=0.5,tf={...D.tf},align=null;
const W=D.w,H=D.h,S=W/D.filmW;
const load=s=>{const i=new Image();i.src=s;return i};
const fr=D.frames.map(b=>load("data:image/jpeg;base64,"+b)),ef=D.effect.map(b=>load("data:image/jpeg;base64,"+b)),
 df=D.diff.map(b=>load("data:image/jpeg;base64,"+b)),art=load("data:image/png;base64,"+D.concept);
const stage=document.getElementById("stage");
function mk(){const c=document.createElement("canvas");c.width=W;c.height=H;return c}
const cA=mk(),cB=mk();
function layout(){stage.innerHTML="";if(mode==="lado"){const d=document.createElement("div");d.className="side";d.append(cA,cB);stage.append(d)}else stage.append(cB)}
function drawArt(ctx){ctx.drawImage(art,tf.tx*S,tf.ty*S,D.conceptW*tf.s*S,D.conceptH*tf.s*S)}
function draw(){
 const x=cB.getContext("2d");x.globalAlpha=1;x.clearRect(0,0,W,H);
 if(mode==="lado"){const a=cA.getContext("2d");a.fillStyle="#000";a.fillRect(0,0,W,H);drawArt(a);x.drawImage(fr[cur],0,0)}
 else if(mode==="mistura"){x.drawImage(fr[cur],0,0);x.globalAlpha=+op.value/100;drawArt(x);x.globalAlpha=1}
 else if(mode==="cortina"){x.drawImage(fr[cur],0,0);x.save();x.beginPath();x.rect(0,0,W*wipe,H);x.clip();x.fillStyle="#000";x.fillRect(0,0,W,H);drawArt(x);x.restore();
  x.fillStyle="#fff";x.fillRect(W*wipe-1,0,2,H)}
 else if(mode==="efeito"){x.drawImage(ef[cur],0,0)}
 else {x.drawImage(df[cur],0,0)}
 if(align){x.fillStyle="#ff0";for(const p of align.pts){x.beginPath();x.arc(p[0],p[1],5,0,7);x.fill()}}
 scrub.value=cur;fno.textContent=(D.start+cur)+(cur===D.key?" (chave)":"");cov();chartCursor();
}
function cov(){const s=D.series[cur];let h="<table><tr><th>tom</th><th>arte</th><th>quadro "+(D.start+cur)+"</th><th>dif.</th></tr>";
 D.names.forEach((n,i)=>{const d=s.cover[i]-D.art[i];h+=`<tr><td><span class=sw style="background:${D.palette[i]}"></span>${n}</td><td>${D.art[i].toFixed(1)}%</td><td>${s.cover[i].toFixed(1)}%</td><td class="${Math.abs(d)>8?'bad':'ok'}">${d>0?'+':''}${d.toFixed(1)}</td></tr>`});
 h+=`<tr><td>sobreposição da forma</td><td colspan=3>${s.overlap.toFixed(1)}%</td></tr><tr><td>área que mudou</td><td colspan=3>${s.changed.toFixed(2)}% do quadro</td></tr></table>`;
 document.getElementById("cov").innerHTML=h}
const ch=document.getElementById("chart");
function chartCursor(){const c=ch.getContext("2d");const w=ch.width=ch.clientWidth,h=ch.height=150;c.clearRect(0,0,w,h);
 const n=D.series.length;D.names.forEach((nm,i)=>{c.strokeStyle=D.palette[i];c.lineWidth=2;c.beginPath();
  D.series.forEach((s,k)=>{const X=k/(n-1)*w,Y=h-8-s.cover[i]/100*(h-16);k?c.lineTo(X,Y):c.moveTo(X,Y)});c.stroke();
  c.setLineDash([4,4]);c.beginPath();const Y=h-8-D.art[i]/100*(h-16);c.moveTo(0,Y);c.lineTo(w,Y);c.stroke();c.setLineDash([])});
 c.fillStyle="#fff8";c.fillRect(cur/(n-1)*w-1,0,2,h);c.fillStyle="#ffd54a";c.fillRect(D.key/(n-1)*w-1,0,2,6)}
document.getElementById("lg").innerHTML="Linhas cheias: cobertura de cada tom no jogo, quadro a quadro. Tracejadas: a arte. Barrinha amarela: quadro-chave.";
const modes=document.getElementById("modes");
MODES.forEach(([k,l])=>{const b=document.createElement("button");b.textContent=l;b.onclick=()=>{mode=k;[...modes.children].forEach(c=>c.classList.toggle("on",c===b));layout();modehint.textContent=HINT[k];draw()};if(k===mode)b.classList.add("on");modes.append(b)});
scrub.max=D.frames.length-1;scrub.oninput=()=>{cur=+scrub.value;draw()};
op.oninput=()=>{opv.textContent=op.value+"%";draw()};
prev.onclick=()=>{cur=Math.max(0,cur-1);draw()};next.onclick=()=>{cur=Math.min(D.frames.length-1,cur+1);draw()};
tokey.onclick=()=>{cur=D.key;draw()};
let last=0,acc=0;function tick(t){if(playing){acc+=(t-last)/1000*60*(+speed.value);while(acc>=1){acc--;cur=(cur+1)%D.frames.length}draw()}last=t;requestAnimationFrame(tick)}
play.onclick=()=>{playing=!playing;play.textContent=playing?"❚❚ pausar":"▶ tocar"};requestAnimationFrame(t=>{last=t;tick(t)});
cB.addEventListener("pointermove",e=>{if(mode==="cortina"&&e.buttons){wipe=e.offsetX/W;draw()}});
cB.addEventListener("pointerdown",e=>{if(mode==="cortina"){wipe=e.offsetX/W;draw()}});
// Realinhar: 2 pontos na arte (mostrada sozinha) e os mesmos 2 no quadro -> escala uniforme + translação
realign.onclick=()=>{align={step:0,pts:[],art:[],film:[]};mode="lado";layout();aligninfo.innerHTML="Clique o <b>ponto 1</b> na arte (esquerda).";draw()};
function artPt(e){return[(e.offsetX/S-tf.tx)/tf.s,(e.offsetY/S-tf.ty)/tf.s]}
cA.addEventListener("click",e=>{if(!align||align.step>1)return;align.art.push(artPt(e));align.step++;
 aligninfo.innerHTML=align.step<2?"Clique o <b>ponto 2</b> na arte.":"Agora o <b>ponto 1</b> no quadro (direita)."});
cB.addEventListener("click",e=>{if(!align||align.step<2||mode!=="lado")return;align.film.push([e.offsetX/S,e.offsetY/S]);align.step++;
 if(align.step===3){aligninfo.innerHTML="Clique o <b>ponto 2</b> no quadro.";return}
 const [a1,a2]=align.art,[f1,f2]=align.film,la=Math.hypot(a2[0]-a1[0],a2[1]-a1[1]),lf=Math.hypot(f2[0]-f1[0],f2[1]-f1[1]);
 tf={s:lf/la,tx:f1[0]-a1[0]*lf/la,ty:f1[1]-a1[1]*lf/la};
 aligninfo.innerHTML=`Alinhado. Para medir a cobertura com este alinhamento, rode de novo com:<br><code>--art-anchor ${a1[0].toFixed(0)} ${a1[1].toFixed(0)} ${la.toFixed(1)} --film-anchor ${f1[0].toFixed(0)} ${f1[1].toFixed(0)} ${lf.toFixed(1)}</code>`;
 align=null;draw()});
layout();modehint.textContent=HINT[mode];art.onload=draw;fr[cur].onload=draw;
</script></body></html>"""

if __name__ == "__main__":
    main()
