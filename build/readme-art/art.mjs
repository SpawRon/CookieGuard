// CookieGuard README art: every SVG in two languages and two themes.
// node build/readme-art/art.mjs  ->  docs/assets/readme/*.svg (схемы страницы на GitHub:
// en/ru, светлая и тёмная тема). Ширины текста меряет Chrome, кеш — widths.json рядом.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..').split(path.sep).join('/');
const OUT = ROOT + '/docs/assets/readme';
const CACHE = HERE + '/widths.json';
const CHROME = 'C:/Program Files/Google/Chrome/Application/chrome.exe';
fs.mkdirSync(OUT, { recursive: true });
fs.mkdirSync(OUT + '/icons', { recursive: true });

// ---------------------------------------------------------------- fonts
const FAM = {
  sans: `'Segoe UI Variable Text','Segoe UI',system-ui,-apple-system,BlinkMacSystemFont,'Helvetica Neue',Arial,sans-serif`,
  disp: `'Segoe UI Variable Display','Segoe UI',system-ui,-apple-system,BlinkMacSystemFont,'Helvetica Neue',Arial,sans-serif`,
  label: `Bahnschrift,'DIN Alternate','Roboto Condensed','Arial Narrow',sans-serif`,
  mono: `'Cascadia Mono',Consolas,'SF Mono',Menlo,'DejaVu Sans Mono',monospace`,
};
const SLACK = { sans: 1.08, disp: 1.08, label: 1.12, mono: 1.06 };

let cache = fs.existsSync(CACHE) ? JSON.parse(fs.readFileSync(CACHE, 'utf8')) : {};
const missing = new Map();
// width of a string as Chrome on Windows draws it, with slack for other systems
function tw(str, size, fam = 'sans', weight = 400, ls = 0) {
  const k = `${fam}|${weight}|${size}|${str}`;
  let w = cache[k];
  if (w === undefined) {
    missing.set(k, { fam, weight, size, str });
    w = str.length * size * (fam === 'mono' ? 0.6 : 0.55);
  }
  return w * SLACK[fam] + ls * str.length;
}
function wrap(str, maxW, size, fam = 'sans', weight = 400) {
  const words = str.split(' ');
  const lines = [];
  let cur = '';
  for (const w of words) {
    const t = cur ? cur + ' ' + w : w;
    if (cur && tw(t, size, fam, weight) > maxW) { lines.push(cur); cur = w; } else cur = t;
  }
  if (cur) lines.push(cur);
  return lines;
}

// ---------------------------------------------------------------- themes
const TH = {
  dark: {
    name: 'dark', panel: '#0A0C17', deep: '#070912', card: '#0F1326', card2: '#151A2E', line: '#1D2238', line2: '#2B3152',
    text: '#EEF0FB', dim: '#A9AFC9', muted: '#6D7493', accent: '#8E7CFF', accentHi: '#B3A8FF', fill: '#6D5BF0',
    accentDim: '#221D4A', cyan: '#3CCBFF', crit: '#FF4F7B', critDim: '#33111F', warn: '#FFB648', warnDim: '#33240F',
    ok: '#36EBA6', okDim: '#0D2E22', note: '#6BB6FF', noteDim: '#10213A', dotOp: 0.07, shieldCheck: '#0A0C17',
  },
  light: {
    name: 'light', panel: '#F7F8FC', deep: '#FFFFFF', card: '#FFFFFF', card2: '#EEF0F8', line: '#DDE1ED', line2: '#C6CCDE',
    text: '#14172B', dim: '#474D6B', muted: '#7A809B', accent: '#5B47E0', accentHi: '#5B47E0', fill: '#6D5BF0',
    accentDim: '#ECE9FF', cyan: '#0A8FC7', crit: '#D81B57', critDim: '#FDE9F0', warn: '#B06A00', warnDim: '#FFF3DE',
    ok: '#0C9466', okDim: '#E1F4EC', note: '#2A73CF', noteDim: '#E5EFFC', dotOp: 0.09, shieldCheck: '#FFFFFF',
  },
};

// ---------------------------------------------------------------- svg helpers
const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const r = n => Math.round(n * 100) / 100;
function T(x, y, str, o = {}) {
  const { s = 16, f = 'sans', w = 400, c = '#000', a = 'start', ls = 0, op, cls = '', id = '' } = o;
  return `<text${id ? ` id="${id}"` : ''} x="${r(x)}" y="${r(y)}" class="${f}${cls ? ' ' + cls : ''}" font-size="${s}"` +
    (w !== 400 ? ` font-weight="${w}"` : '') + ` fill="${c}"` + (a !== 'start' ? ` text-anchor="${a}"` : '') +
    (ls ? ` letter-spacing="${ls}"` : '') + (op != null ? ` opacity="${op}"` : '') + `>${esc(str)}</text>`;
}
const rect = (x, y, w, h, rx, fill, stroke, sw = 1, extra = '') =>
  `<rect x="${r(x)}" y="${r(y)}" width="${r(w)}" height="${r(h)}" rx="${rx}" fill="${fill}"` +
  (stroke ? ` stroke="${stroke}" stroke-width="${sw}"` : '') + (extra ? ' ' + extra : '') + '/>';
const line = (x1, y1, x2, y2, c, sw = 1, extra = '') =>
  `<line x1="${r(x1)}" y1="${r(y1)}" x2="${r(x2)}" y2="${r(y2)}" stroke="${c}" stroke-width="${sw}"${extra ? ' ' + extra : ''}/>`;
const circ = (cx, cy, rr, fill, extra = '') => `<circle cx="${r(cx)}" cy="${r(cy)}" r="${r(rr)}" fill="${fill}"${extra ? ' ' + extra : ''}/>`;
function kicker(t, x, y, str, color, size = 14) {
  const c = color || t.accentHi;
  return rect(x, y - size * 0.36 - 1, 22, 2, 1, t.accent) + T(x + 32, y, str.toUpperCase(), { s: size, f: 'label', c, ls: 1.1 });
}
function panel(t, W, H) {
  return rect(0.5, 0.5, W - 1, H - 1, 18, t.panel, t.line);
}
function svg(W, H, title, body, css = '') {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(title)}">
<title>${esc(title)}</title>
<style>
.sans{font-family:${FAM.sans}}
.disp{font-family:${FAM.disp}}
.label{font-family:${FAM.label};font-stretch:semi-condensed}
.mono{font-family:${FAM.mono}}
${css}
@media (prefers-reduced-motion: reduce){*{animation:none!important}}
</style>
${body}
</svg>
`;
}
// chip: rounded label, text centred so slack spreads evenly
function chip(t, x, y, label, o = {}) {
  const { s = 14, f = 'sans', fg = t.dim, bg = t.card, bd = t.line, h = 30, pad = 14, dot, w: fw = 400, minW = 0 } = o;
  const dotW = dot ? 14 : 0;
  const w = Math.max(minW, tw(label, s, f, fw) + pad * 2 + dotW);
  let out = rect(x, y, w, h, h / 2, bg, bd);
  if (dot) out += circ(x + pad + 3, y + h / 2, 3.5, dot);
  out += T(x + dotW + (w - dotW) / 2 + (dot ? 2 : 0), y + h / 2 + s * 0.35, label, { s, f, c: fg, a: 'middle', w: fw });
  return { svg: out, w };
}
function polar(cx, cy, rr, deg) { const a = deg * Math.PI / 180; return [cx + rr * Math.cos(a), cy + rr * Math.sin(a)]; }
function wedge(cx, cy, rr, a0, a1) {
  const [x0, y0] = polar(cx, cy, rr, a0), [x1, y1] = polar(cx, cy, rr, a1);
  return `M${r(cx)} ${r(cy)}L${r(x0)} ${r(y0)}A${rr} ${rr} 0 ${a1 - a0 > 180 ? 1 : 0} 1 ${r(x1)} ${r(y1)}Z`;
}
// keyframes that hold 0 until `from`%, 1 until `to`%, then 0
function holdKf(name, from, to, prop = 'opacity', on = '1', off = '0', edge = 1.2) {
  const f = Math.max(0, from), t2 = Math.min(99.5, to);
  return `@keyframes ${name}{0%{${prop}:${off}}${r(f)}%{${prop}:${off}}${r(f + edge)}%{${prop}:${on}}${r(t2)}%{${prop}:${on}}${r(Math.min(100, t2 + edge))}%{${prop}:${off}}100%{${prop}:${off}}}`;
}

// ---------------------------------------------------------------- brand marks
// the CookieGuard logo, flat: blue shield, cookie with a bite (docs/assets/logo.png)
let uid = 0;
function logo(x, y, size) {
  const k = size / 110, id = 'bite' + (++uid);
  return `<g transform="translate(${r(x)} ${r(y)}) scale(${r(k)})">
<mask id="${id}"><rect width="100" height="110" fill="#fff"/><circle cx="68.5" cy="36.5" r="9.5" fill="#000"/></mask>
<path d="M14 6H86Q95 6 95 15V54Q95 85 50 106Q5 85 5 54V15Q5 6 14 6Z" fill="#1C4FC4" stroke="#10307F" stroke-width="4" stroke-linejoin="round"/>
<path d="M18 13H82Q88 13 88 19V54Q88 79 50 97Q12 79 12 54V19Q12 13 18 13Z" fill="#3B82F6" stroke="#8DBBFF" stroke-width="2.2"/>
<g mask="url(#${id})"><circle cx="50" cy="54" r="25" fill="#EDC283"/><circle cx="50" cy="54" r="23.5" fill="none" stroke="#D8A25C" stroke-width="2.4"/></g>
<circle cx="39" cy="45" r="3.7" fill="#5A3318"/><circle cx="55.5" cy="51" r="3.4" fill="#5A3318"/><circle cx="37.5" cy="58" r="3.1" fill="#5A3318"/>
<circle cx="47" cy="64.5" r="3.6" fill="#5A3318"/><circle cx="60" cy="61" r="3.2" fill="#5A3318"/>
</g>`;
}
// the shield of the app's overview core: solid status colour, check mark
function coreShield(t, cx, cy, size, color) {
  const k = size / 110;
  return `<g transform="translate(${r(cx - 50 * k)} ${r(cy - 56 * k)}) scale(${r(k)})">
<path d="M14 6H86Q95 6 95 15V54Q95 85 50 106Q5 85 5 54V15Q5 6 14 6Z" fill="${color}"/>
<path d="M31 55L45 69L71 42" fill="none" stroke="${t.shieldCheck}" stroke-width="9" stroke-linecap="round" stroke-linejoin="round"/>
</g>`;
}

// ---------------------------------------------------------------- data from the repo
// Windows page: every row of lib\Tweaks.ps1 with its group, risk and "Recommended"
function readTweaks() {
  const src = fs.readFileSync(ROOT + '/lib/Tweaks.ps1', 'utf8');
  const rows = [];
  const re = /@\{\s*Id = '([^']+)';\s*Group = '([a-z]+)';([^\n]*)/g;
  let m;
  while ((m = re.exec(src))) {
    const rest = m[3];
    const risk = (rest.match(/Risk = '([a-z]+)'/) || [])[1] || 'safe';
    const rec = /Rec = \$true/.test(rest);
    rows.push({ id: m[1], group: m[2], risk, rec });
  }
  const apps = [...src.matchAll(/,@\('([^']+)', '[^']*', '[^']*', \$(true|false), '[^']*'\)/g)];
  for (const a of apps) rows.push({ id: 'app-' + a[1], group: 'apps', risk: a[2] === 'true' ? 'safe' : 'mild', rec: a[2] === 'true' });
  const order = (src.match(/CgTweakGroupOrder = @\(([^)]*)\)/) || [])[1].match(/'([a-z]+)'/g).map(s => s.slice(1, -1));
  return { rows, order };
}
const TW = readTweaks();

// ================================================================ HERO
function hero(t, lang) {
  const W = 1200, H = 540, cx = 292, cy = 258;
  const S = {
    en: {
      title: 'CookieGuard: security suite for Windows that protects browser sessions and passwords',
      kick: 'Security suite for Windows 10 · 11',
      tag: ['Protects what infostealers actually steal:', 'your browser sessions and passwords.'],
      pill: n => `guard · as SYSTEM · checked in ${n} s ago`,
      chips: ['Real-time guard', '8 watch agents', 'Decoy profiles', 'Network checkpoints', '70-engine file check', 'Own ad blocker'],
      agents: ['audit', 'decoy', 'debug port', 'key', 'shadow copy', 'injection', 'network', 'hosts'],
      foot: 'WINDOWS 10 · 11   /   POWERSHELL 5.1   /   FREE, MIT', foot2: '11 OF 11 PARTS WORKING',
    },
    ru: {
      title: 'CookieGuard: защита Windows, которая стережёт сессии браузера и пароли',
      kick: 'Защита для Windows 10 · 11',
      tag: ['Стережёт то, что крадут на самом деле:', 'сессии браузера и пароли.'],
      pill: n => `сторож · от SYSTEM · отметился ${n} с назад`,
      chips: ['Сторож в реальном времени', '8 агентов', 'Профили-приманки', 'Контрольные точки сети', 'Проверка ~70 движками', 'Свой блокировщик рекламы'],
      agents: ['аудит', 'приманка', 'порт', 'ключ', 'копии', 'внедрение', 'сеть', 'hosts'],
      foot: 'WINDOWS 10 · 11   /   POWERSHELL 5.1   /   БЕСПЛАТНО, MIT', foot2: '11 ИЗ 11 ЧАСТЕЙ РАБОТАЮТ',
    },
  }[lang];
  let b = panel(t, W, H);
  // dot texture
  b += `<defs><pattern id="dots" width="24" height="24" patternUnits="userSpaceOnUse"><circle cx="12" cy="12" r="1" fill="${t.dim}" opacity="${t.dotOp}"/></pattern></defs>`;
  b += rect(1, 1, W - 2, H - 2, 17, 'url(#dots)');
  // --- core
  b += circ(cx, cy, 204, 'none', `stroke="${t.line}" stroke-width="1"`);
  let ticks = '';
  for (let a = 0; a < 360; a += 5) {
    const long = a % 45 === 0;
    const [x0, y0] = polar(cx, cy, 204, a), [x1, y1] = polar(cx, cy, long ? 214 : 209, a);
    ticks += line(x0, y0, x1, y1, long ? t.line2 : t.line, 1);
  }
  b += ticks;
  // radar sweep: stepped slices, the one shaded thing the app keeps
  let sweep = '';
  const N = 16;
  for (let i = 0; i < N; i++) sweep += `<path d="${wedge(cx, cy, 150, -80 + i * 5, -80 + (i + 1) * 5 + 0.3)}" fill="${t.ok}" opacity="${r(0.015 + (i / N) * 0.2)}"/>`;
  const [ex, ey] = polar(cx, cy, 150, 0);
  sweep += line(cx, cy, ex, ey, t.ok, 1.6, 'opacity="0.85"');
  b += `<g>${sweep}<animateTransform attributeName="transform" type="rotate" from="0 ${cx} ${cy}" to="360 ${cx} ${cy}" dur="7s" repeatCount="indefinite"/></g>`;
  // 11 arcs: every part of the protection
  const R = 164, C = 2 * Math.PI * R, seg = C / 11, sw = 9;
  b += `<circle cx="${cx}" cy="${cy}" r="${R}" fill="none" stroke="${t.ok}" stroke-width="${sw}" stroke-linecap="round" stroke-dasharray="${r(seg - 14 - sw)} ${r(14 + sw)}" transform="rotate(-86 ${cx} ${cy})"/>`;
  b += circ(cx, cy, 140, 'none', `stroke="${t.line2}" stroke-width="1"`);
  b += circ(cx, cy, 100, t.card, `stroke="${t.line}" stroke-width="1"`);
  b += coreShield(t, cx, cy + 2, 104, t.ok);
  // 8 agents on the outer ring, each checking in at its own pace
  const every = [5, 60, 60, 300, 300, 120, 5, 5];
  const pace = s => s <= 5 ? 2.4 : s <= 60 ? 3.6 : s <= 120 ? 4.4 : 5.6;
  for (let i = 0; i < 8; i++) {
    const a = -90 + 22.5 + i * 45;
    const [x, y] = polar(cx, cy, 204, a);
    const d = pace(every[i]), beg = r(i * 0.41);
    b += `<circle cx="${r(x)}" cy="${r(y)}" r="5" fill="none" stroke="${t.ok}" stroke-width="1.5" opacity="0"><animate attributeName="r" values="5;17" dur="${d}s" begin="${beg}s" repeatCount="indefinite"/><animate attributeName="opacity" values="0.7;0" dur="${d}s" begin="${beg}s" repeatCount="indefinite"/></circle>`;
    b += circ(x, y, 5, t.ok, `stroke="${t.panel}" stroke-width="2"`);
    const [lx, ly] = polar(cx, cy, 230, a);
    const anchor = Math.abs(Math.cos(a * Math.PI / 180)) < 0.3 ? 'middle' : (Math.cos(a * Math.PI / 180) > 0 ? 'start' : 'end');
    b += T(lx, ly + 5, S.agents[i].toUpperCase(), { s: 14, f: 'label', c: t.muted, a: anchor, ls: 0.8 });
  }
  // --- words
  const X = 596;
  b += kicker(t, X, 122, S.kick, t.accentHi, 15);
  b += logo(X - 4, 146, 78);
  b += T(X + 80, 210, 'CookieGuard', { s: 70, f: 'disp', w: 600, c: t.text, ls: -0.5 });
  b += T(X, 262, S.tag[0], { s: 24, c: t.dim });
  b += T(X, 294, S.tag[1], { s: 24, c: t.text, w: 600 });
  // status pill with a counter that ticks like the real window
  const pillW = tw(S.pill(19), 15, 'mono') + 58;
  b += rect(X, 318, pillW, 38, 19, t.card, t.line);
  b += `<circle cx="${X + 22}" cy="337" r="5" fill="none" stroke="${t.ok}" stroke-width="1.5" opacity="0"><animate attributeName="r" values="5;14;14" keyTimes="0;0.06;1" dur="20s" repeatCount="indefinite"/><animate attributeName="opacity" values="0.8;0;0" keyTimes="0;0.06;1" dur="20s" repeatCount="indefinite"/></circle>`;
  b += circ(X + 22, 337, 5, t.ok);
  let ticksCss = '';
  for (let n = 0; n < 20; n++) {
    b += T(X + 38, 342, S.pill(n), { s: 15, f: 'mono', c: t.dim, cls: `tk tk${n}` });
    ticksCss += `.tk${n}{animation-delay:${n - 20}s}`;
  }
  const css = `.tk{opacity:0;animation:tick 20s step-end infinite}.tk7{opacity:1}${ticksCss}
@keyframes tick{0%{opacity:1}5%{opacity:0}100%{opacity:0}}`;
  // feature chips, wrapped to the column
  let cxp = X, cyp = 374;
  for (const c of S.chips) {
    const w = tw(c, 15) + 28 + 14;
    if (cxp + w > W - 36) { cxp = X; cyp += 42; }
    const ch = chip(t, cxp, cyp, c, { s: 15, dot: t.accent, h: 34 });
    b += ch.svg; cxp += ch.w + 8;
  }
  // live hairline: a light runs along it while the guard is alive
  b += `<defs><linearGradient id="run" x1="0" x2="1" y1="0" y2="0"><stop offset="0" stop-color="${t.ok}" stop-opacity="0"/><stop offset="0.7" stop-color="${t.ok}" stop-opacity="0.9"/><stop offset="1" stop-color="${t.ok}" stop-opacity="0"/></linearGradient><clipPath id="hl"><rect x="36" y="500" width="${W - 72}" height="4"/></clipPath></defs>`;
  b += line(36, 501.5, W - 36, 501.5, t.line, 1);
  b += `<g clip-path="url(#hl)"><rect x="-260" y="500.5" width="260" height="2" fill="url(#run)"><animate attributeName="x" values="-260;${W};${W}" keyTimes="0;0.45;1" dur="5s" repeatCount="indefinite"/></rect></g>`;
  b += T(36, 526, S.foot, { s: 13, f: 'label', c: t.muted, ls: 1 });
  b += circ(W - 36 - tw(S.foot2, 13, 'label', 400, 1) - 14, 521.5, 3.5, t.ok);
  b += T(W - 36, 526, S.foot2, { s: 13, f: 'label', c: t.muted, a: 'end', ls: 1 });
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ STATS
function stats(t, lang) {
  const W = 1000, H = 150;
  const S = {
    en: { title: 'CookieGuard in numbers', cells: [
      ['8', 'watch agents,', 'each one checks in'], ['10', 'checkpoints for', 'every connection'], ['~70', 'antivirus engines', 'via VirusTotal'],
      ['~200', 'persistence points', 'in the baseline'], ['97', 'Windows settings,', 'each reversible'], ['0', 'third-party', 'binaries']] },
    ru: { title: 'CookieGuard в числах', cells: [
      ['8', 'агентов-усов,', 'все на перекличке'], ['10', 'контрольных точек', 'на соединение'], ['~70', 'антивирусных', 'движков'],
      ['~200', 'точек закрепления', 'в эталоне'], ['97', 'настроек Windows,', 'каждая обратима'], ['0', 'сторонних', 'программ']] },
  }[lang];
  let b = panel(t, W, H);
  const cw = W / 6;
  S.cells.forEach((c, i) => {
    const x = i * cw + 26;
    if (i) b += line(i * cw, 26, i * cw, H - 26, t.line);
    b += rect(x, 28, 18, 3, 1.5, t.accent);
    b += T(x - 2, 88, c[0], { s: 50, f: 'disp', w: 300, c: t.text, ls: -1 });
    b += T(x, 112, c[1], { s: 13.5, c: t.dim });
    b += T(x, 130, c[2], { s: 13.5, c: t.muted });
  });
  return { W, H, title: S.title, body: b };
}

// ================================================================ THEFT
function theft(t, lang) {
  const W = 1000;
  const S = {
    en: {
      title: 'Anatomy of a cookie theft, and where CookieGuard catches each step',
      left: 'The stealer', right: 'CookieGuard', alert: 'ALERT',
      rows: [
        ['Walks through every browser profile', 'Profile 1 … Profile 99', 'Decoy profile', 'No browser ever opens Profile 99. Whoever reads it is a thief.'],
        ['Opens the cookie and password databases', 'Cookies · Login Data', 'Kernel file audit', 'Events 4656 / 4663: program, PID, command line, time'],
        ['Reads the key that decrypts them', 'Local State · DPAPI', 'Encryption-key agent', 'Who reads Local State; DPAPI calls from a command line'],
        ['…or makes Chrome hand them over decrypted', '--remote-debugging-port', 'Debug-port agent', 'Catches the Chrome 127+ bypass that never touches the file'],
        ['…or copies the locked file', 'esentutl /vss', 'Shadow-copy agent', 'vssadmin, esentutl /vss, reads of ShadowCopy volumes'],
        ['Posts the archive to a bot', 'api.telegram.org', 'Network checkpoints', 'SHADOW PATH: connected to Telegram after reading cookies'],
      ],
      foot: 'Every catch is an alert with evidence. The program that touched cookies stays under network watch for 10 minutes.',
    },
    ru: {
      title: 'Как крадут cookie и где CookieGuard ловит каждый шаг',
      left: 'Вор', right: 'CookieGuard', alert: 'ТРЕВОГА',
      rows: [
        ['Перебирает профили браузера', 'Profile 1 … Profile 99', 'Профиль-приманка', 'Profile 99 не открывает ни один браузер. Кто его читает, тот вор.'],
        ['Открывает базы cookie и паролей', 'Cookies · Login Data', 'Аудит файлов ядром', 'События 4656 / 4663: программа, PID, командная строка, время'],
        ['Читает ключ, которым они зашифрованы', 'Local State · DPAPI', 'Агент ключа шифрования', 'Кто читает Local State; вызовы DPAPI из командной строки'],
        ['…или просит Chrome отдать их расшифрованными', '--remote-debugging-port', 'Агент отладочного порта', 'Ловит обход защиты Chrome 127+, где файл не трогают'],
        ['…или копирует занятый файл', 'esentutl /vss', 'Агент теневых копий', 'vssadmin, esentutl /vss, чтение томов ShadowCopy'],
        ['Отправляет архив боту', 'api.telegram.org', 'Контрольные точки сети', 'ТЕНЕВОЙ ПУТЬ: после чтения cookie соединился с Telegram'],
      ],
      foot: 'Каждая поимка — тревога с уликами. Программа, тронувшая cookie, 10 минут под наблюдением в сети.',
    },
  }[lang];
  const top = 72, pitch = 92, rows = S.rows.length;
  const H = top + rows * pitch + 58;
  const DUR = 15, t0 = 1.2, step = 1.7, endAt = 12.6;
  let b = panel(t, W, H), css = '';
  b += kicker(t, 32, 42, S.left, t.crit);
  b += kicker(t, 572, 42, S.right, t.accentHi);
  b += line(32, 58, W - 32, 58, t.line);
  const railX = 46;
  const yc = i => top + i * pitch + pitch / 2;
  b += line(railX, yc(0), railX, yc(rows - 1), t.line2, 2);
  // stealer trail: grows with the marker
  const ys = [top - 6];
  const kt = [0, t0 / DUR];
  const vals = [top - 6, top - 6];
  for (let i = 0; i < rows; i++) { const at = (t0 + i * step) / DUR; kt.push(at + 0.035, Math.min(at + step / DUR, endAt / DUR)); vals.push(yc(i), yc(i)); }
  kt[kt.length - 1] = endAt / DUR; kt.push(0.96, 1); vals.push(yc(rows - 1), top - 6);
  // monotone key times
  for (let i = 1; i < kt.length; i++) if (kt[i] <= kt[i - 1]) kt[i] = kt[i - 1] + 0.001;
  const ktS = kt.map(v => r(Math.min(1, v))).join(';');
  b += `<line x1="${railX}" y1="${top - 6}" x2="${railX}" y2="${top - 6}" stroke="${t.crit}" stroke-width="2"><animate attributeName="y2" values="${vals.join(';')}" keyTimes="${ktS}" dur="${DUR}s" repeatCount="indefinite"/></line>`;
  for (let i = 0; i < rows; i++) {
    const [say, code, who, sub] = S.rows[i];
    const y = top + i * pitch;
    const c = yc(i);
    // node
    b += circ(railX, c, 13, t.panel, `stroke="${t.line2}" stroke-width="1.5"`);
    b += T(railX, c + 4.5, String(i + 1).padStart(2, '0'), { s: 12, f: 'mono', c: t.muted, a: 'middle' });
    // stealer side
    b += T(74, c - 6, say, { s: 17, c: t.text });
    const cw = tw(code, 13.5, 'mono') + 20;
    b += rect(74, c + 6, cw, 24, 6, t.critDim);
    b += T(84, c + 22.5, code, { s: 13.5, f: 'mono', c: t.crit });
    // connector
    b += line(530, c, 566, c, t.line2, 1.5, 'stroke-dasharray="3 4"');
    // guard card
    const cx0 = 572, cwid = W - 32 - cx0, ch = 78;
    b += rect(cx0, c - ch / 2, cwid, ch, 12, t.card, t.line);
    b += circ(cx0 + 20, c - 17, 4, t.ok);
    b += T(cx0 + 34, c - 12, who, { s: 16.5, w: 600, c: t.text });
    const lines = wrap(sub, cwid - 52, 13.5);
    lines.slice(0, 2).forEach((ln, k) => { b += T(cx0 + 34, c + 10 + k * 17, ln, { s: 13.5, c: t.dim }); });
    // lit state
    const at = (t0 + i * step) / DUR * 100;
    css += holdKf('lit' + i, at, endAt / DUR * 100) + `.lit${i}{opacity:0;animation:lit${i} ${DUR}s linear infinite}`;
    const aw = tw(S.alert, 12, 'label', 400, 1) + 18;
    b += `<g class="lit${i}">` + rect(cx0, c - ch / 2, cwid, ch, 12, 'none', t.crit, 1.5) + circ(cx0 + 20, c - 17, 4, t.crit) +
      rect(cx0 + cwid - aw - 12, c - ch / 2 + 10, aw, 20, 10, t.critDim) +
      T(cx0 + cwid - 12 - aw / 2, c - ch / 2 + 24, S.alert, { s: 12, f: 'label', c: t.crit, a: 'middle', ls: 1 }) +
      line(530, c, 566, c, t.crit, 2) + circ(railX, c, 13, t.critDim, `stroke="${t.crit}" stroke-width="1.5"`) +
      T(railX, c + 4.5, String(i + 1).padStart(2, '0'), { s: 12, f: 'mono', c: t.crit, a: 'middle' }) + '</g>';
  }
  // marker
  b += `<circle cx="${railX}" cy="${top - 6}" r="6" fill="${t.crit}"><animate attributeName="cy" values="${vals.join(';')}" keyTimes="${ktS}" dur="${DUR}s" repeatCount="indefinite"/></circle>`;
  b += line(32, H - 50, W - 32, H - 50, t.line);
  b += T(32, H - 22, S.foot, { s: 14.5, c: t.dim });
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ AGENTS
function agents(t, lang) {
  const W = 1000, H = 660, cx = 500, cy = 310;
  const S = {
    en: {
      title: 'Eight watch agents around the cookie database, each checking in',
      a: [['File audit', 'who opened the database', 'every 5 s'], ['Decoy profiles', 'Profile 99 in every browser', 'every minute'],
        ['Debug port', '--remote-debugging-port', 'every minute'], ['Encryption key', 'Local State · DPAPI', 'every 5 min'],
        ['Shadow copies', 'esentutl /vss · vssadmin', 'every 5 min'], ['Injection', 'unsigned DLLs in the browser', 'every 2 min'],
        ['Exfil network', 'shadow path · exfil channels', 'every 5 s'], ['hosts', 'address spoofing', 'every 5 s']],
      db: ['Cookies · Login Data', 'Local State · key4.db'], dbSub: 'every profile, every browser',
      dog: 'Watchdog', ok: 'a separate process compares the roll call in state\\agents.json',
      bad: 'Shadow copies went silent  →  alarm  →  guard restarted', silent: 'SILENT',
    },
    ru: {
      title: 'Восемь агентов вокруг базы cookie, каждый на перекличке',
      a: [['Аудит файла', 'кто открыл базу', 'каждые 5 с'], ['Приманка', 'Profile 99 в каждом браузере', 'раз в минуту'],
        ['Отладочный порт', '--remote-debugging-port', 'раз в минуту'], ['Ключ шифрования', 'Local State · DPAPI', 'раз в 5 минут'],
        ['Теневые копии', 'esentutl /vss · vssadmin', 'раз в 5 минут'], ['Внедрение', 'чужие модули в браузере', 'раз в 2 минуты'],
        ['Сеть', 'теневой путь, каналы слива', 'каждые 5 с'], ['hosts', 'подмена адресов', 'каждые 5 с']],
      db: ['Cookies · Login Data', 'Local State · key4.db'], dbSub: 'все профили всех браузеров',
      dog: 'Наблюдатель', ok: 'отдельный процесс сверяет перекличку в state\\agents.json',
      bad: 'Теневые копии замолчали  →  тревога  →  сторож перезапущен', silent: 'МОЛЧИТ',
    },
  }[lang];
  const DUR = 16, sFrom = 7, sTo = 12.5, SILENT = 4;
  let b = panel(t, W, H);
  let css = holdKf('sil', sFrom / DUR * 100, sTo / DUR * 100) + `.sil{opacity:0;animation:sil ${DUR}s linear infinite}` +
    holdKf('unsil', sFrom / DUR * 100, sTo / DUR * 100, 'opacity', '0', '1') + `.unsil{animation:unsil ${DUR}s linear infinite}`;
  // orbit rings
  b += `<ellipse cx="${cx}" cy="${cy}" rx="300" ry="200" fill="none" stroke="${t.line}" stroke-dasharray="2 6"/>`;
  b += `<ellipse cx="${cx}" cy="${cy}" rx="150" ry="90" fill="none" stroke="${t.line}"/>`;
  const every = [5, 60, 60, 300, 300, 120, 5, 5];
  const pace = s => s <= 5 ? 1.6 : s <= 60 ? 2.6 : s <= 120 ? 3.2 : 4.2;
  const cardW = 250, cardH = 80;
  const pos = [[500, 82], [790, 168], [850, 310], [790, 452], [500, 538], [210, 452], [150, 310], [210, 168]];
  // spokes and check-in packets
  for (let i = 0; i < 8; i++) {
    const [x, y] = pos[i];
    b += line(cx, cy, x, y, t.line2, 1);
    const d = pace(every[i]);
    const pk = `<circle r="3.2" fill="${t.ok}" opacity="0"><animate attributeName="cx" values="${r(x)};${r(cx)}" dur="${d}s" repeatCount="indefinite"/><animate attributeName="cy" values="${r(y)};${r(cy)}" dur="${d}s" repeatCount="indefinite"/><animate attributeName="opacity" values="0;1;1;0" keyTimes="0;0.15;0.75;1" dur="${d}s" repeatCount="indefinite"/></circle>`;
    b += i === SILENT ? `<g class="unsil">${pk}</g>` : pk;
  }
  // centre: the databases
  b += `<ellipse cx="${cx}" cy="${cy}" rx="112" ry="62" fill="${t.card}" stroke="${t.line2}"/>`;
  const dbx = cx - 15, dby = cy - 44;
  b += `<g transform="translate(${dbx} ${dby})"><ellipse cx="15" cy="5" rx="15" ry="5" fill="none" stroke="${t.accentHi}" stroke-width="1.8"/><path d="M0 5V27C0 30 7 32 15 32S30 30 30 27V5M0 16C0 19 7 21 15 21S30 19 30 16" fill="none" stroke="${t.accentHi}" stroke-width="1.8"/></g>`;
  b += T(cx, cy + 10, S.db[0], { s: 13.5, f: 'mono', c: t.text, a: 'middle' });
  b += T(cx, cy + 28, S.db[1], { s: 13.5, f: 'mono', c: t.text, a: 'middle' });
  b += T(cx, cy + 84, S.dbSub, { s: 13, c: t.muted, a: 'middle' });
  // agent cards
  for (let i = 0; i < 8; i++) {
    const [x, y] = pos[i];
    const [name, sub, ev] = S.a[i];
    const x0 = x - cardW / 2, y0 = y - cardH / 2;
    b += rect(x0, y0, cardW, cardH, 12, t.card, t.line);
    const d = pace(every[i]), beg = r(i * 0.27);
    const dot = `<circle cx="${r(x0 + 18)}" cy="${r(y0 + 20)}" r="4" fill="${t.ok}"/><circle cx="${r(x0 + 18)}" cy="${r(y0 + 20)}" r="4" fill="none" stroke="${t.ok}" stroke-width="1.4" opacity="0"><animate attributeName="r" values="4;12" dur="${d}s" begin="${beg}s" repeatCount="indefinite"/><animate attributeName="opacity" values="0.8;0" dur="${d}s" begin="${beg}s" repeatCount="indefinite"/></circle>`;
    b += i === SILENT ? `<g class="unsil">${dot}</g>` : dot;
    b += T(x0 + 32, y0 + 25, name, { s: 16, w: 600, c: t.text });
    b += T(x0 + 32, y0 + 46, sub, { s: 13, f: sub.startsWith('--') ? 'mono' : 'sans', c: t.dim });
    b += `<g transform="translate(${r(x0 + 32)} ${r(y0 + 56)})" fill="none" stroke="${t.muted}" stroke-width="1.2"><circle cx="5" cy="6" r="4.6"/><path d="M5 3.4V6l1.8 1.2"/></g>`;
    b += T(x0 + 46, y0 + 66, ev, { s: 12, f: 'mono', c: t.muted });
    if (i === SILENT) {
      const sw = tw(S.silent, 11.5, 'label', 400, 1) + 16;
      b += `<g class="sil">` + rect(x0, y0, cardW, cardH, 12, t.panel, t.crit, 1.5, 'fill-opacity="0.55"') + circ(x0 + 18, y0 + 20, 4, t.crit) +
        rect(x0 + cardW - sw - 10, y0 + 10, sw, 18, 9, t.critDim) +
        T(x0 + cardW - 10 - sw / 2, y0 + 23, S.silent, { s: 11.5, f: 'label', c: t.crit, a: 'middle', ls: 1 }) +
        line(cx, cy, x, y, t.crit, 1.2, 'stroke-dasharray="4 4"') + '</g>';
    }
  }
  // watchdog strip
  const sy = H - 62;
  b += rect(32, sy, W - 64, 40, 20, t.card, t.line);
  b += `<g class="unsil">` + circ(54, sy + 20, 5, t.ok) + T(70, sy + 25, S.dog.toUpperCase(), { s: 13, f: 'label', c: t.accentHi, ls: 1 }) +
    T(78 + tw(S.dog.toUpperCase(), 13, 'label', 400, 1), sy + 25, S.ok, { s: 14, c: t.dim }) + '</g>';
  b += `<g class="sil">` + rect(32, sy, W - 64, 40, 20, t.critDim, t.crit) + circ(54, sy + 20, 5, t.crit) +
    T(70, sy + 25, S.dog.toUpperCase(), { s: 13, f: 'label', c: t.crit, ls: 1 }) +
    T(78 + tw(S.dog.toUpperCase(), 13, 'label', 400, 1), sy + 25, S.bad, { s: 14, c: t.text }) + '</g>';
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ CHECKPOINTS
function checkpoints(t, lang) {
  const W = 1000, H = 272;
  const S = {
    en: {
      title: 'Ten checkpoints for every connection',
      ex: 'example: an unsigned program that just read cookies',
      g: [['Signature', 'none', 0], ['Publisher', 'unknown', 0], ['Folder', 'AppData', 0], ['DNS name', 'resolved', 1], ['hosts', 'clean', 1],
        ['Exfil|channel', 'Telegram', 0], ['Proxy', 'direct', 1], ['File age', '2 days', 0], ['VirusTotal', '41 / 72', 0], ['Trust', 'none', 0]],
      passed: 'passed', of: 'of 10', verdict: 'DANGER', scale: ['normal', 'check', 'danger'],
    },
    ru: {
      title: 'Десять контрольных точек на каждое соединение',
      ex: 'пример: программа без подписи, которая только что читала cookie',
      g: [['Подпись', 'нет', 0], ['Издатель', 'неизвестен', 0], ['Папка', 'AppData', 0], ['Имя в DNS', 'есть', 1], ['hosts', 'чисто', 1],
        ['Канал|слива', 'Telegram', 0], ['Прокси', 'напрямую', 1], ['Возраст|файла', '2 дня', 0], ['VirusTotal', '41 / 72', 0], ['Доверие', 'нет', 0]],
      passed: 'пройдено', of: 'из 10', verdict: 'ОПАСНО', scale: ['норма', 'проверить', 'опасно'],
    },
  }[lang];
  const DUR = 9, x0 = 58, gw = 78, py = 142, travel = 6.2;
  let b = panel(t, W, H), css = '';
  // header: the connection
  const p1 = 'svchost32.exe', p2 = 'api.telegram.org:443';
  let hx = 32;
  const c1 = chip(t, hx, 26, p1, { f: 'mono', s: 14, fg: t.text, bg: t.card2, bd: t.line2, h: 32, dot: t.crit });
  b += c1.svg; hx += c1.w + 12;
  b += line(hx, 42, hx + 34, 42, t.muted, 1.5) + `<path d="M${hx + 34} 37L${hx + 41} 42L${hx + 34} 47" fill="none" stroke="${t.muted}" stroke-width="1.5"/>`;
  hx += 52;
  const c2 = chip(t, hx, 26, p2, { f: 'mono', s: 14, fg: t.text, bg: t.card2, bd: t.line2, h: 32 });
  b += c2.svg; hx += c2.w + 18;
  b += T(hx, 47, S.ex, { s: 13.5, c: t.muted });
  // pipe
  b += line(x0 - 14, py, x0 + 10 * gw + 6, py, t.line2, 2);
  const lastX = x0 + 10 * gw;
  for (let i = 0; i < 10; i++) {
    const [name, found, pass] = S.g[i];
    const gx = x0 + i * gw + 6, gwid = gw - 12;
    const col = pass ? t.ok : t.crit, dimc = pass ? t.okDim : t.critDim;
    b += rect(gx, py - 40, gwid, 80, 12, t.card, t.line);
    b += T(gx + gwid / 2, py - 20, String(i + 1).padStart(2, '0'), { s: 11.5, f: 'mono', c: t.muted, a: 'middle' });
    b += circ(gx + gwid / 2, py + 10, 15, dimc);
    b += pass
      ? `<path d="M${r(gx + gwid / 2 - 6.5)} ${py + 10}l4.5 4.5l8.5 -9" fill="none" stroke="${col}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>`
      : `<path d="M${r(gx + gwid / 2 - 5.5)} ${py + 4.5}l11 11M${r(gx + gwid / 2 + 5.5)} ${py + 4.5}l-11 11" fill="none" stroke="${col}" stroke-width="2.4" stroke-linecap="round"/>`;
    // flash when the packet passes
    const at = (0.6 + (i + 0.5) / 10 * travel) / DUR * 100;
    css += `@keyframes fl${i}{0%,${r(at - 0.5)}%{opacity:0}${r(at + 1)}%{opacity:1}${r(at + 9)}%{opacity:0}100%{opacity:0}}.fl${i}{opacity:0;animation:fl${i} ${DUR}s linear infinite}`;
    b += `<g class="fl${i}">${rect(gx, py - 40, gwid, 80, 12, 'none', col, 1.6)}</g>`;
    const nm = name.split('|');
    nm.forEach((n, k) => { b += T(gx + gwid / 2, py + 64 + k * 17, n, { s: 14, c: t.text, a: 'middle', w: 600 }); });
    b += T(gx + gwid / 2, py + 64 + nm.length * 17 + 4, found, { s: 12, f: 'mono', c: pass ? t.ok : t.crit, a: 'middle' });
  }
  // packet
  b += `<g><rect x="${x0 - 30}" y="${py - 7}" width="26" height="14" rx="7" fill="${t.crit}"/><animateTransform attributeName="transform" type="translate" values="0 0;0 0;${lastX - x0 + 20} 0;${lastX - x0 + 20} 0" keyTimes="0;${r(0.6 / DUR)};${r((0.6 + travel) / DUR)};1" dur="${DUR}s" repeatCount="indefinite"/><animate attributeName="opacity" values="1;1;0;0" keyTimes="0;${r((0.6 + travel) / DUR)};${r((0.9 + travel) / DUR)};1" dur="${DUR}s" repeatCount="indefinite"/></g>`;
  // verdict
  const vx = lastX + 28, vw = W - 32 - vx;
  b += rect(vx, py - 66, vw, 132, 14, t.card, t.line);
  b += T(vx + 18, py - 38, S.passed.toUpperCase(), { s: 12.5, f: 'label', c: t.muted, ls: 1 });
  b += T(vx + 16, py + 4, '3', { s: 40, f: 'disp', w: 300, c: t.text });
  b += T(vx + 16 + tw('3', 40, 'disp', 300) + 6, py + 4, S.of, { s: 15, c: t.dim });
  // scale of three verdicts
  const sx = vx + 18, sw3 = (vw - 36 - 8) / 3;
  [t.ok, t.warn, t.crit].forEach((c, k) => { b += rect(sx + k * (sw3 + 4), py + 18, sw3, 5, 2.5, k === 2 ? c : t.line2); });
  const vwid = tw(S.verdict, 13, 'label', 400, 1.2) + 22;
  b += rect(sx, py + 34, vwid, 22, 11, t.critDim, t.crit);
  b += T(sx + vwid / 2, py + 49.5, S.verdict, { s: 13, f: 'label', c: t.crit, a: 'middle', ls: 1.2 });
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ AUTO-CHECK (new)
function autocheck(t, lang) {
  const W = 1000, H = 420;
  const S = {
    en: {
      title: 'New: an alert checks the file that matters on VirusTotal',
      head: 'When the guard raises an alert and a VirusTotal key is set',
      cols: ['What raised the alert', 'What gets checked', 'On VirusTotal'],
      rows: [['wscript.exe', 'ran a script', 'update_helper.js', 'the script it ran'],
        ['rundll32.exe', 'loaded a DLL', 'payload.dll', 'the DLL it loaded'],
        ['powershell.exe', 'was started by a program', 'invoice.pdf.exe', 'the program that started it'],
        ['a connection', 'right after reading cookies', 'panel.stealer.example', 'the domain it talks to']],
      not: 'Not powershell.exe itself: a signed Windows file tells nothing.',
      known: ['Known file', 'only its SHA-256 hash is sent', 'verdict of ~70 engines'],
      unknown: ['Never seen by VirusTotal', 'the program or script is uploaded', 'for analysis · can be turned off'],
      newTag: 'NEW',
    },
    ru: {
      title: 'Новое: тревога сама проверяет на VirusTotal нужный файл',
      head: 'Когда сторож поднимает тревогу, а ключ VirusTotal задан',
      cols: ['Что подняло тревогу', 'Что проверяется', 'На VirusTotal'],
      rows: [['wscript.exe', 'запустил сценарий', 'update_helper.js', 'сам сценарий'],
        ['rundll32.exe', 'загрузил DLL', 'payload.dll', 'загруженная DLL'],
        ['powershell.exe', 'запущен программой', 'invoice.pdf.exe', 'программа, что его запустила'],
        ['соединение', 'сразу после чтения cookie', 'panel.stealer.example', 'домен, с которым оно говорит']],
      not: 'Не сам powershell.exe: подписанный файл Windows ничего не скажет.',
      known: ['Известный файл', 'уходит только отпечаток SHA-256', 'вердикт ~70 движков'],
      unknown: ['VirusTotal его не видел', 'на анализ уходит сам файл', 'это можно выключить в параметрах'],
      newTag: 'НОВОЕ',
    },
  }[lang];
  const DUR = 12, per = DUR / 4;
  let b = panel(t, W, H), css = '';
  const nw = tw(S.newTag, 12, 'label', 400, 1.2) + 20;
  b += rect(32, 26, nw, 22, 11, t.accentDim, t.accent);
  b += T(32 + nw / 2, 41.5, S.newTag, { s: 12, f: 'label', c: t.accentHi, a: 'middle', ls: 1.2 });
  b += T(32 + nw + 14, 43, S.head, { s: 17, c: t.text, w: 600 });
  const colX = [32, 368, 690];
  S.cols.forEach((c, i) => { b += T(colX[i], 86, c.toUpperCase(), { s: 13, f: 'label', c: t.muted, ls: 1 }); });
  b += line(32, 98, W - 32, 98, t.line);
  const top = 112, ph = 66;
  for (let i = 0; i < 4; i++) {
    const [p, did, f, what] = S.rows[i];
    const y = top + i * ph, c = y + 22;
    const from = i * per / DUR * 100, to = (i + 1) * per / DUR * 100 - 1;
    css += holdKf('ac' + i, from, to, 'opacity', '1', '0', 0.8) + `.ac${i}{opacity:0;animation:ac${i} ${DUR}s linear infinite}`;
    // row highlight
    b += `<g class="ac${i}">${rect(24, y + 2, 630, ph - 12, 10, t.accentDim)}</g>`;
    // A: the system process
    const pw = tw(p, 13.5, 'mono') + 22;
    b += rect(40, c - 13, pw, 26, 7, t.card2, t.line2);
    b += T(40 + pw / 2, c + 4.5, p, { s: 13.5, f: 'mono', c: t.dim, a: 'middle' });
    b += T(40, c + 30, did, { s: 13, c: t.muted });
    // arrow
    b += line(40 + pw + 14, c, 360, c, t.line2, 1.5) + `<path d="M${360} ${c - 5}L${367} ${c}L${360} ${c + 5}" fill="none" stroke="${t.muted}" stroke-width="1.5"/>`;
    // B: the culprit
    const fw = tw(f, 13.5, 'mono') + 22;
    b += rect(376, c - 13, fw, 26, 7, t.warnDim, t.warn, 1);
    b += T(376 + fw / 2, c + 4.5, f, { s: 13.5, f: 'mono', c: t.warn, a: 'middle' });
    b += T(376, c + 30, what, { s: 13, c: t.muted });
    // flow into the VirusTotal column
    b += `<path d="M${376 + fw + 8} ${c}C${640} ${c} ${640} ${top + 130} ${684} ${top + 130}" fill="none" stroke="${t.line2}" stroke-width="1.3"/>`;
    b += `<g class="ac${i}"><path d="M${376 + fw + 8} ${c}C${640} ${c} ${640} ${top + 130} ${684} ${top + 130}" fill="none" stroke="${t.accent}" stroke-width="2" stroke-dasharray="6 6"><animate attributeName="stroke-dashoffset" values="24;0" dur="0.7s" repeatCount="indefinite"/></path></g>`;
  }
  b += T(40, top + 4 * ph + 12, S.not, { s: 13.5, c: t.muted });
  // VirusTotal outcomes
  const vx = 690, vw = W - 32 - vx;
  const box = (y, h, head, l1, l2, col, dimc) =>
    rect(vx, y, vw, h, 12, t.card, t.line) + rect(vx, y + 12, 3, h - 24, 1.5, col) +
    T(vx + 18, y + 28, head, { s: 15.5, w: 600, c: t.text }) +
    T(vx + 18, y + 50, l1, { s: 13.5, c: col }) + T(vx + 18, y + 70, l2, { s: 13, c: t.dim });
  b += box(top + 24, 86, S.known[0], S.known[1], S.known[2], t.ok, t.okDim);
  b += box(top + 136, 86, S.unknown[0], S.unknown[1], S.unknown[2], t.warn, t.warnDim);
  // the junction dot
  b += circ(684, top + 130, 5, t.accent);
  b += line(684, top + 67, 684, top + 179, t.line2, 1.3);
  b += line(684, top + 67, vx, top + 67, t.line2, 1.3) + line(684, top + 179, vx, top + 179, t.line2, 1.3);
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ PRIVACY
function privacy(t, lang) {
  const W = 1000, H = 480;
  const S = {
    en: {
      title: 'What leaves your PC, and when',
      pc: 'Your PC', out: 'Outside', border: 'network',
      rows: [
        ['Cookie and password contents', 'never read, never sent', null, 'stop'],
        ['SHA-256 hash of a file', 'on a button, or on an alert if a key is set', 'VirusTotal', 'ok'],
        ['An unknown program or script from an alert', 'the file itself · can be turned off', 'VirusTotal', 'warn'],
        ['Extension ID', 'store check', 'Extension store', 'ok'],
        ['Evidence text for “Ask an AI”', 'goes to your clipboard; you decide where to paste it', null, 'stay'],
        ['Ad blocker', 'no network at all: its CSP forbids it', null, 'stop'],
      ],
    },
    ru: {
      title: 'Что уходит с компьютера и когда',
      pc: 'Ваш компьютер', out: 'Снаружи', border: 'сеть',
      rows: [
        ['Содержимое cookie и паролей', 'не читается и не уходит никогда', null, 'stop'],
        ['Отпечаток SHA-256 файла', 'по кнопке, а с ключом и по тревоге', 'VirusTotal', 'ok'],
        ['Неизвестная программа или сценарий из тревоги', 'сам файл · можно выключить', 'VirusTotal', 'warn'],
        ['Номер расширения', 'проверка по магазину', 'Магазин расширений', 'ok'],
        ['Текст с уликами для «Спросить у ИИ»', 'кладётся в буфер обмена; куда вставить, решаете вы', null, 'stay'],
        ['Блокировщик рекламы', 'в сеть не ходит: запрещает CSP', null, 'stop'],
      ],
    },
  }[lang];
  let b = panel(t, W, H), css = '';
  const bx = 640;
  b += kicker(t, 32, 42, S.pc, t.accentHi);
  b += kicker(t, bx + 28, 42, S.out, t.accentHi);
  // the border
  b += line(bx, 26, bx, H - 24, t.line2, 1.5, 'stroke-dasharray="5 5"');
  const bwid = tw(S.border.toUpperCase(), 11.5, 'label', 400, 1) + 14;
  b += rect(bx - bwid / 2, H - 46, bwid, 20, 10, t.panel, t.line2);
  b += T(bx, H - 32, S.border.toUpperCase(), { s: 11.5, f: 'label', c: t.muted, a: 'middle', ls: 1 });
  const top = 70, ph = 62;
  for (let i = 0; i < S.rows.length; i++) {
    const [what, how, dest, kind] = S.rows[i];
    const y = top + i * ph, c = y + ph / 2;
    const col = kind === 'warn' ? t.warn : kind === 'ok' ? t.note : kind === 'stop' ? t.ok : t.muted;
    b += rect(32, y + 6, 330, ph - 12, 10, t.card, t.line);
    b += circ(50, c, 4, kind === 'stop' ? t.ok : kind === 'warn' ? t.warn : kind === 'ok' ? t.note : t.muted);
    const wl = wrap(what, 290, 14.5);
    wl.slice(0, 2).forEach((ln, k) => { b += T(64, c + 5 - (wl.length - 1) * 9 + k * 18, ln, { s: 14.5, c: t.text, w: k === 0 && wl.length === 1 ? 400 : 400 }); });
    const hl = wrap(how, kind === 'stay' ? 236 : 250, 13);
    if (kind === 'stop') {
      b += line(362, c, bx - 12, c, t.line2, 1.5);
      b += rect(bx - 12, c - 12, 5, 24, 2, t.ok);
      hl.forEach((ln, k) => { b += T(378, c - 8 - (hl.length - 1) * 15 + k * 15, ln, { s: 13, c: t.ok }); });
    } else if (kind === 'stay') {
      b += line(362, c, 380, c, t.line2, 1.5);
      hl.forEach((ln, k) => { b += T(390, c + 4 - (hl.length - 1) * 8 + k * 16, ln, { s: 13, c: t.dim }); });
    } else {
      b += line(362, c, bx + 28, c, col, 1.6, kind === 'warn' ? '' : '');
      b += `<path d="M${bx + 20} ${c - 6}L${bx + 28} ${c}L${bx + 20} ${c + 6}" fill="none" stroke="${col}" stroke-width="1.6"/>`;
      b += `<circle r="3.5" fill="${col}"><animate attributeName="cx" values="370;${bx + 20}" dur="${2.2 + i * 0.3}s" repeatCount="indefinite"/><animate attributeName="opacity" values="0;1;1;0" keyTimes="0;0.1;0.85;1" dur="${2.2 + i * 0.3}s" repeatCount="indefinite"/><set attributeName="cy" to="${c}"/></circle>`;
      hl.forEach((ln, k) => { b += T(378, c - 8 - (hl.length - 1) * 15 + k * 15, ln, { s: 13, c: kind === 'warn' ? t.warn : t.dim }); });
      const dw = W - 32 - (bx + 36);
      b += rect(bx + 36, y + 10, dw, ph - 20, 10, t.card, t.line);
      b += T(bx + 54, c + 5, dest, { s: 15, w: 600, c: t.text });
    }
  }
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ WINDOWS
function windows(t, lang) {
  const W = 1000;
  const S = {
    en: {
      title: '97 Windows settings in 11 groups, each reversible',
      g: { privacy: 'Tracking and telemetry', ads: 'Ads and nagging', ai: 'Copilot, Recall and AI', search: 'Search and Start', explorer: 'Explorer and menus',
        edge: 'Microsoft Edge', onedrive: 'OneDrive', services: 'Services and tasks', apps: 'Built-in apps', gaming: 'Games and input', security: 'Unneeded doors' },
      capA: ['Recommended', 'the safe set at once, after a restore point'], capB: ['Put everything back', 'every value exactly as it was'],
      leg: ['safe', 'has a catch', 'careful', 'filled: in Recommended'],
      never: 'Never turned off', nv: ['Defender', 'SmartScreen', 'UAC', 'Firewall', 'Security updates'],
    },
    ru: {
      title: '97 настроек Windows в 11 группах, каждая обратима',
      g: { privacy: 'Слежка и телеметрия', ads: 'Реклама и навязчивое', ai: 'Copilot, Recall и ИИ', search: 'Поиск и Пуск', explorer: 'Проводник и меню',
        edge: 'Microsoft Edge', onedrive: 'OneDrive', services: 'Службы и задания', apps: 'Встроенные приложения', gaming: 'Игры и ввод', security: 'Лишние двери' },
      capA: ['Рекомендуемое', 'безопасный набор разом, после точки восстановления'], capB: ['Вернуть всё', 'каждое значение ровно таким, каким было'],
      leg: ['безопасно', 'есть оговорка', 'осторожно', 'залито: входит в «Рекомендуемое»'],
      never: 'Никогда не выключает', nv: ['Защитник', 'SmartScreen', 'UAC', 'Брандмауэр', 'Обновления безопасности'],
    },
  }[lang];
  const groups = TW.order.map(k => ({ k, rows: TW.rows.filter(x => x.group === k) }));
  const total = TW.rows.length;
  const tw0 = tw(String(total), 34, 'disp', 300) + 10;
  const capX = 32 + tw0 + 8;
  const capEnd = capX + Math.max(tw(S.capA[1], 14), tw(S.capB[1], 14));
  const legW = S.leg.reduce((a, x) => a + tw(x, 13) + 40, 0) - 22;
  const two = W - 32 - legW < capEnd + 28;
  const sh = two ? 32 : 0;
  const top = 92 + sh, ph = 30, sq = 18, gap = 5, nameW = 250, sx = 32 + nameW + 40;
  const H = top + groups.length * ph + 94;
  const DUR = 14;
  let b = panel(t, W, H), css = '';
  // caption toggles: Recommended <-> Put everything back
  const off0 = 5.5, off1 = 7.5, on0 = 9.5, on1 = 11.5; // seconds: wave out, wave in
  css += holdKf('cb', off0 / DUR * 100 - 2, on0 / DUR * 100 - 2) + `.cb{opacity:0;animation:cb ${DUR}s linear infinite}`;
  css += holdKf('ca', off0 / DUR * 100 - 2, on0 / DUR * 100 - 2, 'opacity', '0', '1') + `.ca{animation:ca ${DUR}s linear infinite}`;
  b += T(32, 50, String(total), { s: 34, f: 'disp', w: 300, c: t.text });
  b += `<g class="ca">` + T(capX, 38, S.capA[0].toUpperCase(), { s: 13, f: 'label', c: t.accentHi, ls: 1 }) + T(capX, 58, S.capA[1], { s: 14, c: t.dim }) + '</g>';
  b += `<g class="cb">` + T(capX, 38, S.capB[0].toUpperCase(), { s: 13, f: 'label', c: t.warn, ls: 1 }) + T(capX, 58, S.capB[1], { s: 14, c: t.dim }) + '</g>';
  // legend on the right
  let lx = W - 32;
  const leg = [[S.leg[3], null], [S.leg[2], 'caution'], [S.leg[1], 'mild'], [S.leg[0], 'safe']];
  const rc = k => k === 'safe' ? t.accent : k === 'mild' ? t.warn : t.crit;
  if (two) {
    // the caption is too long to share its line: the legend gets its own row under it
    let x = 32;
    const y = 54 + sh;
    for (const [txt, k] of [...leg].reverse()) {
      b += k ? rect(x, y - 11, 12, 12, 3, rc(k)) : rect(x, y - 11, 12, 12, 3, t.text, null, 1, 'opacity="0.55"');
      x += 18;
      b += T(x, y, txt, { s: 13, c: t.muted });
      x += tw(txt, 13) + 22;
    }
  } else for (const [txt, k] of leg) {
    const w = tw(txt, 13);
    lx -= w; b += T(lx, 54, txt, { s: 13, c: t.muted });
    lx -= 18;
    b += k ? rect(lx, 43, 12, 12, 3, rc(k)) : rect(lx, 43, 12, 12, 3, t.text, null, 1, 'opacity="0.55"');
    lx -= 22;
  }
  b += line(32, 74 + sh, W - 32, 74 + sh, t.line);
  // rows
  let idx = 0;
  const totalRec = TW.rows.filter(x => x.rec).length;
  groups.forEach((g, gi) => {
    const y = top + gi * ph;
    b += T(32, y + 14, S.g[g.k], { s: 14.5, c: t.text });
    b += T(32 + nameW + 20, y + 14, String(g.rows.length), { s: 13, f: 'mono', c: t.muted, a: 'end' });
    g.rows.forEach((row, k) => {
      const x = sx + k * (sq + gap), yy = y + 0;
      const c = rc(row.risk);
      b += rect(x + 0.75, yy + 0.75, sq - 1.5, sq - 1.5, 4, 'none', c, 1.5);
      if (row.rec) {
        // wave: fill goes out left to right, comes back in the same order
        const d = (idx / total) * 1.6;
        const a1 = (off0 + d) / DUR * 100, a2 = (on0 + d) / DUR * 100;
        css += `.w${idx}{animation:wv ${DUR}s linear infinite;animation-delay:${r(-(DUR) + d)}s}`;
        b += rect(x, yy, sq, sq, 4, c, null, 1, `class="wv w${idx}"`);
      }
      idx++;
    });
  });
  // one keyframe for all squares, shifted by delay: on, off between off0..on0
  const kOff = off0 / DUR * 100, kOn = on0 / DUR * 100;
  css += `@keyframes wv{0%{opacity:1}${r(kOff)}%{opacity:1}${r(kOff + 1.5)}%{opacity:0}${r(kOn)}%{opacity:0}${r(kOn + 1.5)}%{opacity:1}100%{opacity:1}}`;
  // never turned off
  const ny = top + groups.length * ph + 30;
  b += line(32, ny - 14, W - 32, ny - 14, t.line);
  b += kicker(t, 32, ny + 22, S.never, t.ok, 13);
  let nx = 32 + 32 + tw(S.never.toUpperCase(), 13, 'label', 400, 1.1) + 18;
  for (const n of S.nv) {
    const c = chip(t, nx, ny + 4, n, { s: 13.5, fg: t.text, bg: t.okDim, bd: t.ok, h: 30, dot: t.ok });
    b += c.svg; nx += c.w + 8;
  }
  return { W, H, title: S.title, body: b, css };
}

// ================================================================ ARCHITECTURE
function arch(t, lang) {
  const W = 1000, H = 560;
  const S = {
    en: {
      title: 'How CookieGuard works: sources, agents, guard, watchdog, outputs',
      cols: ['Sources', 'Watch agents', 'Guard', 'Results'],
      src: [['Windows Security log', '4656 / 4663 file access', '4688 process launches'], ['Browser data', 'Cookies · Login Data', 'Local State · decoy Profile 99'], ['Connections', 'every 3 s, with DNS names', 'and the owner of each']],
      ag: ['File audit', 'Decoy profiles', 'Debug port', 'Encryption key', 'Shadow copies', 'Injection', 'Exfil network', 'hosts'],
      guard: ['Guard', 'SYSTEM service', 'from boot, no window'],
      out: [['Network watch', '10 minutes on the suspect'], ['Event journal', 'logs\\events-YYYY-MM.jsonl'], ['CookieGuard window', 'alerts and actions'], ['VirusTotal', 'the file that matters, on alert']],
      dog: ['Watchdog', 'state\\agents.json roll call'], restarts: 'separate process, restarts the guard', heal: 'checks every part once a minute, switches back on what was turned off',
    },
    ru: {
      title: 'Как устроен CookieGuard: источники, агенты, сторож, наблюдатель, итог',
      cols: ['Источники', 'Агенты', 'Сторож', 'Итог'],
      src: [['Журнал безопасности', '4656 / 4663 доступ к файлам', '4688 запуск программ'], ['Данные браузера', 'Cookies · Login Data', 'Local State · приманка Profile 99'], ['Соединения', 'раз в 3 с, с именами из DNS', 'и владельцем каждого']],
      ag: ['Аудит файла', 'Приманка', 'Отладочный порт', 'Ключ шифрования', 'Теневые копии', 'Внедрение', 'Сеть', 'hosts'],
      guard: ['Сторож', 'служба от SYSTEM', 'с загрузки, без окна'],
      out: [['Наблюдение в сети', '10 минут за подозреваемым'], ['Журнал событий', 'logs\\events-YYYY-MM.jsonl'], ['Окно CookieGuard', 'тревоги и действия'], ['VirusTotal', 'нужный файл, по тревоге']],
      dog: ['Наблюдатель', 'перекличка state\\agents.json'], restarts: 'отдельный процесс, поднимает сторожа', heal: 'раз в минуту проверяет каждую часть и включает обратно выключенное',
    },
  }[lang];
  let b = panel(t, W, H), css = '';
  const colX = [32, 300, 520, 720];
  S.cols.forEach((c, i) => { b += T(colX[i], 44, c.toUpperCase(), { s: 13, f: 'label', c: t.muted, ls: 1 }); });
  b += line(32, 58, W - 32, 58, t.line);
  // sources
  const sh = 92, sTop = 76;
  const srcY = [];
  S.src.forEach((s, i) => {
    const y = sTop + i * (sh + 14);
    b += rect(32, y, 240, sh, 12, t.card, t.line);
    b += T(50, y + 28, s[0], { s: 15.5, w: 600, c: t.text });
    b += T(50, y + 52, s[1], { s: 13, c: t.dim });
    b += T(50, y + 71, s[2], { s: 13, c: t.dim });
    srcY.push(y + sh / 2);
  });
  // agents column
  const aTop = 76, ah = 34, ag = 6;
  const agY = [];
  S.ag.forEach((a, i) => {
    const y = aTop + i * (ah + ag);
    b += rect(300, y, 180, ah, 17, t.card, t.line);
    b += circ(318, y + ah / 2, 4, t.ok);
    b += T(332, y + ah / 2 + 5, a, { s: 14, c: t.text });
    agY.push(y + ah / 2);
  });
  const agBottom = aTop + 8 * (ah + ag) - ag;
  // guard
  const gx = 520, gy = 150, gw = 168, gh = 150;
  b += rect(gx, gy, gw, gh, 16, t.accentDim, t.accent, 1.5);
  b += coreShield(t, gx + 30, gy + 34, 30, t.accent);
  b += T(gx + 52, gy + 41, S.guard[0], { s: 19, w: 600, c: t.text });
  b += T(gx + 18, gy + 84, S.guard[1], { s: 14, c: t.text });
  b += T(gx + 18, gy + 106, S.guard[2], { s: 13, c: t.dim });
  // flows: sources -> agents (bundle), agents -> guard
  const flow = (d, c, dur = 1.2, w = 1.4) => `<path d="${d}" fill="none" stroke="${t.line2}" stroke-width="${w}"/><path d="${d}" fill="none" stroke="${c}" stroke-width="${w + 0.4}" stroke-dasharray="3 11" opacity="0.9"><animate attributeName="stroke-dashoffset" values="28;0" dur="${dur}s" repeatCount="indefinite"/></path>`;
  srcY.forEach((y, i) => { b += flow(`M272 ${y}C286 ${y} 286 ${agY[i * 3 + 1]} 300 ${agY[i * 3 + 1]}`, t.accent, 1.4); });
  agY.forEach((y, i) => { b += flow(`M480 ${y}C500 ${y} 500 ${gy + gh / 2} ${gx} ${gy + gh / 2}`, t.ok, 1.1 + (i % 3) * 0.2, 1); });
  // outputs
  const oTop = 76, oh = 64;
  const outY = [];
  S.out.forEach((o, i) => {
    const y = oTop + i * (oh + 12);
    const isNew = i === 3;
    b += rect(720, y, W - 32 - 720, oh, 12, t.card, isNew ? t.accent : t.line, isNew ? 1.3 : 1);
    b += T(738, y + 27, o[0], { s: 15, w: 600, c: t.text });
    b += T(738, y + 48, o[1], { s: 12.5, f: o[1].includes('\\') ? 'mono' : 'sans', c: t.dim });
    outY.push(y + oh / 2);
  });
  outY.forEach((y, i) => { b += flow(`M${gx + gw} ${gy + gh / 2}C${gx + gw + 16} ${gy + gh / 2} ${704} ${y} ${720} ${y}`, t.accent, 1.3); });
  // watchdog, straight under the guard
  const dy = 372, dh = 84;
  const dw = Math.max(gw + 20, 18 + Math.max(tw(S.restarts, 13), tw(S.dog[1], 12, 'mono')) + 22);
  b += rect(gx - 10, dy, dw, dh, 14, t.card, t.line2);
  b += circ(gx + 8, dy + 24, 4.5, t.ok);
  b += T(gx + 20, dy + 29, S.dog[0], { s: 16, w: 600, c: t.text });
  b += T(gx + 8, dy + 51, S.restarts, { s: 13, c: t.warn });
  b += T(gx + 8, dy + 70, S.dog[1], { s: 12, f: 'mono', c: t.dim });
  const ax = gx + gw / 2;
  b += `<path d="M${ax} ${dy - 4}V${gy + gh + 8}" fill="none" stroke="${t.warn}" stroke-width="1.6" stroke-dasharray="5 5"><animate attributeName="stroke-dashoffset" values="20;0" dur="1s" repeatCount="indefinite"/></path>`;
  b += `<path d="M${ax - 6} ${gy + gh + 14}L${ax} ${gy + gh + 6}L${ax + 6} ${gy + gh + 14}" fill="none" stroke="${t.warn}" stroke-width="1.6"/>`;
  // roll call: agents -> watchdog
  b += `<path d="M390 ${agBottom}C390 ${dy + dh / 2} 420 ${dy + dh / 2} ${gx - 10} ${dy + dh / 2}" fill="none" stroke="${t.line2}" stroke-width="1.2" stroke-dasharray="2 5"/>`;
  // self-heal note
  const hy = H - 58;
  b += line(32, hy - 18, W - 32, hy - 18, t.line);
  b += `<g transform="translate(32 ${hy - 4})"><path d="M18 9a8 8 0 0 1-14.3 4.9M2 9a8 8 0 0 1 14.3-4.9" fill="none" stroke="${t.ok}" stroke-width="1.8" stroke-linecap="round"/><path d="M16.5 0.5v4.5H12M3.5 18v-4.5H8" fill="none" stroke="${t.ok}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><animateTransform attributeName="transform" type="rotate" from="0 10 9" to="360 10 9" dur="6s" repeatCount="indefinite" additive="sum"/></g>`;
  b += T(66, hy + 11, S.heal, { s: 14.5, c: t.dim });
  return { W, H, title: S.title, body: b, css };
}


// ================================================================ FOOTER
function footer(t, lang) {
  const W = 1000, H = 132;
  const S = {
    en: { title: 'CookieGuard: free, MIT, every rule readable', a: 'Free and open source, MIT.', b: 'Every rule is plain text in lib\\. Read it before you trust it.', k: 'Windows 10 · 11' },
    ru: { title: 'CookieGuard: бесплатно, MIT, каждое правило можно прочитать', a: 'Бесплатно и открыто, MIT.', b: 'Каждое правило — текст в lib\\. Прочитайте, прежде чем доверять.', k: 'Windows 10 · 11' },
  }[lang];
  let b = panel(t, W, H);
  b += logo(34, 30, 64);
  b += T(104, 58, 'CookieGuard', { s: 26, f: 'disp', w: 600, c: t.text });
  b += T(104, 84, S.a + ' ' + S.b, { s: 14.5, c: t.dim });
  b += T(W - 34, 58, S.k.toUpperCase(), { s: 13, f: 'label', c: t.muted, a: 'end', ls: 1 });
  b += `<defs><linearGradient id="frun" x1="0" x2="1" y1="0" y2="0"><stop offset="0" stop-color="${t.ok}" stop-opacity="0"/><stop offset="0.7" stop-color="${t.ok}" stop-opacity="0.9"/><stop offset="1" stop-color="${t.ok}" stop-opacity="0"/></linearGradient><clipPath id="fhl"><rect x="34" y="106" width="${W - 68}" height="4"/></clipPath></defs>`;
  b += line(34, 107.5, W - 34, 107.5, t.line, 1);
  b += `<g clip-path="url(#fhl)"><rect x="-220" y="106.5" width="220" height="2" fill="url(#frun)"><animate attributeName="x" values="-220;${W};${W}" keyTimes="0;0.45;1" dur="5s" begin="2.5s" repeatCount="indefinite"/></rect></g>`;
  return { W, H, title: S.title, body: b };
}

// ================================================================ DOWNLOAD BUTTON
function download(lang) {
  const S = { en: ['Download for Windows', 'latest release · zip'], ru: ['Скачать для Windows', 'последний выпуск · zip'] }[lang];
  const w1 = tw(S[0], 17, 'sans', 600), w2 = tw(S[1], 12.5, 'mono');
  const W = Math.ceil(Math.max(w1, w2) + 92), H = 56;
  const b = rect(0, 0, W, H, 12, '#6D5BF0') +
    `<g transform="translate(20 16)" fill="none" stroke="#FFFFFF" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 2v13M6.5 9.5L12 15l5.5-5.5M3 19.5h18"/></g>` +
    T(60, 26, S[0], { s: 17, w: 600, c: '#FFFFFF' }) + T(60, 44, S[1], { s: 12.5, f: 'mono', c: '#E2DDFF' });
  return { W, H, title: S[0], body: b };
}

// ================================================================ ICONS
const ICON = {
  guard: '<path d="M12 3l7 3v5c0 4.6-3 8.4-7 10-4-1.6-7-5.4-7-10V6l7-3z"/><path d="M9 12l2.2 2.2L15.5 10"/>',
  cookie: '<path d="M20.6 12.6A8.6 8.6 0 1 1 11.4 3.4a3 3 0 0 0 3.8 3.8 3 3 0 0 0 5.4 5.4z"/><circle cx="9" cy="10" r=".9" fill="currentColor"/><circle cx="13" cy="15" r=".9" fill="currentColor"/><circle cx="8.5" cy="15.5" r=".9" fill="currentColor"/>',
  agents: '<circle cx="12" cy="12" r="2.2"/><path d="M7.8 16.2a6 6 0 0 1 0-8.4M16.2 7.8a6 6 0 0 1 0 8.4M4.9 19.1a10 10 0 0 1 0-14.2M19.1 4.9a10 10 0 0 1 0 14.2"/>',
  decoy: '<circle cx="12" cy="8" r="3.4" stroke-dasharray="2.4 2"/><path d="M5 20.5c0-3.8 3.1-6.3 7-6.3s7 2.5 7 6.3" stroke-dasharray="2.4 2"/>',
  network: '<circle cx="12" cy="12" r="8.8"/><path d="M3.2 12h17.6M12 3.2c2.6 2.6 2.6 15 0 17.6M12 3.2c-2.6 2.6-2.6 15 0 17.6"/>',
  file: '<path d="M13.5 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h4.5"/><path d="M13.5 3L19 8.5V11M13.5 3v5.5H19"/><circle cx="16" cy="16.5" r="3"/><path d="M18.2 18.7L21 21.5"/>',
  baseline: '<path d="M12 3.5l8.5 4.5-8.5 4.5L3.5 8z"/><path d="M3.5 12.5l8.5 4.5 8.5-4.5M3.5 16.5l8.5 4.5 8.5-4.5"/>',
  undo: '<path d="M8.5 13.5L4 9l4.5-4.5"/><path d="M4 9h10a6 6 0 0 1 0 12h-3"/>',
  quarantine: '<rect x="4.5" y="10.5" width="15" height="10" rx="2"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5M12 14.5v2.5"/>',
  adblock: '<circle cx="12" cy="12" r="8.8"/><path d="M5.8 5.8l12.4 12.4"/>',
  dns: '<rect x="3.5" y="4.5" width="17" height="15" rx="2"/><path d="M3.5 9.5h17M3.5 14.5h17M9 4.5v5M15 9.5v5M9 14.5v5"/>',
  windows: '<rect x="4" y="4" width="7" height="7" rx="1.2"/><rect x="13" y="4" width="7" height="7" rx="1.2"/><rect x="4" y="13" width="7" height="7" rx="1.2"/><rect x="13" y="13" width="7" height="7" rx="1.2"/>',
  heal: '<path d="M20 12a8 8 0 0 1-14.3 4.9M4 12a8 8 0 0 1 14.3-4.9"/><path d="M18.6 3.2v4.4h-4.4M5.4 20.8v-4.4h4.4"/>',
  autovt: '<circle cx="10.5" cy="10.5" r="6.8"/><path d="M15.5 15.5L21 21"/><path d="M11.4 6.6L9 11h3.2l-2.2 4"/>',
};
function icon(name, isNew) {
  const W = 40, H = 40;
  const stroke = isNew ? '#FFFFFF' : '#B3A8FF';
  const bg = isNew ? '#6D5BF0' : '#151A2E', bd = isNew ? '#6D5BF0' : '#2B3152';
  const body = rect(0.5, 0.5, 39, 39, 10, bg, bd) +
    `<g transform="translate(8 8)" fill="none" stroke="${stroke}" color="${stroke}" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${ICON[name]}</g>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">${body}</svg>\n`;
}

// ================================================================ SOCIAL PREVIEW (1280x640, dark)
function social() {
  const t = TH.dark, W = 1280, H = 640, cx = 318, cy = 318;
  let b = rect(0, 0, W, H, 0, t.panel);
  b += `<defs><pattern id="dots" width="26" height="26" patternUnits="userSpaceOnUse"><circle cx="13" cy="13" r="1.1" fill="${t.dim}" opacity="0.08"/></pattern></defs>` + rect(0, 0, W, H, 0, 'url(#dots)');
  b += circ(cx, cy, 236, 'none', `stroke="${t.line}"`);
  for (let a = 0; a < 360; a += 5) { const long = a % 45 === 0; const [x0, y0] = polar(cx, cy, 236, a), [x1, y1] = polar(cx, cy, long ? 248 : 242, a); b += line(x0, y0, x1, y1, long ? t.line2 : t.line); }
  for (let i = 0; i < 16; i++) b += `<path d="${wedge(cx, cy, 176, 120 + i * 5, 120 + (i + 1) * 5 + 0.3)}" fill="${t.ok}" opacity="${r(0.015 + (i / 16) * 0.2)}"/>`;
  const [ex, ey] = polar(cx, cy, 176, 200); b += line(cx, cy, ex, ey, t.ok, 1.8, 'opacity="0.85"');
  const R = 192, C = 2 * Math.PI * R, seg = C / 11, sw = 10;
  b += `<circle cx="${cx}" cy="${cy}" r="${R}" fill="none" stroke="${t.ok}" stroke-width="${sw}" stroke-linecap="round" stroke-dasharray="${r(seg - 16 - sw)} ${r(16 + sw)}" transform="rotate(-86 ${cx} ${cy})"/>`;
  b += circ(cx, cy, 164, 'none', `stroke="${t.line2}"`);
  b += circ(cx, cy, 116, t.card, `stroke="${t.line}"`);
  b += coreShield(t, cx, cy + 2, 122, t.ok);
  for (let i = 0; i < 8; i++) { const [x, y] = polar(cx, cy, 236, -67.5 + i * 45); b += circ(x, y, 6, t.ok, `stroke="${t.panel}" stroke-width="2.5"`); }
  const X = 636;
  b += kicker(t, X, 196, 'Security suite for Windows', t.accentHi, 18);
  b += logo(X - 4, 222, 92);
  b += T(X + 94, 298, 'CookieGuard', { s: 84, f: 'disp', w: 600, c: t.text, ls: -0.8 });
  b += T(X, 362, 'Protects what infostealers actually steal:', { s: 28, c: t.dim });
  b += T(X, 400, 'your browser sessions and passwords.', { s: 28, c: t.text, w: 600 });
  let x = X;
  for (const c of ['8 watch agents', 'Decoy profiles', 'Free, MIT']) {
    const ch = chip(t, x, 444, c, { s: 17, dot: t.accent, h: 40, pad: 18 }); b += ch.svg; x += ch.w + 10;
  }
  b += line(48, 592, W - 48, 592, t.line);
  b += rect(400, 591, 260, 2, 1, t.ok, null, 1, 'opacity="0.8"');
  b += T(48, 620, 'GITHUB.COM/SPAWRON/COOKIEGUARD', { s: 15, f: 'label', c: t.muted, ls: 1.4 });
  b += T(W - 48, 620, 'WINDOWS 10 · 11', { s: 15, f: 'label', c: t.muted, a: 'end', ls: 1.4 });
  return { W, H, title: 'CookieGuard', body: b };
}

// ================================================================ build
const GRAPHICS = { hero, stats, theft, agents, checkpoints, autocheck, privacy, windows, arch, footer };
function build() {
  const files = {};
  for (const lang of ['en', 'ru']) {
    for (const th of ['dark', 'light']) {
      for (const [name, fn] of Object.entries(GRAPHICS)) {
        uid = 0;
        const g = fn(TH[th], lang);
        files[`${name}.${lang}.${th}.svg`] = svg(g.W, g.H, g.title, g.body, g.css || '');
      }
    }
    const d = download(lang);
    files[`download.${lang}.svg`] = svg(d.W, d.H, d.title, d.body);
  }
  for (const n of Object.keys(ICON)) files[`icons/${n}.svg`] = icon(n, n === 'autovt');
  const s = social();
  files['_social.svg'] = svg(s.W, s.H, s.title, s.body);
  return files;
}
function measure() {
  const list = [...missing.values()];
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cgm-'));
  const html = `<!doctype html><meta charset="utf-8"><body><script>
const FAM=${JSON.stringify(FAM)};const L=${JSON.stringify(list)};
const c=document.createElement('canvas').getContext('2d');const o={};
for(const x of L){c.font=x.weight+' '+x.size+'px '+FAM[x.fam];c.fontStretch=x.fam==='label'?'semi-condensed':'normal';
o[x.fam+'|'+x.weight+'|'+x.size+'|'+x.str]=c.measureText(x.str).width;}
document.body.innerHTML='<pre id=o></pre>';document.getElementById('o').textContent=JSON.stringify(o);
</script></body>`;
  const f = path.join(tmp, 'm.html');
  fs.writeFileSync(f, html);
  const outp = execFileSync(CHROME, ['--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check', '--disable-extensions', `--user-data-dir=${path.join(tmp, 'p')}`, '--dump-dom', 'file:///' + f.replace(/\\/g, '/')], { encoding: 'utf8', maxBuffer: 64 << 20 });
  const m = outp.match(/<pre id="o">([\s\S]*?)<\/pre>/);
  const txt = m[1].replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"');
  Object.assign(cache, JSON.parse(txt));
  fs.writeFileSync(CACHE, JSON.stringify(cache));
  try { fs.rmSync(tmp, { recursive: true, force: true }); } catch { }
}
let files = build();
for (let pass = 0; pass < 3 && missing.size; pass++) { measure(); missing.clear(); files = build(); }
for (const [n, s] of Object.entries(files)) {
  const p = n.startsWith('_') ? path.join(HERE, n.slice(1)) : path.join(OUT, n);
  fs.writeFileSync(p, s);
}
console.log('written', Object.keys(files).length, 'files; tweaks', TW.rows.length, 'groups', TW.order.length,
  'rec', TW.rows.filter(x => x.rec).length, JSON.stringify(TW.order.map(k => [k, TW.rows.filter(x => x.group === k).length])));
