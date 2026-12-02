/* Tests für die Auswertungen. Aufruf: node web/tests/insights.test.js */
const assert = require("assert");
const I = require("../rt-insights.js");
const RT = require("../rt-import.js");
const { generate } = require("../rt-beispiel.js");

let n = 0; const ok = (name, fn) => { fn(); n++; console.log("✓", name); };
const H = 3600;
const night = (startH, hours, { deep = .18, rem = .21, awake = 600 } = {}, day = 10) => {
  const start = new Date(2026, 10, day - 1, 0, 0); start.setHours(startH);
  if (startH < 12) start.setDate(start.getDate() + 1);
  const asleep = hours * H;
  return { deep: asleep * deep, rem: asleep * rem, core: asleep * (1 - deep - rem), unspecified: 0, awake,
    start: start.toISOString(), end: new Date(+start + (asleep + awake) * 1000).toISOString() };
};

ok("Normalbereich braucht 7 Werte und hat eine Mindeststreuung", () => {
  assert.strictEqual(I.normalRange([55, 56, 54], "restingHeartRate"), null);
  const r = I.normalRange([55, 55, 55, 55, 55, 55, 55], "restingHeartRate");
  assert.strictEqual(r.mean, 55); assert.strictEqual(r.sd, 1.5);
  assert.ok(Math.abs(r.lo - 52.75) < 1e-9 && Math.abs(r.hi - 57.25) < 1e-9);
});

ok("Schlaf-Score: gute Nacht hoch, kurze Nacht niedrig", () => {
  const prev = [23, 23, 23, 23].map(h => night(h, 8));
  const good = I.sleepScore(night(23, 8), 8 * H, prev);
  const bad = I.sleepScore(night(1, 4.5, { deep: .06, rem: .1, awake: 3600 }), 8 * H, prev);
  assert.ok(good.score >= 90, good.score);
  assert.ok(bad.score < 50, bad.score);
  assert.deepStrictEqual(good.parts.map(p => p.key), ["duration", "efficiency", "deep", "rem", "regularity"]);
  assert.strictEqual(I.sleepScore({ deep: 0, core: 0, rem: 0, unspecified: 0 }, 8 * H), null);
});

ok("Schlaf-Score ohne Phasen nutzt nur Dauer und Effizienz", () => {
  const x = night(23, 7); x.unspecified = x.deep + x.rem + x.core; x.deep = x.rem = x.core = 0;
  assert.deepStrictEqual(I.sleepScore(x, 8 * H).parts.map(p => p.key), ["duration", "efficiency"]);
});

ok("Schlafschuld: Überschuss gleicht aus, nie negativ", () => {
  const goal = 8 * H;
  assert.strictEqual(I.sleepDebt([night(23, 7), night(23, 7), night(23, 7)], goal), 3 * H);
  assert.strictEqual(I.sleepDebt([night(23, 9), night(23, 9), night(23, 7)], goal), 0);
  assert.strictEqual(I.sleepDebt([night(23, 7)], goal), null);
});

ok("Bettzeit-Tipp: Aufwachzeit − Ziel − 15 min − Ausgleich", () => {
  const ns = [0, 1, 2].map(() => night(23, 7.5, { awake: 1800 })); // 23:00 + 8 h = 7:00 Aufwachen
  const b = I.bedtime(ns, 8 * H, 0);
  assert.strictEqual(b.wake, "7:00"); assert.strictEqual(b.clock, "22:45");
  assert.strictEqual(I.bedtime(ns, 8 * H, 4 * H).clock, "22:15"); // max. 30 min Ausgleich
});

ok("Körper-Check: zwei deutliche Abweichungen = auffällig", () => {
  const hist = {
    restingHeartRate: [54, 55, 56, 55, 54, 56, 55, 55, 54, 56],
    respiratoryRate: [14, 14.2, 13.8, 14.1, 13.9, 14, 14, 14.2, 13.8, 14],
    oxygen: [96, 97, 96, 97, 96, 97, 96, 97, 96, 97],
  };
  const normal = I.bodyCheck({ restingHeartRate: 55, respiratoryRate: 14, oxygen: 96.5 }, hist);
  assert.strictEqual(normal.level, "ok");
  const sick = I.bodyCheck({ restingHeartRate: 61, respiratoryRate: 15.5, oxygen: 96.5 }, hist);
  assert.strictEqual(sick.level, "alert");
  const low = I.bodyCheck({ restingHeartRate: 55, respiratoryRate: 14, oxygen: 94.5 }, hist);
  assert.strictEqual(low.level, "watch"); // nur ein Wert
  assert.strictEqual(I.bodyCheck({ restingHeartRate: 55 }, { restingHeartRate: [55, 55] }), null);
});

ok("Erholung ohne HRV", () => {
  const sleep = { score: 85 };
  const r = I.recovery({ sleep, rhr: 52, rhrBase: 55, hrMin: 47, hrMinBase: 49, hrMinFrac: 0.35,
    resp: 14, respRange: I.normalRange([14, 14, 14, 14, 14, 14, 14], "respiratoryRate") });
  assert.ok(r.score >= 75, r.score); assert.strictEqual(r.level, "ok");
  assert.deepStrictEqual(r.parts.map(p => p.title), ["Schlaf", "Ruhepuls", "Puls-Tiefpunkt", "Atemfrequenz"]);
  const tired = I.recovery({ sleep: { score: 40 }, rhr: 61, rhrBase: 55, hrMin: 56, hrMinBase: 49, hrMinFrac: 0.9 });
  assert.ok(tired.score < 50, tired.score);
  assert.strictEqual(I.recovery({ sleep }), null); // ein Baustein reicht nicht
});

ok("Puls-Tiefpunkt in der Nacht", () => {
  const start = new Date(2026, 10, 9, 23), end = new Date(2026, 10, 10, 7);
  const hr = [];
  for (let t = +start; t < +end; t += 10 * 60e3) {
    const f = (t - start) / (end - start);
    hr.push({ t: new Date(t), v: 50 + Math.abs(f - 0.3) * 20 });
  }
  hr.push({ t: new Date(+start + 4 * 3600e3), v: 30 }); // Ausreißer wird geglättet
  hr.sort((a, b) => a.t - b.t);
  const low = I.nightLow(hr, start.toISOString(), end.toISOString());
  assert.ok(low.hrMin > 45 && low.hrMin < 52, low.hrMin);
  assert.ok(low.hrMinFrac > 0.2 && low.hrMinFrac < 0.55, low.hrMinFrac);
});

ok("Import berechnet Puls-Tiefpunkt pro Nacht", () => {
  const agg = RT.aggregate(RT.parse(generate(14)));
  const withLow = Object.values(agg.nights).filter(x => x.hrMin != null);
  assert.ok(withLow.length >= 10, withLow.length);
  assert.ok(withLow.every(x => x.hrMin >= 45 && x.hrMin <= 60 && x.hrMinFrac >= 0 && x.hrMinFrac <= 1));
});

console.log(`\n${n} Tests bestanden`);
