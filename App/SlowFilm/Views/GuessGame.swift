import FilmKit
import SwiftUI

/// Replaces the meter while the game is on, so the reading stays hidden.
struct GameBar: View {
    @Environment(GuessLog.self) private var log
    let showEye: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("READ THE LIGHT")
                .font(Theme.readout())
                .foregroundStyle(Theme.accent)
            if log.streak > 1 {
                Text("\(log.streak) in a row")
                    .font(Theme.readout(12))
                    .foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 8)
            Button(action: showEye) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Your eye")
            Button("Done", action: close)
                .font(.system(size: 15, weight: .semibold))
                .frame(height: 36)
                .padding(.trailing, 10)
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 44)
    }
}

/// The exposure game: judge how bright the scene is, then see what the meter read.
struct GuessPanel: View {
    @Environment(CameraModel.self) private var camera
    @Environment(GuessLog.self) private var log
    @State private var pick: Int?
    @State private var result: GuessLog.Guess?

    var body: some View {
        VStack(spacing: 10) {
            LightStrip(pick: $pick, truth: result?.truth, isLocked: result != nil, showHints: log.showHints)

            Group {
                if let result {
                    reveal(result)
                } else {
                    prompt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Button(action: advance) {
                Text(result == nil ? "Lock in" : "Next scene")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Theme.accent.opacity(canAdvance ? 1 : 0.35),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(!canAdvance)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        // A fixed height, close to the camera controls it replaces, so the viewfinder barely moves.
        .frame(height: 232)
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
            VStack(spacing: 5) {
                Text("EV \(pick)")
                    .font(Theme.mono(20, .bold))
                    .foregroundStyle(.white)
                if log.showHints {
                    Text(LightScale.scene(pick))
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                }
                Text("\(camera.stock.name): \(LightScale.settings(value: Double(pick), iso: camera.stock.iso).text)")
                    .font(Theme.readout(12))
                    .foregroundStyle(Theme.dim)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: 5) {
                Text("How bright is this scene?")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Judge the scene, not the screen. The camera has already evened out the brightness you see here.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
        }
    }

    private func reveal(_ result: GuessLog.Guess) -> some View {
        let stock = Stocks.find(result.stockID) ?? camera.stock
        let verdict = LightScale.verdict(guess: result.guess, truth: result.truth, stock: stock)
        return VStack(spacing: 5) {
            Text(verdict.headline)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(verdict.isClose ? Theme.accent : Color.white)
            Text(String(format: "You said EV %d · meter EV %.1f · %@", result.guess, result.truth,
                        LightScale.settings(value: result.truth, iso: stock.iso).text))
                .font(Theme.readout(12))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verdict.detail)
                .font(.system(size: 13))
                .foregroundStyle(.white)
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

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { proxy in
                let cell = proxy.size.width / CGFloat(values.count)
                HStack(spacing: 0) {
                    ForEach(values, id: \.self) { value in
                        Text("\(value)")
                            .font(Theme.readout(12))
                            .monospacedDigit()
                            .foregroundStyle(value == pick ? Color.black : Color.white)
                            .frame(width: cell, height: 34)
                            .background {
                                if value == pick {
                                    Capsule().fill(Theme.accent).padding(.horizontal, 1)
                                }
                            }
                            .overlay {
                                if value == truthCell {
                                    Capsule().strokeBorder(Color.white, lineWidth: 1.5).padding(.horizontal, 1)
                                }
                            }
                    }
                }
                .background(Theme.panel, in: Capsule())
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        guard !isLocked, cell > 0 else { return }
                        let index = min(max(Int(drag.location.x / cell), 0), values.count - 1)
                        if pick != values[index] {
                            pick = values[index]
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                )
            }
            .frame(height: 34)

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
            .font(.system(size: 10))
            .foregroundStyle(Theme.dim)
            .accessibilityHidden(true)
        }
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
            List {
                if log.guesses.isEmpty {
                    ContentUnavailableView("No guesses yet", systemImage: "sun.max",
                                           description: Text("Play a round and your results appear here."))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        row("Rounds played", "\(log.guesses.count)")
                        if let average = log.averageMiss {
                            row("Average miss, last \(log.recent.count)", LightScale.stops(average))
                        }
                        row("Within 1 stop", "\(log.recent.filter(\.isClose).count) of last \(log.recent.count)")
                        row("Best run within 1 stop", "\(log.bestStreak)")
                    }

                    Section {
                        chart
                            .frame(height: 150)
                            .padding(.vertical, 6)
                    } header: {
                        Text("Last \(log.recent.count) guesses")
                    } footer: {
                        Text("Bars above the line are guesses that were too bright. Bars inside the band are within 1 stop.")
                    }

                    let habits = [log.tendency(dim: false), log.tendency(dim: true)].compactMap { $0 }
                    if !habits.isEmpty {
                        Section("Habits") {
                            ForEach(habits, id: \.self) { Text($0).font(.subheadline) }
                        }
                    }
                }

                Section {
                    Toggle("Show scene hints while guessing",
                           isOn: Binding(get: { log.showHints }, set: { log.setShowHints($0) }))
                } footer: {
                    Text("Hints name a typical scene for each value. Turn them off once you know the scale.")
                }

                if !log.guesses.isEmpty {
                    Section("Recent") {
                        ForEach(log.recent) { guess in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(format: "Said EV %d, was EV %.1f", guess.guess, guess.truth))
                                        .font(Theme.readout(13))
                                    Text(guess.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(Theme.dim)
                                }
                                Spacer()
                                Text(String(format: "%+.1f", guess.miss))
                                    .font(Theme.readout(13))
                                    .foregroundStyle(guess.isClose ? Theme.accent : Color.white)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Section {
                        Button("Clear all guesses", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .navigationTitle("Your eye")
            .navigationBarTitleDisplayMode(.inline)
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
    }

    /// Each guess as a bar: above the line is too bright, below is too dark.
    private var chart: some View {
        // Oldest on the left, so progress reads left to right.
        let guesses = Array(log.recent.reversed())
        let range = 5.0
        return HStack(spacing: 8) {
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
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(guesses[index].isClose ? Theme.accent : Color(white: 0.78))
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
                        .fill(Color.white.opacity(0.55))
                        .frame(height: 1)
                        .offset(y: middle)
                }
            }
            VStack {
                Text("+5")
                Spacer()
                Text("0")
                Spacer()
                Text("−5")
            }
            .font(Theme.readout(10))
            .foregroundStyle(Theme.dim)
        }
        .accessibilityElement()
        .accessibilityLabel("Chart of your last \(guesses.count) guesses")
        .accessibilityValue(guesses.map { String(format: "%+.1f", $0.miss) }.joined(separator: ", ") + " stops from the meter, oldest first")
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).font(Theme.readout(14)).foregroundStyle(Theme.dim)
        }
        .accessibilityElement(children: .combine)
    }
}
