(async () => {
  const $ = id => document.getElementById(id);
  const send = msg => browser.runtime.sendMessage(msg);
  $('ask').checked = (await browser.storage.local.get({ ask: true })).ask;
  $('ask').onchange = () => send({ type: 'ask', on: $('ask').checked });
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  if (!/^https?:/.test(tab?.url || '')) { $('on').disabled = true; $('text').textContent = 'Not available on this page'; return; }
  const c = await send({ type: 'config', page: tab.url });
  $('text').textContent = `Block ads and redirects on ${c.site}`;
  $('on').checked = !c.off;
  $('on').onchange = async () => {
    await send({ type: 'toggle', page: tab.url, on: $('on').checked });
    browser.tabs.reload(tab.id);
  };
})();
