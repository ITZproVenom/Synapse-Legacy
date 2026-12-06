import AVFoundation
import SwiftUI

/// A finite in-app scene, not a video or startup gate.
struct SynapseOpeningMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("synapse.opening.sound") private var allowSound = true
    @AppStorage("synapse.opening.seen") private var hasSeenOpening = false
    @State private var progress = 1.0
    @State private var replay = 0
    @State private var showScene = false
    @State private var openingRun: UUID?
    @State private var hasStartedMotion = false
    @State private var handoff: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    private let duration = 2.85

    private var recordingFixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-synapse-onboarding-ui-fixture") &&
            arguments.contains("--synapse-record-opening")
        #else
        return false
        #endif
    }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                RoundedRectangle(cornerRadius: 26)
                    .fill(Color(red: 0.045, green: 0.030, blue: 0.105))
                OpeningArtwork(progress: reduceMotion ? 1 : progress)
                    .environment(\.colorScheme, .dark)
                if let openingRun, !reduceMotion {
                    SynapseOpeningScene { prepared in beginMotion(run: openingRun, prepared: prepared) }
                        .id(openingRun)
                        .opacity(showScene ? 1 : 0)
                    if !hasStartedMotion {
                        OpeningArtwork(progress: 1)
                            .environment(\.colorScheme, .dark)
                    }
                }
            }
            .frame(height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .accessibilityHidden(true)
            .allowsHitTesting(false)

            Menu {
                Button("Replay opening", systemImage: "play") { replay += 1 }
                    .disabled(reduceMotion)
                Toggle(isOn: $allowSound) {
                    Label("Opening sound", systemImage: "speaker.wave.2")
                }
            } label: {
                Label("Opening options", systemImage: "ellipsis.circle")
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("workspace.opening.options")
        }
        .frame(maxWidth: 340)
        .task(id: replay) {
            guard replay > 0 || !hasSeenOpening || recordingFixture else { return }
            if !recordingFixture { hasSeenOpening = true }
            guard !reduceMotion else { return }
            if recordingFixture, replay == 0 {
                // Let the simulator attach to a stable first-run view before motion starts.
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            endOpening()
            let run = UUID()
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { progress = 0; openingRun = run }
            // Preparation is never a startup gate. Fall back to the finished mark.
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if openingRun == run, !hasStartedMotion { endOpening() }
        }
        .onDisappear { endOpening() }
        .onChange(of: allowSound) { _, value in if !value { stopSound() } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { endOpening() } }
        .onChange(of: reduceMotion) { _, value in if value { endOpening() } }
    }

    private func beginMotion(run: UUID, prepared: Bool) -> Bool {
        guard openingRun == run, !hasStartedMotion, !reduceMotion, scenePhase == .active else { return false }
        guard prepared else { endOpening(); return false }
        hasStartedMotion = true
        showScene = true
        if !recordingFixture && allowSound { startSound() }
        withAnimation(.linear(duration: duration)) { progress = 1 }
        handoff = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(1630)) } catch { return }
            guard openingRun == run else { return }
            withAnimation(.easeInOut(duration: 0.42)) { showScene = false }
            do { try await Task.sleep(for: .milliseconds(1230)) } catch { return }
            guard openingRun == run else { return }
            endOpening()
        }
        return true
    }

    private func endOpening() {
        handoff?.cancel()
        handoff = nil
        stopSound()
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            openingRun = nil
            hasStartedMotion = false
            showScene = false
            progress = 1
        }
    }

    private func startSound() {
        guard let url = Bundle.main.url(forResource: "synapse-opening", withExtension: "m4a") else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [])
            let cue = try AVAudioPlayer(contentsOf: url)
            cue.volume = 0.7
            cue.prepareToPlay()
            if cue.play() { player = cue }
        } catch {
            // A disabled or interrupted audio session never blocks the opening.
        }
    }

    private func stopSound() {
        player?.stop()
        player = nil
    }
}

private struct OpeningArtwork: View, Animatable {
    var progress: Double
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 280, size.height / 132)
            guard scale > 0 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: center.x + x * scale, y: center.y + y * scale)
            }
            func dot(_ center: CGPoint, _ radius: CGFloat) -> Path {
                let r = radius * scale
                return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            }
            let dark = colorScheme == .dark
            let violet = dark ? Color(red: 0.72, green: 0.61, blue: 1) : Color(red: 0.37, green: 0.22, blue: 0.79)
            let cyan = dark ? Color(red: 0.36, green: 0.91, blue: 1) : Color(red: 0.05, green: 0.47, blue: 0.63)
            let pink = dark ? Color(red: 1, green: 0.61, blue: 0.85) : Color(red: 0.73, green: 0.19, blue: 0.46)

            // The trails curve inward from three directions, then clear before the mark settles.
            let routes: [(start: CGFloat, y: CGFloat, bend: CGFloat, finish: CGFloat, color: Color)] = [
                (-134, 24, -72, -28, violet), (134, -24, 68, 28, cyan), (96, 45, 24, 0, pink)
            ]
            for (index, route) in routes.enumerated() {
                let reveal = stage(0.02 + Double(index) * 0.08, 0.48 + Double(index) * 0.04)
                let fade = 1 - stage(0.55, 0.77)
                guard reveal > 0, fade > 0 else { continue }
                let ribbon = Path { path in
                    path.move(to: point(route.start, route.y))
                    path.addQuadCurve(to: point(route.bend, route.y * -0.52),
                                      control: point(route.start * 0.84, route.y * -1.45))
                    path.addQuadCurve(to: point(route.finish, 0),
                                      control: point(route.bend * 0.44, route.y * -0.38))
                }
                let leading = (ribbon.trimmedPath(from: 0, to: reveal).currentPoint ?? point(route.finish, 0))
                context.stroke(ribbon.trimmedPath(from: max(0, reveal - 0.52), to: reveal),
                               with: .color(route.color.opacity(fade * 0.73)),
                               style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))
                context.fill(dot(leading, 3.3), with: .color(route.color.opacity(fade)))
            }

            let wave = stage(0.42, 0.77)
            if wave > 0, wave < 1, !reduceTransparency {
                let radius = 16 + wave * 48
                context.stroke(dot(center, radius), with: .color(cyan.opacity((1 - wave) * 0.28)),
                               lineWidth: 1.5 * scale)
                for i in 0..<8 {
                    let angle = Double(i) * .pi / 4 + 0.30
                    let distance = Double(radius) * (i.isMultiple(of: 2) ? 1 : 0.76)
                    let sparkle = point(CGFloat(cos(angle) * distance), CGFloat(sin(angle) * distance))
                    context.fill(dot(sparkle, 1.4), with: .color(violet.opacity((1 - wave) * 0.75)))
                }
            }

            let draw = stage(0.59, 0.84)
            if draw > 0 {
                let mark = Path { path in
                    path.move(to: point(33, -27))
                    path.addCurve(to: point(-24, -9), control1: point(10, -55), control2: point(-43, -33))
                    path.addCurve(to: point(26, 9), control1: point(-11, 8), control2: point(12, -5))
                    path.addCurve(to: point(-33, 27), control1: point(51, 34), control2: point(-7, 52))
                }
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [cyan, violet, pink]), startPoint: point(-38, -35), endPoint: point(34, 38)
                )
                context.stroke(mark.trimmedPath(from: 0, to: draw), with: shading,
                               style: StrokeStyle(lineWidth: 7 * scale, lineCap: .round, lineJoin: .round))
                let lock = stage(0.78, 0.96)
                context.fill(dot(point(49, -31), 3.8), with: .color(cyan.opacity(lock)))
                context.fill(dot(point(-49, 31), 3.8), with: .color(pink.opacity(lock)))
            }
        }
    }

    private func stage(_ start: Double, _ end: Double) -> Double {
        let t = min(max((progress - start) / (end - start), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
