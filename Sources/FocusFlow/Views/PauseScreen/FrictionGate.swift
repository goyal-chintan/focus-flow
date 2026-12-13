import AppKit
import SwiftUI
import SwiftData

/// The contract's pause at the moment of temptation (audit §6.3): a pull came to the front in
/// protected time. One line (the contract number), what happened, a 10-second wait, then
/// "Start 25 on …" (⏎) or "Open anyway · 5 min" (2 a night). Esc closes it; if the pull is still
/// in front it comes back after 45 s.
struct CoachFrictionGate: Identifiable, Equatable, Sendable {
    let id: UUID
    let key: String
    let name: String
    /// "Learning 0 of 50 · 23:14".
    let scoreLine: String
    /// "x.com in protected time (until 00:00). Your plan: open Scaler".
    let detail: String
    /// "Start 25 on SQL Questions".
    let startTitle: String
    let opensLeft: Int
    let pauseSeconds: Int
    let createdAt: Date

    init(id: UUID = UUID(), key: String, name: String, scoreLine: String, detail: String, startTitle: String,
         opensLeft: Int, pauseSeconds: Int = CoachContract.pauseSeconds, createdAt: Date = Date()) {
        self.id = id
        self.key = key
        self.name = name
        self.scoreLine = scoreLine
        self.detail = detail
        self.startTitle = startTitle
        self.opensLeft = opensLeft
        self.pauseSeconds = pauseSeconds
        self.createdAt = createdAt
    }

    var openTitle: String {
        "Open anyway · \(CoachContract.openAnywayMinutes) min (\(opensLeft) left)"
    }
}

enum CoachFrictionGateExit: Equatable, Sendable {
    case start
    case openAnyway
    case escape
}

@MainActor
protocol CoachFrictionGateHosting: AnyObject {
    func showGate(_ gate: CoachFrictionGate)
    func hideGate()
}

struct FrictionGateView: View {
    let gate: CoachFrictionGate
    var onStart: () -> Void = {}
    var onOpen: () -> Void = {}
    var onEscape: () -> Void = {}
    /// Evidence renders: skip the wait.
    var skipWait = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var remaining: Int = CoachContract.pauseSeconds
    @State private var appeared = false

    private var waiting: Bool { remaining > 0 && !skipWait }

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.35)).ignoresSafeArea().accessibilityHidden(true)
            VStack(spacing: 0) {
                Text(gate.scoreLine)
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .padding(.bottom, 18)
                Text(gate.detail)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 40)
                if waiting {
                    countdown
                } else {
                    buttons
                }
                Text(waiting ? "Breathe. The choice comes in a moment." : "esc to close  ·  ⏎ to start")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 26)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 48)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.97)
        }
        .onAppear {
            remaining = skipWait ? 0 : gate.pauseSeconds
            withAnimation(.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.35)) { appeared = true }
        }
        .task(id: gate.id) {
            guard !skipWait else { return }
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { remaining -= 1 }
            }
        }
        .onExitCommand(perform: onEscape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus contract pause: \(gate.scoreLine). \(gate.detail)")
    }

    private var countdown: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 5)
            Circle()
                .trim(from: 0, to: CGFloat(remaining) / CGFloat(max(1, gate.pauseSeconds)))
                .stroke(FFPalette.atRisk, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(remaining)")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 84, height: 84)
        .accessibilityLabel("\(remaining) seconds")
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button(action: onStart) {
                Text(gate.startTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            if gate.opensLeft > 0 {
                Button(action: onOpen) {
                    Text(gate.openTitle)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
            } else {
                Text("No opens left tonight.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#if DEBUG
/// Retired host. No app path presents it; the view remains available for evidence captures.
struct FrictionGateHostView: View {
    @Environment(TimerViewModel.self) private var timerVM

    var body: some View {
        if let gate = timerVM.frictionGate {
            FrictionGateView(
                gate: gate,
                onStart: { timerVM.performFrictionGateExit(.start) },
                onOpen: { timerVM.performFrictionGateExit(.openAnyway) },
                onEscape: { timerVM.performFrictionGateExit(.escape) }
            )
            .id(gate.id)
        }
    }
}

/// Full-screen non-activating panel, like the pause screen (`PauseScreenController`).
@MainActor
final class FrictionGateController: CoachFrictionGateHosting {
    private let timerVM: TimerViewModel
    private let modelContainer: ModelContainer
    private var panel: PauseScreenPanel?
    private var isShown = false

    init(timerVM: TimerViewModel, modelContainer: ModelContainer) {
        self.timerVM = timerVM
        self.modelContainer = modelContainer
    }

    func showGate(_ gate: CoachFrictionGate) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let panel = ensurePanel()
        panel.setFrame(screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900), display: false)
        isShown = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            panel.animator().alphaValue = 1
        }
    }

    func hideGate() {
        guard let panel, isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isShown else { return }
                if self.panel?.isKeyWindow == true { self.panel?.resignKey() }
                self.panel?.orderOut(nil)
            }
        })
    }

    private func ensurePanel() -> PauseScreenPanel {
        if let panel { return panel }
        let panel = PauseScreenPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.title = "Focus Contract Pause"
        panel.onEscape = { [weak self] in self?.timerVM.performFrictionGateExit(.escape) }

        let material = NSVisualEffectView()
        material.material = .fullScreenUI
        material.blendingMode = .behindWindow
        material.state = .active
        let hosting = NSHostingView(rootView: FrictionGateHostView().environment(timerVM).modelContainer(modelContainer))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: material.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: material.bottomAnchor),
        ])
        panel.contentView = material
        self.panel = panel
        return panel
    }
}
#endif
