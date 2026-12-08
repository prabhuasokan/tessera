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
            let host = NSHostingView(rootView: NotchView(model: model, pick: { [weak self] s in self?.pick(s) }).environmentObject(live))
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

    /// At rest the island speaks in signs: coral pulse = needs you, amber bars = working, green tick = done, each with a
    /// count when there's more than one. Only a session that needs you gets its name, so you know which one to go to.
    /// Left of the camera: needs you, then working. Right (where menu bar icons crowd in): done.
    struct Rest {
        var waiting: [SessionInfo] = [], working = 0, done = 0
        init(_ b: [SessionInfo]) {
            waiting = b.filter { $0.phase == .waiting }.sorted { $0.since > $1.since }
            working = b.filter { $0.phase == .working }.count
            done = b.filter { $0.phase == .done }.count
        }
    }
    static let nameMax: CGFloat = 130
    static func nameWidth(_ t: String) -> CGFloat { min(nameMax, (t as NSString).size(withAttributes: [.font: earFont]).width.rounded(.up) + 3) }
    static func countWidth(_ n: Int) -> CGFloat { n > 1 ? ("\(n)" as NSString).size(withAttributes: [.font: countFont]).width.rounded(.up) + 2 : 0 }
    static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
    static let sign: CGFloat = 16, gap: CGFloat = 10, pad: CGFloat = 11

    func leftEar(board: [SessionInfo]) -> CGFloat {
        let r = Rest(board)
        var parts: [CGFloat] = []
        if let w = r.waiting.first {
            parts.append(Self.sign + 6 + Self.nameWidth(w.title) + 6 + Self.countWidth(r.waiting.count))
        }
        if r.working > 0 { parts.append(Self.sign + 4 + Self.countWidth(r.working)) }
        guard !parts.isEmpty else { return 0 }
        return (Self.pad * 2 + parts.reduce(0, +) + Self.gap * CGFloat(parts.count - 1)).rounded(.up)
    }
    func rightEar(board: [SessionInfo]) -> CGFloat {
        let r = Rest(board)
        return r.done > 0 ? (Self.pad * 2 + Self.sign + 4 + Self.countWidth(r.done)).rounded(.up) : 0
    }
    static let flare: CGFloat = 7          // the little outward curve where the island meets the top edge

    /// The island's size for the current mode.
    func size(board: [SessionInfo]) -> CGSize {
        switch mode {
        case .resting: return CGSize(width: notch.width + leftEar(board: board) + rightEar(board: board), height: notch.height)
        case .alert: return CGSize(width: max(notch.width + 2 * Self.ear, 380), height: notch.height + 54)
        case .open:
            let rows = max(1, min(board.count, 6))
            return CGSize(width: 420, height: notch.height + 40 + CGFloat(rows) * 46 + (board.isEmpty ? 4 : 12))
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

    /// The island at rest: signs and counts, and the name of a session that needs you.
    @ViewBuilder
    private func ears(_ board: [SessionInfo]) -> some View {
        let r = NotchModel.Rest(board)
        HStack(spacing: 0) {
            HStack(spacing: NotchModel.gap) {
                if let w = r.waiting.first {
                    HStack(spacing: 6) {
                        PulseDot(colour: SessionPalette.waiting).frame(width: NotchModel.sign)
                        Text(w.title).font(Font(NotchModel.earFont)).foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1).truncationMode(.tail).frame(width: NotchModel.nameWidth(w.title), alignment: .leading)
                        count(r.waiting.count, SessionPalette.waiting)
                    }
                }
                if r.working > 0 {
                    HStack(spacing: 4) { MiniBars(colour: SessionPalette.working).frame(width: NotchModel.sign); count(r.working, SessionPalette.working) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, NotchModel.pad)
            .frame(width: model.leftEar(board: board))
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if r.done > 0 {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Color(nsColor: SessionPalette.done)).frame(width: NotchModel.sign)
                    count(r.done, SessionPalette.done)
                }
            }
            .padding(.horizontal, NotchModel.pad)
            .frame(width: model.rightEar(board: board))
        }
        .opacity(board.isEmpty ? 0 : 1)
    }

    @ViewBuilder
    private func count(_ n: Int, _ c: NSColor) -> some View {
        if n > 1 { Text("\(n)").font(Font(NotchModel.countFont)).foregroundStyle(Color(nsColor: c)).fixedSize() }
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
