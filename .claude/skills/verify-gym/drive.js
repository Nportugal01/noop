#!/usr/bin/env node
// Drives the Sunset Gym page step by step. Each argument is one step; see SKILL.md.
const fs = require('fs'), path = require('path');
const { launch, open } = require('../../../Tools/gym_page');
const opt = k => { const a = process.argv.find(x => x.startsWith(`--${k}=`)); return a && a.slice(k.length + 3); };
const out = opt('out') || '/tmp/verify-gym', steps = process.argv.slice(2).filter(a => !a.startsWith('--'));

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browser = await launch(), { page, errors, tap } = await open(browser, { file: opt('page'), port: !process.argv.includes('--web'), clock: true, width: Number(opt('width')) || 390 });
  let failed = false;
  const run = {
    go: v => tap(`[data-v="${v}"]:visible`),
    tap: q => tap(q),
    fill: async a => { const [q, v] = a.split(/=(?=[^=]*$)/); await page.fill(q, v); await page.keyboard.press('Tab'); },
    pulse: n => page.evaluate(n => { window.check.bpm = n; }, Number(n)),
    wait: async s => { for (let i = 0; i < Number(s); i++) { await page.clock.runFor(1000); await page.evaluate(() => 0); } },
    text: async q => console.log(`  ${JSON.stringify((await page.$$eval(q, l => l.filter(e => e.offsetParent).map(e => e.innerText))))}`),
    expect: async a => { const i = a.lastIndexOf('~'), q = a.slice(0, i), want = a.slice(i + 1), got = (await page.$$eval(q, l => l.map(e => e.innerText))).join(' | '); if (!got.includes(want)) throw new Error(`${q} shows ${JSON.stringify(got)}, not ${JSON.stringify(want)}`); },
    saved: async p => console.log(`  ${JSON.stringify(await page.evaluate(p => p.split('.').reduce((o, k) => (k === 'last' ? o?.at(-1) : o?.[k]), window.check.saved), p))}`),
    shot: async n => { await page.waitForTimeout(300); const f = path.join(out, `${n}.png`); await page.screenshot({ path: f, fullPage: true }); console.log(`  ${f}`); },
  };
  for (const s of steps) {
    const i = s.indexOf(':'), k = i < 0 ? s : s.slice(0, i), a = s.slice(i + 1); console.log(s);
    try { if (!run[k]) throw new Error(`unknown step, use ${Object.keys(run).join(', ')}`); await run[k](a); } catch (e) { console.log(`  FAILED ${e.message.split('\n')[0]}`); failed = true; break; }
  }
  const wide = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  if (wide > 0) { console.log(`FAILED the page scrolls sideways by ${wide} px`); failed = true; }
  for (const e of errors) { console.log(`FAILED ${e}`); failed = true; }
  await browser.close(); console.log(failed ? 'RESULT failed' : 'RESULT ok'); process.exit(failed ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
