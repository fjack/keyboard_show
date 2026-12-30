"""Package the local documentation and offline screenshots into one reading copy."""
from pathlib import Path
from html import escape
from base64 import b64encode
import os, plistlib, re

root=Path(__file__).resolve().parents[1]
out=root/'outputs'
out.mkdir(exist_ok=True)
screens=Path(os.environ.get('KS_SCREENS_DIR',root/'work/screens'))
version=escape(plistlib.loads((root/'Resources/Info.plist').read_bytes())['CFBundleShortVersionString'])
def image(path):
    return 'data:image/png;base64,'+b64encode((root/path).read_bytes()).decode('ascii')
def inline(s):
    s=escape(s)
    s=re.sub(r'`(.+?)`',r'<code>\1</code>',s)
    s=re.sub(r'\*\*(.+?)\*\*',r'<strong>\1</strong>',s)
    s=s.replace('(MK870-device.md)','(#evidence)')
    return re.sub(r'\[([^\]]+)\]\((https://[^)]+|#evidence)\)',r'<a href="\2" rel="noopener noreferrer">\1</a>',s)
def render(text,ids):
    blocks=[]
    kind=None
    section=0
    def finish():
        nonlocal kind
        if kind:blocks.append('</'+kind+'>');kind=None
    for line in text.splitlines():
        if not line or line.startswith('# '):finish();continue
        if line.startswith('## '):
            finish()
            section+=1
            blocks.append('<h2 id="'+ids[section-1]+'"><span>%02d</span> '%section+inline(line[3:])+'</h2>')
            continue
        if line.startswith('|'):
            if line.startswith('|---'):continue
            if kind!='table':finish();kind='table';blocks.append('<table>')
            row=line.strip('|').split('|')
            blocks.append('<tr>'+''.join('<td>'+inline(cell.strip())+'</td>' for cell in row)+'</tr>')
            continue
        li=re.match(r'^(\d+\.|-) (.*)',line)
        if li:
            t='ul' if li[1]=='-' else 'ol'
            if kind!=t:finish();kind=t;blocks.append('<'+t+'>')
            blocks.append('<li>'+inline(li[2])+'</li>')
            continue
        finish()
        blocks.append('<p>'+inline(line)+'</p>')
    finish()
    assert section==len(ids), 'Check manual section anchors'
    return '\n'.join(blocks)
css="""
:root{color-scheme:light;--ink:#172435;--muted:#607087;--line:#dce3ec;--blue:#205bbb}
*{box-sizing:border-box}body{margin:0;background:#f3f6fa;color:var(--ink);font:16px/1.8 -apple-system,BlinkMacSystemFont,'PingFang SC',sans-serif}
main{max-width:940px;padding:30px 48px 64px;margin:auto}h1{font-size:36px;line-height:1.24;letter-spacing:-.04em;margin:0 0 10px}
header{display:flex;align-items:center;gap:14px;margin:0 -5px 25px}header img{width:60px;height:60px}header strong{font:bold 31px/1.25 'Snell Roundhand',Baskerville,Georgia,serif}header em{font:italic bold 14px Georgia,serif;color:var(--muted)}
small,figcaption{color:var(--muted);font-size:13px}header small{margin-left:auto}nav{display:flex;gap:18px;flex-wrap:wrap;margin-bottom:22px;font-size:14px}
.hero{border-radius:22px;padding:32px 36px 28px;background:linear-gradient(120deg,#17263a,#0f1927);color:#fff}
.hero p{margin:0;color:#c4d1e2;font-size:15px}.lights{display:flex;gap:24px;flex-wrap:wrap;margin-top:20px}
.lights span{display:inline-flex;gap:9px;align-items:center;font-size:14px}.lights b{color:#111e2f;padding:4px 10px;border-radius:7px;font:600 13px/1.55 ui-monospace,monospace;min-width:66px;text-align:center;box-shadow:inset 0 -3px #0002}
article{margin-top:20px;padding:25px 35px;background:white;border:1px solid var(--line);border-radius:19px;overflow-wrap:anywhere}
h2{font-size:22px;border-top:1px solid var(--line);margin-top:32px;padding-top:24px;line-height:1.4;scroll-margin-top:20px}h2 span{font:500 15px ui-monospace,monospace;color:#6988ae;margin-right:5px}
p,li{color:#35475e}li{margin:11px 0}li::marker{color:#376db3;font-weight:600}ul,ol{padding-left:1.5em}strong{color:var(--ink)}a{color:var(--blue);text-underline-offset:3px}
code{background:#edf2f8;font:13px/1.8 ui-monospace,monospace;padding:2px 5px;border-radius:5px}figure{margin:25px 0 0}figure img{width:100%;border-radius:14px;display:block;border:1px solid var(--line)}
figcaption{text-align:center;margin-top:6px}summary{cursor:pointer;color:var(--blue);font-weight:600}
details{padding:14px 0}table{border-collapse:collapse;width:100%;font-size:14px}td{border-bottom:1px solid var(--line);padding:9px;vertical-align:top}td:first-child{min-width:116px;font-weight:600}tr:first-child{background:#edf2f8}
footer{font-size:13px;color:var(--muted);margin-top:24px;text-align:center}
@media(max-width:650px){main{padding:16px 12px}header{gap:6px}header img{width:46px;height:46px}header strong{font-size:24px}header small{font-size:11px}header em{font-size:11px}header{flex-wrap:wrap;margin:0 0 14px}header img{width:38px;height:38px}nav{gap:10px}.hero{padding:24px}h1{font-size:26px}article{padding:12px 18px}h2{font-size:20px}.lights{gap:10px;flex-direction:column}body{font-size:15px}td{padding:7px 5px;font-size:13px}td:first-child{min-width:64px}td:last-child{min-width:55px}}
@media print{body,main,article{background:white;margin:0;padding:0;border:none}header,nav,details{display:none}.hero{print-color-adjust:exact}h2,li,figure,tr{break-inside:avoid}h2{break-after:avoid}figure img{max-width:610px;margin:auto}}
"""
manual=(root/'docs/使用说明.md').read_text()
summary=render(manual.replace('**看哪一列闪，按最上面的键打开应用。** ',''),['start','arrows','launch','signals','privacy','restore-help'])
device=render((root/'docs/MK870-device.md').read_text(),['board','original','storage','bars','restore'])
def picture(name,caption):
    return '<figure><img loading="lazy" alt="'+caption+'" src="'+image(screens/(name+'.png'))+'"><figcaption>'+caption+'</figcaption></figure>'
intro,body=summary.split('<h2',1)
body='<h2'+body
body=body.replace('<h2 id="launch">',picture('arrows','四个方向灯待机全灭，九个提醒键也熄灭')+'<h2 id="launch">')
body=body.replace('<h2 id="signals">',picture('shortcuts','启动键跟随提醒列，也可以单独指定应用')+'<h2 id="signals">')
body=body.replace('<h2 id="privacy">','<details><summary>查看运行设置和设备自检界面</summary>'+picture('settings','运行设置 · 每列三键，标准节奏，登录时打开默认关闭')+picture('device','设备自检 · 示例状态仅供界面说明')+'</details><h2 id="privacy">')
html='''<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none';img-src data:;style-src 'unsafe-inline';base-uri 'none'"><title>Keyboard Show · MK870 使用说明</title><style>'''+css+'''</style></head><body><main>
<header><img alt="" src="'''+image('.build/local/KeyboardShow.iconset/icon_128x128.png')+'''"><strong>Keyboard Show</strong><em>by xiaoxin</em><small>MK870 · macOS · v'''+version+'''</small></header>
<nav><a href="#start">设置灯光</a><a href="#arrows">方向灯</a><a href="#launch">按键启动</a><a href="#signals">判断提醒</a><a href="#privacy">系统权限</a><a href="#restore-help">关闭与恢复</a><a href="#evidence">设备记录</a></nav>
<div class="hero"><h1>看哪一列闪，按顶键打开应用</h1><p>默认九键待机熄灭，有提醒的列闪白。打开「按键启动」后，单按该列最上方的键即可切换应用。</p>
<div class="lights"><span><b style="background:#ffffff">左列</b>Codex 待回答</span><span><b style="background:#ffffff">中列</b>飞书未读</span><span><b style="background:#ffffff">右列</b>微信未读</span></div></div>
<article>'''+intro+picture('idle','无提醒时，右上九键熄灭，方向键保持纯白')+picture('live','界面示例 · Codex 和微信有提醒，飞书一列熄灭')+body+'''
<h2 id="evidence">设备记录</h2><details><summary>展开实机证据、板载存储判断与恢复边界</summary>'''+device+'''</details></article>
<footer>Keyboard Show　·　有线 MK870 1056 / 2.01　·　此页可离线阅读</footer></main></body></html>'''
(out/'Keyboard-Show.html').write_text(html)
