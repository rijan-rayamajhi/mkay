// Settings. off: sites where blocking is turned off. allow / deny: { site: [destinations] }.
// ask: whether unknown redirects show a question (true) or are blocked quietly (false).
const DEFAULTS = { off: [], allow: {}, deny: {}, ask: true };
const read = () => browser.storage.local.get(DEFAULTS);

const siteOf = host => {
  const p = host.toLowerCase().split('.');
  if (/^[\d.]+$/.test(host) || p.length <= 2) return host;
  const twoPart = p.at(-1).length === 2 && /^(com?|org|net|gov|edu|ac|ne|or)$/.test(p.at(-2));
  return p.slice(twoPart ? -3 : -2).join('.');
};
const siteOfUrl = url => siteOf(new URL(url).hostname);
// "a.b.com" -> ["a.b.com", "b.com", "com"]
const withParents = host => host.split('.').map((_, i, p) => p.slice(i).join('.'));

const cache = {};
const load = name => cache[name] ??= fetch(browser.runtime.getURL(name)).then(r => r.json());

// Hides the gaps and banners that are part of the page itself.
async function hideAds(tabId, frameId, host) {
  const target = { tabId, frameIds: [frameId] };
  const { noGeneric, sites } = await load('site-hide.json');
  const names = withParents(host);
  const own = names.flatMap(n => sites[n] || []);
  await Promise.all([
    names.some(n => noGeneric.includes(n)) ? null : browser.scripting.insertCSS({ target, files: ['hide.css'] }),
    own.length ? browser.scripting.insertCSS({ target, css: own.map(s => s + '{display:none!important}').join('\n') }) : null,
  ]);
}

// Sites that are turned off also get their ad requests back.
async function syncOffSites() {
  const { off } = await read();
  await browser.declarativeNetRequest.updateDynamicRules({
    removeRuleIds: [1, 2],
    addRules: off.length ? [
      { id: 1, priority: 100, action: { type: 'allowAllRequests' }, condition: { requestDomains: off, resourceTypes: ['main_frame'] } },
      { id: 2, priority: 100, action: { type: 'allow' }, condition: { initiatorDomains: off } },
    ] : [],
  });
}

async function handle(msg, sender) {
  if (msg.type === 'blocked') {
    await browser.tabs.sendMessage(sender.tab.id, { type: 'blocked', detail: msg.detail }, { frameId: 0 });
    return;
  }
  // The Mac app shows its own glass alert. Safari cannot, so the page shows one instead.
  if (msg.type === 'native-ask') {
    const question = { type: 'ask', token: msg.token, url: msg.url, kind: msg.kind, page: sender.tab?.url || sender.url };
    const reply = await browser.runtime.sendNativeMessage('application.id', question).catch(() => null);
    return reply?.shown === true;
  }
  if (msg.type === 'ask') { await browser.storage.local.set({ ask: msg.on }); return; }

  const page = msg.page || (sender.frameId === 0 ? sender.url : sender.tab?.url);
  if (!page || !/^https?:/.test(page)) return;
  const site = siteOfUrl(page);
  const s = await read();
  const off = s.off.includes(site);

  if (msg.type === 'config') {
    if (msg.hide && !off && sender.tab) {
      const own = /^https?:/.test(sender.url) ? sender.url : page;
      hideAds(sender.tab.id, sender.frameId, new URL(own).hostname).catch(console.error);
    }
    return { site, off, allow: s.allow[site] || [], ask: s.ask };
  }
  if (msg.type === 'judge') { // what to do about a redirect the guard stopped
    const host = new URL(msg.url).hostname;
    const dest = siteOf(host);
    if (off || s.allow[site]?.includes(dest)) return 'go';
    const ads = new Set(await load('ad-hosts.json'));
    if (s.deny[site]?.includes(dest) || withParents(host).some(h => ads.has(h))) return 'block';
    return s.ask ? 'ask' : 'block';
  }
  if (msg.type === 'remember') {
    const dest = siteOfUrl(msg.url);
    for (const list of ['allow', 'deny']) {
      const kept = (s[list][site] || []).filter(d => d !== dest);
      s[list][site] = msg.choice === list ? [...kept, dest] : kept;
    }
    await browser.storage.local.set({ allow: s.allow, deny: s.deny });
  }
  if (msg.type === 'toggle') {
    await browser.storage.local.set({ off: msg.on ? s.off.filter(x => x !== site) : [...new Set([...s.off, site])] });
    await syncOffSites();
  }
}
browser.runtime.onMessage.addListener((msg, sender, reply) => {
  handle(msg, sender).then(reply, err => { console.error(err); reply(); });
  return true;
});
browser.runtime.onInstalled.addListener(() => syncOffSites().catch(console.error));
