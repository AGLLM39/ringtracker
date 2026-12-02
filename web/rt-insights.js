/* RingTracker – Auswertungen
   Schlaf-Score, Schlafschuld mit Bettzeit-Tipp, persönlicher Normalbereich, Körper-Check
   und Erholung. Reine Rechenfunktionen ohne DOM, damit sie in Node getestet werden können.
   Nächte haben die Form { deep, core, rem, unspecified, awake (Sekunden), start, end (ISO),
   hrMin, hrMinFrac }; Tageswerte sind Zahlen pro Tag. */
(function (root) {
  "use strict";

  const ASLEEP = ["deep", "core", "rem", "unspecified"];
  const clamp = (x, a, b) => Math.min(b, Math.max(a, x));
  const avg = a => a.length ? a.reduce((x, y) => x + y, 0) / a.length : null;
  const lerp = (x, x0, x1, y0, y1) => y0 + (y1 - y0) * clamp((x - x0) / (x1 - x0), 0, 1);

  const asleepOf = n => n ? ASLEEP.reduce((a, k) => a + (n[k] || 0), 0) : 0;
  const hasStages = n => !!n && (n.deep || 0) + (n.rem || 0) + (n.core || 0) > 0;

  /** Minuten seit 18 Uhr, damit 23:30 und 0:30 nah beieinander liegen. */
  function eveMin(iso) {
    const d = new Date(iso); let m = d.getHours() * 60 + d.getMinutes() - 18 * 60;
    return m < 0 ? m + 1440 : m;
  }
  /** Minuten seit Mitternacht (für Aufwachzeiten). */
  const dayMin = iso => { const d = new Date(iso); return d.getHours() * 60 + d.getMinutes(); };
  const clock = min => { const t = ((Math.round(min) % 1440) + 1440) % 1440; return `${Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`; };

  // ---------- Normalbereich ----------

  /** Mindeststreuung je Messwert, damit sehr gleichmäßige Werte nicht ständig Alarm schlagen. */
  const MIN_SD = { restingHeartRate: 1.5, respiratoryRate: 0.4, oxygen: 0.7, heartRate: 2, hrv: 3, hrMin: 1.5 };
  const BAND = 1.5;   // Breite des „üblichen Bereichs“ in Standardabweichungen
  const ALERT = 2;    // ab hier gilt ein Wert als deutlich abweichend

  /** Persönlicher Normalbereich aus mindestens 7 Werten: Mittel ± 1,5 Standardabweichungen. */
  function normalRange(values, metric) {
    const v = values.filter(x => x != null && isFinite(x));
    if (v.length < 7) return null;
    const mean = avg(v);
    const sd = Math.max(Math.sqrt(avg(v.map(x => (x - mean) ** 2))), MIN_SD[metric] || 0);
    return { mean, sd, lo: mean - BAND * sd, hi: mean + BAND * sd, n: v.length };
  }

  // ---------- Schlaf-Score ----------

  /** Schlaf-Score 0–100 aus Dauer, Effizienz, Tief- und REM-Anteil und Regelmäßigkeit.
      `previous`: die Nächte davor (für die Regelmäßigkeit), älteste zuerst. */
  function sleepScore(night, goalSec, previous = []) {
    const asleep = asleepOf(night);
    if (!asleep) return null;
    const parts = [];
    const add = (key, title, detail, score, weight) => parts.push({ key, title, detail, score: Math.round(clamp(score, 0, 100)), weight });

    add("duration", "Dauer", `${Math.round(asleep / goalSec * 100)} % vom Ziel`, asleep / goalSec * 100, 0.4);

    if (night.start && night.end) {
      const span = (new Date(night.end) - new Date(night.start)) / 1000;
      if (span > 0) {
        const eff = clamp(asleep / span, 0, 1);
        add("efficiency", "Effizienz", `${Math.round(eff * 100)} % der Zeit geschlafen`, lerp(eff, 0.75, 0.95, 0, 100), 0.15);
      }
    }
    if (hasStages(night)) {
      const deep = (night.deep || 0) / asleep, rem = (night.rem || 0) / asleep;
      add("deep", "Tiefschlaf", `${Math.round(deep * 100)} % (gut ab 15 %)`, deep / 0.15 * 100, 0.15);
      add("rem", "REM", `${Math.round(rem * 100)} % (gut ab 20 %)`, rem / 0.20 * 100, 0.15);
    }
    const starts = previous.slice(-7).map(n => n && n.start).filter(Boolean);
    if (night.start && starts.length >= 3) {
      const diff = Math.abs(eveMin(night.start) - avg(starts.map(eveMin)));
      add("regularity", "Regelmäßigkeit", `${Math.round(diff)} min ${eveMin(night.start) < avg(starts.map(eveMin)) ? "früher" : "später"} als üblich`,
        lerp(diff, 15, 90, 100, 0), 0.15);
    }
    const w = parts.reduce((a, p) => a + p.weight, 0);
    const score = Math.round(parts.reduce((a, p) => a + p.score * p.weight, 0) / w);
    return { score, parts, label: score >= 80 ? "Erholsame Nacht" : score >= 60 ? "Ordentliche Nacht" : "Unruhige Nacht" };
  }

  // ---------- Schlafschuld und Bettzeit ----------

  /** Schlafschuld der letzten 7 Nächte in Sekunden. Längerer Schlaf gleicht kürzeren aus, aber nie unter 0. */
  function sleepDebt(nights, goalSec) {
    const list = nights.slice(-7).filter(n => asleepOf(n) > 0);
    if (list.length < 3) return null;
    return Math.max(0, list.reduce((a, n) => a + goalSec - asleepOf(n), 0));
  }

  /** Bettzeit-Tipp: übliche Aufwachzeit − Schlafziel − 15 min Einschlafen − Ausgleich (max. 30 min). */
  function bedtime(nights, goalSec, debtSec) {
    const ends = nights.slice(-7).map(n => n && n.end).filter(Boolean);
    if (ends.length < 3) return null;
    const wake = avg(ends.map(dayMin));
    const catchUp = Math.min(30, Math.round((debtSec || 0) / 60 / 4 / 5) * 5);
    const bed = wake - goalSec / 60 - 15 - catchUp;
    return { minutes: ((bed % 1440) + 1440) % 1440, clock: clock(bed), wake: clock(wake), catchUp };
  }

  // ---------- Körper-Check ----------

  /** Ruhepuls, Atemfrequenz und Blutsauerstoff gegen den eigenen Bereich.
      values: { metric: Wert heute }, history: { metric: [Werte der 30 Tage davor] }. */
  const CHECK = [
    { m: "restingHeartRate", bad: +1, title: "Ruhepuls" },
    { m: "respiratoryRate", bad: +1, title: "Atemfrequenz" },
    { m: "oxygen", bad: -1, title: "Blutsauerstoff" },
  ];
  function bodyCheck(values, history) {
    const items = [];
    for (const { m, bad, title } of CHECK) {
      const v = values[m], r = normalRange(history[m] || [], m);
      if (v == null || !r) continue;
      const z = (v - r.mean) / r.sd, off = z * bad;
      items.push({ metric: m, title, value: v, range: r, z, state: off >= ALERT ? "alert" : off >= BAND ? "watch" : "ok" });
    }
    if (!items.length) return null;
    const alerts = items.filter(i => i.state === "alert").length, watch = items.filter(i => i.state !== "ok").length;
    const level = alerts >= 2 || (alerts >= 1 && watch >= 2) ? "alert" : watch ? "watch" : "ok";
    return {
      items, level,
      title: { ok: "Alles im üblichen Bereich", watch: "Ein Wert ist ungewöhnlich", alert: "Dein Körper arbeitet mehr als sonst" }[level],
      advice: {
        ok: "Ruhepuls, Atmung und Sauerstoff liegen in deinem normalen Bereich.",
        watch: "Noch kein Grund zur Sorge. Behalte es im Blick, falls es morgen noch so ist.",
        alert: "Mehrere Werte liegen deutlich außerhalb deines Bereichs, oft ein Zeichen für einen beginnenden Infekt, Alkohol oder Stress. Gönn dir heute Ruhe und viel Schlaf.",
      }[level],
    };
  }

  // ---------- Erholung ----------

  /** Erholung 0–100. Funktioniert auch ohne HRV (RingConn überträgt sie nicht an Health).
      input: { sleep: sleepScore-Ergebnis, rhr, rhrBase, hrv, hrvBase, hrMin, hrMinBase, hrMinFrac, resp, respRange } */
  function recovery(input) {
    const parts = []; let sum = 0, w = 0;
    const add = (title, detail, score, weight) => { score = clamp(score, 0, 100); parts.push({ title, detail, score }); sum += score * weight; w += weight; };
    const sign = d => d >= 0 ? "+" : "−";

    if (input.sleep) add("Schlaf", `Schlaf-Score ${input.sleep.score}`, input.sleep.score, 0.35);
    if (input.rhr != null && input.rhrBase) {
      const d = input.rhr - input.rhrBase;
      add("Ruhepuls", `${Math.round(input.rhr)} bpm, ${sign(d)}${Math.abs(Math.round(d))} zum Schnitt`, 50 - d * 6.25, 0.25);
    }
    if (input.hrv != null && input.hrvBase) {
      const r = input.hrv / input.hrvBase, pct = Math.round((r - 1) * 100);
      add("HRV", `${Math.round(input.hrv)} ms, ${sign(pct)}${Math.abs(pct)} % zum Schnitt`, 50 + (r - 1) * 250, 0.25);
    }
    if (input.hrMin != null) {
      // Früher und tiefer Tiefpunkt = der Körper ist früh zur Ruhe gekommen.
      let s = input.hrMinFrac != null ? lerp(input.hrMinFrac, 0.5, 0.9, 100, 30) : 60;
      if (input.hrMinBase) s = (s + clamp(50 - (input.hrMin - input.hrMinBase) * 8, 0, 100)) / 2;
      const when = input.hrMinFrac == null ? "" : input.hrMinFrac <= 0.5 ? ", in der ersten Nachthälfte" : ", spät in der Nacht";
      add("Puls-Tiefpunkt", `${Math.round(input.hrMin)} bpm${when}`, s, 0.15);
    }
    if (input.resp != null && input.respRange) {
      const z = (input.resp - input.respRange.mean) / input.respRange.sd;
      add("Atemfrequenz", `${input.resp.toFixed(1).replace(".", ",")} /min, ${z <= 0.5 ? "wie üblich" : z < 2 ? "etwas erhöht" : "deutlich erhöht"}`,
        lerp(z, 0.5, 2.5, 100, 10), 0.1);
    }
    if (!w || parts.length < 2) return null;
    const score = Math.round(sum / w);
    const level = score >= 75 ? "ok" : score >= 50 ? "warn" : "over";
    return {
      score, parts, level,
      label: { ok: "Gut erholt", warn: "Ausgeglichen", over: "Ruhig angehen" }[level],
      advice: {
        ok: "Dein Körper ist bereit für eine fordernde Einheit.",
        warn: "Normaler Tag. Moderate Belastung passt gut.",
        over: "Heute lieber locker bewegen und früh schlafen gehen.",
      }[level],
    };
  }

  // ---------- Puls-Tiefpunkt in der Nacht ----------

  /** Niedrigster Puls während des Schlafs (Mittel aus 3 aufeinanderfolgenden Messungen gegen Ausreißer)
      und wann er erreicht wurde (0 = Einschlafen, 1 = Aufwachen). hr: [{t: Date, v}] sortiert. */
  function nightLow(hr, startIso, endIso) {
    const a = +new Date(startIso), b = +new Date(endIso);
    const list = hr.filter(p => +p.t >= a && +p.t <= b);
    if (list.length < 5) return null;
    let best = null;
    for (let i = 0; i + 2 < list.length; i++) {
      const v = (list[i].v + list[i + 1].v + list[i + 2].v) / 3;
      if (!best || v < best.v) best = { v, t: +list[i + 1].t };
    }
    return { hrMin: Math.round(best.v * 10) / 10, hrMinFrac: Math.round((best.t - a) / (b - a) * 100) / 100 };
  }

  const api = { normalRange, sleepScore, sleepDebt, bedtime, bodyCheck, recovery, nightLow, asleepOf, eveMin, clock, BAND, ALERT };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.RTInsights = api;
})(typeof window !== "undefined" ? window : globalThis);
