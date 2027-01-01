// Connects the page guard to the saved settings, and asks the user about redirects.
const isTop = window === top;
const send = msg => browser.runtime.sendMessage(msg);
let config = { off: false, allow: [] };
// Not crypto.randomUUID, which is missing on http pages.
const secret = () => [...crypto.getRandomValues(new Uint32Array(4))].map(n => n.toString(36)).join('');
const channel = 'mkay:' + secret();
const hello = () => !document.dispatchEvent(new CustomEvent('mkay:hello', { detail: channel, cancelable: true }));
if (!hello()) document.addEventListener('mkay:ready', hello, { once: true }); // guard.js has not started yet

const configure = extra => document.dispatchEvent(new CustomEvent(channel, {
  detail: JSON.stringify({ ...config, allow: [...config.allow, ...(extra || [])] }),
}));
async function loadConfig(hide) {
  config = await send({ type: 'config', hide }) || config;
  configure();
}
loadConfig(true);
browser.storage.onChanged.addListener(() => loadConfig(false));

document.addEventListener('mkay:blocked', e => {
  if (isTop) onBlocked(e.detail); else send({ type: 'blocked', detail: e.detail });
});
if (isTop) browser.runtime.onMessage.addListener(m => { if (m.type === 'blocked') onBlocked(m.detail); });

const siteOf = host => {
  const p = host.toLowerCase().split('.');
  if (/^[\d.]+$/.test(host) || p.length <= 2) return host;
  const twoPart = p.at(-1).length === 2 && /^(com?|org|net|gov|edu|ac|ne|or)$/.test(p.at(-2));
  return p.slice(twoPart ? -3 : -2).join('.');
};

const declined = new Set(); // destinations refused since this page loaded
let dialog, notice, timer;
let asking; // the question the Mac app is showing: { token, url, kind }

// detail: {"url": ..., "kind": "tab" (this tab was being sent away) or "new" (a new tab)}
async function onBlocked(detail) {
  const { url: href, kind } = JSON.parse(detail);
  const url = new URL(href);
  if (!/^https?:$/.test(url.protocol) || dialog || asking) return;
  const verdict = await send({ type: 'judge', url: url.href });
  if (dialog || asking) return;
  if (verdict === 'go' && kind === 'tab') { permit(url); location.href = url.href; }
  else if (verdict === 'ask' && !declined.has(siteOf(url.hostname))) {
    asking = { token: secret(), url, kind };
    if (await send({ type: 'native-ask', token: asking.token, url: url.href, kind })) return;
    asking = null;
    ask(url, kind);
  }
  else if (verdict !== 'go') showNotice(url, kind);
}
// The app's answer. The token proves it is not the page answering for the user.
document.addEventListener('mkay:answer', e => {
  const { token, choice, remember } = JSON.parse(e.detail);
  if (!asking || token !== asking.token) return;
  const { url, kind } = asking;
  asking = null;
  if (remember) send({ type: 'remember', choice, url: url.href });
  if (choice === 'deny') declined.add(siteOf(url.hostname));
  else if (kind === 'tab') { permit(url); location.href = url.href; } // the app opens new tabs itself
});

const permit = url => configure([siteOf(url.hostname)]);

// Made to look like a system glass alert, which Safari does not let extensions show.
const STYLE = `
  *{box-sizing:border-box;margin:0} :host{--text:#000;--soft:#0009;--glass:#f7f7f9b8;--fill:#7878802e;--edge:#fffc;--main:#000;--on:#fff}
  @media(prefers-color-scheme:dark){:host{--text:#fff;--soft:#ffffffbf;--glass:#1e1e22c7;--fill:#ffffff24;--edge:#ffffff40;--main:#fff;--on:#000}}
  .glass{font:15px/1.35 -apple-system,sans-serif;color:var(--text);background:var(--glass);
    -webkit-backdrop-filter:blur(36px) saturate(190%);backdrop-filter:blur(36px) saturate(190%);
    box-shadow:inset 0 0 0 .5px var(--edge),inset 0 1px 1px var(--edge),0 16px 60px #0000004d}
  .dim{position:fixed;inset:0;background:#0003;display:grid;place-items:center;animation:fade .2s}
  .alert{width:min(320px,90vw);padding:22px 16px 16px;border-radius:34px;animation:pop .32s cubic-bezier(.2,1.2,.4,1)}
  h1{font-size:17px;text-wrap:balance;font-weight:600;padding:0 8px 6px} p{color:var(--soft);padding:0 8px;overflow-wrap:anywhere}
  label{display:flex;gap:8px;align-items:center;padding:14px 8px 18px;color:var(--soft)} input{width:15px;height:15px;accent-color:#0a84ff}
  .row{display:flex;gap:8px} a,button{flex:1;font:inherit;font-weight:600;height:44px;line-height:44px;text-align:center;border:0;padding:0 16px;
    border-radius:22px;background:var(--fill);color:var(--text);text-decoration:none;cursor:pointer;white-space:nowrap;outline-offset:2px}
  a:active,button:active{opacity:.7} .main{background:var(--main);color:var(--on)}
  .note{width:300px;padding:14px;border-radius:26px;font-size:13px} .note p{color:var(--text)} .note .row{margin-top:12px}
  .note a,.note button{height:32px;line-height:32px;border-radius:16px}
  @keyframes fade{from{opacity:0}} @keyframes pop{from{opacity:0;transform:scale(1.12)}}
  @media(prefers-reduced-motion:reduce){*{animation:none!important}}
  @media(prefers-reduced-transparency:reduce){:host{--glass:#f2f2f7}} @media(prefers-reduced-transparency:reduce) and (prefers-color-scheme:dark){:host{--glass:#2c2c2e}}`;

// Builds an overlay in a closed shadow root so the page cannot read or press it.
function overlay(id, css, html) {
  const host = document.createElement('div');
  host.dataset.mkay = id;
  host.style.cssText = `all:initial;position:fixed;z-index:2147483647;${css}`;
  const root = host.attachShadow({ mode: 'closed' });
  root.innerHTML = `<style>${STYLE}</style>${html}`;
  for (const type of ['click', 'pointerdown', 'mousedown', 'mouseup', 'keydown'])
    root.addEventListener(type, e => e.stopPropagation());
  document.documentElement.append(host);
  return { host, root, $: sel => root.querySelector(sel) };
}
function linkTo(a, url, kind, done) {
  a.href = url.href;
  a.target = kind === 'new' ? '_blank' : '_self';
  a.rel = 'noopener noreferrer';
  a.addEventListener('click', e => {
    if (!e.isTrusted) return e.preventDefault();
    permit(url);
    setTimeout(done);
  });
}

function ask(url, kind) {
  notice?.remove();
  const ui = overlay('ask', 'inset:0', `<div class="dim"><div class="glass alert" role="alertdialog" aria-modal="true" aria-labelledby="t" aria-describedby="d">
    <h1 id="t">Are you sure you want to visit this site?</h1><p id="d"></p>
    <label><input type="checkbox"> Remember my choice</label>
    <div class="row"><a class="visit">Visit</a><button class="main stay">Stay Here</button></div></div></div>`);
  dialog = ui.host;
  ui.$('#d').textContent = `${location.hostname} is trying to send you to ${url.hostname}.`;
  ui.$('.visit').title = url.href;
  const close = choice => {
    if (ui.$('input').checked) send({ type: 'remember', choice, url: url.href });
    ui.host.remove();
    dialog = null;
  };
  const stay = () => { declined.add(siteOf(url.hostname)); close('deny'); };
  linkTo(ui.$('.visit'), url, kind, () => close('allow'));
  ui.$('.stay').onclick = stay;
  ui.root.addEventListener('keydown', e => { if (e.key === 'Escape') stay(); });
  ui.$('.stay').focus();
  // Ignore the second half of a double-click that was meant for the page.
  const row = ui.$('.row');
  row.style.pointerEvents = 'none';
  setTimeout(() => row.style.pointerEvents = '', 400);
}

function showNotice(url, kind) {
  notice?.remove();
  const ui = overlay('notice', 'right:16px;bottom:16px', `<div class="glass note"><p></p>
    <div class="row"><a>Visit Anyway</a><button>Dismiss</button></div></div>`);
  notice = ui.host;
  ui.$('p').textContent = `Blocked a redirect to ${url.hostname}`;
  linkTo(ui.$('a'), url, kind, () => ui.host.remove());
  ui.$('button').onclick = () => ui.host.remove();
  clearTimeout(timer);
  timer = setTimeout(() => ui.host.remove(), 5000);
}
