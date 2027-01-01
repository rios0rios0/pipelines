// Functions that run inside the page, so each one stands alone: none can use anything outside it.

/** Notes what the page's Content-Security-Policy refuses, and which script, from before its first line. */
export const watchPolicy = () => {
  globalThis.__refused = [];
  document.addEventListener('securitypolicyviolation', (event) => {
    const { target } = event;
    globalThis.__refused.push({
      what: `${event.blockedURI || 'inline'} (${event.effectiveDirective})`,
      // Named the way `readContent` names a script.
      script: target instanceof HTMLScriptElement
        ? (target.getAttribute('src') ?? target.textContent.trim().slice(0, 80)) : null,
    });
  });
};

/** Sideways scrolling, elements wider than the window, cut text and pictures that did not load. */
export const findLayoutFaults = async () => {
  const pause = (time) => new Promise((resolve) => { setTimeout(resolve, time); });
  // Pictures further down load only when they come near.
  for (let top = 0; top < document.documentElement.scrollHeight; top += innerHeight) {
    scrollTo({ top, behavior: 'instant' });
    await pause(50);
  }
  await Promise.race([
    Promise.all([...document.images].map((image) => image.decode().catch(() => undefined))),
    pause(10_000),
  ]);
  scrollTo({ top: 0, behavior: 'instant' });
  await document.fonts.ready;

  const faults = [];
  const nameOf = (element) => {
    const text = (element.textContent ?? '').trim().replace(/\s+/gu, ' ').slice(0, 40);
    const classes = [...element.classList].map((name) => `.${name}`).join('');
    const id = element.id ? `#${element.id}` : '';
    const quoted = text ? ` "${text}"` : '';
    return `<${element.localName}${id}${classes}>${quoted}`;
  };
  const width = document.documentElement.clientWidth;
  if (document.documentElement.scrollWidth > width || document.body.scrollWidth > width) {
    const reach = Math.max(document.documentElement.scrollWidth, document.body.scrollWidth);
    faults.push(`scrolls sideways: ${reach} px of content in a ${width} px window`);
  }

  // The area an element's content can be seen in, once every ancestor that hides overflow has cut
  // it. An ancestor that scrolls is no cut: the reader can reach the rest.
  const cutsOf = (element) => {
    const cuts = [];
    for (let box = element; box && box !== document.documentElement; box = box.parentElement) {
      const style = getComputedStyle(box);
      const rect = box.getBoundingClientRect();
      if (['auto', 'scroll'].includes(style.overflowX) && box.scrollWidth > box.clientWidth + 1) {
        return { cuts, isScrollable: true };
      }
      // The usual way to keep a text for screen readers only: a box of one pixel, or clipped away.
      if (rect.width <= 1 || rect.height <= 1 || style.clipPath === 'inset(50%)' || style.clip === 'rect(0px, 0px, 0px, 0px)') {
        return { cuts: [], isHidden: true };
      }
      if (box !== document.body && ['hidden', 'clip'].includes(style.overflowX)) {
        cuts.push({ left: rect.left, right: rect.right });
      }
      if (box !== document.body && ['hidden', 'clip'].includes(style.overflowY)) {
        cuts.push({ top: rect.top, bottom: rect.bottom });
      }
    }
    return { cuts };
  };

  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const element = node.parentElement;
    if (node.data.trim() === '' || !element.checkVisibility({ visibilityProperty: true, opacityProperty: true })) {
      continue;
    }
    const { cuts, isHidden, isScrollable } = cutsOf(element);
    const range = document.createRange();
    range.selectNodeContents(node);
    const lines = [...range.getClientRects()].filter((line) => line.width > 0);
    // A link that shows itself only on focus waits outside the window.
    const isParked = lines.every((line) => line.right <= 0 || line.bottom + scrollY <= 0);
    if (isHidden || isParked) {
      continue;
    }
    const isCut = lines.some((line) => {
      // A line is taller than its letters, so a quarter of it may leave the box unseen.
      const spare = line.height / 4;
      return cuts.some((cut) =>
        line.left < (cut.left ?? -Infinity) - 1 || line.right > (cut.right ?? Infinity) + 1 ||
        line.top < (cut.top ?? -Infinity) - spare || line.bottom > (cut.bottom ?? Infinity) + spare);
    });
    if (isCut) {
      faults.push(`cut text in ${nameOf(element)}`);
    } else if (!isScrollable && lines.some((line) => line.left < -1 || line.right > width + 1)) {
      faults.push(`text outside the window in ${nameOf(element)}`);
    }
  }

  for (const element of document.body.querySelectorAll('*')) {
    const rect = element.getBoundingClientRect();
    if (rect.width > width + 1 && element.checkVisibility() && !cutsOf(element).isScrollable && !element.closest('svg')) {
      faults.push(`${nameOf(element)} is ${Math.round(rect.width)} px wide in a ${width} px window`);
    }
  }

  for (const image of document.images) {
    if (image.checkVisibility() && image.naturalWidth === 0) {
      faults.push(`picture ${image.currentSrc || image.src} did not load`);
    }
  }
  return faults;
};

/** Every address of this site the page names, in its elements, its metadata and its stylesheets. */
export const collectReferences = (production) => {
  const addresses = new Set();
  const add = (value, base = document.baseURI) => {
    if (!value || !URL.canParse(value, base)) {
      return;
    }
    const url = new URL(value, base);
    if (url.origin === location.origin || (production && url.origin === new URL(production).origin)) {
      addresses.add(`${url.pathname}${url.search}${url.hash}`);
    }
  };
  for (const element of document.querySelectorAll('[href], [src], [poster]')) {
    // `preconnect` and the like name a host, not a file.
    if (!/\b(?:preconnect|dns-prefetch)\b/u.test(element.getAttribute('rel') ?? '')) {
      ['href', 'src', 'poster'].forEach((name) => add(element.getAttribute(name)));
    }
  }
  for (const element of document.querySelectorAll('[srcset], [imagesrcset]')) {
    const list = element.getAttribute('srcset') ?? element.getAttribute('imagesrcset');
    list.split(/,\s+/u).forEach((candidate) => add(candidate.trim().split(/\s+/u)[0]));
  }
  for (const element of document.querySelectorAll('meta[property="og:image"], meta[name="twitter:image"], meta[property="og:url"]')) {
    add(element.content);
  }
  const readRules = (sheet) => {
    for (const rule of sheet.cssRules) {
      if (rule.styleSheet) {
        readRules(rule.styleSheet);
      }
      for (const [, address] of rule.cssText.matchAll(/url\("([^"]+)"\)/gu)) {
        if (!address.startsWith('data:')) {
          add(address, sheet.href ?? document.baseURI);
        }
      }
    }
  };
  [...document.styleSheets].forEach(readRules);

  const badData = [];
  for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
    try {
      JSON.parse(script.textContent);
    } catch (error) {
      badData.push(`its structured data is not valid JSON: ${error.message}`);
    }
  }
  const metaRobots = document.querySelector('meta[name="robots" i]')?.content ?? '';
  return { addresses: [...addresses], metaRobots, badData };
};

/** The words, links, pictures and scripts of a page: as its file has it, and as the browser got it. */
export const readContent = (html) => {
  const read = (page) => {
    const scripts = [...page.querySelectorAll('script')]
      .map((script) => script.getAttribute('src') ?? script.textContent.trim().slice(0, 80));
    const links = [...page.querySelectorAll('a')].map((link) => link.getAttribute('href') ?? '');
    const pictures = [...page.querySelectorAll('img, source')]
      .map((picture) => picture.getAttribute('src') ?? picture.getAttribute('srcset') ?? '');
    const text = [];
    const walker = page.createTreeWalker(page.body, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const words = node.data.trim().replace(/\s+/gu, ' ');
      if (words && !node.parentElement.closest('script, style')) {
        text.push(words);
      }
    }
    return { title: page.title, text: text.join(' '), link: links, picture: pictures, script: scripts };
  };
  return [read(new DOMParser().parseFromString(html, 'text/html')), read(document)];
};
