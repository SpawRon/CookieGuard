// CookieGuard AdBlock — «Скрыть этот элемент».
//
// Правый щелчок по рекламе → «Скрыть этот элемент» → блок подсвечен,
// рядом окошко: сколько таких блоков на странице, крупнее или мельче
// взять, «Скрыть». Правило сохраняется в настройках расширения
// (там же, где «Свои правила скрытия») и действует на этом сайте и
// дальше. Окошко живёт в закрытом теневом DOM: страница его не видит
// и нажать за вас «Скрыть» не может — кнопки слушают только
// настоящие щелчки.

(() => {
  if (self.cgabPicker) return;
  const T = (k, ...a) => { try { return chrome.i18n.getMessage(k, a.map(String)) || k; } catch (e) { return k; } };

  // Меню расширения не сообщает, по какому элементу щёлкнули, —
  // запоминаем это сами. Наружу не уходит.
  let lastCtx = null, lastAt = 0;
  addEventListener('contextmenu', (e) => {
    if (!e.isTrusted) return;
    lastCtx = (e.composedPath && e.composedPath()[0]) || e.target;
    lastAt = Date.now();
  }, true);

  // ---- Как описать элемент так, чтобы правило пережило обновление сайта ----

  // Классы и id вида «root--3XyZ1», «css-1x2y3z», «Kd3x2» сайт
  // перевыпускает с каждой сборкой (Яндекс — именно так). На них
  // правило не строим.
  const randomish = (s) => {
    if (!s || s.length > 48) return true;
    if (s.length <= 2) return true;
    if (/\d{4,}/.test(s)) return true;
    if (/^(css|sc|jsx|emotion|svelte|tw)-/i.test(s)) return true;
    return s.split(/[-_]+/).some(p => p.length >= 4 && /\d/.test(p) && /[a-z]/i.test(p));
  };
  const stateish = (c) => /^(is|has)-|(^|[-_])(active|hover|hovered|focus|focused|selected|open|opened|visible|hidden|loading|loaded|show|shown|inited|init)$/i.test(c) || c === 'i-bem' || c.startsWith('cgab');
  const ATTRS = ['data-testid', 'data-test-id', 'data-test', 'data-qa', 'data-name', 'data-fast-name', 'data-fast-wzrd',
    'data-block', 'data-zone-name', 'data-widget', 'data-ad', 'data-ad-slot', 'data-adv', 'data-banner', 'role', 'aria-label', 'name'];
  const q = (v) => '"' + String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';
  const tagOf = (el) => /^[a-z][a-z0-9-]*$/.test(el.localName) ? el.localName : '*';

  function srcPrefix(u) {
    try {
      const x = new URL(u, location.href);
      if (!/^https?:$/.test(x.protocol)) return '';
      const seg = x.pathname.split('/').filter(Boolean)[0];
      return x.origin + '/' + (seg && seg.length < 24 && !randomish(seg) ? seg + '/' : '');
    } catch (e) { return ''; }
  }

  // Подпись одного узла: тег, устойчивые классы и атрибуты
  function sig(el) {
    const tag = tagOf(el);
    if (el.id && !randomish(el.id) && /^[A-Za-z][\w-]*$/.test(el.id)) return { s: tag + '#' + CSS.escape(el.id), strong: true, id: true };
    const cls = [...el.classList].filter(c => !randomish(c) && !stateish(c)).slice(0, 3);
    const at = [];
    for (const a of ATTRS) {
      const v = el.getAttribute(a);
      if (v === null || v.length > 60 || /\d{4,}/.test(v) || /[\n{}]/.test(v)) continue;
      at.push('[' + a + '=' + q(v) + ']');
      if (at.length >= 2) break;
    }
    const src = el.getAttribute('src');
    if (src && /^(iframe|img|embed|object|video|source)$/.test(tag)) { const p = srcPrefix(src); if (p) at.push('[src^=' + q(p) + ']'); }
    if (tag === 'a') {
      const h = el.getAttribute('href');
      if (h && /\/\/(yabs|an|adfox|ads?|banners?|click)\./i.test(h)) { const p = srcPrefix(h); if (p) at.push('[href^=' + q(p) + ']'); }
    }
    return { s: tag + cls.map(c => '.' + CSS.escape(c)).join('') + at.join(''), strong: !!(cls.length || at.length), id: false };
  }

  const count = (sel) => { const r = self.cgabProc ? self.cgabProc.select(sel) : null; return r ? r : null; };
  // фигурные скобки позволили бы дописать в стиль страницы что угодно;
  // внутри /регулярного выражения/ они безвредны (\d{2})
  const unsafe = (sel) => /[{}\n\r]|\/\*|##/.test(String(sel).replace(/\(\/(?:\\.|[^\\/\n])*\/[imsu]*\)/g, '()'));

  // «Только этот»: путь от устойчивого предка, с номером среди соседей
  function onlyThis(el) {
    const parts = [];
    for (let x = el; x && x !== document.documentElement; x = x.parentElement) {
      const g = sig(x);
      let part = g.s;
      const p = x.parentElement;
      if (!g.id && p) {
        const same = [...p.children].filter(c => c.localName === x.localName);
        if (same.length > 1) part += ':nth-of-type(' + (same.indexOf(x) + 1) + ')';
      }
      parts.unshift(part);
      const sel = parts.join(' > ');
      const r = count(sel);
      if (r && r.length === 1 && r[0] === el) return sel;
      if (parts.length > 12) break;
    }
    return parts.join(' > ');
  }

  // «Все такие»: самая короткая цепочка подписей, которая находит
  // этот элемент и ещё немного похожих, но не полстраницы
  function allLike(el) {
    const chain = [];
    for (let x = el; x && x !== document.body && x !== document.documentElement && chain.length < 5; x = x.parentElement) chain.unshift(sig(x));
    let best = null;
    for (let k = 1; k <= chain.length; k++) {
      const part = chain.slice(chain.length - k);
      if (!part.some(g => g.strong)) continue;
      const sel = part.map(g => g.s).join(' > ');
      const r = count(sel);
      if (!r || r.indexOf(el) < 0) continue;
      if (r.length <= 60) return sel;
      if (!best || r.length < best.n) best = { sel, n: r.length };
    }
    return best ? best.sel : '';
  }

  // Пометка «Реклама» внутри блока — то, что Яндекс не может
  // перемешать: её обязан видеть человек
  const LABEL = /^\s*(реклама|соцреклама|промо|спонсорский материал|партн[её]рский материал|advertisement|sponsored|promoted|ads?)(?![a-zа-яё])/i;
  function findLabel(el) {
    if (!el.querySelectorAll) return null;
    const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    let n, i = 0;
    while ((n = w.nextNode()) && i++ < 4000) {
      const t = n.nodeValue.trim();
      if (t.length < 2 || t.length > 40 || !LABEL.test(t)) continue;
      let p = n.parentElement;
      if (!p) continue;
      // берём самый узкий узел, чей весь текст — это пометка
      while (p.parentElement && p !== el && (p.textContent || '').trim().length > 40) p = p.parentElement;
      if ((p.textContent || '').trim().length > 40) continue;
      return { el: p, word: LABEL.exec(t)[1] };
    }
    for (const x of el.querySelectorAll('[aria-label],[title]')) {
      const v = (x.getAttribute('aria-label') || x.getAttribute('title') || '').trim();
      if (v.length <= 40 && LABEL.test(v)) return { el: x, word: LABEL.exec(v)[1], attr: x.hasAttribute('aria-label') ? 'aria-label' : 'title' };
    }
    return null;
  }

  function withLabel(el) {
    const L = findLabel(el);
    if (!L) return null;
    let depth = 0;
    for (let x = L.el; x && x !== el; x = x.parentElement) depth++;
    const word = L.word.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&');
    const g = sig(L.el);
    let sel;
    if (L.attr) sel = tagOf(L.el) + '[' + L.attr + '^=' + q(L.word) + ' i]';
    // только сама пометка («Реклама», «Реклама · 18+»), а не письмо
    // с темой «Реклама на ТВ» и не строка «Реклама · 18+ Кредит за минуту»
    else sel = g.s + ':has-text(/^\\s*' + word + '(?:\\s*[·•|]\\s*\\S+)?\\s*$/i)';
    if (depth) sel += ':upward(' + depth + ')';
    return { sel, word: L.word };
  }

  // Откуда грузится реклама в этом блоке: рамка или картинка с чужого
  // рекламного сервера. Такой сервер можно ещё и не пускать в сеть.
  function adSource(el) {
    const cand = [el, ...el.querySelectorAll('iframe,img,embed,object')].slice(0, 40);
    for (const x of cand) {
      const u = x.getAttribute && (x.getAttribute('src') || '');
      if (!u) continue;
      let h = '';
      try { h = new URL(u, location.href).hostname; } catch (e) { continue; }
      if (!h || h === location.hostname) continue;
      const adish = /(^|\.)(yabs|an|adfox|ads?|adv|banners?|bs|adserver|doubleclick|googlesyndication|ad[a-z]{0,8}\d*)\./i.test(h);
      if (x.localName === 'iframe' || adish) return h;
    }
    return '';
  }

  // ---- Окошко ----
  let ui = null;

  function close() {
    if (!ui) return;
    removeEventListener('scroll', ui.repaint, true);
    removeEventListener('resize', ui.repaint, true);
    removeEventListener('keydown', ui.onKey, true);
    ui.host.remove();
    ui = null;
  }

  function open(target) {
    close();
    const host = document.createElement('div');
    host.setAttribute('data-cgab-picker', '');
    host.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483647;';
    const root = host.attachShadow({ mode: 'closed' });
    root.innerHTML = `
<style>
  :host { all: initial; }
  [hidden] { display: none !important; }
  * { box-sizing: border-box; font-family: "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif; }
  .veil { position: fixed; inset: 0; cursor: crosshair; }
  .box { position: fixed; pointer-events: none; border: 2px solid #ff5c7a; background: rgba(255,92,122,.14); border-radius: 3px; }
  .box.main { border-color: #6d5bf0; background: rgba(109,91,240,.16); }
  .hover { position: fixed; pointer-events: none; border: 1px dashed #6d5bf0; background: rgba(109,91,240,.10); }
  .panel { position: fixed; right: 16px; bottom: 16px; width: 360px; background: #12141c; color: #e8eaf2;
           border: 1px solid #2a2e3b; border-radius: 10px; padding: 14px; font-size: 13px; line-height: 1.4;
           box-shadow: 0 8px 28px rgba(0,0,0,.45); cursor: default; }
  .panel.left { right: auto; left: 16px; }
  .head { display: flex; align-items: center; justify-content: space-between; margin-bottom: 6px; }
  .title { font-weight: 600; font-size: 14px; }
  .x { background: none; border: 0; color: #9aa0b4; font-size: 18px; cursor: pointer; padding: 0 4px; }
  .what { color: #9aa0b4; font-size: 12px; margin-bottom: 10px; word-break: break-word; }
  .row { display: flex; gap: 6px; margin-bottom: 10px; }
  button.b { flex: 1; background: #1c2030; color: #e8eaf2; border: 1px solid #2a2e3b; border-radius: 6px;
             padding: 6px 8px; font-size: 12px; cursor: pointer; }
  button.b:hover { border-color: #6d5bf0; }
  button.b:disabled { opacity: .4; cursor: default; }
  .opt { display: flex; align-items: flex-start; gap: 8px; padding: 6px 8px; border: 1px solid #2a2e3b;
         border-radius: 6px; margin-bottom: 6px; cursor: pointer; }
  .opt.on { border-color: #6d5bf0; background: #181a29; }
  .opt input { margin: 2px 0 0; accent-color: #6d5bf0; }
  .opt .n { margin-left: auto; color: #9aa0b4; font-variant-numeric: tabular-nums; white-space: nowrap; }
  .opt small { display: block; color: #9aa0b4; }
  textarea { width: 100%; height: 52px; resize: vertical; background: #0b0d14; color: #cfd3e3; border: 1px solid #2a2e3b;
             border-radius: 6px; padding: 6px 8px; font: 11px/1.35 Consolas, "Cascadia Mono", monospace; margin: 4px 0 6px; }
  textarea.bad { border-color: #ff5c7a; }
  .note { font-size: 12px; color: #9aa0b4; margin-bottom: 8px; }
  .warn { color: #f5b14c; }
  label.chk { display: flex; gap: 8px; align-items: center; font-size: 12px; margin-bottom: 10px; cursor: pointer; }
  label.chk input { accent-color: #6d5bf0; }
  .go { display: flex; gap: 8px; }
  .go .main { flex: 2; background: #6d5bf0; border-color: #6d5bf0; color: #fff; font-weight: 600; padding: 8px; }
  .go .main:hover { background: #7b6bf3; }
  .go .b { padding: 8px; }
  .hint { position: fixed; left: 50%; top: 14px; transform: translateX(-50%); background: #12141c; color: #e8eaf2;
          border: 1px solid #2a2e3b; border-radius: 8px; padding: 8px 14px; font-size: 13px; pointer-events: none;
          box-shadow: 0 6px 20px rgba(0,0,0,.4); }
  .toast { position: fixed; right: 16px; bottom: 16px; background: #12141c; color: #e8eaf2; border: 1px solid #2a2e3b;
           border-radius: 10px; padding: 10px 12px; font-size: 13px; display: flex; gap: 12px; align-items: center;
           box-shadow: 0 8px 28px rgba(0,0,0,.45); }
  .toast button { background: none; border: 0; color: #a99bff; cursor: pointer; font-size: 13px; padding: 0; }
</style>
<div class="veil"></div>
<div class="layer"></div>
<div class="hint" hidden></div>
<div class="panel" hidden>
  <div class="head"><span class="title"></span><button class="x" title="Esc">×</button></div>
  <div class="what"></div>
  <div class="row"><button class="b up"></button><button class="b down"></button></div>
  <div class="opts"></div>
  <textarea spellcheck="false"></textarea>
  <div class="note"></div>
  <label class="chk" hidden><input type="checkbox"><span></span></label>
  <div class="go"><button class="b main"></button><button class="b cancel"></button></div>
</div>`;
    const $ = (s) => root.querySelector(s);
    const veil = $('.veil'), layer = $('.layer'), panel = $('.panel'), hint = $('.hint');
    const ta = $('textarea'), opts = $('.opts'), note = $('.note'), chk = $('label.chk');
    $('.title').textContent = T('pickTitle');
    $('.up').textContent = '↑ ' + T('pickBigger');
    $('.down').textContent = '↓ ' + T('pickSmaller');
    $('.main').textContent = T('pickHide');
    $('.cancel').textContent = T('pickCancel');
    hint.textContent = T('pickHint');

    const st = { chain: [], level: 0, sel: '', variants: [], choice: 0, matches: [], hover: null, src: '' };
    ui = { host, root };

    const pageEl = (x, y) => {
      for (const e of document.elementsFromPoint(x, y)) {
        if (e === host) continue;
        if (e === document.documentElement || e === document.body) return null;
        return e;
      }
      return null;
    };

    const boxFor = (el, cls) => {
      const r = el.getBoundingClientRect();
      if (r.width < 1 || r.height < 1) return null;
      const d = document.createElement('div');
      d.className = cls;
      d.style.cssText = `left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px`;
      return d;
    };

    const paint = () => {
      layer.textContent = '';
      if (st.hover && !st.chain.length) { const b = boxFor(st.hover, 'hover'); if (b) layer.appendChild(b); }
      const cur = st.chain[st.level];
      let n = 0;
      for (const el of st.matches) {
        if (n++ > 300) break;
        const b = boxFor(el, el === cur ? 'box main' : 'box');
        if (b) layer.appendChild(b);
      }
      if (cur && !st.matches.includes(cur)) { const b = boxFor(cur, 'box main'); if (b) layer.appendChild(b); }
      if (cur) {
        const r = cur.getBoundingClientRect();
        panel.classList.toggle('left', r.right > innerWidth - 400 && r.bottom > innerHeight - 380 && r.left > 380);
      }
    };
    let raf = 0;
    ui.repaint = () => { if (!raf) raf = requestAnimationFrame(() => { raf = 0; paint(); }); };
    addEventListener('scroll', ui.repaint, true);
    addEventListener('resize', ui.repaint, true);

    const describe = (el) => {
      const r = el.getBoundingClientRect();
      const t = (el.textContent || '').replace(/\s+/g, ' ').trim();
      return tagOf(el) + ' · ' + Math.round(r.width) + '×' + Math.round(r.height) + (t ? ' · «' + (t.length > 60 ? t.slice(0, 60) + '…' : t) + '»' : '');
    };

    const setSel = (sel, fromUser) => {
      st.sel = sel;
      if (!fromUser) ta.value = sel;
      const r = sel ? count(sel) : null;
      ta.classList.toggle('bad', !r || unsafe(sel));
      st.matches = r || [];
      const n = st.matches.length;
      const host = location.hostname.replace(/^www\./, '');
      note.innerHTML = '';
      const a = document.createElement('span');
      a.textContent = T('pickWhere', host);
      note.appendChild(a);
      if (n > 40) {
        const w = document.createElement('div');
        w.className = 'warn';
        w.textContent = T('pickMany', n);
        note.appendChild(w);
      }
      if (self.cgabPage && self.cgabPage.isOff()) {
        const w = document.createElement('div');
        w.className = 'warn';
        w.textContent = T('pickSiteOff');
        note.appendChild(w);
      }
      $('.main').textContent = n ? T('pickHideN', n) : T('pickHide');
      $('.main').disabled = !n || ta.classList.contains('bad');
      paint();
    };

    const variantsFor = (el) => {
      const v = [];
      const lab = withLabel(el);
      if (lab) v.push({ sel: lab.sel, name: T('pickLabel', lab.word), sub: T('pickLabelSub') });
      const like = allLike(el);
      if (like) v.push({ sel: like, name: T('pickLike'), sub: '' });
      const one = onlyThis(el);
      if (one && one !== like) v.push({ sel: one, name: T('pickOne'), sub: '' });
      return v;
    };

    const renderVariants = () => {
      opts.textContent = '';
      st.variants.forEach((v, i) => {
        const r = count(v.sel);
        const lab = document.createElement('label');
        lab.className = 'opt' + (i === st.choice ? ' on' : '');
        const inp = document.createElement('input');
        inp.type = 'radio'; inp.name = 'v'; inp.checked = i === st.choice;
        const txt = document.createElement('span');
        txt.textContent = v.name;
        if (v.sub) { const s = document.createElement('small'); s.textContent = v.sub; txt.appendChild(s); }
        const n = document.createElement('span');
        n.className = 'n';
        n.textContent = r ? String(r.length) : '—';
        lab.append(inp, txt, n);
        lab.addEventListener('click', (e) => {
          if (!e.isTrusted) return;
          st.choice = i;
          renderVariants();
          setSel(v.sel);
        });
        opts.appendChild(lab);
      });
    };

    const focusLevel = () => {
      const el = st.chain[st.level];
      $('.what').textContent = describe(el);
      $('.up').disabled = !st.chain[st.level + 1];
      $('.down').disabled = st.level === 0;
      st.variants = variantsFor(el);
      // по умолчанию — «с пометкой», если она есть; иначе «все такие»
      st.choice = 0;
      renderVariants();
      setSel(st.variants.length ? st.variants[0].sel : '');
      st.src = adSource(el);
      chk.hidden = !st.src;
      chk.querySelector('input').checked = false;
      chk.querySelector('span').textContent = T('pickBlockSrc', st.src);
    };

    const select = (el) => {
      st.chain = [];
      for (let x = el; x && x !== document.body && x !== document.documentElement; x = x.parentElement) st.chain.push(x);
      if (!st.chain.length) return;
      st.level = 0;
      hint.hidden = true;
      panel.hidden = false;
      focusLevel();
    };

    // наведение и щелчок по странице — выбрать другой элемент
    veil.addEventListener('mousemove', (e) => {
      if (st.chain.length) return;
      st.hover = pageEl(e.clientX, e.clientY);
      ui.repaint();
    });
    veil.addEventListener('click', (e) => {
      if (!e.isTrusted) return;
      e.preventDefault(); e.stopPropagation();
      const el = pageEl(e.clientX, e.clientY);
      if (el) select(el);
    });
    // колесо мыши — прокрутить то, что под указателем (у почты это не вся страница)
    veil.addEventListener('wheel', (e) => {
      let x = pageEl(e.clientX, e.clientY);
      for (; x && x !== document.body && x !== document.documentElement; x = x.parentElement) {
        const o = getComputedStyle(x).overflowY;
        if ((o === 'auto' || o === 'scroll') && x.scrollHeight > x.clientHeight + 1) { x.scrollBy(e.deltaX, e.deltaY); ui.repaint(); return; }
      }
      scrollBy(e.deltaX, e.deltaY);
    }, { passive: true });
    veil.addEventListener('contextmenu', (e) => { e.preventDefault(); close(); });

    $('.up').addEventListener('click', (e) => { if (e.isTrusted && st.chain[st.level + 1]) { st.level++; focusLevel(); } });
    $('.down').addEventListener('click', (e) => { if (e.isTrusted && st.level > 0) { st.level--; focusLevel(); } });
    $('.x').addEventListener('click', (e) => { if (e.isTrusted) close(); });
    $('.cancel').addEventListener('click', (e) => { if (e.isTrusted) close(); });
    ta.addEventListener('input', (e) => { if (e.isTrusted) setSel(ta.value.trim(), true); });

    const save = async () => {
      if (!st.sel || !st.matches.length || $('.main').disabled) return;
      const sel = st.sel;
      const block = chk.hidden || !chk.querySelector('input').checked ? '' : st.src;
      let res = null;
      try { res = await chrome.runtime.sendMessage({ t: 'add-rule', sel, block }); } catch (err) { }
      if (!res || !res.ok) { note.textContent = T('pickFailed'); note.className = 'note warn'; return; }
      if (self.cgabPage) self.cgabPage.add(sel);
      toast(res.line, sel, block);
    };
    $('.main').addEventListener('click', (e) => { if (e.isTrusted) save(); });
    // фокус в закрытом теневом DOM снаружи не виден — следим сами
    let typing = false;
    ta.addEventListener('focus', () => { typing = true; });
    ta.addEventListener('blur', () => { typing = false; });

    ui.onKey = (e) => {
      if (!e.isTrusted) return;
      if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); return; }
      if (!st.chain.length) return;
      if (typing) return;
      if (e.key === 'Enter') { e.preventDefault(); save(); }
      if (e.key === 'ArrowUp' && st.chain[st.level + 1]) { e.preventDefault(); st.level++; focusLevel(); }
      if (e.key === 'ArrowDown' && st.level > 0) { e.preventDefault(); st.level--; focusLevel(); }
    };
    addEventListener('keydown', ui.onKey, true);

    // «Скрыто · Отменить» на несколько секунд
    const toast = (line, sel, block) => {
      veil.remove(); layer.remove(); panel.remove(); hint.remove();
      const t = document.createElement('div');
      t.className = 'toast';
      const s = document.createElement('span');
      s.textContent = T('pickDone');
      const u = document.createElement('button');
      u.textContent = T('pickUndo');
      u.addEventListener('click', async (e) => {
        if (!e.isTrusted) return;
        try { await chrome.runtime.sendMessage({ t: 'del-rule', line, block }); } catch (err) { }
        if (self.cgabPage) self.cgabPage.remove(sel);
        close();
      });
      t.append(s, u);
      root.appendChild(t);
      host.style.inset = 'auto';
      host.style.right = '0'; host.style.bottom = '0';
      host.style.width = '1px'; host.style.height = '1px';
      host.style.overflow = 'visible';
      setTimeout(close, 7000);
    };

    (document.body || document.documentElement).appendChild(host);
    if (target) select(target);
    else hint.hidden = false;
  }

  // элемент в теневом DOM страницы — берём его хозяина: CSS внутрь не проходит
  function lightOf(n) {
    if (n && n.nodeType === 3) n = n.parentElement;
    while (n && n.getRootNode && n.getRootNode() instanceof ShadowRoot) n = n.getRootNode().host;
    return n && n.nodeType === 1 ? n : null;
  }

  chrome.runtime.onMessage.addListener((m, sender, reply) => {
    if (!m || typeof m !== 'object') return false;
    if (m.t === 'pick') {
      if (window !== window.top && !m.here) return false;
      const fresh = lastCtx && Date.now() - lastAt < 20000 && !m.hover;
      const el = fresh ? lightOf(lastCtx) : null;
      lastCtx = null;
      open(el && el !== document.body && el !== document.documentElement ? el : null);
      reply({ ok: true });
      return false;
    }
    if (m.t === 'pick-frame' && window === window.top) {
      // щёлкнули внутри рамки: здесь сама рамка — элемент страницы
      let el = null;
      const want = String(m.frameUrl || '').split('#')[0];
      if (want && !/^about:/.test(want)) {
        for (const f of document.querySelectorAll('iframe,frame')) {
          try { if (new URL(f.src, location.href).href.split('#')[0] === want) { el = f; break; } } catch (e) { }
        }
      }
      open(el);
      reply({ ok: true, found: !!el });
      return false;
    }
    return false;
  });

  self.cgabPicker = { open };
})();
