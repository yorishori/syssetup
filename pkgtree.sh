#!/bin/bash
# pkgview.sh — installed packages vs syssetup's .pkgs, as an interactive page
#
# Gathers pacman's data, writes one self-contained HTML file and opens it.
# Sections: DRIFT (installed, but not reachable from anything in .pkgs),
# then one per .pkgs category: listed package > its dependencies.
#
# Usage: pkgview.sh [-o FILE] [-n] [-O]
#   -o FILE  where to write the page (default: ${XDG_CACHE_HOME:-~/.cache}/pkgview.html)
#   -n       don't open it, just print the path
#   -O       offline: skip the AUR lookup (AUR and custom both show as "foreign")
set -uo pipefail

DIR="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
PKGFILE="$DIR/.pkgs"

# "CATEGORY<TAB>package" for every entry in .pkgs.
# Each category also gets a "CATEGORY<TAB>" line so empty ones still show up.
categories() (
    set -f
    source "$PKGFILE" >/dev/null
    for c in $(grep -o '^PKGS_[A-Za-z0-9_]*' "$PKGFILE" | awk '!seen[$0]++'); do
        declare -n list=$c
        printf '%s\t\n' "${c#PKGS_}"
        for p in ${list[@]:-}; do printf '%s\t%s\n' "${c#PKGS_}" "$p"; done
        unset -n list
    done
)

# "repo name i" for installed packages, "repo name -" for listed ones that aren't
sync_info() {
    LC_ALL=C pacman -Sl 2>/dev/null | awk '
        NR == FNR { want[$2]; next }
        $4 ~ /^\[installed/ { print $1, $2, "i"; next }
        ($2 in want) && !($2 in done) { print $1, $2, "-"; done[$2] }
    ' <(categories) -
}

# "name<TAB>first install<TAB>last change", from pacman.log
log_dates() {
    [[ -r /var/log/pacman.log ]] || return 0
    awk -v OFS='\t' '
        $2 == "[ALPM]" && $3 ~ /^(installed|upgraded|downgraded|reinstalled)$/ {
            t = substr($1, 2, 16); sub(/T/, " ", t)
            if ($3 == "installed" && !($4 in first)) first[$4] = t
            last[$4] = t
        }
        END { for (p in last) print p, (p in first ? first[p] : "-"), last[p] }
    ' /var/log/pacman.log
}

# One AUR RPC call for every foreign package; whatever the AUR doesn't know is custom
aur_lookup() {
    local args=() p
    while read -r p; do args+=(--data-urlencode "arg[]=$p"); done < <(pacman -Qqm)
    (( ${#args[@]} )) || { echo '{"results":[]}'; return 0; }
    curl -fsS --max-time 20 "${args[@]}" https://aur.archlinux.org/rpc/v5/info ||
        echo "pkgview: AUR lookup failed, foreign packages will show as 'foreign'" >&2
}

# Raw text inside <script type="text/plain">, with "</" defused
block() {
    printf '<script type="text/plain" id="%s">\n' "$1"
    sed 's#</#<\\/#g'
    printf '</script>\n'
}

main() {
    local out="${XDG_CACHE_HOME:-$HOME/.cache}/pkgview.html" open=1 aur=1 opt
    while getopts o:nO opt; do
        case $opt in
            o) out=$OPTARG ;;
            n) open=0 ;;
            O) aur=0 ;;
            *) echo "usage: ${0##*/} [-o FILE] [-n] [-O]" >&2; exit 1 ;;
        esac
    done
    [[ -r $PKGFILE ]] || { echo "pkgview: can't read $PKGFILE" >&2; exit 1; }

    mkdir -p "$(dirname "$out")"
    {
        page_head
        LC_ALL=C pacman -Qi | block qi
        sync_info | block sync
        categories | block cats
        log_dates | block dates
        if (( aur )); then aur_lookup; fi | block aur
        printf '%s\t%s\n' "$(uname -n)" "$(date '+%F %R')" | block meta
        page_app
    } > "$out" || exit 1

    echo "$out"
    if (( open )); then
        xdg-open "$out" >/dev/null 2>&1 &
        disown
    fi
}

page_head() { cat <<'HTML'
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>pkgview</title>
<style>
:root{--base:#1e1e2e;--mantle:#181825;--crust:#11111b;--s0:#313244;--s1:#45475a;--s2:#585b70;
--o0:#6c7086;--o1:#7f849c;--text:#cdd6f4;--sub0:#a6adc8;--sub1:#bac2de;--red:#f38ba8;--green:#a6e3a1;
--teal:#94e2d5;--sky:#89dceb;--blue:#89b4fa;--mauve:#cba6f7;--peach:#fab387;--yellow:#f9e2af;--pink:#f5c2e7;--lav:#b4befe}
*{box-sizing:border-box}
html,body{margin:0;height:100%}
body{background:var(--base);color:var(--text);font:13px/1.55 ui-monospace,"JetBrains Mono","Fira Code","DejaVu Sans Mono",monospace;display:flex;flex-direction:column}
header{background:var(--mantle);padding:10px 14px;border-bottom:1px solid var(--s0);display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}
header h1{font-size:14px;margin:0;color:var(--mauve)}
.stats{color:var(--sub0)} .stats b{color:var(--text);font-weight:600}
.bar{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;width:100%}
#q{flex:1 1 280px;background:var(--crust);color:var(--text);border:1px solid var(--s1);border-radius:6px;padding:6px 10px;font:inherit;outline:none}
#q:focus{border-color:var(--lav)}
.chips{display:flex;gap:4px;flex-wrap:wrap;align-items:center}
.chips .lbl{color:var(--o1);margin-right:2px}
.chip{background:var(--s0);color:var(--sub1);border:1px solid transparent;border-radius:999px;padding:1px 9px;cursor:pointer;font:inherit;font-size:12px}
.chip:hover{background:var(--s1)}
.chip.on{border-color:currentColor;background:var(--crust)}
.chip small{color:var(--o1);margin-left:4px}
select{background:var(--crust);color:var(--text);border:1px solid var(--s1);border-radius:6px;font:inherit;padding:3px 6px}
#count{color:var(--o1)}
.hint{color:var(--o0);font-size:12px;width:100%}
main{flex:1;display:grid;grid-template-columns:minmax(0,1fr) 430px;min-height:0}
#list{overflow:auto;padding-bottom:20px}
#side{overflow:auto;background:var(--mantle);border-left:1px solid var(--s0);padding:14px 18px}
.row{display:grid;grid-template-columns:minmax(0,1fr) 11rem 6.5rem 8rem 6.5rem;gap:10px;align-items:center;padding:1px 14px;white-space:nowrap;cursor:default;user-select:none}
.row>*{overflow:hidden;text-overflow:ellipsis}
.row:hover{background:var(--s0)}
.row.sel{background:var(--s1)}
.colhead{position:sticky;top:0;z-index:1;background:var(--base);color:var(--o1);border-bottom:1px solid var(--s0);padding-top:4px;padding-bottom:4px}
.colhead:hover{background:var(--base)}
.r{text-align:right}
.name{display:flex;align-items:center;min-width:0}
.name>*{flex:none}
.nm{overflow:hidden;text-overflow:ellipsis;flex:0 1 auto}
.tw{width:1.3em;color:var(--o1);cursor:pointer;text-align:center}
.row.sec{margin-top:10px;background:var(--s0);color:var(--lav);font-weight:700;padding-top:3px;padding-bottom:3px}
.row.sec.sel{background:var(--s1)}
.row.sec .meta{grid-column:2/-1;color:var(--sub0);font-weight:400;text-align:right}
.row.sec.drift{color:var(--peach)}
.root .nm{font-weight:700}
.shared .nm,.shared .ver,.shared .size{color:var(--o1)}
.missing .nm{color:var(--red);font-weight:700}
.ver{color:var(--sub0)} .size{color:var(--sub0);text-align:right} .pull{text-align:right}
.dim{color:var(--o0)}
.crumb{color:var(--o0);margin-left:10px;overflow:hidden;text-overflow:ellipsis;flex:0 1 auto}
.tag{font-size:11px;padding:0 6px;border-radius:4px;background:var(--s0);margin-left:7px;color:var(--sub0);font-weight:400}
.row:hover .tag,.row.sel .tag{background:var(--crust)}
.tag.warn{color:var(--peach)} .tag.bad{color:var(--red)} .tag.ok{color:var(--green)}
.o{font-size:12px} .o-core{color:var(--green)} .o-extra{color:var(--sky)} .o-multilib{color:var(--mauve)}
.o-aur{color:var(--yellow)} .o-custom{color:var(--pink)} .o-foreign{color:var(--peach)}
#side h2{margin:0 0 2px;font-size:16px;color:var(--text);word-break:break-all}
#side h2 .ver{font-size:13px;font-weight:400;margin-left:6px}
#side h3{font-size:12px;color:var(--o1);text-transform:uppercase;letter-spacing:.05em;margin:18px 0 6px;font-weight:600}
#side .desc{color:var(--sub1);margin:8px 0}
#side a{color:var(--blue)}
.badges{display:flex;flex-wrap:wrap;gap:6px;margin-top:6px}
.badges>span{background:var(--s0);border-radius:4px;padding:0 7px;font-size:12px}
dl.kv{display:grid;grid-template-columns:auto 1fr;gap:3px 14px;margin:12px 0 0}
dl.kv dt{color:var(--o1)} dl.kv dd{margin:0}
.plist{display:flex;flex-wrap:wrap;gap:4px}
.plist .pk{background:var(--s0);border-radius:4px;padding:0 6px;cursor:pointer;font-size:12px}
.plist .pk:hover{background:var(--s1)}
.plist .pk.ex{color:var(--green)}
.pk.link{cursor:pointer;text-decoration:underline dotted var(--o0)}
.pk.link:hover{color:var(--lav)}
button.go{margin-top:14px;background:var(--s0);color:var(--lav);border:1px solid var(--s1);border-radius:6px;padding:4px 10px;font:inherit;cursor:pointer}
button.go:hover{background:var(--s1)}
.empty{color:var(--o0);padding:30px 14px}
::-webkit-scrollbar{width:10px;height:10px} ::-webkit-scrollbar-thumb{background:var(--s1);border-radius:5px} ::-webkit-scrollbar-track{background:transparent}
</style></head>
<body>
<header>
  <h1>pkgview</h1><span class="stats" id="stats"></span>
  <div class="bar">
    <input id="q" placeholder="search name or description  ( / )" autocomplete="off" spellcheck="false">
    <span class="chips" id="chips"></span>
    <label class="dim">sort <select id="sort">
      <option value="name">name</option><option value="size">size</option>
      <option value="own">pulls in (own)</option><option value="all">pulls in (total)</option>
      <option value="updated">last updated</option><option value="installed">first installed</option>
    </select></label>
    <span id="count"></span>
  </div>
  <div class="hint">↑↓ move · → open · ← close / parent · Enter toggle (in results: show in tree) · / search · Esc clear · search or a filter switches to a flat list</div>
</header>
<main><div id="list"></div><aside id="side"></aside></main>
HTML
}

page_app() { cat <<'HTML'
<script>
(() => {
'use strict';
const $ = s => document.querySelector(s);
const raw = id => (document.getElementById(id)?.textContent || '').replace(/<\\\//g, '</');
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const UNITS = { B: 1, KiB: 1024, MiB: 1024 ** 2, GiB: 1024 ** 3, TiB: 1024 ** 4 };
const parseSize = s => { const m = /([\d.]+)\s*([A-Za-z]+)/.exec(s || ''); return m ? parseFloat(m[1]) * (UNITS[m[2]] || 1) : 0; };
const fmtSize = b => { const u = ['B', 'KiB', 'MiB', 'GiB', 'TiB']; let i = 0; while (b >= 1024 && i < 4) { b /= 1024; i++; } return (i ? b.toFixed(1) : Math.round(b)) + ' ' + u[i]; };
const words = s => (s || '').split(/\s+/).filter(w => w && w !== 'None').map(w => w.replace(/[<>=].*$/, '')).filter(Boolean);
const DRIFT = 'DRIFT';
const two = n => String(n).padStart(2, '0');
// pacman.log dates are "YYYY-MM-DD HH:MM"; bring -Qi's "Tue Dec  2 10:00:00 2026" to the same shape
const normDate = s => {
  if (!s || /^\d{4}-/.test(s)) return s || '';
  const d = new Date(s.replace(/\s+/g, ' '));
  return isNaN(d) ? s : `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`;
};

// ---- packages ------------------------------------------------------------
const P = new Map();
for (const rec of raw('qi').split(/\n\s*\n/)) {
  const f = {}; let key = null;
  for (const line of rec.split('\n')) {
    const m = /^([A-Z][A-Za-z ]*?)\s*: ?(.*)$/.exec(line);
    if (m) { key = m[1]; f[key] = m[2]; }
    else if (key && /^\s+\S/.test(line)) f[key] += ' ' + line.trim();
  }
  if (!f.Name) continue;
  P.set(f.Name, {
    name: f.Name, version: f.Version || '', desc: f.Description || '', url: f.URL || '',
    size: parseSize(f['Installed Size']), explicit: /^Explicitly/.test(f['Install Reason'] || ''),
    provides: words(f.Provides), depsRaw: words(f['Depends On']),
    first: '', last: normDate(f['Install Date']),
  });
}

const repoOf = new Map(), syncOf = new Map();
for (const l of raw('sync').split('\n')) {
  const [r, n, i] = l.trim().split(' ');
  if (!n) continue;
  if (i === 'i') repoOf.set(n, r); else if (!syncOf.has(n)) syncOf.set(n, r);
}
for (const l of raw('dates').split('\n')) {
  const [n, first, last] = l.split('\t');
  const p = P.get(n);
  if (p && last) { p.first = first === '-' ? '' : first; p.last = last; }
}
const aurSet = new Set(); let aurChecked = false;
try { const j = JSON.parse(raw('aur')); if (Array.isArray(j.results)) { aurChecked = true; j.results.forEach(r => aurSet.add(r.Name)); } } catch (e) {}
const [host, when] = raw('meta').trim().split('\t');

function originFor(name, repo) {
  if (repo) {
    const base = repo.replace(/-testing$/, '');
    return { label: repo, cls: ['core', 'extra', 'multilib'].includes(base) ? base : 'custom' };
  }
  if (aurSet.has(name)) return { label: 'aur', cls: 'aur' };
  return aurChecked ? { label: 'custom', cls: 'custom' } : { label: 'foreign', cls: 'foreign' };
}
for (const p of P.values()) p.origin = originFor(p.name, repoOf.get(p.name));

// ---- dependency graph ----------------------------------------------------
const prov = new Map();
for (const p of P.values()) for (const v of p.provides) if (!prov.has(v)) prov.set(v, p.name);
const resolve = n => P.has(n) ? n : (prov.get(n) || null);
for (const p of P.values()) {
  p.deps = [...new Set(p.depsRaw.map(resolve).filter(d => d && d !== p.name))].sort();
  p.rdeps = [];
}
for (const p of P.values()) for (const d of p.deps) P.get(d).rdeps.push(p.name);
for (const p of P.values()) {
  p.rdeps.sort();
  p.reason = p.explicit ? 'explicit' : p.rdeps.length ? 'dependency' : 'orphan';
}

function reach(starts, blocked) {
  const seen = new Set(), st = [...starts];
  while (st.length) {
    const n = st.pop();
    if (n === blocked || seen.has(n)) continue;
    seen.add(n);
    for (const d of P.get(n).deps) if (!seen.has(d)) st.push(d);
  }
  return seen;
}
const explicitNames = [...P.values()].filter(p => p.explicit).map(p => p.name);
const wCache = new Map();
// all: everything it depends on; own: what would go away with it (nothing else explicit needs it)
function weight(n) {
  if (!wCache.has(n)) {
    const all = reach(P.get(n).deps, n);
    const others = reach(explicitNames.filter(x => x !== n), n);
    wCache.set(n, { all, own: new Set([...all].filter(x => !others.has(x))) });
  }
  return wCache.get(n);
}

// ---- sections ------------------------------------------------------------
const cats = [];
for (const l of raw('cats').split('\n')) {
  if (!l.trim()) continue;
  const [c, n] = l.split('\t');
  let cat = cats.find(x => x.name === c);
  if (!cat) cats.push(cat = { name: c, items: [] });
  if (n && n.trim()) cat.items.push(n.trim());
}
const listedIn = new Map();
const sections = cats.map(c => ({
  name: c.name,
  items: c.items.map(want => {
    const pkg = resolve(want);
    if (pkg) { if (!listedIn.has(pkg)) listedIn.set(pkg, []); listedIn.get(pkg).push(c.name); }
    return { want, pkg };
  }),
}));

// First come, first served "home" of every package: the section and parent it's drawn under
const home = new Map();
function claim(root, sec) {
  if (!home.has(root)) home.set(root, { sec, parent: null });
  const q = [root];
  for (let i = 0; i < q.length; i++)
    for (const d of P.get(q[i]).deps)
      if (!home.has(d)) { home.set(d, { sec, parent: q[i] }); q.push(d); }
}
for (const s of sections) for (const it of s.items) if (it.pkg) claim(it.pkg, s.name);

// Drift: explicit installs first, then orphans, then whatever is left (dependency cycles)
const uncovered = () => [...P.keys()].filter(n => !home.has(n)).sort();
const driftRoots = [];
const addDrift = n => { if (!home.has(n)) { driftRoots.push(n); claim(n, DRIFT); } };
uncovered().filter(n => P.get(n).explicit).forEach(addDrift);
uncovered().filter(n => !P.get(n).rdeps.length).forEach(addDrift);
for (let left = uncovered(); left.length; left = uncovered()) addDrift(left[0]);
if (driftRoots.length) sections.unshift({ name: DRIFT, items: driftRoots.map(n => ({ want: n, pkg: n })) });

const secStats = new Map();
for (const [n, h] of home) {
  const s = secStats.get(h.sec) || { n: 0, size: 0 };
  s.n++; s.size += P.get(n).size; secStats.set(h.sec, s);
}
for (const s of sections) {
  const st = secStats.get(s.name) || { n: 0, size: 0 };
  const miss = s.items.filter(i => !i.pkg).length;
  s.meta = s.name === DRIFT
    ? `${s.items.length} roots · ${st.n} pkgs · ${fmtSize(st.size)}`
    : `${s.items.length} listed${miss ? ` · ${miss} missing` : ''} · ${st.n} pkgs · ${fmtSize(st.size)}`;
  s.missing = miss;
}

function pathTo(n) {
  const chain = [];
  for (let x = n; x; x = home.get(x).parent) chain.unshift(x);
  return { sec: home.get(n).sec, chain };
}

// ---- header --------------------------------------------------------------
const totalSize = [...P.values()].reduce((a, p) => a + p.size, 0);
const missingTotal = sections.reduce((a, s) => a + (s.missing || 0), 0);
const driftCount = (secStats.get(DRIFT) || { n: 0 }).n;
$('#stats').innerHTML =
  `<b>${P.size}</b> installed · <b>${explicitNames.length}</b> explicit · <b>${driftCount}</b> drift · ` +
  `<b>${missingTotal}</b> missing · <b>${fmtSize(totalSize)}</b> · ${esc(host || '')} ${esc(when || '')}` +
  (aurChecked ? '' : ' · <span class="o-foreign">AUR lookup skipped</span>');

const countBy = f => { const m = {}; for (const p of P.values()) { const k = f(p); m[k] = (m[k] || 0) + 1; } return m; };
const oCount = countBy(p => p.origin.cls), rCount = countBy(p => p.reason);
const chip = (g, v, n, cls = '') => n ? `<button class="chip ${cls}" data-g="${g}" data-v="${v}">${v}<small>${n}</small></button>` : '';
$('#chips').innerHTML =
  '<span class="lbl">from</span>' + ['core', 'extra', 'multilib', 'aur', 'custom', 'foreign'].map(v => chip('o', v, oCount[v], 'o-' + v)).join('') +
  '<span class="lbl" style="margin-left:8px">reason</span>' + ['explicit', 'dependency', 'orphan'].map(v => chip('r', v, rCount[v])).join('') +
  chip('d', 'drift', driftCount, 'o-foreign') + chip('m', 'missing', missingTotal, 'o-foreign');

// ---- list ----------------------------------------------------------------
const $q = $('#q'), $list = $('#list'), $side = $('#side'), $sort = $('#sort');
const expanded = new Set(sections.map(s => 'S:' + s.name));
let rows = [], selIdx = -1, selId = null;

const activeChips = g => [...document.querySelectorAll(`.chip.on[data-g="${g}"]`)].map(c => c.dataset.v);
const isFlat = () => $q.value.trim() !== '' || !!document.querySelector('.chip.on');
const rid = r => r.key || (r.type + ':' + (r.name || r.want));
const expandable = r => r.type === 'sec' || ((r.type === 'root' || r.type === 'dep') && !r.cyc && P.get(r.name).deps.length > 0);

function treeRows() {
  const out = [];
  for (const sec of sections) {
    const k = 'S:' + sec.name;
    out.push({ type: 'sec', sec, key: k, depth: 0 });
    if (!expanded.has(k)) continue;
    for (const it of sec.items) {
      if (!it.pkg) { out.push({ type: 'missing', want: it.want, cat: sec.name, key: k + '/!' + it.want, depth: 1 }); continue; }
      const key = k + '/' + it.pkg;
      out.push({ type: 'root', name: it.pkg, want: it.want, sec: sec.name, key, depth: 1 });
      if (expanded.has(key)) addDeps(out, it.pkg, key, 2, weight(it.pkg).own, new Set([it.pkg]));
    }
  }
  return out;
}
function addDeps(out, name, key, depth, own, anc) {
  for (const d of P.get(name).deps) {
    const k = key + '/' + d, cyc = anc.has(d);
    out.push({ type: 'dep', name: d, key: k, depth, own: own.has(d), cyc });
    if (!cyc && expanded.has(k)) { anc.add(d); addDeps(out, d, k, depth + 1, own, anc); anc.delete(d); }
  }
}

function flatRows() {
  const q = $q.value.trim().toLowerCase();
  const o = activeChips('o'), r = activeChips('r'), d = activeChips('d').length, m = activeChips('m').length;
  const hit = (name, desc) => !q || name.toLowerCase().includes(q) || (desc || '').toLowerCase().includes(q);
  const out = [];
  if (!m || o.length || r.length || d) {
    for (const p of P.values()) {
      if (!hit(p.name, p.desc)) continue;
      if (o.length && !o.includes(p.origin.cls)) continue;
      if (r.length && !r.includes(p.reason)) continue;
      if (d && home.get(p.name).sec !== DRIFT) continue;
      out.push({ type: 'hit', name: p.name, depth: 0 });
    }
  }
  const key = $sort.value;
  const val = {
    size: n => -P.get(n).size, own: n => -weight(n).own.size, all: n => -weight(n).all.size,
    updated: n => P.get(n).last, installed: n => P.get(n).first || '~',
  }[key];
  out.sort((a, b) => {
    if (!val) return a.name.localeCompare(b.name);
    const x = val(a.name), y = val(b.name);
    if (key === 'updated') return x < y ? 1 : x > y ? -1 : 0;
    return x < y ? -1 : x > y ? 1 : a.name.localeCompare(b.name);
  });
  if (!o.length && !r.length && !d) {
    for (const s of sections) for (const it of s.items)
      if (!it.pkg && (m || hit(it.want))) out.push({ type: 'mhit', want: it.want, cat: s.name, depth: 0 });
  }
  return out;
}

const badge = o => `<span class="o o-${o.cls}">${esc(o.label)}</span>`;
const crumbText = n => { const { sec, chain } = pathTo(n); return [sec, ...chain.slice(0, -1)].join(' › '); };

function rowHTML(r, i) {
  const sel = i === selIdx ? ' sel' : '';
  const pad = `style="padding-left:${r.depth * 18}px"`;
  if (r.type === 'sec') {
    return `<div class="row sec${r.sec.name === DRIFT ? ' drift' : ''}${sel}" data-i="${i}"><span class="name"><span class="tw">${expanded.has(r.key) ? '▾' : '▸'}</span><span class="nm">${esc(r.sec.name)}</span></span><span class="meta">${esc(r.sec.meta)}</span></div>`;
  }
  if (r.type === 'missing' || r.type === 'mhit') {
    const repo = syncOf.get(r.want);
    const where = r.type === 'mhit' ? `<span class="crumb">${esc(r.cat)}</span>` : '';
    return `<div class="row missing${sel}" data-i="${i}"><span class="name" ${pad}><span class="tw"></span><span class="nm">${esc(r.want)}</span>${where}<span class="tag bad">not installed</span></span><span></span>${repo ? badge(originFor(r.want, repo)) : '<span class="dim">?</span>'}<span></span><span></span></div>`;
  }
  const p = P.get(r.name);
  let cls = 'row ' + r.type, tags = '';
  if (r.type === 'root') {
    if (r.want !== r.name) tags += `<span class="tag">as ${esc(r.want)}</span>`;
    if (r.sec !== DRIFT && !p.explicit) tags += '<span class="tag warn" title="listed in .pkgs but installed as a dependency">marked dep</span>';
    if (r.sec === DRIFT && p.reason !== 'explicit') tags += `<span class="tag ${p.reason === 'orphan' ? 'bad' : ''}">${p.reason}</span>`;
  } else if (r.type === 'dep') {
    if (!r.own) cls += ' shared';
    if (r.cyc) tags += '<span class="tag">↺ cycle</span>';
    if (listedIn.has(r.name)) tags += '<span class="tag ok">listed</span>';
    else if (p.explicit) tags += '<span class="tag warn">explicit</span>';
  } else if (r.type === 'hit') {
    tags += `<span class="crumb">${esc(crumbText(r.name))}</span>`;
    if (p.reason !== 'dependency') tags += `<span class="tag${p.reason === 'orphan' ? ' bad' : ''}">${p.reason}</span>`;
  }
  const tw = expandable(r) ? (expanded.has(r.key) ? '▾' : '▸') : '';
  const w = (r.type === 'root' || r.type === 'hit') ? weight(r.name) : null;
  const pull = w ? `+${w.own.size} <span class="dim">/ ${w.all.size}</span>` : (r.type === 'dep' ? `<span class="dim">${r.own ? 'own' : 'shared'}</span>` : '');
  return `<div class="${cls}${sel}" data-i="${i}"><span class="name" ${pad}><span class="tw">${tw}</span><span class="nm">${esc(p.name)}</span>${tags}</span><span class="ver">${esc(p.version)}</span>${badge(p.origin)}<span class="pull">${pull}</span><span class="size">${fmtSize(p.size)}</span></div>`;
}

const HEAD = '<div class="row colhead"><span>package</span><span>version</span><span>from</span><span class="r" title="own: goes away with it · total: everything it depends on">own / total</span><span class="r">size</span></div>';

function render() {
  const flat = isFlat();
  rows = flat ? flatRows() : treeRows();
  selIdx = rows.findIndex(r => rid(r) === selId);
  $list.innerHTML = HEAD + (rows.length ? rows.map(rowHTML).join('') : '<div class="empty">nothing matches</div>');
  $('#count').textContent = flat ? `${rows.length} match${rows.length === 1 ? '' : 'es'}` : '';
  if (selIdx >= 0) select(selIdx, true);
}

function select(i, scroll) {
  const r = rows[i];
  if (!r) return;
  $list.querySelector('.row.sel')?.classList.remove('sel');
  selIdx = i; selId = rid(r);
  const el = $list.querySelector(`.row[data-i="${i}"]`);
  if (el) { el.classList.add('sel'); if (scroll) el.scrollIntoView({ block: 'nearest' }); }
  details(r);
}

function toggle(i) {
  const r = rows[i];
  if (!r || !expandable(r)) return;
  expanded.has(r.key) ? expanded.delete(r.key) : expanded.add(r.key);
  selId = rid(r);
  render();
}

function reveal(name, cat) {
  let k;
  if (cat) {
    k = 'S:' + cat + '/!' + name;
    expanded.add('S:' + cat);
  } else {
    if (!home.has(name)) return;
    const { sec, chain } = pathTo(name);
    k = 'S:' + sec; expanded.add(k);
    for (const n of chain.slice(0, -1)) { k += '/' + n; expanded.add(k); }
    k += '/' + chain[chain.length - 1];
  }
  $q.value = '';
  document.querySelectorAll('.chip.on').forEach(c => c.classList.remove('on'));
  selId = k;
  render();
  $list.querySelector('.row.sel')?.scrollIntoView({ block: 'center' });
}

// ---- details pane ----------------------------------------------------------
const pk = (n, ex) => `<span class="pk${ex ? ' ex' : ''}" data-pkg="${esc(n)}">${esc(n)}</span>`;
const plist = (names, ex) => names.length ? `<div class="plist">${names.map(n => pk(n, ex && ex.has(n))).join('')}</div>` : '<span class="dim">none</span>';

function details(r) {
  if (r.type === 'sec') return secDetails(r.sec);
  if (r.type === 'missing' || r.type === 'mhit') return missingDetails(r.want, r.cat);
  pkgDetails(r.name);
}

function secDetails(s) {
  const st = secStats.get(s.name) || { n: 0, size: 0 };
  const roots = s.items.filter(i => i.pkg).map(i => i.pkg);
  const heavy = [...roots].sort((a, b) => weight(b).own.size - weight(a).own.size).slice(0, 12);
  $side.innerHTML = `<h2>${esc(s.name)}</h2>
    <p class="desc">${s.name === DRIFT
      ? 'Installed, but nothing in .pkgs leads to it. Explicit installs you never added to syssetup, orphans, and their dependencies.'
      : 'Packages listed under this category in .pkgs.'}</p>
    <dl class="kv"><dt>${s.name === DRIFT ? 'roots' : 'listed'}</dt><dd>${s.items.length}</dd>
    ${s.missing ? `<dt>missing</dt><dd class="o-foreign">${s.missing}</dd>` : ''}
    <dt>packages</dt><dd>${st.n} (incl. deps drawn here first)</dd><dt>size</dt><dd>${fmtSize(st.size)}</dd></dl>
    <h3>Pulls in the most (own)</h3>${plist(heavy)}`;
}

function missingDetails(want, cat) {
  const repo = syncOf.get(want);
  $side.innerHTML = `<h2>${esc(want)}</h2>
    <div class="badges"><span class="o-foreign">not installed</span>${repo ? badge(originFor(want, repo)) : ''}</div>
    <p class="desc">Listed in <b>${esc(cat)}</b> but nothing installed provides it.
    ${repo ? `It's available in <b>${esc(repo)}</b>.` : 'It isn\'t in any sync repo: AUR, custom, or renamed/dropped.'}</p>
    <button class="go" data-reveal="${esc(want)}" data-cat="${esc(cat)}">Show in tree</button>`;
}

function pkgDetails(n) {
  const p = P.get(n), w = weight(n);
  const { sec, chain } = pathTo(n);
  const crumbs = [`<span>${esc(sec)}</span>`, ...chain.slice(0, -1).map(x => `<span class="pk link" data-pkg="${esc(x)}">${esc(x)}</span>`)].join(' › ');
  const listed = listedIn.get(n);
  const reasonCls = p.reason === 'orphan' ? 'o-foreign' : p.reason === 'explicit' ? 'o-core' : '';
  const own = [...w.own].sort();
  $side.innerHTML = `<h2>${esc(n)}<span class="ver">${esc(p.version)}</span></h2>
    <div class="badges">${badge(p.origin)}<span class="${reasonCls}">${p.reason}</span>
      ${listed ? `<span class="o-core">listed in ${esc(listed.join(', '))}</span>` : ''}
      ${listed && !p.explicit ? '<span class="o-foreign">marked as dependency</span>' : ''}
      ${sec === DRIFT ? '<span class="o-foreign">drift</span>' : ''}</div>
    <p class="desc">${esc(p.desc)}</p>
    ${p.url && p.url !== 'None' ? `<a href="${esc(p.url)}" target="_blank" rel="noreferrer">${esc(p.url)}</a>` : ''}
    <dl class="kv">
      <dt>size</dt><dd>${fmtSize(p.size)}</dd>
      <dt>installed</dt><dd>${esc(p.first || '—')}</dd>
      <dt>updated</dt><dd>${esc(p.last || '—')}</dd>
      <dt>pulls in</dt><dd>+${w.own.size} own (${fmtSize(own.reduce((a, x) => a + P.get(x).size, 0))}) / ${w.all.size} total</dd>
      <dt>why here</dt><dd>${chain.length > 1 ? crumbs + ' › ' + esc(n) : (listed ? 'listed in .pkgs' : sec === DRIFT ? 'installed by hand / left over' : esc(sec))}</dd>
    </dl>
    <button class="go" data-reveal="${esc(n)}">Show in tree</button>
    <h3>Goes away with it (${own.length})</h3>${plist(own)}
    <h3>Depends on (${p.deps.length})</h3>${plist(p.deps, w.own)}
    <h3>Required by (${p.rdeps.length})</h3>${plist(p.rdeps)}`;
}

// ---- events --------------------------------------------------------------
$list.addEventListener('click', e => {
  const el = e.target.closest('.row[data-i]');
  if (!el) return;
  const i = +el.dataset.i;
  if (e.target.closest('.tw')) toggle(i); else select(i);
});
$list.addEventListener('dblclick', e => {
  const el = e.target.closest('.row[data-i]');
  if (!el) return;
  const r = rows[+el.dataset.i];
  if (r.type === 'hit') reveal(r.name); else if (r.type === 'mhit') reveal(r.want, r.cat); else toggle(+el.dataset.i);
});
$side.addEventListener('click', e => {
  const go = e.target.closest('[data-reveal]');
  if (go) return reveal(go.dataset.reveal, go.dataset.cat);
  const t = e.target.closest('[data-pkg]');
  if (t && P.has(t.dataset.pkg)) pkgDetails(t.dataset.pkg);
});
$('#chips').addEventListener('click', e => {
  const c = e.target.closest('.chip');
  if (!c) return;
  c.classList.toggle('on');
  selIdx = -1; render();
});
$q.addEventListener('input', () => render());
$sort.addEventListener('change', () => { if (isFlat()) render(); });

document.addEventListener('keydown', e => {
  const inInput = document.activeElement === $q;
  if (e.key === '/' && !inInput) { e.preventDefault(); $q.focus(); $q.select(); return; }
  if (e.key === 'Escape') {
    if (isFlat()) { $q.value = ''; document.querySelectorAll('.chip.on').forEach(c => c.classList.remove('on')); render(); }
    else $q.blur();
    return;
  }
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault();
    const n = rows.length;
    if (!n) return;
    const i = selIdx < 0 ? 0 : Math.max(0, Math.min(n - 1, selIdx + (e.key === 'ArrowDown' ? 1 : -1)));
    select(i, true);
    return;
  }
  const r = rows[selIdx];
  if (!r) return;
  if (e.key === 'Enter') {
    e.preventDefault();
    if (r.type === 'hit') reveal(r.name); else if (r.type === 'mhit') reveal(r.want, r.cat); else toggle(selIdx);
    return;
  }
  if (inInput && $q.value) return;
  if (e.key === 'ArrowRight' && expandable(r)) {
    e.preventDefault();
    if (!expanded.has(r.key)) toggle(selIdx); else select(selIdx + 1, true);
  } else if (e.key === 'ArrowLeft' && r.key) {
    e.preventDefault();
    if (expandable(r) && expanded.has(r.key)) return toggle(selIdx);
    const pk = r.key.slice(0, r.key.lastIndexOf('/'));
    const j = r.key.includes('/') ? rows.findIndex(x => x.key === pk) : -1;
    if (j >= 0) select(j, true);
  }
});

render();
if (rows.length) select(0);
})();
</script>
</body></html>
HTML
}

main "$@"
