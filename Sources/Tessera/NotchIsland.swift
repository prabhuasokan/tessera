import AppKit
import Combine
import SwiftUI

/// Claude sessions on the MacBook's notch, like a Dynamic Island.
///
/// A borderless black panel sits over the notch and grows out of it. At rest it only widens into the dark menu bar
/// beside the camera, with a small sign on each side (left: what's happening, right: how many). When a session needs
/// you or finishes, it drops down for a few seconds to say which. Hover over it for the full list.
final class NotchIsland: NSObject {
    private let live: LiveStatus
    private let model = NotchModel()
    private var panel: NSPanel?
    private var timer: Timer?
    private var watch: AnyCancellable?
    private var screenWatch: NSObjectProtocol?
    private var hoverSince: Date?
    private var outsideSince: Date?
    private var alertUntil = Date.distantPast
    private var phases: [String: SessionInfo.Phase] = [:]

    init(live: LiveStatus) {
        self.live = live
        super.init()
        watch = live.$board.sink { [weak self] _ in DispatchQueue.main.async { self?.boardChanged() } }
    }

    func setShown(_ on: Bool) {
        if on, panel == nil {
            screenWatch = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.place() }
            place()
            let t = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.track() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !on {
            timer?.invalidate(); timer = nil
            if let w = screenWatch { NotificationCenter.default.removeObserver(w); screenWatch = nil }
            panel?.orderOut(nil); panel = nil
        }
    }

    /// The built-in screen with the notch, if there is one.
    private static var notchScreen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil } }

    private func place() {
        guard let screen = Self.notchScreen, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            panel?.orderOut(nil); return                     // no notch on this Mac (or the lid is closed): the menu bar dots carry on
        }
        let f = screen.frame
        model.notch = CGSize(width: f.width - left.width - right.width, height: screen.safeAreaInsets.top)
        let size = NotchModel.canvas
        let frame = NSRect(x: f.minX + left.width + model.notch.width / 2 - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
        if panel == nil {
            let p = IslandPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.isMovable = false; p.ignoresMouseEvents = true
            let host = FirstClickHostingView(rootView: NotchView(model: model, pick: { [weak self] s in self?.pick(s) }).environmentObject(live))
            host.frame = NSRect(origin: .zero, size: size)
            p.contentView = host
            panel = p
        }
        panel?.setFrame(frame, display: true)
        panel?.orderFrontRegardless()
    }

    private func pick(_ s: SessionInfo) {
        live.jump(to: s)
        model.mode = .resting
        panel?.ignoresMouseEvents = true
    }

    /// Opens on hover, closes when the pointer leaves; an alert folds back up after a few seconds.
    private func track() {
        guard let panel, panel.isVisible else { return }
        let mouse = NSEvent.mouseLocation, now = Date()
        let rect = model.shapeRect(in: panel.frame, board: live.board)
        let inside = rect.insetBy(dx: -4, dy: -4).contains(mouse) && mouse.y <= panel.frame.maxY + 1
        switch model.mode {
        case .open:
            if inside { outsideSince = nil }
            else if let o = outsideSince { if now.timeIntervalSince(o) > 0.35 { model.mode = .resting; panel.ignoresMouseEvents = true } }
            else { outsideSince = now }
        default:
            if inside {
                if hoverSince == nil { hoverSince = now }
                if now.timeIntervalSince(hoverSince!) > 0.18 {
                    model.mode = .open; outsideSince = nil; hoverSince = nil
                    panel.ignoresMouseEvents = false
                    panel.makeKey()                       // ready for the click without waiting for one
                }
            } else {
                hoverSince = nil
                if case .alert = model.mode, now >= alertUntil { model.mode = .resting }
            }
        }
    }

    /// Drops the island down when a session starts needing you or finishes.
    private func boardChanged() {
        let board = live.board
        var news: SessionInfo?
        for s in board {
            let before = phases[s.id]
            if before != s.phase, s.phase == .waiting || (s.phase == .done && !s.quiet && before != nil) { news = s }
            phases[s.id] = s.phase
        }
        phases = phases.filter { id, _ in board.contains { $0.id == id } }
        guard let n = news, panel?.isVisible == true else { return }
        if case .open = model.mode { return }
        model.mode = .alert(n)
        alertUntil = Date().addingTimeInterval(n.phase == .waiting ? 6 : 4)
    }
}

private final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Takes the very first click. Without this, the first click on the list only made the island's window active and a
/// second click was needed to open the session.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchModel: ObservableObject {
    enum Mode: Equatable { case resting, alert(SessionInfo), open }
    @Published var mode: Mode = .resting
    @Published var notch = CGSize(width: 200, height: 32)

    static let canvas = CGSize(width: 900, height: 420)
    static let ear: CGFloat = 34
    static let earFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)

    /// The session the island talks about at rest: one that needs you, else the latest working, else the latest done.
    static func lead(_ b: [SessionInfo]) -> SessionInfo? {
        let rank: (SessionInfo.Phase) -> Int = { $0 == .waiting ? 0 : $0 == .working ? 1 : 2 }
        return b.min { rank($0.phase) != rank($1.phase) ? rank($0.phase) < rank($1.phase) : $0.updated > $1.updated }
    }

    /// At rest the island tells one story, left of the camera: the most important session's sign and name (coral pulse =
    /// needs you, amber bars = working), then how many sessions there are in all. When everything is done it shrinks to
    /// a single green tick. The right side stays clear for the menu bar icons.
    static let nameMax: CGFloat = 120
    static func nameWidth(_ t: String) -> CGFloat { min(nameMax, (t as NSString).size(withAttributes: [.font: earFont]).width.rounded(.up) + 3) }
    static let sign: CGFloat = 16, pad: CGFloat = 11
    static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
    static func countWidth(_ n: Int) -> CGFloat { ("\(n)" as NSString).size(withAttributes: [.font: countFont]).width.rounded(.up) + 12 }

    func leftEar(board: [SessionInfo]) -> CGFloat {
        guard let l = Self.lead(board) else { return 0 }
        if l.phase == .done { return Self.pad * 2 + Self.sign }          // all finished: just the tick
        let count = board.count > 1 ? 6 + Self.countWidth(board.count) : 0
        return (Self.pad * 2 + Self.sign + 6 + Self.nameWidth(l.title) + count).rounded(.up)
    }
    func rightEar(board: [SessionInfo]) -> CGFloat { 0 }
    static let flare: CGFloat = 7          // the little outward curve where the island meets the top edge

    /// The island's size for the current mode.
    func size(board: [SessionInfo]) -> CGSize {
        switch mode {
        case .resting: return CGSize(width: notch.width + leftEar(board: board) + rightEar(board: board), height: notch.height)
        case .alert: return CGSize(width: max(notch.width + 2 * Self.ear, 380), height: notch.height + 54)
        case .open:
            let rows = max(1, min(board.count, 6))
            return CGSize(width: 420, height: notch.height + 14 + CGFloat(rows) * 44 + (board.isEmpty ? 16 : 0))
        }
    }

    /// Where the island is on screen (for hover), in screen coordinates.
    func shapeRect(in window: NSRect, board: [SessionInfo]) -> NSRect {
        let s = size(board: board)
        return NSRect(x: window.midX + shift(board: board) - s.width / 2, y: window.maxY - s.height, width: s.width, height: s.height)
    }

    /// How far the island's centre sits from the camera's (left is negative), so the notch stays put inside it.
    func shift(board: [SessionInfo]) -> CGFloat {
        mode == .resting ? (rightEar(board: board) - leftEar(board: board)) / 2 : 0
    }
}

/// The black island: square top that melts into the screen's edge, rounded bottom.
struct IslandShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat { get { radius } set { radius = newValue } }

    func path(in r: CGRect) -> Path {
        let f = NotchModel.flare, w = r.width, h = r.height, rad = min(radius, (h - f) / 2)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: f, y: f), control: CGPoint(x: f, y: 0))
        p.addLine(to: CGPoint(x: f, y: h - rad))
        p.addQuadCurve(to: CGPoint(x: f + rad, y: h), control: CGPoint(x: f, y: h))
        p.addLine(to: CGPoint(x: w - f - rad, y: h))
        p.addQuadCurve(to: CGPoint(x: w - f, y: h - rad), control: CGPoint(x: w - f, y: h))
        p.addLine(to: CGPoint(x: w - f, y: f))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - f, y: 0))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var live: LiveStatus
    let pick: (SessionInfo) -> Void

    var body: some View {
        let board = live.board
        let size = model.size(board: board)
        let f = NotchModel.flare
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                IslandShape(radius: model.mode == .resting ? 9 : 22)
                    .fill(Color.black)
                VStack(spacing: 0) {
                    ears(board).frame(height: model.notch.height)
                    content(board)
                }
                .padding(.horizontal, f)
                .clipShape(IslandShape(radius: model.mode == .resting ? 9 : 22))
            }
            .frame(width: size.width + 2 * f, height: size.height)
            .offset(x: model.shift(board: board))
            Spacer(minLength: 0)
        }
        .frame(width: NotchModel.canvas.width, height: NotchModel.canvas.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: model.mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: board.count)
    }

    /// The island at rest: the leading session's sign and name, then how many sessions there are.
    @ViewBuilder
    private func ears(_ board: [SessionInfo]) -> some View {
        if let l = NotchModel.lead(board) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    Group {
                        switch l.phase {
                        case .waiting: PulseDot(colour: SessionPalette.waiting)
                        case .working: MiniBars(colour: SessionPalette.working)
                        case .done: Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(Color(nsColor: l.quiet ? NSColor(white: 0.6, alpha: 1) : SessionPalette.done))
                        }
                    }
                    .frame(width: NotchModel.sign)
                    if l.phase != .done {
                    Text(l.title).font(Font(NotchModel.earFont)).foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1).truncationMode(.tail).frame(width: NotchModel.nameWidth(l.title), alignment: .leading)
                    if board.count > 1 {
                        Text("\(board.count)").font(Font(NotchModel.countFont)).foregroundStyle(.white.opacity(0.85))
                            .frame(width: NotchModel.countWidth(board.count), height: 17)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, NotchModel.pad)
                .frame(width: model.leftEar(board: board))
                Spacer(minLength: 0)
            }
            .id(l.id)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func content(_ board: [SessionInfo]) -> some View {
        switch model.mode {
        case .resting:
            EmptyView()
        case .alert(let s):
            let now = board.first { $0.id == s.id } ?? s
            HStack(spacing: 12) {
                DotMatrix(activity: now.activity, phase: now.phase, quiet: now.quiet).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(now.phase == .waiting ? "Needs you" : "Done")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color(nsColor: SessionPalette.colour(now.phase)))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.top, 4)
            .transition(.opacity)
        case .open:
            VStack(alignment: .leading, spacing: 4) {
                if board.isEmpty {
                    Text("No Claude sessions right now").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 8)
                } else {
                    TimelineView(.periodic(from: .now, by: 20)) { clock in
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Self.ordered(board)) { s in SessionRow(session: s, now: clock.date) { pick(s) } }
                            }
                        }
                        .scrollIndicators(.never)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
            .transition(.opacity)
        }
    }

    static func ordered(_ b: [SessionInfo]) -> [SessionInfo] {
        let rank: (SessionInfo.Phase) -> Int = { $0 == .waiting ? 0 : $0 == .working ? 1 : 2 }
        return b.sorted { rank($0.phase) != rank($1.phase) ? rank($0.phase) < rank($1.phase) : $0.since > $1.since }
    }
}

/// A dot with a halo breathing around it: something needs you.
struct PulseDot: View {
    let colour: NSColor
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            let p = 0.5 + 0.5 * sin(tl.date.timeIntervalSinceReferenceDate * 2 * .pi * 0.9)
            ZStack {
                Circle().fill(Color(nsColor: colour).opacity(0.18 + 0.3 * p)).frame(width: 12 + 5 * p, height: 12 + 5 * p)
                Circle().fill(Color(nsColor: colour)).frame(width: 8, height: 8)
            }
        }
    }
}

/// Three little bars bouncing, like the MiniToo's Working animation.
struct MiniBars: View {
    let colour: NSColor
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    let v = 0.5 + 0.5 * sin(t * 2 * .pi * 1.2 - Double(i) * 1.1)
                    Capsule().fill(Color(nsColor: colour)).frame(width: 3, height: 5 + 9 * v)
                }
            }
            .frame(height: 16)
        }
    }
}
