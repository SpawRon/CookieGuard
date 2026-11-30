// Страница вместо опасного сайта.
//
// Сюда переводит вкладку фоновая часть, когда правило из списков
// опасных сайтов остановило переход. В адресе страницы — куда шли (u)
// и какое правило сработало (r): по номеру правила видно, какой список
// и что это за угроза. Никуда наружу эта страница не ходит.

const $ = (id) => document.getElementById(id);
const params = new URLSearchParams(location.search);
const target = params.get('u') || '';
const ruleId = Number(params.get('r') || 0);

function hostOf(u) {
  try { return new URL(u).hostname.replace(/^www\./, ''); } catch (e) { return ''; }
}
const host = hostOf(target);

async function ask(msg) {
  try { return await chrome.runtime.sendMessage(msg); } catch (e) { return null; }
}

async function main() {
  $('host').textContent = host || t('blkUnknownHost');
  $('url').textContent = target;
  document.title = t('blkTabTitle') + (host ? ' · ' + host : '');

  const info = await ask({ t: 'threat-info', r: ruleId });
  const kind = (info && info.list && info.list.kind) || 'unknown';
  $('kindName').textContent = t('blkKindName_' + kind);
  $('kindText').textContent = t('blkKind_' + kind);
  if (info && info.list) {
    $('src').textContent = t('blkSource', info.list.name, info.date || '—', (info.total || 0).toLocaleString());
  } else {
    $('src').textContent = t('blkSourceUnknown');
  }

  // Уйти — на новую вкладку, а не «назад»: назад чаще всего ведёт на
  // ту самую страницу, которая сюда перебросила
  $('leave').addEventListener('click', async () => {
    const tab = await chrome.tabs.getCurrent();
    if (tab) chrome.tabs.update(tab.id, { url: 'chrome://newtab/' });
  });
  $('back').addEventListener('click', () => {
    if (history.length > 1) history.back(); else $('leave').click();
  });

  if (!host) { $('risk').style.display = 'none'; return; }

  $('once').addEventListener('click', async () => {
    $('state').textContent = '';
    const ok = await ask({ t: 'allow-once', host });
    if (ok) location.replace(target);
    else $('state').textContent = t('blkFailed');
  });
  $('always').addEventListener('click', async () => {
    if (!confirm(t('blkAlwaysConfirm', host))) return;
    const ok = await ask({ t: 'allow-always', host });
    if (ok) location.replace(target);
    else $('state').textContent = t('blkFailed');
  });
}
main();
