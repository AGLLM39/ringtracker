import SwiftUI

struct TodayView: View {
    @Environment(HealthManager.self) private var health

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    AppHeader(subtitle: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .padding(.bottom, 2)

                    HeroCard()
                        .riseIn(0)

                    if let night = health.lastNight {
                        NavigationLink(value: Route.sleep) {
                            SleepCard(night: night)
                        }
                        .buttonStyle(PressableStyle())
                        .riseIn(1)
                    }

                    if let recovery = health.recovery {
                        RecoveryCard(recovery: recovery)
                            .riseIn(2)
                    }

                    if let check = health.bodyCheck {
                        BodyCheckCard(check: check)
                            .riseIn(3)
                    }

                    if let plan = health.sleepPlan {
                        NavigationLink(value: Route.sleep) {
                            SleepPlanCard(plan: plan, goal: health.sleepGoal, chevron: true)
                        }
                        .buttonStyle(PressableStyle())
                        .riseIn(4)
                    }

                    if !health.isLoading && !health.hasAnyData {
                        EmptyHint()
                    }

                    sectionTitle("Vitalwerte")
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(Metric.vitals.enumerated()), id: \.element) { index, metric in
                            NavigationLink(value: Route.metric(metric)) {
                                MetricTile(metric: metric, value: health.today[metric], average: health.weekAverage[metric])
                            }
                            .buttonStyle(PressableStyle())
                            .riseIn(5 + index)
                        }
                    }

                    if let updated = health.lastUpdated {
                        Text("Aktualisiert \(updated.formatted(date: .omitted, time: .shortened)) Uhr · nach unten ziehen zum Neuladen")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .refreshable { await health.refresh(force: true) }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { $0.destination }
            .overlay {
                if health.isLoading && !health.hasAnyData {
                    ProgressView().tint(Theme.accent)
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

/// Ziele für Navigation, damit alle Tabs dieselben Detailseiten nutzen.
enum Route: Hashable {
    case sleep
    case metric(Metric)

    @MainActor @ViewBuilder
    var destination: some View {
        switch self {
        case .sleep: SleepDetailView()
        case .metric(let metric): MetricDetailView(metric: metric)
        }
    }
}

// MARK: - Startkarte

private struct HeroCard: View {
    @Environment(HealthManager.self) private var health

    var body: some View {
        let night = health.lastNight
        let asleep = night?.asleep ?? 0
        let steps = health.today[.steps]?.value ?? 0
        let energy = health.today[.activeEnergy]?.value ?? 0

        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Schlaf letzte Nacht")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                    Text(asleep > 0 ? asleep.hoursMinutes : "–")
                        .font(.system(size: 32, weight: .heavy))
                        .tracking(-1.1)
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    if let start = night?.start, let end = night?.end {
                        Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened)) Uhr")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                    } else {
                        Text("Ziel \(health.sleepGoal.hoursMinutes)")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                    }
                    if let score = health.sleepScore {
                        Text(score.label)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                    }
                }
                Spacer(minLength: 0)
                let score = health.sleepScore
                ProgressRing(progress: score.map { Double($0.score) / 100 } ?? asleep / health.sleepGoal,
                             color: Theme.violet, lineWidth: 10) {
                    VStack(spacing: 0) {
                        Text("\(score?.score ?? Int((asleep / health.sleepGoal * 100).rounded()))")
                            .font(.system(size: 22, weight: .heavy))
                            .tracking(-0.5)
                            .monospacedDigit()
                        Text(score == nil ? "% Ziel" : "Score")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.muted)
                    }
                    .foregroundStyle(Theme.ink)
                }
                .frame(width: 96, height: 96)
            }

            Divider().overlay(Theme.line).padding(.top, 16).padding(.bottom, 14)

            HStack(alignment: .top, spacing: 6) {
                RingCell(title: "Schritte",
                         value: Metric.steps.format(steps),
                         sub: "von \(health.stepGoal.formatted())",
                         progress: steps / Double(max(health.stepGoal, 1)),
                         color: Metric.steps.color)
                RingCell(title: "Aktive Energie",
                         value: "\(Metric.activeEnergy.format(energy)) kcal",
                         sub: "von \(health.energyGoal.formatted())",
                         progress: energy / Double(max(health.energyGoal, 1)),
                         color: Metric.activeEnergy.color)
                if let recovery = health.recovery {
                    RingCell(title: "Erholung",
                             value: "\(recovery.score) von 100",
                             sub: recovery.label,
                             progress: Double(recovery.score) / 100,
                             color: recovery.color)
                }
            }
        }
        .card(hero: true, padding: 18)
    }
}

// MARK: - Schlafkarte

private struct SleepCard: View {
    let night: SleepNight

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Schlafphasen", icon: "moon.zzz.fill", color: Theme.violet,
                       pill: night.hasStages ? "Tief + REM \(Int(((night.share(of: .deep) + night.share(of: .rem)) * 100).rounded())) %" : nil,
                       chevron: true)
            StageBar(night: night)
            StageLegend(night: night)
        }
        .card()
        .contentShape(Rectangle())
    }
}

// MARK: - Erholung

private struct RecoveryCard: View {
    let recovery: Recovery

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Erholung", icon: "leaf.fill", color: recovery.color,
                       pill: recovery.label)
            Text(recovery.advice)
                .font(.system(size: 15))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            ScoreBars(parts: recovery.parts)
                .padding(.top, 2)
            Text("Verglichen mit deinen eigenen Werten der letzten 30 Tage.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
        }
        .card()
    }
}

// MARK: - Balken für Score-Bausteine

struct ScoreBars: View {
    let parts: [ScorePart]

    var body: some View {
        VStack(spacing: 9) {
            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(part.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Text(part.detail)
                            .font(.system(size: 13))
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.trailing)
                    }
                    GeometryReader { geo in
                        let color = Calc.scoreColor(part.score)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.surface2)
                            Capsule()
                                .fill(LinearGradient(colors: [color.opacity(0.8), color],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(9, geo.size.width * part.score / 100))
                        }
                    }
                    .frame(height: 9)
                }
            }
        }
    }
}

// MARK: - Körper-Check

struct BodyCheckCard: View {
    let check: BodyCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Körper-Check", icon: "checkmark.shield.fill", color: BodyCheck.color(check.level),
                       pill: check.pill)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(check.advice)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 12) {
                ForEach(check.items) { item in
                    RangeRow(item: item)
                }
            }
            .padding(.top, 2)
            Text("\(check.isToday ? "Heute" : "Gestern") verglichen mit deinen 30 Tagen davor. Kein Ersatz für ärztlichen Rat.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
        }
        .card()
        .overlay {
            if check.level == .alert {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.over, lineWidth: 1.5)
            }
        }
    }
}

private struct RangeRow: View {
    let item: BodyCheck.Item

    var body: some View {
        let metric = item.metric, r = item.range
        let lo = r.mean - 3.2 * r.sd, hi = r.mean + 3.2 * r.sd
        let pos = { (v: Double) in min(max((v - lo) / (hi - lo), 0.02), 0.98) }
        let color = BodyCheck.color(item.state)
        let arrow = item.state == .ok ? "" : (item.z > 0 ? " ↑" : " ↓")
        // Werte liegen in Anzeige-Einheiten vor, format() rechnet Sauerstoff sonst nochmal in %.
        let fmt = { (v: Double) in metric.format(v / metric.displayFactor) }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(metric.title).foregroundStyle(Theme.ink)
                Spacer()
                Text("\(fmt(item.value)) \(metric.unitLabel)\(arrow)")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(item.state == .ok ? Theme.ink : color)
            }
            .font(.system(size: 14))
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2).frame(height: 2)
                    Capsule().fill(Theme.accentSoft)
                        .frame(width: w * (pos(r.hi) - pos(r.lo)), height: 6)
                        .offset(x: w * pos(r.lo))
                    Circle().fill(color)
                        .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
                        .frame(width: 14, height: 14)
                        .offset(x: w * pos(item.value) - 7)
                }
                .frame(height: 14)
            }
            .frame(height: 14)
            Text("üblich \(fmt(r.lo)) – \(fmt(r.hi)) \(metric.unitLabel)")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Bettzeit

struct SleepPlanCard: View {
    let plan: SleepPlan
    let goal: TimeInterval
    var chevron = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Heute Abend", icon: "bed.double.fill", color: Theme.blue,
                       pill: plan.debt >= 600 ? "Schlafschuld \(plan.debt.hoursMinutes)" : "keine Schlafschuld",
                       chevron: chevron)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(plan.bedtime)
                    .font(.system(size: 34, weight: .heavy))
                    .tracking(-1)
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                Text("empfohlene Bettzeit")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
            }
            Text("Für \(goal.hoursMinutes) Schlaf bis \(plan.wake) Uhr, deiner üblichen Aufwachzeit\(plan.catchUpMinutes > 0 ? ", plus \(plan.catchUpMinutes) min zum Aufholen" : "").")
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
        .contentShape(Rectangle())
    }
}
