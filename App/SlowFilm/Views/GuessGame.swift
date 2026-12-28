import FilmKit
import SwiftUI

/// Replaces the meter while the game is on, so the reading stays hidden.
struct GameBar: View {
    @Environment(GuessLog.self) private var log
    let showEye: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            Text("READ THE LIGHT")
                .font(Theme.readout)
                .capsLabel()
                .foregroundStyle(Theme.accent)
            if log.streak > 1 {
                Text("\(log.streak) in a row")
                    .font(Theme.readout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.dim)
                    .rolls(value: Double(log.streak))
            }
            Spacer(minLength: Theme.Space.small)
            Button(action: showEye) {
                Image(systemName: "chart.bar.xaxis")
                    .font(Theme.icon)
                    .imageScale(.small)
                    .touchTarget()
            }
            .accessibilityLabel("Your eye")
            Button(action: close) {
                Text("Done")
                    .font(Theme.body.weight(.semibold))
                    .touchTarget()
            }
            .padding(.trailing, Theme.Space.small)
        }
        .lineLimit(1)
        .foregroundStyle(Theme.text)
        .padding(.leading, Theme.Space.large)
        .padding(.trailing, Theme.Space.tight)
        .frame(height: Theme.touch)
    }
}

/// The exposure game: judge how bright the scene is, then see what the meter read.
struct GuessPanel: View {
    @Environment(CameraModel.self) private var camera
    @Environment(GuessLog.self) private var log
    @State private var pick: Int?
    @State private var result: GuessLog.Guess?

    var body: some View {
        VStack(spacing: Theme.Space.small) {
            LightStrip(pick: $pick, truth: result?.truth, isLocked: result != nil, showHints: log.showHints)

            Group {
                if let result {
                    reveal(result)
                } else {
                    prompt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Button(result == nil ? "Lock in" : "Next scene", action: advance)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canAdvance)
        }
        .padding(.horizontal, Theme.Space.large)
        .padding(.vertical, Theme.Space.tight)
        // The panel fills the space of the camera controls it covers, so the viewfinder does not move.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canAdvance: Bool {
        result != nil || (pick != nil && camera.sceneEV != nil)
    }

    private func advance() {
        if result != nil {
            // A new round starts with no choice made, so the last answer cannot anchor the next.
            result = nil
            pick = nil
            return
        }
        guard let pick, let truth = camera.sceneEV else { return }
        let entry = log.add(guess: pick, truth: truth, stockID: camera.stock.id)
        result = entry
        if entry.isClose {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        }
    }

    @ViewBuilder
    private var prompt: some View {
        if let pick {
            VStack(spacing: Theme.Space.tight) {
                Text("EV \(pick)")
                    .font(Theme.display)
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                    // Rolls up as you drag towards brighter, and down towards darker.
                    .rolls(value: Double(pick))
                if log.showHints {
                    Text(LightScale.scene(pick))
                        .font(Theme.body)
                        .foregroundStyle(Theme.text)
                }
                Text("\(camera.stock.name): \(LightScale.settings(value: Double(pick), iso: camera.stock.iso).text)")
                    .font(Theme.readout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .rolls(on: pick)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: Theme.Space.tight) {
                Text("How bright is this scene?")
                    .font(Theme.heading)
                    .foregroundStyle(Theme.text)
                Text("Judge the scene, not the screen. The camera has already evened out the brightness you see here.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
        }
    }

    private func reveal(_ result: GuessLog.Guess) -> some View {
        let stock = Stocks.find(result.stockID) ?? camera.stock
        let verdict = LightScale.verdict(guess: result.guess, truth: result.truth, stock: stock)
        return VStack(spacing: Theme.Space.tight) {
            Text(verdict.headline)
                .font(Theme.title)
                .foregroundStyle(verdict.isClose ? Theme.accent : Theme.text)
            Text(String(format: "You said EV %d · meter EV %.1f · %@", result.guess, result.truth,
                        LightScale.settings(value: result.truth, iso: stock.iso).text))
                .font(Theme.readout)
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verdict.detail)
                .font(Theme.caption)
                .foregroundStyle(Theme.text)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

/// The exposure value scale. Drag or tap along it to choose.
private struct LightStrip: View {
    @Binding var pick: Int?
    /// The meter's value, shown once the guess is locked.
    let truth: Double?
    let isLocked: Bool
    let showHints: Bool

    private let values = LightScale.values
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(spacing: Theme.Space.tight) {
            HStack(spacing: 0) {
                ForEach(values, id: \.self) { value in
                    Text("\(value)")
                        .font(Theme.readout)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(value == pick ? Theme.onAccent : Theme.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background {
                            if value == pick {
                                Capsule().fill(Theme.accent).padding(.horizontal, 1)
                            }
                        }
                        .overlay {
                            if value == truthCell {
                                Capsule().strokeBorder(Theme.text, lineWidth: 1.5).padding(.horizontal, 1)
                            }
                        }
                }
            }
            .background(Theme.panel, in: Capsule())

            HStack {
                Text("darker")
                Spacer()
                if isLocked {
                    Text("filled: your guess · ring: the meter")
                } else {
                    Text("each step doubles the light")
                }
                Spacer()
                Text("brighter")
            }
            .font(Theme.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(Theme.dim)
            .accessibilityHidden(true)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // The scale and the words under it take the drag together, so the target is taller than 44 points.
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { drag in
                let cell = width / CGFloat(values.count)
                guard !isLocked, cell > 0 else { return }
                let index = min(max(Int(drag.location.x / cell), 0), values.count - 1)
                if pick != values[index] {
                    pick = values[index]
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
        )
        .accessibilityElement()
        .accessibilityLabel("Brightness guess")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            guard !isLocked else { return }
            let current = pick ?? 9
            switch direction {
            case .increment: pick = min(current + 1, values.last ?? 16)
            case .decrement: pick = max(current - 1, values.first ?? 1)
            @unknown default: break
            }
        }
    }

    private var truthCell: Int? {
        guard isLocked, let truth else { return nil }
        return min(max(Int(truth.rounded()), values.first ?? 1), values.last ?? 16)
    }

    private var spoken: String {
        guard let pick else { return "Not chosen" }
        var text = "EV \(pick)"
        if showHints { text += ", \(LightScale.scene(pick))" }
        if isLocked, let truth { text += String(format: ". The meter read EV %.1f", truth) }
        return text
    }
}

/// How the photographer's eye is doing: accuracy, habits and recent guesses.
struct EyeScreen: View {
    @Environment(GuessLog.self) private var log
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.wide) {
                    if log.guesses.isEmpty {
                        ContentUnavailableView("No guesses yet", systemImage: "sun.max",
                                               description: Text("Play a round and your results appear here."))
                            .padding(.vertical, Theme.Space.section)
                    } else {
                        summary
                        section(chartTitle) {
                            chart
                                .frame(height: 150)
                                .padding(Theme.Space.medium)
                        } footer: {
                            "Each bar is 1 guess, oldest on the left. Bars inside the band are within 1 stop of the meter."
                        }
                        section("Habits") { habits }
                    }

                    section("While guessing") {
                        Toggle("Show scene hints", isOn: Binding(get: { log.showHints }, set: { log.setShowHints($0) }))
                            .tint(Theme.accent)
                            .padding(.horizontal, Theme.Space.medium)
                            .frame(minHeight: Theme.touch + Theme.Space.small)
                    } footer: {
                        "Hints name a typical scene for each value. Turn them off once you know the scale."
                    }

                    if !log.guesses.isEmpty {
                        section("Recent") { recent }

                        Button("Clear all guesses", role: .destructive) { confirmClear = true }
                            .frame(maxWidth: .infinity, minHeight: Theme.touch)
                    }
                }
                .font(Theme.body)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.Space.large)
                .padding(.vertical, Theme.Space.large)
            }
            .background(Theme.ink)
            .brandTitle("Your eye")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear all guesses?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear all guesses", role: .destructive) { log.clear() }
            } message: {
                Text("Your results and habits start again from nothing.")
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(Theme.sheetTextSizes)
    }

    /// A heading, a panel and an optional line of explanation under it.
    private func section(_ title: String, @ViewBuilder content: () -> some View, footer: () -> String? = { nil }) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionLabel(title)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: Theme.shape(Theme.Radius.surface))
            if let footer = footer() {
                Text(footer)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: The headline number

    /// The one number that matters: how far the eye is from the meter.
    private var summary: some View {
        let count = log.recent.count
        let average = log.averageMiss ?? 0
        let close = log.recent.filter(\.isClose).count
        return VStack(alignment: .leading, spacing: Theme.Space.medium) {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                SectionLabel(count == 1 ? "Miss, last guess" : "Average miss, last \(count) guesses")
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                    Text(String(format: "%.1f", average))
                        .font(Theme.figure)
                        .monospacedDigit()
                        .foregroundStyle(average <= 1 ? Theme.accent : Theme.text)
                    Text(abs(average - 1) < 0.05 ? "stop" : "stops")
                        .font(Theme.label)
                        .foregroundStyle(Theme.dim)
                }
                .accessibilityElement()
                .accessibilityLabel(LightScale.stops(average))
                Text(Self.judgement(average))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.Space.medium)

            Theme.hairline.frame(height: 1)

            ReadoutRow(facts: [
                Readout(label: "Rounds", value: "\(log.guesses.count)"),
                Readout(label: "Within 1 stop", value: "\(close) of \(count)"),
                Readout(label: "Best run", value: "\(log.bestStreak)"),
            ])
            .padding(.horizontal, Theme.Space.tight)
        }
        .padding(.vertical, Theme.Space.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: Theme.shape(Theme.Radius.surface))
    }

    /// What an average miss means for a roll of film. The limits match the verdict after each round.
    static func judgement(_ average: Double) -> String {
        if average <= 0.5 { return "Close enough for slide film, which forgives half a stop." }
        if average <= 1 { return "Close enough for negative film. Slide film needs half a stop." }
        return "Not close enough yet. Negative film forgives a frame that is 1 stop underexposed."
    }

    // MARK: Habits

    @ViewBuilder
    private var habits: some View {
        let lines = [log.tendency(dim: false), log.tendency(dim: true)].compactMap { $0 }
        VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty {
                Text("Play at least 4 rounds in bright light and 4 in dim light. Your habits in each appear here.")
                    .foregroundStyle(Theme.dim)
                    .padding(Theme.Space.medium)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                if index > 0 { Theme.hairline.frame(height: 1).padding(.leading, Theme.Space.medium) }
                Text(line)
                    .padding(Theme.Space.medium)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Recent guesses

    private var recent: some View {
        VStack(spacing: 0) {
            ForEach(Array(log.recent.enumerated()), id: \.element.id) { index, guess in
                if index > 0 { Theme.hairline.frame(height: 1).padding(.leading, Theme.Space.medium) }
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                    VStack(alignment: .leading, spacing: Theme.Space.hair) {
                        Text(String(format: "Said EV %d, meter EV %.1f", guess.guess, guess.truth))
                            .font(Theme.readout)
                        Text(guess.date.formatted(date: .abbreviated, time: .shortened))
                            .font(Theme.caption)
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: Theme.Space.small)
                    Text(Format.bias(guess.miss))
                        .font(Theme.readout)
                        .foregroundStyle(guess.isClose ? Theme.accent : Theme.text)
                }
                .monospacedDigit()
                .padding(Theme.Space.medium)
                .accessibilityElement()
                .accessibilityLabel(Self.spoken(guess))
            }
        }
    }

    private static func spoken(_ guess: GuessLog.Guess) -> String {
        let said = String(format: "Said EV %d, the meter read EV %.1f", guess.guess, guess.truth)
        let size = LightScale.stops(abs(guess.miss))
        let lean = abs(guess.miss) < 0.05 ? "exact" : "\(size) too \(guess.miss > 0 ? "bright" : "dark")"
        return "\(said), \(lean). \(guess.date.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Chart

    private var chartTitle: String {
        log.recent.count == 1 ? "Your last guess" : "Last \(log.recent.count) guesses"
    }

    /// Each guess as a bar: above the line is too bright, below is too dark.
    private var chart: some View {
        // Oldest on the left, so progress reads left to right.
        let guesses = Array(log.recent.reversed())
        let range = 5.0
        return HStack(spacing: Theme.Space.small) {
            GeometryReader { proxy in
                let middle = proxy.size.height / 2
                let stop = middle / range
                ZStack(alignment: .topLeading) {
                    // The band within 1 stop of the meter.
                    Rectangle()
                        .fill(Theme.accent.opacity(0.14))
                        .frame(height: stop * 2)
                        .offset(y: middle - stop)
                    HStack(alignment: .top, spacing: 0) {
                        // At least 8 slots, so a few guesses do not become wide slabs.
                        ForEach(0..<max(guesses.count, 8), id: \.self) { index in
                            if index < guesses.count {
                                let miss = min(max(guesses[index].miss, -range), range)
                                Theme.shape(Theme.Radius.small)
                                    .fill(guesses[index].isClose ? Theme.accent : Theme.text.opacity(0.8))
                                    .frame(height: max(abs(miss) * stop, 2))
                                    .padding(.horizontal, 3)
                                    .offset(y: miss > 0 ? middle - abs(miss) * stop : middle)
                                    .frame(maxWidth: .infinity, alignment: .top)
                            } else {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    Rectangle()
                        .fill(Theme.text.opacity(0.55))
                        .frame(height: 1)
                        .offset(y: middle)
                }
            }
            // The scale says which way is which, so the chart needs no key.
            VStack(alignment: .trailing) {
                Text("too bright")
                Spacer()
                Text("meter")
                Spacer()
                Text("too dark")
            }
            .font(Theme.fine)
            .foregroundStyle(Theme.dim)
        }
        .accessibilityElement()
        .accessibilityLabel(guesses.count == 1 ? "Chart of your last guess" : "Chart of your last \(guesses.count) guesses")
        .accessibilityValue(guesses.map { String(format: "%+.1f", $0.miss) }.joined(separator: ", ") + " stops from the meter, oldest first")
    }
}
