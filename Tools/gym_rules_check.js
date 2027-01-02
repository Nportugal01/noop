#!/usr/bin/env node
// Sunset Gym fork: checks the ghost, plateau and weekly report rules inside sunset-gym.html. Needs nothing but Node.
// Run: node Tools/gym_rules_check.js [page.html]
const fs = require('fs'), path = require('path'), vm = require('vm'), assert = require('assert');
const html = fs.readFileSync(process.argv[2] || path.join(__dirname, '../StrandiOS/SunsetGym/sunset-gym.html'), 'utf8');
// Every script but the last one is pure rules. The last one is the page itself.
const code = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].slice(0, -1).map(m => m[1]).join('\n');
const { G, T, WB } = vm.runInNewContext(`(() => { ${code}\n return { G, T, WB }; })()`, { structuredClone });
const DAY = 86400, NOW = 1800000000, it = { e: 'x', s: 3, lo: 6, hi: 10, st: 2.5 };
const set = (kg, r, more) => ({ e: 'x', kg, r, v: 'ok', ...more });
// days: how long ago each workout was, sets: what was done then
const ses = (...l) => l.map(([d, ...sets]) => ({ a: NOW - d * DAY, b: NOW - d * DAY + 3600, sets }));
const flat = (kg, r, ...days) => ses(...days.map(d => [d, set(kg, r), set(kg, r), set(kg, r)]));
const TWICE = [28, 24, 21, 17, 14, 10, 7, 3];

const tests = {
  'ghost: only sets that counted, and never a light workout'() {
    const S = ses([9, set(60, 8), set(60, 7, { v: 'puls' }), set(60, 7)], [2, set(52.5, 8, { z: 1 })]);
    assert.deepEqual([...T.ghost(S, 'x').sets].map(x => x.r), [8, 7]);
    assert.equal(T.ghost([], 'x'), null);
  },
  'duel: more repetitions or more weight wins, and the same is a draw'() {
    const q = set(60, 8);
    assert.equal(T.versus(60, 9, q, 6), 1); assert.equal(T.versus(60, 8, q, 6), 0); assert.equal(T.versus(60, 7, q, 6), -1);
    assert.equal(T.versus(62.5, 6, q, 6), 1, 'the next weight step within the range is progress');
    assert.equal(T.versus(62.5, 4, q, 6), -1); assert.equal(T.versus(55, 8, q, 6), -1);
    assert.equal(T.versus(0, 12, set(0, 11), 6), 1); assert.equal(T.versus(0, 30, q, 6), -1);
  },
  'duel: what the game asks for is exactly what wins'() {
    for (const kg of [0, 50, 55, 60, 62.5, 70]) for (const q of [set(60, 8), set(60, 12), set(0, 10)]) {
      const n = T.need(kg, q, 6); if (n == null) continue;
      assert.equal(T.versus(kg, n, q, 6), 1); if (n > 1) assert.notEqual(T.versus(kg, n - 1, q, 6), 1);
    }
  },
  'duel: a set without proof from the pulse never wins'() {
    const gh = { sets: [set(60, 8), set(60, 8), set(60, 8)] }, d = T.duel(gh, [set(60, 12, { v: 'puls' }), set(60, 9), set(60, 12, { v: 'wartet' })], 6);
    assert.deepEqual([d.win, d.loss, d.wait, d.open], [1, 0, 1, 1]);
  },
  'plateau: three weeks at the same numbers'() {
    const p = T.plateau(it, flat(60, 8, ...TWICE), NOW); assert.equal(p.weeks, 4); assert.equal(p.best.kg, 60);
    assert.equal(T.plateau(it, flat(60, 8, 17, 14, 10, 7, 3), NOW), null, 'less than three weeks');
    assert.equal(T.plateau(it, flat(60, 8, 24, 3), NOW), null, 'too few workouts');
    assert.equal(T.plateau(it, [], NOW), null);
  },
  'plateau: slow progress is still progress'() {
    const more = [[8, 8, 8], [9, 8, 8], [9, 9, 8], [9, 9, 9], [10, 9, 9], [10, 10, 9], [10, 10, 10]];
    assert.equal(T.plateau(it, ses(...more.map((r, i) => [24 - i * 4 + 1, ...r.map(x => set(60, x))])), NOW), null);
    const S = [...flat(60, 10, 28, 24, 21), ...flat(62.5, 6, 17, 14, 10, 7, 3)]; assert.equal(T.plateau(it, S, NOW), null, 'the weight went up 17 days ago');
  },
  'plateau: a break is not a plateau'() {
    assert.equal(T.plateau(it, flat(60, 8, 60, 56, 52, 10, 7, 3), NOW), null);
    assert.equal(T.plateau(it, flat(60, 8, 50, 46, 42, 38, 30, 20), NOW), null, 'not trained for 20 days');
  },
  'plateau: a light week lasts two workouts, then the old weight is back'() {
    const S = flat(60, 8, ...TWICE), p = { art: 'leicht', at: NOW - 2 * DAY, la: NOW - 2 * DAY, n: 1 }, own = { ...it, w: [{ kg: 60, p: 120 }] };
    assert.equal(T.light(p, S, 'x'), 2); assert.equal(T.plateau(it, S, NOW, p), null);
    const e = T.ease(own), t = T.next(e, T.work(S, 'x'), NOW); assert.equal(e.s, 2); assert.equal(e.w[0].kg, undefined); assert.equal(e.w[0].p, 120); assert.equal(own.w[0].kg, 60);
    assert.ok(t.easy && t.kg < 60 && t.kg >= 50);
    const L = [...S, ...ses([1, set(52.5, 8, { z: 1 })], [0, set(52.5, 8, { z: 1 })])];
    assert.equal(T.light(p, L, 'x'), 0); assert.equal(T.next(it, T.work(L, 'x'), NOW).kg, 60);
    assert.equal(T.plateau(it, L, NOW, p), null, 'the three weeks start again after the light week');
    const again = [...flat(60, 8, 50, 46, 42, 39, 35, 31), ...ses([29, set(52.5, 8, { z: 1 })], [26, set(52.5, 8, { z: 1 })]), ...flat(60, 8, 22, 18, 14, 10, 6, 2)];
    assert.equal(T.plateau(it, again, NOW, { art: 'leicht', at: NOW - 30 * DAY, la: NOW - 30 * DAY, n: 1 }).again, true);
  },
  'plateau: asking again waits a week'() {
    const S = flat(60, 8, ...TWICE);
    assert.equal(T.plateau(it, S, NOW, { art: 'spaeter', at: NOW - 6 * DAY }), null); assert.ok(T.plateau(it, S, NOW, { art: 'spaeter', at: NOW - 8 * DAY }));
  },
  'report: averages and the tip'() {
    const m = '2027-01-11', k = i => G.add(m, i), prof = { age: 30, h: 178, sex: 'm', bf: 12, start: '2026-12-01' }, food = { goal: 150, kcalGoal: 2200, protein: [], kcal: [] };
    const base = () => { const S = { days: {}, meas: {}, prof }; for (let i = 0; i < 7; i++) S.days[k(i)] = { sleep: 7.5, rec: 65, steps: 8000 }; for (const i of [0, 1, 3, 4]) Object.assign(S.days[k(i)], { strength: [{ m: 'B', n: 12 }], cardio: [{ t: 'Velo', m: 30, z: 1 }] }); S.days[k(5)].cardio = [{ t: 'Velo', m: 50, z: 1 }]; return S; };
    const tip = (S, x = {}) => WB.report(S, m, { today: k(6), food, ...x }).tip.t;
    let S = base(); assert.equal(tip(S), 'Genau so weiter'); assert.equal(WB.report(S, m, { today: k(6) }).sets, 48);
    assert.equal(tip(S, { stuck: 'Bankdrücken' }), 'Plateau lösen');
    const f = { ...food, protein: [0, 1, 2, 6].map(i => ({ day: k(i), value: i === 6 ? 10 : 100 })), kcal: [{ day: k(6), value: 300 }, { day: k(0), value: 2000 }] };
    assert.equal(tip(S, { food: f }), 'Mehr Protein'); const o = WB.report(S, m, { today: k(6), food: f }); assert.equal(o.kcal, 2000, 'today is not finished'); assert.equal(o.prot, 100);
    S.meas = { [k(-1)]: { w: 96 }, [k(6)]: { w: 94 } }; assert.equal(tip(S), 'Etwas mehr essen');
    S = base(); for (let i = 0; i < 7; i++) S.days[k(i)].sleep = 6; assert.equal(tip(S), 'Mehr schlafen');
    delete S.days[k(0)].strength; delete S.days[k(1)].strength; delete S.days[k(3)].strength; assert.equal(tip(S), 'Trainingstage festlegen');
    S.days[k(2)].pause = true; assert.equal(tip(S), 'Locker zurückkommen');
    const e = WB.report({ days: {}, meas: {}, prof: null }, m, { today: k(6) }); assert.equal(e.sleep, null); assert.equal(e.kg, null);
  },
};
let bad = 0;
for (const [n, f] of Object.entries(tests)) try { f(); } catch (e) { bad++; console.log(`::error file=StrandiOS/SunsetGym/sunset-gym.html::${n}: ${e.message.replace(/\n/g, ' ')}`); }
if (bad) process.exit(1);
console.log(`${Object.keys(tests).length} rule checks passed.`);
