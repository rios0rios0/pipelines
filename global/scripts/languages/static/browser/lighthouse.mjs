// The Lighthouse floors for phones.

const defaults = { performance: 95, accessibility: 100, 'best-practices': 100, seo: 100 };
// A busy machine lowers a measurement and never raises it, so the best of three is the fair one.
const attempts = 3;

/** Reads `performance=90 seo=95` over the defaults. */
export const readFloors = (text) => {
  const floors = { ...defaults };
  for (const pair of text.split(/[\s,]+/u).filter(Boolean)) {
    const [name, value] = pair.split('=');
    if (!(name in defaults) || !/^\d{1,3}$/u.test(value ?? '')) {
      throw new Error(`"${pair}" is not a Lighthouse floor; write one like performance=95`);
    }
    floors[name] = Number(value);
  }
  return floors;
};

/** The floors one report misses. A page kept from search engines misses one SEO audit on purpose. */
export const missedFloors = (lhr, floors, isClosed) => {
  const missed = [];
  for (const [name, floor] of Object.entries(floors)) {
    const category = lhr.categories[name];
    const failing = category.auditRefs
      .filter(({ id, weight }) => weight > 0 && lhr.audits[id].score !== null && lhr.audits[id].score < 1)
      .map(({ id }) => id);
    if (name === 'seo' && isClosed) {
      const others = failing.filter((id) => id !== 'is-crawlable');
      if (others.length > 0) {
        missed.push(`Lighthouse ${name}: failing ${others.join(', ')}`);
      }
      continue;
    }
    const score = Math.round((category.score ?? 0) * 100);
    if (score < floor) {
      missed.push(`Lighthouse ${name} is ${score}, below ${floor}: ${failing.join(', ')}`);
    }
  }
  return missed;
};

export const judgeLighthouse = async ({ lighthouse, base, pages, port, isClosed, floors: text }) => {
  const floors = readFloors(text);
  const faults = [];
  for (const path of pages) {
    let missed = [];
    for (let attempt = 1; attempt <= attempts; attempt += 1) {
      const { lhr } = await lighthouse(`${base}${path}`, {
        port, logLevel: 'error', output: 'json', onlyCategories: Object.keys(floors),
      });
      if (lhr.runtimeError) {
        missed = [`Lighthouse could not measure it: ${lhr.runtimeError.message}`];
        continue;
      }
      const scores = Object.keys(floors).map((name) => `${name} ${Math.round((lhr.categories[name].score ?? 0) * 100)}`);
      console.log(`Lighthouse for phones, ${path}, run ${attempt}: ${scores.join(', ')}`);
      missed = missedFloors(lhr, floors, isClosed);
      if (missed.length === 0) {
        break;
      }
    }
    missed.forEach((message) => faults.push({ path, message }));
  }
  return faults;
};
