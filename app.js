'use strict';

const DD = 'https://ddragon.leagueoflegends.com/cdn';
const OPGG_IMG = 'https://opgg-static.akamaized.net/meta/images/lol';
const app = document.getElementById('app');
const state = { meta: {}, champs: [], descs: {}, cache: {} };

// ---------- per-device prefs (favorites / hidden) ----------
const store = {
  get(k) { try { return JSON.parse(localStorage.getItem(k)) || []; } catch { return []; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* private mode */ } },
};
const favs = () => new Set(store.get('mayhem.favs'));
// Collapsed tier groups (default: T4 Weak and T5 Avoid closed).
const collapsed = () => { try { const v = localStorage.getItem('mayhem.collapsed'); return new Set(v ? JSON.parse(v) : [4, 5]); } catch { return new Set([4, 5]); } };
const hidden = () => new Set(store.get('mayhem.hidden'));
function toggle(key, slug) {
  const s = new Set(store.get(key));
  s.has(slug) ? s.delete(slug) : s.add(slug);
  store.set(key, [...s]);
}

// ---------- helpers ----------
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const tierBadge = t => t ? `<span class="tb t${t}" title="Blitz tier ${t} (1 = best)">T${t}</span>` : '';
const champIcon = id => `${DD}/${state.meta.ddragon}/img/champion/${id}.png`;
function itemImg(it, cls = '') {
  const v = state.meta.ddragon;
  // Data Dragon first; Mayhem-only items (e.g. 22xxxx) fall back to op.gg's CDN.
  return `<span class="it ${cls}" title="${esc(it.name)}">${it.tier ? tierBadge(it.tier) : ''}
    <img loading="lazy" alt="${esc(it.name)}" src="${DD}/${v}/img/item/${it.id}.png"
      onerror="this.onerror=null;this.src='${OPGG_IMG}/${v}/item/${it.id}.png'">
    ${it.count > 1 ? `<span class="cnt">${it.count}</span>` : ''}</span>`;
}
const itemRow = (items, arrows) =>
  `<div class="row">${items.map(itemImg).join(arrows ? '<span class="arrow">›</span>' : '')}</div>`;

async function getJSON(url) {
  const r = await fetch(url, { cache: 'no-cache' });
  if (!r.ok) throw new Error(`${url}: ${r.status}`);
  return r.json();
}

// ---------- home ----------
function renderHome(q = '') {
  const fav = favs(), hid = hidden();
  const ql = q.trim().toLowerCase();
  const match = c => !ql || c.name.toLowerCase().includes(ql) || c.slug.includes(ql);
  const tile = c => `<a class="tile" href="#/${c.slug}">${tierBadge(c.tier)}
      <img loading="lazy" src="${champIcon(c.id)}" alt=""><span class="name">${esc(c.name)}</span></a>`;
  const favList = state.champs.filter(c => fav.has(c.slug) && match(c));
  const rest = state.champs.filter(c => !fav.has(c.slug) && !hid.has(c.slug) && match(c));
  const hidList = state.champs.filter(c => hid.has(c.slug));

  // Collapsible sections; searching opens them all so matches aren't hidden.
  const shut = new Set(store.get('mayhem.homeClosed'));
  const sec = (key, title, body) => `<details class="sec" data-sec="${key}" ${ql || !shut.has(key) ? 'open' : ''}>
      <summary><h2>${title}</h2></summary>${body}</details>`;

  app.innerHTML = `
    <input id="q" class="search" type="search" placeholder="Search champion…" value="${esc(q)}" autocomplete="off">
    ${favList.length ? sec('favs', `★ Favorites <span class="muted">(${favList.length})</span>`,
      `<div class="grid">${favList.map(tile).join('')}</div>`) : ''}
    ${sec('all', `${ql ? 'Results' : 'All champions'} <span class="muted">(${rest.length})</span>`,
      `<div class="grid">${rest.map(tile).join('') || '<span class="muted">No match.</span>'}</div>`)}
    ${hidList.length ? sec('hidden', `Hidden <span class="muted">(${hidList.length})</span>`, `
      <div class="hidden-list">${hidList.map(c => `<button class="chip" data-unhide="${c.slug}">${esc(c.name)} ✕</button>`).join('')}</div>
      <p class="muted" style="font-size:13px;margin:12px 0 0">Hiding only affects this device. To also stop updating them,
        paste this into <code>config.json</code> (or send it to Claude):</p>
      <textarea class="code" rows="4" readonly>${esc(JSON.stringify({ exclude: hidList.map(c => c.slug).sort(), delay: 1.0, pool: 'KIWI' }, null, 2))}</textarea>`) : ''}
  `;
  app.querySelectorAll('details.sec').forEach(dt => dt.addEventListener('toggle', () => {
    if (ql) return;  // don't remember sections that search forced open
    const c = new Set(store.get('mayhem.homeClosed'));
    dt.open ? c.delete(dt.dataset.sec) : c.add(dt.dataset.sec);
    store.set('mayhem.homeClosed', [...c]);
  }));
  const input = document.getElementById('q');
  input.addEventListener('input', () => {
    const pos = input.selectionStart;
    renderHome(input.value);
    const again = document.getElementById('q');
    again.focus(); again.setSelectionRange(pos, pos);
  });
  input.addEventListener('keydown', e => {
    if (e.key === 'Enter') {
      const first = [...state.champs].filter(c => match(c) && !hid.has(c.slug))[0];
      if (first) location.hash = `#/${first.slug}`;
    }
  });
  app.querySelectorAll('[data-unhide]').forEach(b => b.onclick = () => { toggle('mayhem.hidden', b.dataset.unhide); renderHome(input.value); });
}

// ---------- champion ----------
function augRow(a) {
  return `<div class="aug ${a.rarity || ''}" data-rarity="${a.rarity || ''}">
    <img loading="lazy" src="${esc(a.icon)}" alt=""
      ${a.icon2 ? `onerror="this.onerror=null;this.src='${esc(a.icon2)}'"` : ''}>
    <div class="body">
      <div class="nm">${esc(a.name)} ${tierBadge(a.tier)}
        ${a.rarity ? `<span class="rar ${a.rarity}">${a.rarity[0].toUpperCase() + a.rarity.slice(1)}</span>` : ''}
        <span class="og" title="op.gg's order among ${esc(a.rarity || 'all')} augments for this champion (overall #${a.rank})">op.gg #${a.rrank || a.rank}</span></div>
      ${state.descs[a.name] ? `<div class="desc">${esc(state.descs[a.name])}</div>` : ''}
    </div></div>`;
}

const byName = (x, y) => x.name.localeCompare(y.name);
const byTier = (x, y) => (x.tier || 9) - (y.tier || 9);
const SORTS = {
  tier: { label: 'Best', fn: (x, y) => byTier(x, y) || x.rank - y.rank },
  rarity: { label: 'Rarity', fn: (x, y) => (RAR[y.rarity] || 0) - (RAR[x.rarity] || 0) || byTier(x, y) || x.rank - y.rank },
  name: { label: 'A–Z', fn: (x, y) => x.name.localeCompare(y.name) },
};
const RAR = { prismatic: 3, gold: 2, silver: 1 };
const TIER_NAME = { 1: 'Best', 2: 'Strong', 3: 'Okay', 4: 'Weak', 5: 'Avoid' };
const augShow = () => (innerWidth >= 1400 ? 45 : innerWidth >= 900 ? 30 : 20);

function renderChamp(d) {
  // Only augments Blitz has rated for this champion; unrated ones are hidden.
  const augs = d.augments.filter(a => a.tier);
  const fav = favs().has(d.slug), hid = hidden().has(d.slug);
  let sort = 'tier';
  try { const s = localStorage.getItem('mayhem.sort3'); if (SORTS[s]) sort = s; } catch { /* ignore */ }

  app.innerHTML = `<div class="champ">
    <div class="c-head">
    <a class="back" href="#/">‹ All champions</a>
    <div class="hero">
      <img src="${champIcon(d.id)}" alt="">
      <div>
        <h1>${esc(d.name)}</h1>
        <div class="sub">${d.tier ? `Mayhem ${tierBadge(d.tier)}` : ''}<span>Patch ${esc(d.patch || '?')}</span><span>· ${esc(d.updated)}</span></div>
      </div>
      <div class="actions">
        <button class="iconbtn ${fav ? 'on' : ''}" id="fav" title="Favorite">${fav ? '★' : '☆'}</button>
        <button class="iconbtn ${hid ? 'on' : ''}" id="hide" title="Hide from list">${hid ? 'Unhide' : 'Hide'}</button>
      </div>
    </div>
    </div>

    <div class="card c-augs">
      <h3>Augments <span class="muted">${augs.length} · grouped by Blitz tier · op.gg # breaks ties</span></h3>
      <input id="aq" class="search sm" type="search" placeholder="Search augments…" autocomplete="off">
      <div class="filters"><span class="flbl">Sort</span>${Object.entries(SORTS).map(([k, v]) =>
        `<button class="chip ${k === sort ? 'on' : ''}" data-s="${k}">${v.label}</button>`).join('')}</div>
      <div class="filters"><span class="flbl">Show</span>${['all', 'prismatic', 'gold', 'silver'].map((r, i) =>
        `<button class="chip ${i ? '' : 'on'}" data-f="${r}">${r[0].toUpperCase() + r.slice(1)}</button>`).join('')}</div>
      <div id="augs"></div>
      <button class="more" id="augmore"></button>
    </div>

    <div class="c-side">
    <div class="card">
      <details id="coredet" ${store.get('mayhem.coreClosed').length ? '' : 'open'}>
      <summary><h3>Core build <span class="muted">op.gg #1</span></h3></summary>
      ${d.core[0] ? itemRow(d.core[0], true) : '<span class="muted">No data</span>'}
      <div class="lbl" style="margin-top:12px">Boots</div>${itemRow(d.boots)}
      </details>
    </div>

    <p class="legend">${[1, 2, 3, 4, 5].map(tierBadge).join('')} Blitz Mayhem tier, 1 = best ·
      <a href="https://op.gg/lol/modes/aram-mayhem/${d.slug}/augments" target="_blank" rel="noopener">op.gg</a> ·
      <a href="https://blitz.gg/lol/champions/${d.id}/aram-mayhem" target="_blank" rel="noopener">Blitz</a></p>
    </div>
  </div>`;

  // op.gg's order within each rarity (a roll offers 3 of the same rarity).
  const seen = {};
  [...augs].sort((x, y) => x.rank - y.rank).forEach(a => {
    const r = a.rarity || '?'; a.rrank = (seen[r] = (seen[r] || 0) + 1);
  });
  let filter = 'all', expanded = false, q = '';
  const box = document.getElementById('augs'), more = document.getElementById('augmore');
  function drawAugs() {
    const ql = q.trim().toLowerCase();
    const list = augs
      .filter(a => filter === 'all' || a.rarity === filter)
      .filter(a => !ql || a.name.toLowerCase().includes(ql) || (state.descs[a.name] || '').toLowerCase().includes(ql))
      .sort(SORTS[sort].fn);
    const grouped = sort === 'tier';
    // Tier view shows every augment, in collapsible groups; other sorts page by augShow().
    const shown = grouped || expanded || ql ? list : list.slice(0, augShow());
    const counts = {};
    shown.forEach(a => { counts[a.tier] = (counts[a.tier] || 0) + 1; });
    const closed = ql ? new Set() : collapsed();  // searching opens every group
    let last = 0;
    box.innerHTML = shown.map(a => {
      const t = a.tier, head = grouped && t !== last;
      last = t;
      if (!grouped) return augRow(a);
      const h = head ? `<button class="tgroup ${closed.has(t) ? 'closed' : ''}" data-t="${t}">
        <span class="caret">${closed.has(t) ? '▸' : '▾'}</span>${tierBadge(t)} ${TIER_NAME[t]} <span class="tcount">${counts[t]}</span></button>` : '';
      return h + (closed.has(t) ? '' : augRow(a));
    }).join('') || '<span class="muted">None.</span>';
    more.hidden = grouped || (shown.length === list.length && !expanded);
    more.textContent = expanded ? 'Show fewer' : `Show all ${list.length}`;
  }
  drawAugs();
  more.onclick = () => { expanded = !expanded; drawAugs(); };
  box.onclick = e => {
    const g = e.target.closest('.tgroup');
    if (g) {
      const c = collapsed(), t = +g.dataset.t;
      c.has(t) ? c.delete(t) : c.add(t);
      store.set('mayhem.collapsed', [...c]);
      return drawAugs();
    }
    const a = e.target.closest('.aug'); if (a) a.classList.toggle('open');
  };
  document.getElementById('aq').addEventListener('input', e => { q = e.target.value; drawAugs(); });
  app.querySelectorAll('[data-f]').forEach(b => b.onclick = () => {
    filter = b.dataset.f; expanded = false;
    app.querySelectorAll('[data-f]').forEach(x => x.classList.toggle('on', x === b));
    drawAugs();
  });
  app.querySelectorAll('[data-s]').forEach(b => b.onclick = () => {
    sort = b.dataset.s; expanded = false;
    try { localStorage.setItem('mayhem.sort3', sort); } catch { /* ignore */ }
    app.querySelectorAll('[data-s]').forEach(x => x.classList.toggle('on', x === b));
    drawAugs();
  });
  document.getElementById('coredet').addEventListener('toggle', e => store.set('mayhem.coreClosed', e.target.open ? [] : [1]));
  // Update just the buttons so augment search/sort/filter state survives.
  const favBtn = document.getElementById('fav'), hideBtn = document.getElementById('hide');
  favBtn.onclick = () => {
    toggle('mayhem.favs', d.slug);
    const on = favs().has(d.slug);
    favBtn.classList.toggle('on', on); favBtn.textContent = on ? '★' : '☆';
  };
  hideBtn.onclick = () => {
    toggle('mayhem.hidden', d.slug);
    const on = hidden().has(d.slug);
    hideBtn.classList.toggle('on', on); hideBtn.textContent = on ? 'Unhide' : 'Hide';
  };
}

// ---------- routing ----------
async function route() {
  const slug = decodeURIComponent(location.hash.replace(/^#\/?/, '')).toLowerCase();
  window.scrollTo(0, 0);
  if (!slug) return renderHome();
  try {
    const d = state.cache[slug] || (state.cache[slug] = await getJSON(`data/champ/${slug}.json`));
    d.slug = slug;
    document.title = `${d.name} · Mayhem Builds`;
    renderChamp(d);
  } catch (e) {
    app.innerHTML = `<p class="pad">No data for “${esc(slug)}”. <a href="#/">Back</a></p>`;
  }
}

(async function init() {
  try {
    [state.meta, state.champs, state.descs] = await Promise.all(
      [getJSON('data/meta.json'), getJSON('data/champions.json'), getJSON('data/augments.json').catch(() => ({}))]);
  } catch (e) {
    app.innerHTML = `<p class="pad">Couldn't load data: ${esc(e.message)}</p>`;
    return;
  }
  const m = state.meta;
  document.getElementById('meta').innerHTML = `Patch ${esc(m.patch || '?')}<br>updated ${esc((m.lastRun || '').split(' ')[0])}`;
  window.addEventListener('hashchange', () => { document.title = 'Mayhem Builds'; route(); });
  // Type anywhere to search: augments on a champion page, champions on the home page.
  document.addEventListener('keydown', e => {
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    const el = document.activeElement, typing = el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA');
    const box = document.getElementById('aq') || document.getElementById('q');
    if (!box) return;
    if (e.key === 'Escape' && box.value) {
      box.value = ''; box.dispatchEvent(new Event('input')); box.blur(); return;
    }
    if (typing || e.key.length !== 1 || e.key === ' ') return;
    box.focus();  // the key press then lands in the box
  });
  route();
})();
