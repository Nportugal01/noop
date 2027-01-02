#!/usr/bin/env node
// Sunset Gym fork: opens StrandiOS/SunsetGym/sunset-gym.html in a real browser with a saved game, the way the app does,
// and fails on any script error, a screen that does not open, or a saved game that did not survive.
// The page is one file, so a mistake in it still compiles: the app builds, and the Gym tab stays dead.
// Run: node Tools/gym_start_check.js [page.html]   Needs Playwright. CI uses the runner's own Chrome (GYM_CHECK_CHANNEL=chrome).
const fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const file = process.argv[2] || path.join(__dirname, '../StrandiOS/SunsetGym/sunset-gym.html');

// Runs inside the page, before its own scripts: the app's side of the "gym" message handler.
function app({ port }) {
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
  window.check = { game: structuredClone(game), saved: null, unknown: [] };
  if (!port) return;
  const now = () => Math.floor(Date.now() / 1000), flat = (a, b) => Array.from({ length: Math.max(0, b - a) }, (_, i) => [a + i, 64]);
  const ops = {
    load: () => game, save: s => { window.check.saved = JSON.parse(s); return true; },
    exercises: () => [ex('bench-press', 'Bankdruecken', 'pectoralis_major', ['start', 'peak']), ex('lat-pulldown', 'Latzug', 'latissimus_dorsi', ['main'])],
    pulse: () => ({ bpm: 64, strap: true, s: [[now(), 64]] }), pulseRange: s => flat(...s.split(',').map(x => Math.floor(Number(x)))),
    noop: () => ({ days: [{ day: key(0), sleepMin: 430, recovery: 60, steps: 4000 }], workouts: [], sleeps: [], lifts: [], vo2: [], weight: [], hrMax: 190, profile: null, food: { goal: 150, kcalGoal: 2200, protein: [{ day: key(0), value: 160 }], kcal: [{ day: key(0), value: 2100 }] } }),
    coachInfo: () => ({ ready: false, on: false, consent: false }), backupInfo: () => ({ info: {} }), photosRead: () => [],
  };
  window.webkit = { messageHandlers: { gym: { postMessage: async m => { const { op, state } = JSON.parse(m); return JSON.stringify(ops[op]?.(state) ?? null); } } } };
}

(async () => {
  const browser = await chromium.launch({ channel: process.env.GYM_CHECK_CHANNEL || undefined });
  const bad = [];
  const html = fs.readFileSync(file, 'utf8').replace('gym-bild:', 'gym-bild: http://gym.test');
  const picture = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');
  for (const port of [true, false]) {
    const where = port ? 'app' : 'web', page = await browser.newPage({ viewport: { width: 390, height: 780 } });
    page.setDefaultTimeout(5000);
    page.on('pageerror', e => bad.push(`${where}: script error: ${e.message}`));
    page.on('console', m => { if (m.type() === 'error') bad.push(`${where}: console error: ${m.text()}`); });
    await page.route('**/*', r => r.fulfill(r.request().isNavigationRequest() ? { contentType: 'text/html', body: html } : { contentType: 'image/png', body: picture }));
    await page.addInitScript(() => { window.GYMIMG = 'http://gym.test/'; });
    await page.addInitScript(app, { port });
    await page.goto('http://gym.test/');
    await page.waitForTimeout(800);
    if (!port || bad.length) { await page.close(); continue; }
    // A level-up dialog may cover the page at any point.
    const tap = async q => { await page.evaluate(() => document.querySelectorAll('dialog[open]').forEach(d => d.close())); await page.click(q); };
    try {
      const views = await page.$$eval('.ap button[data-v]', l => l.filter(b => b.offsetParent).map(b => b.dataset.v));
      if (views.length < 5) bad.push(`app: only ${views.length} tiles on the home screen`);
      for (const v of views) { await tap(`.ap [data-v="${v}"]`); await page.waitForSelector(`#${v}:not([hidden])`); await tap(`#${v} header button`); }
      await page.evaluate(() => { location.hash = 'bericht'; });
      await page.waitForSelector('#bericht:not([hidden]) #wb > *'); await tap('#bericht header button'); await tap('#werte header button');
      await tap('.ap [data-v="training"]');
      await tap('[data-g="start:a"]');
      await page.waitForSelector('.pic canvas');
      await page.waitForSelector('#l-d');   // the duel with the last workout
      await tap('[data-g="set"]'); await page.waitForTimeout(300); await tap('[data-g="stop"]');
      await page.waitForSelector('#l-v');
      await page.waitForTimeout(300);
      const lost = await page.evaluate(() => {
        const { game, saved } = window.check, out = []; if (!saved) return ['nothing was saved'];
        for (const c of ['days', 'meas']) for (const k in game[c]) for (const f in game[c][k]) if (f !== 'strength' && JSON.stringify(saved[c]?.[k]?.[f]) !== JSON.stringify(game[c][k][f])) out.push(`${c}.${k}.${f}`);
        if (JSON.stringify(saved.prof) !== JSON.stringify(game.prof)) out.push('prof');
        const s = saved.gym?.ses?.find(x => x.id === 'old'); if (s?.sets?.length !== 2) out.push('gym.ses'); if (saved.gym?.plans?.length !== 2) out.push('gym.plans'); if (!saved.gym?.run?.sets?.length) out.push('the set just finished');
        return out;
      });
      if (lost.length) bad.push(`app: lost from the saved game: ${lost.join(', ')}`);
    } catch (e) { bad.push(`app: ${e.message.split('\n').slice(0, 9).join(' | ')}`); }
    await page.close();
  }
  await browser.close();
  if (bad.length) { for (const b of [...new Set(bad)]) console.log(`::error file=StrandiOS/SunsetGym/sunset-gym.html::${b}`); process.exit(1); }
  console.log('Sunset Gym starts, every screen opens, and the saved game survives.');
})().catch(e => { console.log(`::error::the start check itself failed: ${e.message}`); process.exit(1); });
