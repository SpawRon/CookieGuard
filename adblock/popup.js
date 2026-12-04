// Окно по щелчку на значке: выключить или включить блокировку
// на открытом сайте. Адрес вкладки доступен только в момент щелчка
// (право activeTab) — расширение не следит, какие сайты вы открываете.

const $ = (id) => document.getElementById(id);

function siteOf(url) {
  try {
    const u = new URL(url);
    if (!/^https?:$/.test(u.protocol)) return '';
    return u.hostname.replace(/^www\./, '');
  } catch (e) { return ''; }
}

async function main() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  const site = tab ? siteOf(tab.url || '') : '';
  $('host').textContent = site || '—';

  let { allow = [] } = await chrome.storage.local.get('allow');
  const isOff = () => allow.some(d => site === d || site.endsWith('.' + d));

  const paint = () => {
    const off = isOff();
    $('state').textContent = off ? t('popupOff') : t('popupOn');
    $('state').className = off ? 'warn' : 'ok';
    $('toggle').textContent = off ? t('popupEnable') : t('popupDisable');
    $('toggle').disabled = !site;
  };
  paint();

  try {
    const n = await chrome.action.getBadgeText({ tabId: tab.id });
    if (n) $('count').textContent = t('popupBlocked', n);
  } catch (e) { }

  $('toggle').addEventListener('click', async () => {
    if (!site) return;
    if (isOff()) allow = allow.filter(d => !(site === d || site.endsWith('.' + d)));
    else allow = [...allow, site];
    await chrome.storage.local.set({ allow });
    paint();
    $('reloadHint').style.display = 'block';
  });
  $('reload').addEventListener('click', () => { if (tab) chrome.tabs.reload(tab.id); window.close(); });
  $('opts').addEventListener('click', () => chrome.runtime.openOptionsPage());

  // «Скрыть элемент»: выбор блока мышью прямо на странице (picker.js)
  $('pick').disabled = !site;
  $('pick').addEventListener('click', async () => {
    if (!tab || !site) return;
    const msg = { t: 'pick', hover: true };
    try { await chrome.tabs.sendMessage(tab.id, msg, { frameId: 0 }); }
    catch (e) {
      // вкладка открыта до обновления расширения — подкладываем скрипты
      try {
        await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ['proc.js', 'content.js', 'picker.js'] });
        await chrome.tabs.sendMessage(tab.id, msg, { frameId: 0 });
      } catch (e2) { }
    }
    window.close();
  });

  // Что вы сами скрыли на этом сайте — с кнопкой «Вернуть»
  try {
    const mine = site ? await chrome.runtime.sendMessage({ t: 'my-rules', url: tab.url }) : [];
    if (mine && mine.length) {
      $('mine').hidden = false;
      for (const line of mine) {
        const li = document.createElement('li');
        const c = document.createElement('code');
        c.textContent = line.slice(line.indexOf('##') + 2);
        c.title = line;
        const b = document.createElement('button');
        b.textContent = t('popupMineDel');
        b.addEventListener('click', async () => {
          await chrome.runtime.sendMessage({ t: 'del-rule', line });
          li.remove();
          $('reloadHint').style.display = 'block';
        });
        li.append(c, b);
        $('mineList').appendChild(li);
      }
    }
  } catch (e) { }

  try {
    const meta = await (await fetch('data/lists-meta.json')).json();
    $('lists').textContent = meta.date
      ? t('popupLists', meta.date, meta.network, meta.cosmetic)
      : t('popupNoLists');
  } catch (e) { $('lists').textContent = t('popupNoLists'); }

  // Опасные сайты: сколько остановлено и насколько свежи списки
  try {
    const r = await chrome.runtime.sendMessage({ t: 'threat-stats' });
    if (r && r.total) {
      const s = r.stats || {};
      const today = (s.day === new Date().toISOString().slice(0, 10)) ? (s.today || 0) : 0;
      const when = r.date ? new Date(r.date).toLocaleDateString(undefined, { day: '2-digit', month: '2-digit' }) : '—';
      $('threats').textContent = t('popupThreats', today, s.total || 0, r.total.toLocaleString(), when);
      $('threats').className = today ? 'warn' : 'muted';
    } else {
      $('threats').textContent = t('popupNoThreats');
    }
  } catch (e) { }
}
main();
