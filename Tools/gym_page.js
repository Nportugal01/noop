// Sunset Gym fork: opens StrandiOS/SunsetGym/sunset-gym.html in a browser with a saved game and a stand-in for the app's
// side of the "gym" message handler. Used by gym_start_check.js and by the verify-gym skill, so both see the same app.
// Needs Playwright. CI uses the runner's own Chrome (GYM_CHECK_CHANNEL=chrome).
const fs = require('fs'), path = require('path');
const { chromium } = require('playwright');

// Runs inside the page, before its own scripts: the app's side of the "gym" message handler.
function app({ port, pulse }) {
  const key = n => { const d = new Date(); d.setDate(d.getDate() - n); return [d.getFullYear(), d.getMonth() + 1, d.getDate()].map(x => String(x).padStart(2, '0')).join('-'); };
  const ago = n => Math.floor(Date.now() / 1000) - n * 86400;
  const ex = (id, n, muscle, i) => ({ id, n, en: { n: id, d: ['x'], t: [] }, p: [muscle], s: [], d: ['x'], t: [], c: 'strength', h: false, k: true, g: 'lang', i });
  const set = (n, i, more) => ({ e: 'bench-press', kg: 60, r: 8, a: ago(n) + i * 200, b: ago(n) + i * 200 + 40, v: 'ok', up: 20, ...more });
  const ses = [{ id: 'old', k: key(3), a: ago(3), b: ago(3) + 3000, plan: 'a', n: 'Brust', sets: [set(3, 0), set(3, 1, { l: true, up: 1 })], cardio: null }];
  const item = e => ({ e, s: 3, lo: 6, hi: 10, st: 2.5, p: 0 });
  const game = {
    days: { [key(3)]: { sleep: 7.4, steps: 8200, rec: 62, protein: true, strength: [{ m: 'Brust', n: 2, sid: 'old' }] }, [key(1)]: { sleep: 6.9, steps: 5000 } },
    meas: { [key(30)]: { w: 96, b: 104, n: 40 }, [key(2)]: { w: 94.5 } },
    prof: { age: 30, h: 178, sex: 'm', bf: 12, start: key(40) },
    gym: { start: key(40), fav: ['bench-press'], rest: 90, cardio: 20, buzz: true, run: null, ses, v: 1, plans: [{ id: 'a', n: 'Brust', items: [item('bench-press')] }, { id: 'b', n: 'Ruecken', items: [item('lat-pulldown')] }] },
  };
  window.check = { game: structuredClone(game), saved: null, bpm: pulse, hr: [] };
  if (!port) return;
  const now = () => Math.floor(Date.now() / 1000);
  // One reading a second, as the strap sends it. Set window.check.bpm to change the pulse.
  setInterval(() => window.check.hr.push([now(), window.check.bpm]), 1000);
  const ops = {
    load: () => game, save: s => { window.check.saved = JSON.parse(s); return true; },
    exercises: () => [ex('bench-press', 'Bankdruecken', 'pectoralis_major', ['start', 'peak']), ex('lat-pulldown', 'Latzug', 'latissimus_dorsi', ['main'])],
    pulse: t => ({ bpm: window.check.bpm, strap: true, s: window.check.hr.filter(x => x[0] > +t) }), pulseRange: s => { const [a, b] = s.split(',').map(Number); return window.check.hr.filter(x => x[0] >= a && x[0] <= b); },
    noop: () => ({ days: [{ day: key(0), sleepMin: 430, recovery: 60, steps: 4000 }], workouts: [], sleeps: [], lifts: [], vo2: [], weight: [], hrMax: 190, profile: null, food: { goal: 150, kcalGoal: 2200, protein: [{ day: key(0), value: 160 }], kcal: [{ day: key(0), value: 2100 }] } }),
    coachInfo: () => ({ ready: false, on: false, consent: false }), backupInfo: () => ({ info: {} }), photosRead: () => [],
  };
  window.webkit = { messageHandlers: { gym: { postMessage: async m => { const { op, state } = JSON.parse(m); return JSON.stringify(ops[op]?.(state) ?? null); } } } };
}

const launch = () => chromium.launch({ channel: process.env.GYM_CHECK_CHANNEL || undefined });

// port false is the web version, which has no app behind it. clock lets page.clock.runFor() skip waiting times.
async function open(browser, { file, port = true, pulse = 64, clock = false, width = 390, height = 780 } = {}) {
  const errors = [], page = await browser.newPage({ viewport: { width, height } });
  const html = fs.readFileSync(file || path.join(__dirname, '../StrandiOS/SunsetGym/sunset-gym.html'), 'utf8').replace('gym-bild:', 'gym-bild: http://gym.test');
  const grey = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');
  page.setDefaultTimeout(5000);
  page.on('pageerror', e => errors.push(`script error: ${e.message}`));
  page.on('console', m => { if (m.type() === 'error') errors.push(`console error: ${m.text()}`); });
  // The real pictures when Tools/fetch_gym_exercises.sh has run, a grey dot otherwise
  await page.route('**/*', r => {
    if (r.request().isNavigationRequest()) return r.fulfill({ contentType: 'text/html', body: html });
    const real = path.join(__dirname, '../StrandiOS/SunsetGym/Uebungen', path.basename(new URL(r.request().url()).pathname));
    return r.fulfill(fs.existsSync(real) ? { contentType: 'image/webp', body: fs.readFileSync(real) } : { contentType: 'image/png', body: grey });
  });
  if (clock) await page.clock.install();
  await page.addInitScript(() => { window.GYMIMG = 'http://gym.test/'; });
  await page.addInitScript(app, { port, pulse });
  await page.goto('http://gym.test/');
  await page.waitForTimeout(800);
  // A level-up dialog may cover the page at any point.
  const tap = async q => { await page.evaluate(() => document.querySelectorAll('dialog[open]').forEach(d => d.close())); await page.click(q); };
  return { page, errors, tap };
}
module.exports = { launch, open };
