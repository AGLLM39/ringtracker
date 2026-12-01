import SwiftUI
import HealthKit

struct MetricValue: Equatable {
    let value: Double
    let date: Date
}

struct DayPoint: Identifiable, Equatable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Einzelmessung im Tagesverlauf (z. B. Puls).
struct SamplePoint: Identifiable, Equatable {
    let date: Date
    let value: Double
    var id: Date { date }
}

// MARK: - Schlaf

enum SleepStage: String, CaseIterable, Identifiable {
    case deep, core, rem, unspecified, awake

    var id: String { rawValue }

    /// Reihenfolge für Balken: vom tiefsten zum leichtesten Schlaf.
    static let asleepStages: [SleepStage] = [.deep, .core, .rem, .unspecified]

    init?(value: Int) {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .asleepDeep: self = .deep
        case .asleepCore: self = .core
        case .asleepREM: self = .rem
        case .asleepUnspecified: self = .unspecified
        case .awake: self = .awake
        default: return nil // „Im Bett“ zählt nicht als Schlaf
        }
    }

    var title: String {
        switch self {
        case .deep: "Tiefschlaf"
        case .core: "Leichtschlaf"
        case .rem: "REM"
        case .unspecified: "Schlaf"
        case .awake: "Wach"
        }
    }

    var color: Color {
        switch self {
        case .deep: Theme.deepViolet
        case .core: Theme.violet
        case .rem: Theme.blue
        case .unspecified: Theme.accent2
        case .awake: Theme.amber
        }
    }
}

struct SleepNight: Identifiable, Equatable {
    /// Tag, an dem aufgewacht wurde.
    let date: Date
    var durations: [SleepStage: TimeInterval] = [:]
    var start: Date?
    var end: Date?
    var source: String = ""
    /// Niedrigster Puls im Schlaf (Mittel aus 3 Messungen) und wann er erreicht wurde (0 = Einschlafen, 1 = Aufwachen).
    var hrMin: Double?
    var hrMinFraction: Double?

    var id: Date { date }

    var asleep: TimeInterval {
        SleepStage.asleepStages.reduce(0) { $0 + (durations[$1] ?? 0) }
    }

    var total: TimeInterval {
        durations.values.reduce(0, +)
    }

    func share(of stage: SleepStage) -> Double {
        asleep > 0 ? (durations[stage] ?? 0) / asleep : 0
    }

    /// Hat der Ring Schlafphasen geliefert oder nur „geschlafen“?
    var hasStages: Bool {
        (durations[.deep] ?? 0) + (durations[.rem] ?? 0) + (durations[.core] ?? 0) > 0
    }
}

extension TimeInterval {
    var hoursMinutes: String {
        let minutes = Int((self / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    var hoursDecimal: Double { self / 3600 }
}

// MARK: - Rechenhilfen

enum Calc {
    static func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 100) -> Double { min(max(x, lo), hi) }
    /// Lineare Abbildung von x0…x1 auf y0…y1, außerhalb begrenzt.
    static func lerp(_ x: Double, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double) -> Double {
        y0 + (y1 - y0) * clamp((x - x0) / (x1 - x0), 0, 1)
    }
    static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
    /// Minuten seit 18 Uhr, damit 23:30 und 0:30 nah beieinander liegen.
    static func eveningMinutes(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let m = Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) - 18 * 60
        return m < 0 ? m + 1440 : m
    }
    static func dayMinutes(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }
    static func clock(_ minutes: Double) -> String {
        let t = ((Int(minutes.rounded()) % 1440) + 1440) % 1440
        return String(format: "%d:%02d", t / 60, t % 60)
    }
    static func scoreColor(_ score: Double) -> Color {
        switch score {
        case 75...: Theme.ok
        case 50..<75: Theme.warn
        default: Theme.over
        }
    }
}

/// Ein Baustein eines Scores mit Balken.
struct ScorePart: Identifiable, Equatable {
    let title: String
    let detail: String
    let score: Double
    var id: String { title }
}

// MARK: - Normalbereich

/// Persönlicher Normalbereich (in Anzeige-Einheiten, Sauerstoff also in %):
/// Mittel der letzten 30 Tage ± 1,5 Standardabweichungen.
struct NormalRange: Equatable {
    let mean: Double
    let sd: Double

    static let band = 1.5
    static let alert = 2.0

    var lo: Double { mean - Self.band * sd }
    var hi: Double { mean + Self.band * sd }

    /// Mindeststreuung, damit sehr gleichmäßige Werte nicht ständig Alarm schlagen.
    static func minSD(_ metric: Metric) -> Double {
        switch metric {
        case .restingHeartRate: 1.5
        case .respiratoryRate: 0.4
        case .oxygen: 0.7
        case .heartRate: 2
        case .hrv: 3
        default: 0
        }
    }

    static func compute(_ values: [Double], metric: Metric) -> NormalRange? {
        guard values.count >= 7, let mean = Calc.average(values) else { return nil }
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)
        return NormalRange(mean: mean, sd: max(variance.squareRoot(), minSD(metric)))
    }
}

// MARK: - Schlaf-Score

struct SleepScore: Equatable {
    let score: Int
    let parts: [ScorePart]

    var label: String {
        switch score {
        case 80...: "Erholsame Nacht"
        case 60..<80: "Ordentliche Nacht"
        default: "Unruhige Nacht"
        }
    }

    /// Dauer, Effizienz, Tief- und REM-Anteil und Regelmäßigkeit (gegen die 7 Nächte davor).
    static func compute(night: SleepNight, goal: TimeInterval, previous: [SleepNight]) -> SleepScore? {
        let asleep = night.asleep
        guard asleep > 0, goal > 0 else { return nil }
        var parts: [(ScorePart, Double)] = []
        func add(_ title: String, _ detail: String, _ score: Double, _ weight: Double) {
            parts.append((ScorePart(title: title, detail: detail, score: Calc.clamp(score).rounded()), weight))
        }
        func pct(_ x: Double) -> Int { Int((x * 100).rounded()) }

        add("Dauer", "\(pct(asleep / goal)) % vom Ziel", asleep / goal * 100, 0.4)
        if let start = night.start, let end = night.end {
            let span = end.timeIntervalSince(start)
            if span > 0 {
                let eff = min(asleep / span, 1)
                add("Effizienz", "\(pct(eff)) % der Zeit geschlafen", Calc.lerp(eff, 0.75, 0.95, 0, 100), 0.15)
            }
        }
        if night.hasStages {
            let deep = night.share(of: .deep), rem = night.share(of: .rem)
            add("Tiefschlaf", "\(pct(deep)) % (gut ab 15 %)", deep / 0.15 * 100, 0.15)
            add("REM", "\(pct(rem)) % (gut ab 20 %)", rem / 0.20 * 100, 0.15)
        }
        let starts = previous.suffix(7).compactMap(\.start)
        if let start = night.start, starts.count >= 3, let mean = Calc.average(starts.map(Calc.eveningMinutes)) {
            let me = Calc.eveningMinutes(start), diff = abs(me - mean)
            add("Regelmäßigkeit", "\(Int(diff.rounded())) min \(me < mean ? "früher" : "später") als üblich",
                Calc.lerp(diff, 15, 90, 100, 0), 0.15)
        }
        let weights = parts.reduce(0) { $0 + $1.1 }
        let score = parts.reduce(0) { $0 + $1.0.score * $1.1 } / weights
        return SleepScore(score: Int(score.rounded()), parts: parts.map(\.0))
    }
}

// MARK: - Schlafschuld und Bettzeit

struct SleepPlan: Equatable {
    /// Schlafschuld der letzten 7 Nächte. Längerer Schlaf gleicht kürzeren aus, nie unter 0.
    let debt: TimeInterval
    let bedtime: String
    let wake: String
    let catchUpMinutes: Int

    /// Bettzeit = übliche Aufwachzeit − Schlafziel − 15 min Einschlafen − Ausgleich (max. 30 min).
    static func compute(nights: [SleepNight], goal: TimeInterval) -> SleepPlan? {
        let list = nights.suffix(7).filter { $0.asleep > 0 }
        let ends = list.compactMap(\.end)
        guard list.count >= 3, ends.count >= 3, let wake = Calc.average(ends.map(Calc.dayMinutes)) else { return nil }
        let debt = max(0, list.reduce(0) { $0 + goal - $1.asleep })
        let catchUp = min(30, Int((debt / 60 / 4 / 5).rounded()) * 5)
        let bed = wake - goal / 60 - 15 - Double(catchUp)
        return SleepPlan(debt: debt, bedtime: Calc.clock(bed), wake: Calc.clock(wake), catchUpMinutes: catchUp)
    }
}

// MARK: - Körper-Check

/// Ruhepuls, Atemfrequenz und Blutsauerstoff gegen den eigenen Normalbereich.
struct BodyCheck: Equatable {
    enum State: Equatable { case ok, watch, alert }

    struct Item: Identifiable, Equatable {
        let metric: Metric
        let value: Double
        let range: NormalRange
        let z: Double
        let state: State
        var id: Metric { metric }
    }

    let items: [Item]
    let level: State
    let isToday: Bool

    static let checked: [(Metric, Double)] = [(.restingHeartRate, 1), (.respiratoryRate, 1), (.oxygen, -1)]

    /// values und ranges in Anzeige-Einheiten.
    static func compute(values: [Metric: Double], ranges: [Metric: NormalRange], isToday: Bool) -> BodyCheck? {
        var items: [Item] = []
        for (metric, badDirection) in checked {
            guard let v = values[metric], let r = ranges[metric] else { continue }
            let z = (v - r.mean) / r.sd, off = z * badDirection
            let state: State = off >= NormalRange.alert ? .alert : off >= NormalRange.band ? .watch : .ok
            items.append(Item(metric: metric, value: v, range: r, z: z, state: state))
        }
        guard !items.isEmpty else { return nil }
        let alerts = items.filter { $0.state == .alert }.count
        let watch = items.filter { $0.state != .ok }.count
        let level: State = alerts >= 2 || (alerts >= 1 && watch >= 2) ? .alert : watch > 0 ? .watch : .ok
        return BodyCheck(items: items, level: level, isToday: isToday)
    }

    var title: String {
        switch level {
        case .ok: "Alles im üblichen Bereich"
        case .watch: "Ein Wert ist ungewöhnlich"
        case .alert: "Dein Körper arbeitet mehr als sonst"
        }
    }

    var advice: String {
        switch level {
        case .ok: "Ruhepuls, Atmung und Sauerstoff liegen in deinem normalen Bereich."
        case .watch: "Noch kein Grund zur Sorge. Behalte es im Blick, falls es morgen noch so ist."
        case .alert: "Mehrere Werte liegen deutlich außerhalb deines Bereichs, oft ein Zeichen für einen beginnenden Infekt, Alkohol oder Stress. Gönn dir heute Ruhe und viel Schlaf."
        }
    }

    var pill: String {
        switch level {
        case .ok: "unauffällig"
        case .watch: "beobachten"
        case .alert: "auffällig"
        }
    }

    static func color(_ state: State) -> Color {
        switch state {
        case .ok: Theme.ok
        case .watch: Theme.warn
        case .alert: Theme.over
        }
    }
}

// MARK: - Erholung

struct Recovery: Equatable {
    let score: Int
    let parts: [ScorePart]

    var label: String {
        switch score {
        case 75...: "Gut erholt"
        case 50..<75: "Ausgeglichen"
        default: "Ruhig angehen"
        }
    }

    var advice: String {
        switch score {
        case 75...: "Dein Körper ist bereit für eine fordernde Einheit."
        case 50..<75: "Normaler Tag. Moderate Belastung passt gut."
        default: "Heute lieber locker bewegen und früh schlafen gehen."
        }
    }

    var color: Color { Calc.scoreColor(Double(score)) }

    /// Erholung aus Schlaf-Score, Ruhepuls, Puls-Tiefpunkt in der Nacht, Atemfrequenz und (falls vorhanden) HRV,
    /// jeweils gegen deine eigenen Werte. RingConn überträgt keine HRV an Apple Health, daher geht es auch ohne.
    static func compute(sleep: SleepScore?,
                        restingHR: Double?, restingBaseline: Double?,
                        hrv: Double?, hrvBaseline: Double?,
                        hrMin: Double?, hrMinBaseline: Double?, hrMinFraction: Double?,
                        respiratoryRate: Double?, respiratoryRange: NormalRange?) -> Recovery? {
        var parts: [ScorePart] = []
        var weighted = 0.0, weights = 0.0
        func add(_ title: String, _ detail: String, _ score: Double, _ weight: Double) {
            let s = Calc.clamp(score)
            parts.append(ScorePart(title: title, detail: detail, score: s))
            weighted += s * weight; weights += weight
        }
        func signed(_ x: Int) -> String { x >= 0 ? "+\(x)" : "−\(abs(x))" }

        if let sleep {
            add("Schlaf", "Schlaf-Score \(sleep.score)", Double(sleep.score), 0.35)
        }
        if let rhr = restingHR, let base = restingBaseline, base > 0 {
            let d = rhr - base
            add("Ruhepuls", "\(Int(rhr.rounded())) bpm, \(signed(Int(d.rounded()))) zum Schnitt", 50 - d * 6.25, 0.25)
        }
        if let hrv, let base = hrvBaseline, base > 0 {
            let ratio = hrv / base
            add("HRV", "\(Int(hrv.rounded())) ms, \(signed(Int(((ratio - 1) * 100).rounded()))) % zum Schnitt", 50 + (ratio - 1) * 250, 0.25)
        }
        if let hrMin {
            // Früher und tiefer Tiefpunkt = der Körper ist früh zur Ruhe gekommen.
            var s = hrMinFraction.map { Calc.lerp($0, 0.5, 0.9, 100, 30) } ?? 60
            if let base = hrMinBaseline { s = (s + Calc.clamp(50 - (hrMin - base) * 8)) / 2 }
            let when = hrMinFraction.map { $0 <= 0.5 ? ", in der ersten Nachthälfte" : ", spät in der Nacht" } ?? ""
            add("Puls-Tiefpunkt", "\(Int(hrMin.rounded())) bpm\(when)", s, 0.15)
        }
        if let rr = respiratoryRate, let range = respiratoryRange {
            let z = (rr - range.mean) / range.sd
            let text = z <= 0.5 ? "wie üblich" : z < 2 ? "etwas erhöht" : "deutlich erhöht"
            add("Atemfrequenz", "\(rr.formatted(.number.precision(.fractionLength(1)))) /min, \(text)", Calc.lerp(z, 0.5, 2.5, 100, 10), 0.1)
        }
        guard weights > 0, parts.count >= 2 else { return nil }
        return Recovery(score: Int((weighted / weights).rounded()), parts: parts)
    }

    /// Niedrigster Puls im Schlaf: Mittel aus 3 aufeinanderfolgenden Messungen gegen Ausreißer.
    static func nightLow(_ samples: [SamplePoint], start: Date, end: Date) -> (min: Double, fraction: Double)? {
        let list = samples.filter { $0.date >= start && $0.date <= end }
        guard list.count >= 5, end > start else { return nil }
        var best: (v: Double, t: Date)?
        for i in 0..<(list.count - 2) {
            let v = (list[i].value + list[i + 1].value + list[i + 2].value) / 3
            if best == nil || v < best!.v { best = (v, list[i + 1].date) }
        }
        guard let best else { return nil }
        return (best.v, best.t.timeIntervalSince(start) / end.timeIntervalSince(start))
    }
}
