import AppKit
import Combine
import SwiftUI

/// The three phases a session can be in, as the menu bar shows them.
enum SessionPalette {
    static let waiting = NSColor(srgbRed: 1.00, green: 0.38, blue: 0.45, alpha: 1)   // coral: needs you
    static let working = NSColor(srgbRed: 1.00, green: 0.74, blue: 0.22, alpha: 1)   // amber, like the MiniToo's Working
    static let done = NSColor(srgbRed: 0.30, green: 0.88, blue: 0.50, alpha: 1)      // green, like its Done

    static func colour(_ p: SessionInfo.Phase) -> NSColor {
        switch p { case .waiting: return waiting; case .working: return working; case .done: return done }
    }
}

/// A row of dots in the menu bar, one per Claude session: coral pulsing when it needs you, amber bouncing while
/// it works, green when it's done. Click it for the list.
final class SessionMenuBar: NSObject {
    private let live: LiveStatus
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var timer: Timer?
    private var watch: AnyCancellable?

    init(live: LiveStatus) {
        self.live = live
        super.init()
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: SessionPanel(close: { [weak self] in self?.popover.performClose(nil) }).environmentObject(live))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        // @Published fires before the value changes, so look a moment later
        watch = live.$board.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
    }

    func setShown(_ on: Bool) {
        if on, item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            it.button?.target = self
            it.button?.action = #selector(toggle)
            item = it
            refresh()
        } else if !on, let it = item {
            popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(it)
            item = nil
            timer?.invalidate(); timer = nil
        }
    }

    @objc private func toggle() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func refresh() {
        guard let button = item?.button else { return }
        let board = live.board
        let moving = board.contains { $0.phase != .done }
        if moving, timer == nil {
            let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.draw() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !moving, timer != nil {
            timer?.invalidate(); timer = nil
        }
        draw()
        let count = { (p: SessionInfo.Phase) in board.filter { $0.phase == p }.count }
        let summary = board.isEmpty ? "No Claude sessions"
            : "\(count(.waiting)) need you, \(count(.working)) working, \(count(.done)) done"
        button.toolTip = summary
        button.setAccessibilityLabel("Claude sessions: " + summary)
    }

    private func draw() {
        item?.button?.image = Self.icon(live.board, time: Date().timeIntervalSinceReferenceDate)
    }

    /// The menu bar picture. With no sessions it's a small Tessera mark in the menu bar's own colour.
    static func icon(_ board: [SessionInfo], time t: Double) -> NSImage {
        if board.isEmpty {
            let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
                NSColor.black.setFill()
                for y in 0..<3 { for x in 0..<3 where (x + y) % 2 == 0 || (x == 1 && y == 1) {
                    NSBezierPath(roundedRect: NSRect(x: 1.5 + Double(x) * 4.6, y: 1.5 + Double(y) * 4.6, width: 3.8, height: 3.8), xRadius: 1, yRadius: 1).fill()
                } }
                return true
            }
            img.isTemplate = true
            return img
        }
        let order: [SessionInfo.Phase] = [.waiting, .working, .done]
        let dots = order.flatMap { p in board.filter { $0.phase == p } }
        let shown = Array(dots.prefix(7)), extra = dots.count - shown.count
        let d = 7.0, gap = 4.0, h = 18.0
        let more = extra > 0 ? "+\(extra)" as NSString : nil
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let moreWidth = more.map { $0.size(withAttributes: [.font: font]).width + 3 } ?? 0
        let w = 2 + Double(shown.count) * d + Double(shown.count - 1) * gap + 2 + moreWidth
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            var working = 0
            for (i, s) in shown.enumerated() {
                let x = 2 + Double(i) * (d + gap), c = SessionPalette.colour(s.phase)
                var y = (h - d) / 2
                switch s.phase {
                case .waiting:                       // a soft halo breathing around it
                    let pulse = 0.5 + 0.5 * sin(t * 2 * .pi * 0.9)
                    let r = d / 2 + 1.2 + 1.3 * pulse
                    c.withAlphaComponent(0.18 + 0.30 * pulse).setFill()
                    NSBezierPath(ovalIn: NSRect(x: x + d / 2 - r, y: y + d / 2 - r, width: r * 2, height: r * 2)).fill()
                case .working:                       // the working dots bounce in a wave, like the MiniToo's bars
                    y += 2.2 * sin(t * 2 * .pi * 1.1 - Double(working) * 0.9)
                    working += 1
                case .done:
                    break
                }
                c.setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: y, width: d, height: d)).fill()
            }
            if let more {
                more.draw(at: NSPoint(x: w - moreWidth + 1, y: (h - 12) / 2),
                          withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

// MARK: - the list

struct SessionPanel: View {
    @EnvironmentObject var live: LiveStatus
    let close: () -> Void

    var body: some View {
        let board = live.board
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Claude sessions").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(summary(board)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            if board.isEmpty {
                Text("Nothing running. A session appears here as soon as it does something.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 14)
            } else {
                TimelineView(.periodic(from: .now, by: 20)) { clock in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            section("Needs you", .waiting, board, now: clock.date)
                            section("Working", .working, board, now: clock.date)
                            section("Done", .done, board, now: clock.date)
                        }
                        .padding(.horizontal, 6).padding(.bottom, 8)
                    }
                    .frame(maxHeight: 480)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()
            HStack {
                Button("Open Tessera") { close(); Self.openMainWindow() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless).font(.system(size: 12))
            .padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 340)
    }

    private func summary(_ b: [SessionInfo]) -> String {
        let parts: [(SessionInfo.Phase, String)] = [(.waiting, "need you"), (.working, "working"), (.done, "done")]
        return parts.compactMap { p, word in
            let n = b.filter { $0.phase == p }.count
            return n == 0 ? nil : "\(n) \(word)"
        }.joined(separator: " · ")
    }

    @ViewBuilder
    private func section(_ name: String, _ phase: SessionInfo.Phase, _ board: [SessionInfo], now: Date) -> some View {
        let rows = board.filter { $0.phase == phase }.sorted { $0.since > $1.since }
        if !rows.isEmpty {
            HStack(spacing: 6) {
                Circle().fill(Color(nsColor: SessionPalette.colour(phase))).frame(width: 6, height: 6)
                Text(name.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 3)
            ForEach(rows) { s in SessionRow(session: s, now: now) { live.jump(to: s); close() } }
        }
    }

    /// Brings Tessera's window back, making a new one if it was closed.
    static func openMainWindow() {
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
            NSApp.activate(); w.makeKeyAndOrderFront(nil)
        } else {
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

struct SessionRow: View {
    let session: SessionInfo
    let now: Date
    let pick: () -> Void
    @State private var hover = false

    var body: some View {
        let s = session
        let app = s.pid.flatMap { LiveStatus.app(for: $0)?.localizedName }
        HStack(spacing: 10) {
            DotMatrix(activity: s.activity, phase: s.phase, quiet: s.quiet).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Text([s.quiet ? "Went quiet" : s.activity.label, app.map { "in \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(Self.elapsed(now.timeIntervalSince(s.since)))
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hover ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: pick)
        .help(app.map { "Switch to \($0)" } ?? "")
    }

    static func elapsed(_ t: TimeInterval) -> String {
        let m = Int(max(0, t) / 60)
        if m < 1 { return "now" }
        if m < 60 { return "\(m)m" }
        return "\(m / 60)h \(m % 60)m"
    }
}

/// The MiniToo's 9×9 dot animations, small: what the session is doing (reading, writing, searching…).
struct DotMatrix: View {
    let activity: Activity
    let phase: SessionInfo.Phase
    let quiet: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: phase == .done)) { tl in
            Canvas { ctx, size in
                let period = Double(StatusArt.frameCount * StatusArt.frameMS) / 1000
                let ph = phase == .done ? 0.9 : (tl.date.timeIntervalSinceReferenceDate / period).truncatingRemainder(dividingBy: 1)
                let tint = phase == .waiting ? SessionPalette.waiting
                    : quiet ? NSColor(white: 0.6, alpha: 1)
                    : phase == .done ? SessionPalette.done
                    : NSColor(srgbRed: activity.tint.r / 255, green: activity.tint.g / 255, blue: activity.tint.b / 255, alpha: 1)
                let base = Color(nsColor: tint)
                let pitch = size.width / 9, r = pitch * 0.36
                let shape: Activity = quiet ? .done : activity
                for y in 0..<9 {
                    for x in 0..<9 {
                        let v = StatusArt.level(shape, x: x, y: y, phase: ph)
                        let c = CGPoint(x: (Double(x) + 0.5) * pitch, y: (Double(y) + 0.5) * pitch)
                        let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                        if v <= 0.05 { ctx.fill(dot, with: .color(base.opacity(0.10))); continue }
                        ctx.fill(dot, with: .color(base.opacity(min(1, 0.35 + 0.65 * v))))
                        if v > 1.2 { ctx.fill(dot, with: .color(.white.opacity(min(0.8, (v - 1.2) * 0.9)))) }
                    }
                }
            }
        }
    }
}
