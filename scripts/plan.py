from pathlib import Path
from html import escape
import re
root=Path(__file__).resolve().parent.parent
p=root/'docs/MK870-plan.md'
linkpat=re.compile(r'\[([^\]]+)\]\(([^)]+)\)')
def fmt(t):
 t=escape(t)
 t=t.replace('](MK870-device.md)','](Keyboard-Show.html#evidence)').replace('](使用说明.md)','](Keyboard-Show.html)').replace('](../outputs/MK870.html)','](MK870.html)')
 t=linkpat.sub(r'<a href="\2" target="_blank" rel="noopener">\1</a>',t)
 t=re.sub(r'\*\*(.+?)\*\*',r'<strong>\1</strong>',t)
 t=re.sub(r'(#(?:FFFFFF|66D9FF))',r'<i class="dot" style="background:\1"></i><code>\1</code>',t)
 return t
def table(lines):
 rows=[r.strip('|').split('|') for r in lines]
 out='<div class="tablebox" tabindex="0"><table>'
 for j,row in enumerate(rows):
  if j==1: continue
  tag='th' if j==0 else 'td'
  out+='<tr>'
  assert len(row)==len(rows[0])
  for c in row:
   s=fmt(c.strip());color={'熄灭':'#1A2331','闪烁':'#FFFFFF','冰蓝':'#66D9FF'}.get(s)
   if color:s='<i class="dot" style="background:'+color+'"></i>'+s
   out+=f'<{tag}>'+s+f'</{tag}>'
  out+='</tr>'
 return out+'</table></div>'
(root/'outputs/验收记录.md').write_text((root/'docs/验收记录.md').read_text().replace('](MK870-device.md)','](Keyboard-Show.html#evidence)'))
blocks=p.read_text().strip().split('\n\n')
html='';nav='';count=0
for block in blocks:
 if block.startswith('# '):title=block[2:];html+=f'<h1>{title}</h1>'
 elif block.startswith('## '):
  idx,name=f'{len(re.findall("<h2 ",html))+1:02}',block[3:]
  html+=f'<h2 id="s{idx}"><span>{idx}</span>{name}</h2>'
  nav+=f'<a href="#s{idx}"><span>{idx}</span>{name}</a>'
 elif block.startswith('### '):html+='<h3>'+fmt(block[4:])+'</h3>'
 elif block.startswith('|'):html+=table(block.splitlines())
 elif block.startswith('- [ ]'):
  html+='<div class="checks" id="check"><div class="bar"><strong id="summary">验收记录</strong><button id="export" type="button">导出记录</button></div><p class="tip" id="tip">仅在有通过证据时勾选，记录保存在当前浏览器。请导出留存，勿填写聊天内容。</p>'
  for line in block.splitlines():
   code,task=line[6:].split('　',1);count+=1
   html+=f'<section data-id="{code}"><label><input type="checkbox"><b>{code}</b><span>{fmt(task)}</span></label><input type="text" autocomplete="off" placeholder="记录日期、版本、实际结果或证据位置" aria-label="{code} 验收记录"></section>'
  html+='</div>'
 elif block.startswith('- ') or block.startswith('1. '):
  tag='ul' if block.startswith('- ') else 'ol'
  html+='<'+tag+'>'+''.join('<li>'+fmt(re.sub(r'^(?:- |\d+\. )','',line))+'</li>' for line in block.splitlines())+'</'+tag+'>'
 elif block.startswith('规划稿'):html+='<p class="tip">'+fmt(block)+'</p>'
 else:html+='<p>'+fmt(block)+'</p>'
assert count==15
text='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>MK870 提醒灯 · 项目计划与验收</title>
<style>
*{box-sizing:border-box}body{margin:0;font:16px/1.83 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;color:#253547;background:#f5f7fa}main{margin:auto;max-width:1200px;padding:48px 32px 110px;display:grid;grid-template-columns:224px minmax(0,1fr);gap:46px}aside{position:sticky;top:36px;align-self:start}aside header{font-size:19px;display:flex;align-items:center;gap:7px;font-weight:670;margin-bottom:24px;color:#142438}aside header{font:bold 24px/1.2 'Snell Roundhand',Baskerville,Georgia,serif}header em{font:italic bold 11px Georgia,serif;color:#607087}a{color:#155690;text-decoration-thickness:1px;text-underline-offset:4px}
nav a,.jump{display:block;font-size:14px;padding:8px 0;text-decoration:none;color:#334960}nav span,h2 span{font:500 14px ui-monospace,Menlo,monospace;color:#6b829a;margin-right:12px}nav a:hover,.jump:hover{color:#0a579e;text-decoration:underline}.jump{font-weight:650;color:#13598c}.links{border-top:1px solid #d9e1e9;margin-top:18px;padding-top:13px}
article{min-width:0;max-width:870px}h1,h2,h3{color:#122337;line-height:1.35;letter-spacing:-.03em}h1{font-size:36px;margin:0 0 19px}h1+p{font-size:18px}h2{display:flex;align-items:center;font-size:25px;scroll-margin-top:25px;border-top:1px solid #ccd7e3;margin:44px 0 16px;padding-top:24px}h2 span{font-size:18px}h3{margin:28px 0 12px;font-size:19px}p{margin:14px 0}ol,ul{padding-left:24px}li{margin:11px 0}li::marker{color:#587da3;font-weight:bold}.tip{color:#54677a;font-size:14px}.tablebox{overflow-x:auto;background:white;border:1px solid #dae1ea;border-radius:10px;margin:20px 0}table{width:100%;border-spacing:0;min-width:570px;font-size:14px;line-height:1.7}th,td{text-align:left;padding:12px 14px;vertical-align:top}th{font-weight:600;background:#e9eff5}td{border-top:1px solid #e5ebf1;overflow-wrap:anywhere}td:first-child{font-weight:600;min-width:106px}th:nth-child(3):nth-last-child(3){min-width:124px}.dot{display:inline-block;width:13px;height:13px;box-shadow:inset 0 0 0 1px #2335461c;border-radius:50%;margin:0 6px -1px 0}code{font:12px ui-monospace,Menlo,monospace}
.checks{background:#fff;padding:20px 24px;border:1px solid #d8e5ef;border-radius:12px;scroll-margin-top:15px}.bar{display:flex;justify-content:space-between;align-items:center;gap:10px}.bar button{border:1px solid #a2b8cb;background:#fff;color:#15568b;padding:8px 14px;cursor:pointer;border-radius:7px;font-weight:bold}section{border-top:1px solid #e2eaf0;padding:16px 0}label{display:flex;align-items:flex-start;gap:10px;cursor:pointer;line-height:1.7;font-size:15px}label b{font:600 13px/1.95 ui-monospace,monospace;color:#3a5d83}input[type=checkbox]{width:17px;height:17px;flex-shrink:0;accent-color:#106b59;margin:4px 0 0}input[type=text]{background:#f5f7fa;width:calc(100% - 61px);padding:8px 10px;margin:10px 0 0 61px;border:1px solid #e2eaf0;border-radius:6px;font:14px/1.5 inherit;color:#2d4256}input[type=text]:focus{outline:2px solid #7eb8de}
@media(max-width:950px){main{display:block;max-width:850px;padding:24px 18px 60px}aside{position:static}aside header{margin-bottom:8px}nav{display:flex;gap:18px;overflow:auto;white-space:nowrap}.links{display:flex;gap:15px;margin:0 0 24px;border:0;padding:0}h1{font-size:29px}h2{font-size:22px}h1+p{font-size:16px}.checks{padding:14px}.tablebox{margin:12px 0}td,th{padding:9px}body{font-size:15px}input[type=text]{margin-left:0;width:100%}}
@media print{body{background:white;color:black;font-size:10pt}main{padding:0;display:block}aside,button{display:none}table{min-width:0;font-size:9pt}td,th{padding:6px}.tablebox{overflow:visible}h2,h3{break-after:avoid}section,tr{break-inside:avoid}input[type=text]:placeholder-shown{display:none}}
</style>
<main><aside><header>Keyboard Show <em>by xiaoxin</em></header><nav>__NAV__</nav><div class="links"><a href="#check" id="jump" class="jump">验收清单</a><a class="jump" href="MK870.html" target="_blank" rel="noopener">打开灯光模拟器 ↗</a></div></aside><article>__HTML__</article></main>
<script>
const all=[...document.querySelectorAll("section[data-id]")],key="mk870-columns-acceptance-v3",qs=s=>document.querySelector(s);
function refresh(){const n=all.filter(a=>a.querySelector("input").checked).length;qs("#jump").textContent="验收清单 · "+n+" / "+all.length;qs("#summary").textContent="已勾选 "+n+" / "+all.length}
function read(){return Object.fromEntries(all.map(a=>[a.dataset.id,{ok:a.querySelector("input").checked,note:a.querySelector("input[type=text]").value}]))}
function unavailable(){qs("#tip").textContent="浏览器未允许本地保存。离开前请导出记录，勿填写聊天内容。"}
try{const data=JSON.parse(localStorage.getItem(key)||"{}");all.forEach(a=>{const v=data[a.dataset.id];if(!v)return;a.querySelector("input").checked=v.ok===true;a.querySelector("input[type=text]").value=v.note||""})}catch{unavailable()}
refresh();qs("#check").oninput=()=>{refresh();try{localStorage.setItem(key,JSON.stringify(read()))}catch{unavailable()}};
qs("#export").onclick=()=>{const items=read();const lines=["MK870 验收记录",new Date().toLocaleString("zh-CN"),""];for(const a of all){const d=items[a.dataset.id];lines.push((d.ok?"[已勾选] ":"[待核对] ")+a.dataset.id+"  "+a.querySelector("label span").textContent,d.note||"未填写证据","")}const url=URL.createObjectURL(new Blob([lines.join("\\n")],{type:"text/plain;charset=utf-8"}));const link=document.createElement("a");link.href=url;link.download="MK870-验收记录.txt";link.click();setTimeout(()=>URL.revokeObjectURL(url),1000)}
</script></html>'''
(root/'outputs/MK870-plan.html').write_text(text.replace('__NAV__',nav).replace('__HTML__',html))
