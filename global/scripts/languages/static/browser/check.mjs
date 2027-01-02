// Checks a static site in a real browser, either a folder served here the way Cloudflare
// serves it (`_headers` and `404.html` included) or an address that is already deployed.
//
//   every page, at four widths and in both themes: no sideways scrolling, no cut text, no broken
//   picture, no console message, no request to another host, nothing the page's own policy blocks,
//   no cookie, and no accessibility fault axe can see;
//   every file a page names exists, and a missing address answers 404 with the page made for it;
//   search engines are kept out of the addresses that ask for it, and of no other;
//   for a folder, the Lighthouse floors for phones;
//   for a deployed address, the version it serves, the headers `_headers` asks for, and that
//   nothing on the way changed a page: Cloudflare can rewrite its text and add scripts to it.
//
// Its variables are listed in `run.sh`, which starts it.
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { extname, join, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

import { collectReferences, findLayoutFaults, readContent, watchPolicy } from './in-page.mjs';
import { judgeLighthouse } from './lighthouse.mjs';

const env = (name) => (process.env[name] ?? '').trim();
const words = (name) => env(name).split(/[\s,]+/u).filter(Boolean);
const trimSlash = (url) => (url.endsWith('/') ? url.slice(0, -1) : url);

const site = env('STATIC_SITE_DIRECTORY');
const report = env('STATIC_REPORT');
const tools = createRequire(join(env('STATIC_TOOLS'), 'package.json'));
const deployed = trimSlash(env('STATIC_SITE_URL'));
const production = trimSlash(env('STATIC_PRODUCTION_URL'));
const allowedCookies = new Set(words('STATIC_ALLOWED_COOKIES'));
const versionFile = env('STATIC_VERSION_FILE');
const commit = env('STATIC_COMMIT');
const compareCache = env('STATIC_COMPARE_CACHE') !== 'false';

const hostOf = (address) => new URL(address.includes('://') ? address : `https://${address}`).host;
const noindexHosts = new Set(words('STATIC_NOINDEX_ADDRESSES').map(hostOf));

const widths = [360, 768, 1280, 1920];
const themes = ['light', 'dark'];
const accessibilityWidths = new Set([360, 1280]);
const missingPath = '/this-address-does-not-exist';
// In seconds. A file asked for in the moment of a release may be missing for that moment only.
const longestMissing = 3600;
// A new deployment reaches every edge within minutes, and a new file can answer 404 until then.
const patience = 5 * 60_000;
// How long one answer may take, in milliseconds; the test suite shortens it.
const answerTimeout = Number(env('STATIC_ANSWER_TIMEOUT') || 20_000);

const faults = [];
const notices = new Set();
const fail = (where, message) => {
  const line = `${where}: ${message}`;
  if (!faults.includes(line)) {
    faults.push(line);
    console.log(`  FAIL ${line}`);
  }
};
/** An error's first line. The lines after it are Playwright's log, which lists the request headers. */
const firstLine = (error) => String(error).split('\n')[0];
const writeReport = () => writeFileSync(join(report, 'faults.json'), `${JSON.stringify(faults, null, 2)}\n`);
/** Ends the check on an error nothing expected, with a report and without the error's other lines. */
const stop = (error) => {
  fail('the check', `stopped on ${firstLine(error)}`);
  writeReport();
  process.exit(1);
};
process.on('uncaughtException', stop);
process.on('unhandledRejection', stop);
const sleep = (time) => new Promise((resolve) => setTimeout(resolve, time));

// `Name: value` lines; a name without a value is dropped, so an unset key sends nothing.
const secretHeaders = Object.fromEntries(
  (process.env.STATIC_HEADERS ?? '')
    .split('\n')
    .map((line) => [line.slice(0, line.indexOf(':')).trim(), line.slice(line.indexOf(':') + 1).trim()])
    .filter(([name, value]) => name !== '' && value !== ''),
);

// ---- the folder ------------------------------------------------------------------------------

const files = readdirSync(site, { recursive: true, withFileTypes: true })
  .filter((entry) => entry.isFile())
  .map((entry) => relative(site, join(entry.parentPath, entry.name)).split(sep).join('/'))
  // `_headers` and `_redirects` configure Cloudflare, which never serves them.
  .filter((file) => !file.startsWith('_') && !file.startsWith('.wrangler/'));

// Cloudflare answers `/a/` for `a/index.html` and `/b` for `b.html`.
const addressOf = (file) => `/${file}`.replace(/\/index\.html$/u, '/').replace(/\.html$/u, '');
const pages = files.filter((file) => file.endsWith('.html') && file !== '404.html').map(addressOf).sort();
if (pages.length === 0) {
  throw new Error(`${site} holds no page`);
}

const freePort = () =>
  new Promise((resolve, reject) => {
    const server = createServer();
    server.once('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const { port } = server.address();
      server.close(() => resolve(port));
    });
  });

// A cancelled job ends at once. Its server and its browser end with this process.
['SIGINT', 'SIGTERM', 'SIGHUP'].forEach((signal) => process.once(signal, () => process.exit(130)));

/** Ends the local server and removes its folder. `serve.mjs` does the same when this process is killed. */
let stopServer = async () => undefined;

/** Serves the folder with Cloudflare's own local server and answers its address. */
const serveFolder = async () => {
  const port = await freePort();
  const inspector = await freePort();
  const folder = mkdtempSync(join(tmpdir(), 'static-site-'));
  // What the browser and Lighthouse write goes with the folder too. SonarCloud takes any use of TMPDIR
  // for a folder everybody can write to; `mkdtemp` made this one, and only this user can open it.
  process.env.TMPDIR = folder; // NOSONAR
  // The settings the deployment uses (`deploy/cloudflare/worker/run.sh`), so both answer the same way.
  const settings = JSON.parse(readFileSync(new URL('worker.json', import.meta.url), 'utf8'));
  const config = join(folder, 'wrangler.json');
  writeFileSync(config, JSON.stringify({ ...settings, name: 'site', assets: { ...settings.assets, directory: site } }));
  const server = spawn(
    process.execPath,
    [
      fileURLToPath(new URL('serve.mjs', import.meta.url)), folder, process.execPath,
      join(env('STATIC_TOOLS'), 'node_modules/wrangler/bin/wrangler.js'),
      'dev', '--config', config, '--ip', '127.0.0.1', '--port', String(port),
      '--inspector-port', String(inspector), '--persist-to', folder,
    ],
    {
      // Out of this process's group, so that a signal to the group does not stop it before it cleaned up.
      detached: true,
      env: { ...process.env, STATIC_HEADERS: '', CI: 'true', WRANGLER_SEND_METRICS: 'false', WRANGLER_LOG_PATH: folder },
    },
  );
  let output = '';
  server.stdout.on('data', (chunk) => { output += chunk; });
  server.stderr.on('data', (chunk) => { output += chunk; });
  const ended = new Promise((resolve) => { server.once('exit', resolve); });
  stopServer = () => {
    server.stdin.end();
    return ended;
  };

  const address = `http://127.0.0.1:${port}`;
  for (let attempt = 0; attempt < 120 && server.exitCode === null; attempt += 1) {
    try {
      await fetch(address, { signal: AbortSignal.timeout(2_000) });
      return address;
    } catch {
      await sleep(500);
    }
  }
  console.log(output);
  throw new Error('the local server did not start');
};

// ---- the browser -----------------------------------------------------------------------------

const { chromium } = tools('playwright-core');
const local = await serveFolder();
const base = deployed || local;
const origin = new URL(base).origin;
const debugPort = await freePort();
const browser = await chromium.launch({
  executablePath: env('STATIC_BROWSER') || undefined,
  args: [`--remote-debugging-port=${debugPort}`],
});

const openContext = async (options = {}) => {
  const context = await browser.newContext({
    ...options,
    ...(deployed && env('STATIC_USER_AGENT') ? { userAgent: env('STATIC_USER_AGENT') } : {}),
  });
  if (deployed && Object.keys(secretHeaders).length > 0) {
    // Added request by request, so that a key never reaches another host. Each request is made here and
    // its answer handed to the browser, a redirect included: the browser then follows it by itself.
    // `route.continue` would send the added headers along to wherever the redirect leads.
    await context.route((url) => url.origin === origin, async (route) => {
      try {
        const response = await route.fetch({
          headers: { ...route.request().headers(), ...secretHeaders }, maxRedirects: 0, timeout: answerTimeout,
        });
        await route.fulfill({ response });
      } catch (error) {
        fail(new URL(route.request().url()).pathname, `does not answer the browser (${firstLine(error)})`);
        await route.abort().catch(() => undefined);
      }
    });
  }
  return context;
};

const requests = await openContext();
const get = (url, headers = {}) =>
  requests.request.get(url, {
    failOnStatusCode: false,
    maxRedirects: 0,
    timeout: answerTimeout,
    headers: { ...(new URL(url).origin === origin && deployed ? secretHeaders : {}), ...headers },
  });

/** The same, for a check that goes on without the answer: no answer is a fault of that address. */
const getOrFail = async (where, url) => {
  try {
    return await get(url);
  } catch (error) {
    fail(where, `does not answer (${firstLine(error)})`);
    return undefined;
  }
};

/** What a refusal says about itself; the key is never part of it. */
const describe = (response) => {
  const headers = response.headers();
  const parts = [`HTTP ${response.status()}`];
  for (const name of ['cf-mitigated', 'cf-ray', 'location']) {
    if (headers[name]) {
      parts.push(`${name}: ${headers[name]}`);
    }
  }
  return parts.join(', ');
};

/** Asks again until `accept` takes the answer, and says what the last answer was. */
const waitFor = async (url, accept, deadline) => {
  let last = 'no answer';
  let refusals = 0;
  for (;;) {
    try {
      const response = await get(url, { 'cache-control': 'no-cache' });
      last = describe(response);
      const verdict = await accept(response);
      if (verdict === true) {
        return undefined;
      }
      last = verdict || last;
      // A firewall does not change its mind the way a new file reaches an edge.
      refusals = response.status() === 403 ? refusals + 1 : 0;
    } catch (error) {
      last = firstLine(error);
    }
    if (Date.now() >= deadline || refusals === 4) {
      return last;
    }
    await sleep(5_000);
  }
};

const checkDeployment = async () => {
  const deadline = Date.now() + patience;
  if (versionFile && commit) {
    console.log(`Waiting for ${base} to serve commit ${commit}`);
    const last = await waitFor(`${base}/${versionFile}?commit=${commit}`, async (response) => {
      if (response.status() !== 200) {
        return undefined;
      }
      let served;
      try {
        served = JSON.parse(await response.text()).commit;
      } catch {
        return `HTTP 200, but ${versionFile} is not JSON`;
      }
      return served === commit ? true : `it serves commit ${served}`;
    }, deadline);
    if (last) {
      fail(`/${versionFile}`, `the new version never answered (${last})`);
      return false;
    }
  }
  console.log(`Checking that the ${files.length} published files answer`);
  const answers = await Promise.all(files.filter((file) => file !== '404.html').map(async (file) =>
    [addressOf(file), await waitFor(`${base}${encodeURI(addressOf(file))}`, async (response) => response.status() === 200, deadline)]));
  for (const [address, last] of answers) {
    if (last) {
      fail(address, `the file is published but does not answer (${last})`);
    }
  }
  // Without the site's own pages every later check would judge an error page.
  return answers.every(([address, last]) => !last || !pages.includes(address));
};

/** Holds one answer to what its address owes search engines. */
const checkIndexing = (where, header, expected) => {
  const closed = /\b(?:noindex|none)\b/iu.test(header ?? '');
  if (expected && !closed) {
    fail(where, 'must keep search engines out, and the header `X-Robots-Tag: noindex` is missing');
  }
  if (!expected && closed) {
    fail(where, `must let search engines in, and it answers \`X-Robots-Tag: ${header}\``);
  }
};

const noindexHere = noindexHosts.has(deployed ? hostOf(base) : production && hostOf(production));
const axeSource = readFileSync(tools.resolve('axe-core/axe.min.js'), 'utf8');
const references = new Set();
const screenshots = join(report, 'screenshots');
mkdirSync(screenshots, { recursive: true });

/**
 * Holds the page as the browser got it to the page as the folder has it, and answers the scripts it
 * excuses. The network may add its own script to the 404 page, which cannot ask for `no-transform`
 * without taking compression from every file. One the page's policy refuses does nothing there.
 */
const compareContent = async (page, where, refusedScripts) => {
  const expected = await (await fetch(`${local}${where === '404.html' ? missingPath : where}`)).text();
  const [published, served] = await page.evaluate(readContent, expected);
  const excused = new Set();
  if (published.title !== served.title) {
    fail(where, `is not our page: its title is "${served.title}", not "${published.title}"`);
  }
  const [wantedText, servedText] = [published.text, served.text];
  if (wantedText !== servedText) {
    let at = 0;
    while (wantedText[at] === servedText[at]) {
      at += 1;
    }
    const around = (text) => text.slice(Math.max(0, at - 20), at + 40);
    fail(where, `its text changed on the way: "${around(wantedText)}" became "${around(servedText)}"`);
  }
  for (const part of ['link', 'picture', 'script']) {
    const wanted = published[part];
    const missing = wanted.filter((item) => !served[part].includes(item));
    const added = served[part].filter((item) => !wanted.includes(item));
    missing.forEach((item) => fail(where, `the page lost a ${part} on the way: ${item}`));
    for (const item of added) {
      if (where === '404.html' && part === 'script' && refusedScripts.includes(item)) {
        excused.add(item);
      } else {
        fail(where, `the page got a ${part} on the way: ${item}`);
      }
    }
  }
  return excused;
};

/** Reports script errors, requests to other hosts and broken answers, and collects what the console says. */
const watchPage = (page, url, where) => {
  const messages = [];
  page.on('console', (message) => messages.push(message));
  page.on('pageerror', (error) => fail(where, `script error: ${error.message}`));
  page.on('request', (request) => {
    const target = new URL(request.url());
    if (target.protocol.startsWith('http') && target.origin !== origin) {
      fail(where, `request to another host: ${target.origin}${target.pathname}`);
    }
  });
  page.on('response', (response) => {
    if (response.status() >= 400 && response.url() !== url && new URL(response.url()).origin === origin) {
      fail(where, `${new URL(response.url()).pathname} answers HTTP ${response.status()}`);
    }
  });
  return messages;
};

const judgeAccessibility = async (page, where) => {
  await page.evaluate(axeSource);
  const { violations } = await page.evaluate(() => globalThis.axe.run(document, { resultTypes: ['violations'] }));
  for (const { id, help, nodes } of violations) {
    fail(where, `accessibility, ${id}: ${help}, at ${nodes.map((node) => node.target.join(' ')).join(', ')}`);
  }
};

const judgeConsole = (messages, url, isMissing, hasExcused, where) => {
  for (const message of messages) {
    const text = message.text();
    // The browser itself notes the 404 this visit asks for, and the refusal of an excused script. Any
    // other refusal is a fault of the page, which is reported where the refusals are read.
    const isExpected = isMissing && message.location().url === url &&
      (text.startsWith('Failed to load resource') || (hasExcused && text.includes('Content Security Policy')));
    if (!isExpected) {
      fail(where, `console ${message.type()}: ${text}`);
    }
  }
};

const judgeCookies = async (context, where) => {
  for (const { name, domain } of await context.cookies()) {
    if (!allowedCookies.has(name)) {
      fail(where, `cookie ${name} (${domain})`);
    }
  }
};

const judgePage = async (context, path, width, theme, where) => {
  const isMissing = path === missingPath;
  const pageName = isMissing ? '404.html' : path;
  const wantedStatus = isMissing ? 404 : 200;
  const page = await context.newPage();
  const url = `${base}${path}`;
  await page.addInitScript(watchPolicy);
  const messages = watchPage(page, url, where);

  const response = await page.goto(url, { waitUntil: 'load', timeout: 60_000 });
  if (response.status() !== wantedStatus) {
    fail(where, `answers ${describe(response)}, not HTTP ${wantedStatus}`);
    return;
  }
  const headers = await response.allHeaders();
  checkIndexing(pageName, headers['x-robots-tag'], noindexHere);
  if (!headers['content-security-policy']) {
    fail(path, 'answers without a Content-Security-Policy header');
  }

  // Cloudflare names no character set in `Content-Type`, so the page has to.
  const characterSet = await page.evaluate(() =>
    (document.querySelector('meta[charset], meta[http-equiv="content-type" i]') ? document.characterSet : 'nothing'));
  if (characterSet !== 'UTF-8') {
    fail(path, `names ${characterSet} as its character set, not UTF-8`);
  }

  for (const fault of await page.evaluate(findLayoutFaults)) {
    fail(where, fault);
  }
  if (accessibilityWidths.has(width)) {
    await judgeAccessibility(page, where);
  }
  const refusals = await page.evaluate(() => globalThis.__refused);
  const excused = deployed
    ? await compareContent(page, pageName, refusals.map(({ script }) => script)) : new Set();
  excused.forEach((script) => notices.add(`404.html: the network added a script, and the page's policy refused it: ${script}`));
  const { addresses, metaRobots, badData } = await page.evaluate(collectReferences, production);
  addresses.forEach((address) => references.add(address));
  if (!noindexHere && !isMissing && /\b(?:noindex|none)\b/iu.test(metaRobots)) {
    fail(path, `must let search engines in, and its <meta name="robots"> says ${metaRobots}`);
  }
  badData.forEach((message) => fail(path, message));

  for (const { what, script } of refusals) {
    if (!excused.has(script)) {
      fail(where, `the page's policy blocked ${what}`);
    }
  }
  judgeConsole(messages, url, isMissing, excused.size > 0, where);
  await judgeCookies(context, where);
  const name = `${path.replaceAll('/', '_')}-${width}-${theme}.png`;
  await page.screenshot({ path: join(screenshots, name), fullPage: true });
};

const visit = async (path, width, theme) => {
  const where = `${path === missingPath ? '404.html' : path} (${width} px, ${theme})`;
  const context = await openContext({ viewport: { width, height: 800 }, colorScheme: theme });
  try {
    await judgePage(context, path, width, theme, where);
  } catch (error) {
    fail(where, `could not be checked (${firstLine(error)})`);
  } finally {
    await context.unrouteAll({ behavior: 'wait' });
    await context.close();
  }
};

const checkReferences = async () => {
  console.log(`Checking the ${references.size} local addresses the pages name`);
  for (const address of references) {
    const [path, fragment] = address.split('#');
    let response = await getOrFail(address, `${base}${path}`);
    // A link may leave out the final slash or name `index.html`: one local redirect is an answer.
    if (response && response.status() >= 300 && response.status() < 400) {
      response = await getOrFail(address, new URL(response.headers().location, `${base}${path}`).href);
    }
    if (!response) {
      continue;
    }
    if (response.status() !== 200) {
      fail(address, `a page names it, and it answers HTTP ${response.status()}`);
    } else if (fragment) {
      const text = await response.text();
      if (!text.includes(`id="${decodeURIComponent(fragment)}"`)) {
        fail(address, 'a page links to this part of a page, and no element has that id');
      }
    }
  }
};

/**
 * The rules of `_headers` that name a path, each with the headers it sets. In a path `*` stands for
 * anything and `:name` for one part. A rule for a whole address is left out: the local server has another.
 */
const readRules = (text) => {
  const rules = [];
  for (const line of text.split('\n')) {
    const [, name] = /^\s+([A-Za-z][\w-]*):/u.exec(line) ?? [];
    if (name) {
      rules.at(-1)?.names.push(name.toLowerCase());
    } else if (/^\S/u.test(line) && !line.startsWith('#')) {
      const path = line.startsWith('/') ? encodeURI(decodeURI(line.trim())) : undefined;
      const pattern = path?.replace(/[.+?^${}()|[\]\\]/gu, String.raw`\$&`).replace(/:[A-Za-z]\w*/gu, '[^/]+').replaceAll('*', '.*');
      rules.push({ pattern: path && new RegExp(`^${pattern}$`, 'u'), names: [] });
    }
  }
  return rules.filter(({ pattern }) => pattern);
};

/** Every header `_headers` names, on the files its rule names, as the local server applies it. */
const checkHeaders = async () => {
  if (!readdirSync(site).includes('_headers')) {
    return;
  }
  const rules = readRules(readFileSync(join(site, '_headers'), 'utf8'));
  const names = new Set(rules.flatMap((rule) => rule.names));
  // Which address says it is another check's question.
  names.delete('x-robots-tag');
  if (!compareCache) {
    names.delete('cache-control');
  }
  console.log(`Comparing ${[...names].join(', ')} with _headers`);
  for (const file of files.filter((name) => name !== '404.html')) {
    const address = addressOf(file);
    const wanted = (await fetch(`${local}${encodeURI(address)}`)).headers;
    const response = await getOrFail(address, `${base}${encodeURI(address)}`);
    if (!response) {
      continue;
    }
    const served = response.headers();
    // The local server sends some headers without a rule, and not always as Cloudflare does: it adds the
    // character set to `Content-Type`.
    const ruled = new Set(rules.filter(({ pattern }) => pattern.test(encodeURI(address))).flatMap((rule) => rule.names));
    for (const name of [...names].filter((wantedName) => ruled.has(wantedName))) {
      const value = wanted.get(name);
      if (value !== null && served[name] !== value) {
        fail(address, `answers ${name}: ${served[name] ?? '(nothing)'}, and _headers asks for ${value}`);
      }
    }
  }
};

/** `http://`, `www` and the like. Asked without the secret headers, which must not travel there. */
const checkRedirects = async () => {
  for (const address of words('STATIC_REDIRECT_ADDRESSES').map(trimSlash)) {
    const path = '/redirect-check?kept=1';
    const wanted = `${production}${path}`;
    let refusal;
    const last = await waitFor(`${address}${path}`, async (response) => {
      refusal = response.status() === 403 ? describe(response) : undefined;
      return refusal !== undefined || ([301, 308].includes(response.status()) && response.headers().location === wanted);
    }, Date.now() + 30_000);
    if (refusal) {
      console.log(`::warning::${address} was not checked: its firewall refused this machine (${refusal})`);
    } else if (last) {
      fail(address, `must redirect for good to ${wanted}, and it answers ${last}`);
    } else {
      console.log(`  ${address} redirects to ${production}`);
    }
  }
};

/** Rules of `_headers` also apply to a name that is missing, so a browser could keep that answer. */
const checkMissingFiles = async () => {
  const kinds = new Set(files.map((file) => `/${file.slice(0, file.lastIndexOf('/') + 1)}no-such-file${extname(file)}`));
  for (const address of kinds) {
    const response = await getOrFail(address, `${base}${encodeURI(address)}`);
    if (!response) {
      continue;
    }
    if (response.status() !== 404) {
      fail(address, `does not exist, and answers ${describe(response)}`);
    }
    const cache = response.headers()['cache-control'] ?? '';
    const ages = [...cache.matchAll(/max-?age=(\d+)/gu)].map(([, seconds]) => Number(seconds));
    if (compareCache && (/\bimmutable\b/u.test(cache) || ages.some((seconds) => seconds > longestMissing))) {
      fail(address, `does not exist, and a browser keeps that answer (${cache}): name the files in the rule of _headers, or give it an hour at most`);
    }
  }
};

const checkSitemap = () => {
  if (!files.includes('sitemap.xml')) {
    return;
  }
  const listed = [...readFileSync(join(site, 'sitemap.xml'), 'utf8').matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/gu)];
  for (const [, address] of listed) {
    const url = new URL(address);
    if (production && url.origin !== new URL(production).origin) {
      fail('sitemap.xml', `${address} is not an address of ${production}`);
    } else if (!pages.includes(decodeURI(url.pathname))) {
      fail('sitemap.xml', `${address} is not a page of the site`);
    }
  }
};

/** The other addresses that show the same site, once production has been published. */
const checkOtherAddresses = async () => {
  for (const host of noindexHosts) {
    if (host === hostOf(base)) {
      continue;
    }
    const url = `https://${host}/`;
    try {
      const response = await get(url);
      if (response.status() === 200) {
        checkIndexing(url, response.headers()['x-robots-tag'], true);
      } else {
        console.log(`  ${url} shows no page (${describe(response)})`);
      }
    } catch (error) {
      console.log(`  ${url} does not answer (${firstLine(error)})`);
    }
  }
};

if (!files.includes('404.html')) {
  fail('404.html', 'is missing; a wrong address then shows an empty page');
}

const isReachable = deployed ? await checkDeployment() : true;
if (isReachable) {
  checkSitemap();
  for (const path of files.includes('404.html') ? [...pages, missingPath] : pages) {
    console.log(`Checking ${path} at ${widths.join(', ')} px in ${themes.join(' and ')}`);
    for (const width of widths) {
      for (const theme of themes) {
        await visit(path, width, theme);
      }
    }
  }
  await checkReferences();
  await checkMissingFiles();
  if (!deployed) {
    const { default: lighthouse } = await import(tools.resolve('lighthouse'));
    const results = await judgeLighthouse({
      lighthouse, base, pages, port: debugPort, isClosed: noindexHere, floors: env('STATIC_LIGHTHOUSE_FLOORS'),
    });
    results.forEach(({ path, message }) => fail(path, message));
  } else {
    await checkHeaders();
    if (deployed === production) {
      await checkOtherAddresses();
      await checkRedirects();
    }
  }
}

await browser.close();
await stopServer();
writeReport();
const summary = faults.map((fault) => `  - ${fault}`).join('\n');
notices.forEach((notice) => console.log(`::notice::${notice}`));
console.log(faults.length === 0 ? `\nPASSED: ${base}` : `\nFAILED: ${faults.length} fault(s) at ${base}\n${summary}`);
process.exit(faults.length === 0 ? 0 : 1);
