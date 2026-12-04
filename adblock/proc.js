// CookieGuard AdBlock — «умные» правила скрытия.
//
// Обычный CSS не умеет «блок, внутри которого написано „Реклама“» или
// «подняться на два уровня вверх». Яндекс этим и пользуется: имена
// классов у него меняются с каждым выпуском, неизменна только пометка
// «Реклама». Списки RuAdList и AdGuard описывают такие блоки особыми
// приставками (:has-text, :upward, :matches-path...), а здесь они
// исполняются. Код только ищет элементы на странице и прячет их; он
// ничего не читает наружу, не сохраняет и не отправляет.

(() => {
  if (self.cgabProc) return;

  // приставки, которые понимает этот код; остальные правило отбрасывают
  const OPS = new Set([
    '-abp-has', 'has', '-abp-contains', 'has-text', 'contains', 'upward', 'nth-ancestor',
    'matches-path', 'remove', 'min-text-length', 'matches-css', 'matches-css-before',
    'matches-css-after', 'matches-attr', 'style', 'not'
  ]);
  const NATIVE_TOO = new Set(['has', 'not']);   // эти бывают и обычным CSS
  const PROC_RX = /:(-abp-has|-abp-contains|has-text|contains|upward|nth-ancestor|matches-path|remove|min-text-length|matches-css(?:-before|-after)?|matches-attr|style|xpath|-abp-properties|watch-attr|others|if-not|if|remove-attr|remove-class)\(/;

  const isProc = (sel) => PROC_RX.test(sel);

  // Закрывающая скобка с учётом вложенных скобок, кавычек и /регулярок/
  function closing(s, i) {
    let depth = 0, q = '';
    for (; i < s.length; i++) {
      const c = s[i];
      if (q) { if (c === '\\') i++; else if (c === q) q = ''; continue; }
      if (c === '\\') { i++; continue; }
      if (c === '"' || c === "'") { q = c; continue; }
      if (c === '(') depth++;
      else if (c === ')') { depth--; if (depth === 0) return i; }
    }
    return -1;
  }

  // Строка правила → шаги: { css } или { op, arg }. null — не разобрать.
  function parse(sel) {
    sel = String(sel || '').trim();
    if (!sel) return null;
    const steps = [];
    let css = '', i = 0, q = '', br = 0;
    while (i < sel.length) {
      const c = sel[i];
      if (q) { css += c; if (c === '\\') { css += sel[i + 1] || ''; i += 2; continue; } if (c === q) q = ''; i++; continue; }
      if (c === '"' || c === "'") { q = c; css += c; i++; continue; }
      if (c === '[') br++;
      if (c === ']') br--;
      if (c === ':' && br === 0 && sel[i + 1] !== ':') {
        const m = /^:([-a-z]+)\(/.exec(sel.slice(i));
        if (m && OPS.has(m[1])) {
          const open = i + m[0].length - 1;
          const end = closing(sel, open);
          if (end < 0) return null;
          const arg = sel.slice(open + 1, end);
          if (NATIVE_TOO.has(m[1]) && !isProc(arg)) { css += sel.slice(i, end + 1); i = end + 1; continue; }
          if (css.trim()) steps.push({ css: css.trim(), lead: /^\s/.test(css) });
          css = '';
          const op = m[1] === '-abp-has' ? 'has' : (m[1] === '-abp-contains' || m[1] === 'contains') ? 'has-text' : m[1] === 'nth-ancestor' ? 'upward' : m[1];
          let a = arg;
          if (op === 'has' || op === 'not') { a = parse(arg); if (!a) return null; }
          steps.push({ op, arg: a });
          i = end + 1;
          continue;
        }
        if (m && PROC_RX.test(':' + m[1] + '(')) return null;   // приставка, которую мы не исполняем
      }
      css += c; i++;
    }
    if (css.trim()) steps.push({ css: css.trim(), lead: /^\s/.test(css) });
    // :style() — только последним шагом
    for (let k = 0; k < steps.length - 1; k++) if (steps[k].op === 'style') return null;
    return steps.length ? steps : null;
  }

  function textTest(arg) {
    arg = String(arg).trim();
    const m = /^\/(.*)\/([imsu]*)$/.exec(arg);
    if (m) { try { const rx = new RegExp(m[1], m[2]); return (t) => rx.test(t); } catch (e) { return () => false; } }
    if ((arg[0] === '"' && arg.endsWith('"')) || (arg[0] === "'" && arg.endsWith("'"))) arg = arg.slice(1, -1);
    return (t) => t.includes(arg);
  }

  const pathNow = () => location.pathname + location.search;

  // Применить CSS-кусок к набору: потомки, дети, соседи или фильтр
  function applyCss(set, step, first) {
    const out = [];
    const s = step.css;
    for (const el of set) {
      try {
        if (el === document) { document.querySelectorAll(s).forEach(x => out.push(x)); continue; }
        if (/^[+~]/.test(s)) {
          const p = el.parentElement;
          if (!p) continue;
          const n = Array.prototype.indexOf.call(p.children, el) + 1;
          p.querySelectorAll(':scope > :nth-child(' + n + ') ' + s).forEach(x => out.push(x));
        } else if (/^>/.test(s) || step.lead || first) {
          el.querySelectorAll(':scope ' + s).forEach(x => out.push(x));
        } else if (el.matches(s)) out.push(el);
      } catch (e) { return []; }
    }
    return out;
  }

  function run(steps, root) {
    let set = [root || document];
    for (let k = 0; k < steps.length; k++) {
      const st = steps[k];
      if (st.css !== undefined) { set = applyCss(set, st, k === 0 && root && root !== document); }
      else if (st.op === 'matches-path') {
        if (!textTest(st.arg)(pathNow())) return [];
      } else {
        const next = [];
        for (const el of set) {
          if (el === document) continue;
          const r = opApply(st, el);
          if (r === true) next.push(el);
          else if (r && r.nodeType === 1) next.push(r);
        }
        set = next;
      }
      if (!set.length) return [];
      set = [...new Set(set)];
    }
    return set.filter(x => x !== document);
  }

  function opApply(st, el) {
    switch (st.op) {
      case 'has': return run(st.arg, el).length > 0;
      case 'not': return run(st.arg, el.parentElement || document).indexOf(el) < 0;
      case 'has-text': return (st.t ||= textTest(st.arg))(el.textContent || '');
      case 'min-text-length': return (el.textContent || '').length >= (parseInt(st.arg, 10) || 0);
      case 'upward': {
        const a = String(st.arg).trim();
        if (/^\d+$/.test(a)) {
          let x = el;
          for (let n = parseInt(a, 10); n > 0 && x; n--) x = x.parentElement;
          return x && x !== document.documentElement && x !== document.body ? x : null;
        }
        try { const x = el.parentElement && el.parentElement.closest(a); return x || null; } catch (e) { return null; }
      }
      case 'matches-css':
      case 'matches-css-before':
      case 'matches-css-after': {
        const at = String(st.arg).indexOf(':');
        if (at < 0) return false;
        const prop = st.arg.slice(0, at).trim();
        const want = textTest(st.arg.slice(at + 1).trim());
        const pseudo = st.op === 'matches-css-before' ? '::before' : st.op === 'matches-css-after' ? '::after' : null;
        try { return want(getComputedStyle(el, pseudo).getPropertyValue(prop)); } catch (e) { return false; }
      }
      case 'matches-attr': {
        const m = /^\s*("?)(.+?)\1\s*(?:=\s*("?)(.*)\3)?\s*$/.exec(String(st.arg));
        if (!m) return false;
        const nameT = textTest(/^\/.*\/[imsu]*$/.test(m[2]) ? m[2] : '/^' + m[2].replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '$/');
        const valT = m[4] === undefined ? null : textTest(/^\/.*\/[imsu]*$/.test(m[4]) ? m[4] : '/^' + m[4].replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '$/');
        for (const a of el.attributes) if (nameT(a.name) && (!valT || valT(a.value))) return true;
        return false;
      }
      case 'remove': return true;      // убирать узлы опасно для сайта — прячем так же, как остальное
      case 'style': return true;
    }
    return false;
  }

  // Набор правил одной страницы: прячет найденное, следит за изменениями
  const HIDE = 'data-cgab-h';
  let rules = [];          // { sel, steps, style }
  let timer = 0, observer = null, styleEl = null, lastRun = 0;

  function ensureStyle() {
    if (styleEl && styleEl.isConnected) return;
    styleEl = document.createElement('style');
    styleEl.setAttribute('data-cgab-p', '');
    styleEl.textContent = '[' + HIDE + ']{display:none!important}';
    (document.head || document.documentElement).appendChild(styleEl);
  }

  function styleDecls(arg) {
    const out = [];
    for (const part of String(arg).split(';')) {
      const at = part.indexOf(':');
      if (at < 0) continue;
      const prop = part.slice(0, at).trim().toLowerCase();
      const val = part.slice(at + 1).replace(/!important/i, '').trim();
      if (!/^-?[a-z-]+$/.test(prop) || /url\s*\(|expression|javascript:/i.test(val)) continue;
      out.push([prop, val]);
    }
    return out;
  }

  // Каждый проход заново решает, что спрятать. Почта и лента
  // переиспользуют узлы: строка, где вчера была реклама, сейчас может
  // быть вашим письмом — такой узел снова показывается.
  let hidden = new Set();
  let cost = 0;            // сколько занял прошлый проход, мс

  function sweep() {
    timer = 0;
    const t0 = performance.now();
    lastRun = Date.now();
    if (!rules.length && !hidden.size) return;
    ensureStyle();
    const now = new Set();
    for (const r of rules) {
      let found;
      try { found = run(r.steps); } catch (e) { continue; }
      for (const el of found) {
        if (el === document.documentElement || el === document.body) continue;
        if (r.style) { for (const [p, v] of r.style) el.style.setProperty(p, v, 'important'); }
        else now.add(el);
      }
    }
    for (const el of hidden) if (!now.has(el)) el.removeAttribute(HIDE);
    for (const el of now) if (!el.hasAttribute(HIDE)) el.setAttribute(HIDE, '');
    hidden = now;
    cost = performance.now() - t0;
  }

  function schedule() {
    if (timer) return;
    // страница, которая меняется без остановки, не должна тормозить из-за нас
    const gap = Math.max(150, cost * 20);
    const wait = Math.max(0, gap - (Date.now() - lastRun));
    timer = setTimeout(sweep, wait);
  }

  function add(list) {
    let n = 0;
    for (const sel of list) {
      const steps = parse(sel);
      if (!steps) continue;
      const last = steps[steps.length - 1];
      rules.push({ sel, steps: last.op === 'style' ? steps.slice(0, -1) : steps, style: last.op === 'style' ? styleDecls(last.arg) : null });
      n++;
    }
    if (!n) return 0;
    if (!observer) {
      observer = new MutationObserver(schedule);
      const go = () => {
        observer.observe(document.documentElement, { childList: true, subtree: true, characterData: true });
        sweep();
      };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go, { once: true });
      else go();
      // текст пометки нередко дорисовывают позже — ещё раз по загрузке
      window.addEventListener('load', schedule, { once: true });
    } else schedule();
    return n;
  }

  // Снять правило: вернуть видимость тому, что оно прятало (для «Отменить»)
  function remove(sel) {
    const before = rules.length;
    rules = rules.filter(x => x.sel !== sel);
    if (rules.length !== before) sweep();
  }

  // Найти элементы по правилу (обычному или «умному») — для выбора элемента
  function select(sel) {
    if (!isProc(sel)) {
      try { return [...document.querySelectorAll(sel)]; } catch (e) { return null; }
    }
    const steps = parse(sel);
    if (!steps) return null;
    try {
      const last = steps[steps.length - 1];
      return run(last.op === 'style' ? steps.slice(0, -1) : steps);
    } catch (e) { return null; }
  }

  self.cgabProc = { isProc, parse, add, remove, select, HIDE };
})();
