import 'dart:convert';

import '../core/words/words.dart';
import '../map/looks/look.dart';
import '../world/drawing.dart';

/// One place on the page.
class WebPlace {
  const WebPlace(this.name, this.note, this.x, this.y);
  final String name, note;

  /// From 0 to 1 over the width.
  final double x, y;
}

/// A map with places as one file: no key, no counter, and nothing is loaded from anywhere.
String webFile({
  required String title,
  required String map,
  required double high,
  required Look look,
  required List<WebPlace> places,
}) {
  const wide = 2000.0;
  String esc(String s) => const HtmlEscape().convert(s);
  // Nothing in the data may end the script.
  final data = jsonEncode([
    for (final p in places)
      {'n': p.name, 'd': p.note, 'x': (p.x * wide).roundToDouble(), 'y': (p.y * wide).roundToDouble()},
  ]).replaceAll('<', r'\u003c');
  final h = (high * wide).round();
  return '''<!doctype html>
<html lang="${Words.language}"${Words.rightToLeft ? ' dir="rtl"' : ''}>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<title>${esc(title)}</title>
<style>
html,body{margin:0;height:100%;background:${look.land};color:${look.text};font:16px/1.4 system-ui,sans-serif}
#m{position:fixed;inset:0;overflow:hidden;touch-action:none;cursor:grab}
#m>svg{position:absolute;left:0;top:0;transform-origin:0 0;will-change:transform}
.p{position:absolute;transform:translate(-50%,-50%);width:18px;height:18px;border-radius:50%;background:${look.text};border:3px solid ${look.halo};padding:0;cursor:pointer;box-sizing:content-box}
.p span{position:absolute;left:26px;top:-2px;white-space:nowrap;font-weight:600;color:${look.text};text-shadow:0 0 3px ${look.halo},0 0 3px ${look.halo},0 0 3px ${look.halo}}
h1{position:fixed;left:16px;top:12px;margin:0;font-size:20px;text-shadow:0 0 4px ${look.halo},0 0 4px ${look.halo}}
#i{position:fixed;left:16px;right:16px;bottom:34px;max-width:420px;background:${look.halo};border-radius:16px;padding:14px 16px;box-shadow:0 4px 20px #0003}
#i b{display:block}#i[hidden]{display:none}
#z{position:fixed;right:12px;bottom:34px;display:grid;gap:6px}
#z button{width:44px;height:44px;border:0;border-radius:12px;background:${look.halo};color:${look.text};font-size:22px;cursor:pointer}
small{position:fixed;right:8px;bottom:6px;font-size:11px;opacity:.75}
small a{color:inherit}
</style>
</head>
<body>
<div id="m"><svg xmlns="http://www.w3.org/2000/svg" width="$wide" height="$h" viewBox="0 0 $wide $h">$map</svg></div>
<h1>${esc(title)}</h1>
<div id="i" hidden></div>
<div id="z"><button aria-label="+">+</button><button aria-label="-">&minus;</button></div>
<small><a href="https://www.openstreetmap.org/copyright">© OpenStreetMap</a></small>
<script>
(()=>{
const P=$data,W=$wide,H=$h,m=document.getElementById('m'),s=m.firstElementChild,i=document.getElementById('i');
let k=1,x=0,y=0,least=1;const f=new Map();
const dots=P.map(p=>{const b=document.createElement('button');b.className='p';b.setAttribute('aria-label',p.n);
const t=document.createElement('span');t.textContent=p.n;b.append(t);
b.onclick=()=>{i.replaceChildren();const n=document.createElement('b');n.textContent=p.n;i.append(n,p.d||'');i.hidden=false;to(p.x,p.y,Math.max(k,least*2.5))};
m.append(b);return b});
function draw(){const w=m.clientWidth,h=m.clientHeight;k=Math.min(Math.max(k,least),least*24);
x=Math.min(0,Math.max(w-W*k,x));y=Math.min(0,Math.max(h-H*k,y));
if(W*k<w)x=(w-W*k)/2;if(H*k<h)y=(h-H*k)/2;
s.style.transform='translate('+x+'px,'+y+'px) scale('+k+')';
P.forEach((p,n)=>{dots[n].style.left=p.x*k+x+'px';dots[n].style.top=p.y*k+y+'px'})}
function to(a,b,z){k=z;x=m.clientWidth/2-a*k;y=m.clientHeight/2-b*k;draw()}
function zoom(z,a,b){const o=k;k=Math.min(Math.max(k*z,least),least*24);x=a-(a-x)*k/o;y=b-(b-y)*k/o;draw()}
function start(){least=Math.max(m.clientWidth/W,m.clientHeight/H);
if(!P.length)return to(W/2,H/2,least);
const l=P.map(p=>p.x),t=P.map(p=>p.y),a=Math.min(...l),b=Math.max(...l),c=Math.min(...t),d=Math.max(...t);
to((a+b)/2,(c+d)/2,Math.max(least,Math.min(least*6,m.clientWidth/(b-a+200),m.clientHeight/(d-c+200))))}
m.onpointerdown=e=>{if(e.target.closest('.p'))return;m.setPointerCapture(e.pointerId);f.set(e.pointerId,[e.clientX,e.clientY]);i.hidden=true};
m.onpointermove=e=>{const o=f.get(e.pointerId);if(!o)return;const n=[e.clientX,e.clientY];
if(f.size===1){x+=n[0]-o[0];y+=n[1]-o[1];draw()}
else{const q=[...f].find(v=>v[0]!==e.pointerId)[1],g=Math.hypot(o[0]-q[0],o[1]-q[1]),j=Math.hypot(n[0]-q[0],n[1]-q[1]);if(g>0)zoom(j/g,(n[0]+q[0])/2,(n[1]+q[1])/2)}
f.set(e.pointerId,n)};
m.onpointerup=m.onpointercancel=e=>f.delete(e.pointerId);
m.addEventListener('wheel',e=>{e.preventDefault();zoom(Math.exp(-e.deltaY*.0015),e.clientX,e.clientY)},{passive:false});
const [a,b]=document.querySelectorAll('#z button');a.onclick=()=>zoom(1.6,m.clientWidth/2,m.clientHeight/2);b.onclick=()=>zoom(1/1.6,m.clientWidth/2,m.clientHeight/2);
addEventListener('resize',start);start();
})();
</script>
</body>
</html>
''';
}

/// The map of the page: a drawing with 2000 units for the width.
Future<String> webMap(Drawing d, Look look) => svgMap(d, look, 2000);
