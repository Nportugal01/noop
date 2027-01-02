#!/usr/bin/env node
// Sunset Gym fork: opens StrandiOS/SunsetGym/sunset-gym.html in a real browser with a saved game, the way the app does,
// and fails on any script error, a screen that does not open, or a saved game that did not survive.
// The page is one file, so a mistake in it still compiles: the app builds, and the Gym tab stays dead.
// Run: node Tools/gym_start_check.js [page.html]
const { launch, open } = require('./gym_page');
const file = process.argv[2];

(async () => {
  const browser = await launch();
  const bad = [];
  for (const port of [true, false]) {
    const where = port ? 'app' : 'web', { page, errors, tap } = await open(browser, { file, port });
    errors.forEach(e => bad.push(`${where}: ${e}`));
    if (!port || bad.length) { await page.close(); continue; }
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
    errors.forEach(e => bad.push(`${where}: ${e}`));
    await page.close();
  }
  await browser.close();
  if (bad.length) { for (const b of [...new Set(bad)]) console.log(`::error file=StrandiOS/SunsetGym/sunset-gym.html::${b}`); process.exit(1); }
  console.log('Sunset Gym starts, every screen opens, and the saved game survives.');
})().catch(e => { console.log(`::error::the start check itself failed: ${e.message}`); process.exit(1); });
