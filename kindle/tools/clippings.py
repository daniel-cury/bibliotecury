"""Kindle "My Clippings.txt" -> one HTML file of highlights per book (for KOReader).

Usage: python3 clippings.py "My Clippings.txt" out_dir/
Copy out_dir/ to the Kindle (e.g. /mnt/us/Livros/Destaques) to read your highlights per book.
"""
import sys, os, re, html
src, outdir = sys.argv[1], sys.argv[2]
raw = open(src, encoding='utf-8-sig', errors='replace').read()
books = {}
for block in raw.split('=========='):
    lines = [l.rstrip('\r') for l in block.strip('\r\n').split('\n')]
    if len(lines) < 3: continue
    head, meta, text = lines[0].strip(), lines[1], '\n'.join(lines[3:]).strip()
    kind = 'note' if 'Sua nota' in meta else 'mark' if 'marcador' in meta else 'hl'
    if kind == 'mark' or not text: continue
    m = re.match(r'^(.*?)\s*\(([^()]*)\)\s*$', head)
    title, author = (m.group(1), m.group(2)) if m else (head, '')
    title = re.sub(r'\s*\((Portuguese|French|Spanish) Edition\)', '', title.split(' -- ')[0]).replace('_ ', ': ').strip()
    title = re.sub(r'^\d{4} Ray Bradbury - |\s*\([^()]*\w\.[a-z]{2,}\b[^()]*\)$|\s*_$', '', title, flags=re.I).strip()
    page = re.search(r'página (\d+)', meta); pos = re.search(r'posição ([\d-]+)', meta)
    date = re.search(r'Adicionado: (.*)$', meta)
    loc = f"pág. {page.group(1)}" if page else (f"pos. {pos.group(1)}" if pos else '')
    start = int(re.match(r'\d+', pos.group(1)).group()) if pos else 0
    b = books.setdefault(title.lower(), {'title': title, 'author': author, 'items': []})
    b['items'].append({'kind': kind, 'text': text, 'loc': loc, 'start': start, 'date': date.group(1) if date else ''})
os.makedirs(outdir, exist_ok=True)
total = 0
for b in books.values():
    hls = []
    for it in b['items']:
        if it['kind'] == 'hl':
            # drop earlier versions of an edited highlight (same text contained / overlapping start)
            hls = [h for h in hls if not (h['kind']=='hl' and (h['text'] in it['text'] or it['text'] in h['text']) and abs(h['start']-it['start'])<5 and len(h['text'])<=len(it['text']))]
            if any(h['kind']=='hl' and it['text'] in h['text'] for h in hls): continue
        hls.append(it)
    hls.sort(key=lambda h: h['start'])
    n = sum(1 for h in hls if h['kind']=='hl'); total += n
    if not n: continue
    body = []
    for h in hls:
        t = html.escape(h['text']).replace('\n', '<br/>')
        if h['kind'] == 'note':
            body.append(f'<p class="note">✎ {t}</p>')
        else:
            body.append(f'<blockquote>{t}</blockquote><p class="loc">{html.escape(h["loc"])}</p>')
    doc = f'''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" lang="pt"><head><meta charset="utf-8"/>
<title>Destaques: {html.escape(b["title"])}</title><meta name="author" content="{html.escape(b["author"])}"/>
<style>body{{font-family:serif;margin:0 1em}} h1{{text-align:center;margin-bottom:0}} .a{{text-align:center;font-style:italic;margin-top:.2em}}
.c{{text-align:center;font-size:85%}} blockquote{{margin:1.2em 0 0 0;border-left:3px solid #000;padding-left:.7em}}
.loc{{font-size:75%;text-align:right;margin:.2em 0 0 0}} .note{{font-style:italic;margin:.3em 0 0 1.5em}}</style></head><body>
<h1>{html.escape(b["title"])}</h1><p class="a">{html.escape(b["author"])}</p><p class="c">{n} destaque{"s" if n!=1 else ""}</p><hr/>
{"".join(body)}</body></html>'''
    fn = re.sub(r'[:*?"<>|\\/]', '', b['title'])[:90].strip() + '.html'
    open(os.path.join(outdir, fn), 'w', encoding='utf-8').write(doc)
print(len([b for b in books.values()]), 'books,', total, 'highlights')
