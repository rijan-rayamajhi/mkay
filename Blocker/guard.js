// Runs inside the page, before the page's own scripts. Cancels navigations to
// other websites that the user did not ask for by clicking a visible link.
(() => {
  const CLICK_WINDOW_MS = 5000;
  // Sign-in and payment sites that pages legitimately send you to from a button.
  const TRUSTED = new Set(['google.com', 'apple.com', 'microsoftonline.com', 'live.com', 'microsoft.com',
    'github.com', 'facebook.com', 'paypal.com', 'stripe.com', 'okta.com', 'auth0.com', 'amazon.com',
    'linkedin.com', 'x.com', 'twitter.com', 'discord.com', 'claude.ai', 'anthropic.com', 'openai.com']);

  let enabled = true;
  let allowed = new Set();
  let topSite = null;
  let lastClick = null; // { time, target, link }
  let pressed = null;   // link address when the mouse went down, before the page can swap it

  const siteOf = host => {
    const p = host.toLowerCase().split('.');
    if (/^[\d.]+$/.test(host) || p.length <= 2) return host;
    const twoPart = p.at(-1).length === 2 && /^(com?|org|net|gov|edu|ac|ne|or)$/.test(p.at(-2));
    return p.slice(twoPart ? -3 : -2).join('.');
  };
  const parse = url => { try { return new URL(url, document.baseURI); } catch { return null; } };
  const here = () => topSite || siteOf(location.hostname);

  function isForeign(url) {
    const u = parse(url);
    if (!enabled || !u || !/^https?:$/.test(u.protocol)) return false;
    const site = siteOf(u.hostname);
    return site !== siteOf(location.hostname) && site !== here() &&
      !TRUSTED.has(site) && !TRUSTED.has(here()) && !allowed.has(site);
  }

  const recent = () => lastClick && performance.now() - lastClick.time < CLICK_WINDOW_MS;
  function userChose(url) {
    const u = parse(url);
    return !!(recent() && lastClick.link && u &&
      siteOf(parse(lastClick.link).hostname) === siteOf(u.hostname));
  }

  // kind: 'new' if a new tab was about to open, 'tab' if this tab was being sent away.
  function report(url, kind = 'new') {
    if (recent()) disarmOverlay(lastClick.target);
    document.dispatchEvent(new CustomEvent('mkay:blocked', { detail: JSON.stringify({ url: parse(url).href, kind }) }));
  }

  // An empty layer stretched over the page would swallow every click: let clicks through it.
  function disarmOverlay(el) {
    if (!(el instanceof Element) || el === document.body || el === document.documentElement) return;
    const r = el.getBoundingClientRect();
    if (r.width * r.height > innerWidth * innerHeight * 0.5 &&
        /fixed|absolute/.test(getComputedStyle(el).position) && isInvisible(el))
      el.style.setProperty('pointer-events', 'none', 'important');
  }

  function isInvisible(el) {
    for (let n = el; n instanceof Element; n = n.parentElement)
      if (Number(getComputedStyle(n).opacity) < 0.1) return true;
    if (el.innerText?.trim() || el.ariaLabel || el.title) return false;
    if (el.querySelector('img,svg,video,canvas,picture,iframe,input,button,i,[aria-label]')) return false;
    return ![el, ...el.querySelectorAll('*')].some(n =>
      ['', '::before', '::after'].some(pseudo => {
        const s = getComputedStyle(n, pseudo || null);
        return s.backgroundImage !== 'none' || s.maskImage && s.maskImage !== 'none' ||
          (pseudo && !/^(none|normal|"")$/.test(s.content));
      }));
  }

  const linkIn = e => e.composedPath().find(n => n instanceof HTMLAnchorElement && n.href);

  addEventListener('pointerdown', e => { if (e.isTrusted) pressed = linkIn(e)?.href ?? null; }, true);

  addEventListener('click', e => {
    const a = linkIn(e);
    const bad = a && isForeign(a.href) && !a.hasAttribute('download') &&
      (!e.isTrusted || isInvisible(a) ||
        (e.detail > 0 && pressed && siteOf(parse(pressed).hostname) !== siteOf(parse(a.href).hostname)));
    if (e.isTrusted) lastClick = { time: performance.now(), target: e.target, link: bad ? null : a?.href };
    if (bad) {
      e.preventDefault();
      e.stopImmediatePropagation();
      if (isInvisible(a)) a.style.setProperty('pointer-events', 'none', 'important');
      report(a.href, a.target && a.target !== '_self' ? 'new' : 'tab');
    }
  }, true);
  addEventListener('keydown', e => {
    if (e.isTrusted && e.key === 'Enter') lastClick = { time: performance.now(), target: e.target, link: linkIn(e)?.href };
  }, true);
  // A form the user submits is a deliberate action.
  addEventListener('submit', e => {
    if (e.isTrusted && recent() && e.target.action) lastClick.link ??= parse(e.target.getAttribute('action') || '')?.href;
  }, true);

  // Same-tab redirects (location = "...").
  window.navigation?.addEventListener('navigate', e => {
    if (!e.cancelable || e.navigationType === 'reload' || e.navigationType === 'traverse' || e.downloadRequest != null) return;
    const url = e.destination.url;
    // userActivation also covers clicks inside an ad iframe that redirects the whole page.
    if ((recent() || navigator.userActivation?.isActive) && isForeign(url) && !userChose(url)) {
      e.preventDefault();
      report(url, 'tab');
    }
  });

  // New tabs and windows.
  function protect(win) {
    const nativeOpen = win.open;
    win.open = function open(url, name, features) {
      const real = u => Reflect.apply(nativeOpen, win, [u, name, features]);
      if (!enabled) return real(url);
      if (!url || String(url) === 'about:blank') return placeholder(real);
      if (!isForeign(url) || userChose(url)) return real(url);
      report(url);
      return placeholder(real);
    };
    const nativeClick = win.HTMLElement.prototype.click;
    win.HTMLElement.prototype.click = function click() {
      if (this.tagName === 'A' && isForeign(this.href) && !this.hasAttribute('download') && !userChose(this.href))
        return report(this.href);
      return Reflect.apply(nativeClick, this, []);
    };
    const nativeDispatch = win.EventTarget.prototype.dispatchEvent;
    win.EventTarget.prototype.dispatchEvent = function dispatchEvent(ev) {
      if (ev?.type === 'click' && this?.tagName === 'A' && !this.isConnected && isForeign(this.href) &&
          !this.hasAttribute('download') && !userChose(this.href)) {
        report(this.href);
        return false;
      }
      return Reflect.apply(nativeDispatch, this, [ev]);
    };
  }

  // Stands in for a window that was not opened. Pages often open a blank window and fill
  // it in later, so open the real one once we know it is going somewhere acceptable.
  function placeholder(real) {
    let w = null;
    const go = url => {
      if (w) { w.location.href = parse(url)?.href ?? url; return; }
      if (isForeign(url) && !userChose(url)) report(url);
      else w = real(url);
    };
    const loc = { assign: go, replace: go, toString: () => 'about:blank',
      get href() { return 'about:blank'; }, set href(u) { go(u); } };
    return {
      get location() { return loc; }, set location(u) { go(u); },
      get document() { w ??= real('about:blank'); return w?.document; },
      get closed() { return w ? w.closed : false; },
      opener: null,
      close() { w?.close(); }, focus() { w?.focus(); }, blur() {}, print() { w?.print(); },
      postMessage(...a) { w?.postMessage(...a); }, moveTo() {}, resizeTo() {},
      addEventListener(...a) { w?.addEventListener(...a); }, removeEventListener() {},
    };
  }

  protect(window);

  // Stop pages borrowing an untouched window.open from a fresh iframe.
  const seen = new WeakSet([window]);
  const desc = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, 'contentWindow');
  const guarded = frame => {
    const win = desc.get.call(frame);
    try {
      if (win && !seen.has(win) && win.location.href === 'about:blank') { seen.add(win); protect(win); }
    } catch { /* different origin: has its own copy of this script */ }
    return win;
  };
  Object.defineProperty(HTMLIFrameElement.prototype, 'contentWindow', { ...desc, get() { return guarded(this); } });
  const docDesc = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, 'contentDocument');
  Object.defineProperty(HTMLIFrameElement.prototype, 'contentDocument', { ...docDesc, get() { guarded(this); return docDesc.get.call(this); } });

  // Settings come through an event with a secret name, so a page cannot pretend to be the settings.
  // bridge.js says the name once, before any script of the page runs. Either script can start first:
  // preventDefault tells bridge.js the name arrived, and "ready" asks for it if it was said too early.
  const readJSON = JSON.parse;
  document.addEventListener('mkay:hello', hello => {
    hello.preventDefault();
    document.addEventListener(hello.detail, e => {
      const c = readJSON(e.detail);
      enabled = !c.off;
      allowed = new Set(c.allow);
      topSite = c.site;
    });
  }, { once: true });
  document.dispatchEvent(new CustomEvent('mkay:ready'));
})();
