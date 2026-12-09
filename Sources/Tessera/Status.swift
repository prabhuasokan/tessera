import AppKit
import Foundation

/// What a Claude session is doing right now, as shown on the MiniToo.
enum Activity: String, CaseIterable, Identifiable {
    case thinking, reading, searching, writing, working, remembering, delegating, waiting, done
    var id: String { rawValue }

    var label: String {
        switch self {
        case .thinking: return "Thinking"
        case .reading: return "Reading"
        case .searching: return "Searching"
        case .writing: return "Writing"
        case .working: return "Working"
        case .remembering: return "Remembering"
        case .delegating: return "Delegating"
        case .waiting: return "Waiting for you"
        case .done: return "Done"
        }
    }

    var tint: (r: Double, g: Double, b: Double) {
        switch self {
        case .thinking: return (235, 120, 30)
        case .reading: return (70, 130, 255)
        case .searching: return (40, 210, 200)
        case .writing: return (255, 90, 150)
        case .working: return (255, 190, 60)
        case .remembering: return (180, 110, 255)
        case .delegating: return (190, 230, 70)
        case .waiting: return (236, 236, 244)
        case .done: return (80, 230, 120)
        }
    }

    /// Maps one Claude Code hook event to an activity. `nil` means "no change".
    static func from(event e: [String: Any]) -> Activity? {
        switch e["hook_event_name"] as? String ?? "" {
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "PostCompact": return .thinking
        case "SubagentStop": return nil      // also fires right after a turn ends, so it says nothing about the session
        case "PreCompact": return .remembering
        case "PermissionRequest": return .waiting
        case "Stop": return .done
        case "Notification":
            let m = (e["message"] as? String ?? "").lowercased()
            return (m.contains("permission") || m.contains("waiting") || m.contains("input")) ? .waiting : nil
        case "PreToolUse":
            return forTool(e["tool_name"] as? String ?? "", input: e["tool_input"] as? [String: Any] ?? [:])
        default: return nil
        }
    }

    private static func forTool(_ name: String, input: [String: Any]) -> Activity? {
        let path = ((input["file_path"] as? String) ?? (input["path"] as? String) ?? "").lowercased()
        let memory = path.contains("/memory/") || path.hasSuffix("claude.md") || path.hasSuffix("memory.md")
        switch name {
        case "Read", "Grep", "Glob", "LS", "NotebookRead": return memory ? .remembering : .reading
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return memory ? .remembering : .writing
        case "Bash", "BashOutput", "KillShell", "Monitor": return .working
        case "WebSearch", "WebFetch", "ToolSearch": return .searching
        case "Agent", "Task", "Workflow", "SendMessage": return .delegating
        case "AskUserQuestion", "ExitPlanMode": return .waiting
        case "TodoWrite", "Skill": return nil
        default: break
        }
        let n = name.lowercased()
        if n.contains("update_plan") || n.contains("wrap_up") || n.contains("mark_chapter") { return nil }
        if n.contains("memory") { return .remembering }
        if n.contains("search") || n.contains("fetch") || n.contains("navigate") { return .searching }
        if n.contains("read") || n.contains("get_") || n.contains("list") || n.contains("query") { return .reading }
        return .working
    }
}

/// Draws the dot-matrix status animations: a 9×9 grid of round dots, the state's name, and the session's name.
enum StatusArt {
    static let frameCount = 10
    static let frameMS = 130

    /// Brightness of one dot: 0 = idle, 1 = lit in the state's colour, up to 2 = white-hot.
    static func level(_ a: Activity, x: Int, y: Int, phase ph: Double) -> Double {
        let dx = Double(x - 4), dy = Double(y - 4)
        let dist = (dx * dx + dy * dy).squareRoot()
        let tau = 2 * Double.pi
        switch a {
        case .thinking:                                   // a ring with four bright points circling it
            let radius = 2.9 + 0.35 * (0.5 + 0.5 * sin(ph * tau))
            let onRing = max(0, 1 - abs(dist - radius) / 0.75)
            var behind = (atan2(dy, dx) - ph * .pi / 2).truncatingRemainder(dividingBy: .pi / 2)
            if behind < 0 { behind += .pi / 2 }
            let head = pow(max(0, 1 - behind / 0.28), 2), trail = max(0, 1 - behind / 1.25)
            return onRing * (0.35 + 0.65 * trail + head)
        case .reading:                                    // three lines of text, a cursor moving along them
            let rows = [2, 4, 6], lengths = [7, 7, 5]
            guard let r = rows.firstIndex(of: y), x >= 1, x < 1 + lengths[r] else { return 0 }
            let cell = Double(r * 7 + (x - 1)), cursor = ph * 21
            if abs(cell - cursor) < 0.6 { return 2 }
            return cell < cursor ? 0.95 : 0.3
        case .searching:                                  // a radar sweep
            guard dist <= 3.8 else { return 0 }
            if dist < 0.5 { return 1.3 }
            var behind = (ph * tau - atan2(dy, dx)).truncatingRemainder(dividingBy: tau)
            if behind < 0 { behind += tau }
            let sweep = max(0, 1 - behind / 1.7) * 1.7
            let rim = abs(dist - 3.5) < 0.6 ? 0.4 : 0.0
            return max(rim, sweep)
        case .writing:                                    // lines being written, one dot at a time
            let rows = [1, 3, 5, 7], lengths = [7, 5, 7, 4]
            guard let r = rows.firstIndex(of: y), x >= 1, x < 1 + lengths[r] else { return 0 }
            let cell = Double(lengths[..<r].reduce(0, +) + (x - 1)), pen = ph * 27
            if abs(cell - pen) < 0.6 { return 2 }
            return cell < pen ? 1 : 0
        case .working:                                    // bouncing bars
            let s = sin(tau * (ph + Double(x) / 9)) * 2.6 + sin(tau * (2 * ph + Double(x) / 4.5))
            let height = min(9, max(1, 4.5 + s))
            let level = Double(8 - y)
            if level >= height { return 0 }
            return level >= height - 1 ? 1.8 : 0.8
        case .remembering:                                // squares collapsing into the centre
            let ring = Double(max(abs(x - 4), abs(y - 4)))
            if ring == 0 { return 1.2 }
            let t = (ring + ph * 5).truncatingRemainder(dividingBy: 5) / 5
            return t < 0.2 ? 1.8 : (t < 0.45 ? 0.8 : 0.15)
        case .delegating:                                 // dots travelling out from the centre to four helpers
            if x == 4 && y == 4 { return 1.5 }
            guard abs(x - 4) == abs(y - 4) else { return 0 }
            let k = Double(abs(x - 4)), pos = ph * 4
            let runner = max(0, 1 - abs(k - pos)) * 1.7
            return max(k == 3 ? 0.9 : 0.3, runner)
        case .waiting:                                    // a pulsing hourglass with a falling grain
            let half = [0, 2, 2, 1, 0, 1, 2, 2, 0][y]
            guard y >= 1, y <= 7, abs(x - 4) <= half else { return 0 }
            if x == 4, abs(Double(y) - (3 + ph * 3)) < 0.5 { return 2 }
            return 0.55 + 0.6 * (0.5 + 0.5 * sin(ph * tau))
        case .done:                                       // a tick drawn stroke by stroke, then glowing
            let tick = [(1, 4), (2, 5), (3, 6), (4, 5), (5, 4), (6, 3), (7, 2)]
            guard let i = tick.firstIndex(where: { $0.0 == x && $0.1 == y }) else { return 0 }
            let drawn = ph * 16
            if Double(i) > drawn { return 0 }
            if drawn < 7, Double(i) > drawn - 1 { return 2 }
            return drawn < 7 ? 1 : 1.25 + 0.5 * sin((ph - 0.44) * tau * 2)
        }
    }

    static func frames(_ a: Activity, title: String) -> [CGImage] {
        (0..<frameCount).compactMap { frame(a, title: title, phase: Double($0) / Double(frameCount)) }
    }

    static func frame(_ a: Activity, title: String, phase: Double) -> CGImage? {
        let scale = 2, w = Pixelator.width * scale, h = Pixelator.height * scale
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.024, green: 0.02, blue: 0.031, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)        // y grows downward from here on

        let t = a.tint, pitch = 19.0, radius = 6.5
        let left = (Double(w) - 8 * pitch) / 2, top = 22.0
        func colour(_ v: Double, alpha: Double = 1) -> CGColor {
            let lit = min(max(v, 0), 1), hot = min(max(v - 1, 0), 1)
            func ch(_ c: Double) -> Double {
                let base = c * 0.13 + 6
                let mid = base + (c - base) * lit
                return (mid + (250 - mid) * hot) / 255
            }
            return CGColor(srgbRed: ch(t.r), green: ch(t.g), blue: ch(t.b), alpha: alpha)
        }
        for y in 0..<9 {
            for x in 0..<9 {
                let v = level(a, x: x, y: y, phase: phase)
                let cx = left + Double(x) * pitch, cy = top + Double(y) * pitch
                if v > 0.6 {
                    let g = radius * 1.9
                    ctx.setFillColor(colour(v, alpha: 0.16 * min(v, 2)))
                    ctx.fillEllipse(in: CGRect(x: cx - g, y: cy - g, width: g * 2, height: g * 2))
                }
                ctx.setFillColor(colour(v))
                ctx.fillEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))
            }
        }

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let centred = NSMutableParagraphStyle(); centred.alignment = .center; centred.lineBreakMode = .byTruncatingTail
        func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
            let f = NSFont.systemFont(ofSize: size, weight: weight)
            return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
        }
        let bright = NSColor(srgbRed: min(1, (t.r + 255) / 510 + 0.25), green: min(1, (t.g + 255) / 510 + 0.25), blue: min(1, (t.b + 255) / 510 + 0.25), alpha: 1)
        (a.label as NSString).draw(with: CGRect(x: 6, y: 190, width: Double(w) - 12, height: 32), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                   attributes: [.font: rounded(25, .semibold), .foregroundColor: bright, .paragraphStyle: centred])
        (title as NSString).draw(with: CGRect(x: 8, y: 222, width: Double(w) - 16, height: 26), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                 attributes: [.font: rounded(19, .medium), .foregroundColor: NSColor(white: 1, alpha: 0.62), .paragraphStyle: centred])
        NSGraphicsContext.current = previous

        guard let big = ctx.makeImage(),
              let small = CGContext(data: nil, width: Pixelator.width, height: Pixelator.height, bitsPerComponent: 8, bytesPerRow: Pixelator.width * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        small.interpolationQuality = .high
        small.draw(big, in: CGRect(x: 0, y: 0, width: Pixelator.width, height: Pixelator.height))
        return small.makeImage()
    }

    /// One frame of the idle clock: the time, large, with the date under it.
    static func clockFrame(_ date: Date) -> CGImage? {
        let scale = 2, w = Pixelator.width * scale, h = Pixelator.height * scale
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.024, green: 0.02, blue: 0.031, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        let tf = DateFormatter(); tf.setLocalizedDateFormatFromTemplate("jmm")
        var time = tf.string(from: date), suffix = ""
        for s in [tf.amSymbol ?? "AM", tf.pmSymbol ?? "PM"] where time.contains(s) {
            suffix = s; time = time.replacingOccurrences(of: s, with: "").trimmingCharacters(in: .whitespaces)
        }
        let df = DateFormatter(); df.setLocalizedDateFormatFromTemplate("EEEdMMM")
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let centred = NSMutableParagraphStyle(); centred.alignment = .center
        func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
            let f = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
        }
        let mint = NSColor(srgbRed: 0.55, green: 1.0, blue: 0.82, alpha: 1)
        (time as NSString).draw(with: CGRect(x: 0, y: 58, width: Double(w), height: 110), options: [.usesLineFragmentOrigin],
                                attributes: [.font: rounded(time.count > 4 ? 92 : 104, .semibold), .foregroundColor: NSColor.white, .paragraphStyle: centred])
        let under = (suffix.isEmpty ? "" : suffix + "  ·  ") + df.string(from: date)
        (under as NSString).draw(with: CGRect(x: 0, y: 176, width: Double(w), height: 30), options: [.usesLineFragmentOrigin],
                                 attributes: [.font: rounded(22, .medium), .foregroundColor: mint, .paragraphStyle: centred])
        NSGraphicsContext.current = previous
        guard let big = ctx.makeImage(),
              let small = CGContext(data: nil, width: Pixelator.width, height: Pixelator.height, bitsPerComponent: 8, bytesPerRow: Pixelator.width * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        small.interpolationQuality = .high
        small.draw(big, in: CGRect(x: 0, y: 0, width: Pixelator.width, height: Pixelator.height))
        return small.makeImage()
    }

    static func blob(_ a: Activity, title: String) -> Data? {
        Blob.make(frames: frames(a, title: title), ms: frameMS, quality: 0.5)
    }

    /// One still frame instead of an animation: a few kilobytes, so the MiniToo's own LOADING screen
    /// (which it shows for as long as a picture takes to arrive) has almost no time to appear.
    static func stillBlob(_ a: Activity, title: String) -> Data? {
        guard let f = frame(a, title: title, phase: a == .done ? 0.9 : 0.6) else { return nil }
        return Blob.make(frames: [f], ms: 500, quality: 0.6)
    }
}

struct SessionInfo: Identifiable, Equatable {
    let id: String
    var title: String
    var activity: Activity
    var updated: Date
    /// When the session entered its current phase (working, waiting or done).
    var since: Date
    /// The `claude` process running it, for finding the app it lives in.
    var pid: Int32? = nil
    /// Said nothing for a long while without finishing (interrupted, or closed without saying so).
    var quiet = false

    enum Phase { case waiting, working, done }
    var phase: Phase { activity == .waiting ? .waiting : activity == .done ? .done : .working }
}

/// Follows every Claude Code session on this Mac and keeps the MiniToo showing what the most relevant one is doing.
///
/// Claude Code hooks run `hook.sh`, which drops each event as a small JSON file into the events folder.
/// This class reads those files, works out each session's state, and pushes the matching animation.
final class LiveStatus: ObservableObject {
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "liveStatus"); if !enabled { shownKey = nil; device?.keepOpen = false; device?.release() } } }
    /// Calm: a still picture, changed only when a session starts working, needs you, or finishes.
    /// Off: an animation for every step (thinking, reading, searching…), which means many more uploads,
    /// and the MiniToo shows its LOADING screen during each one.
    @Published var calm: Bool = UserDefaults.standard.object(forKey: "calmStatus") as? Bool ?? true {
        didSet { UserDefaults.standard.set(calm, forKey: "calmStatus"); shownKey = nil; candidate = nil }
    }
    /// Instant: the Working / Waiting for you / Done animations live in the MiniToo's three custom faces and
    /// Tessera only tells it which face to show. No picture is sent, so the MiniToo never shows LOADING.
    /// The price: a stored face can't carry the session's name.
    @Published var instant: Bool = UserDefaults.standard.object(forKey: "instantStatus") as? Bool ?? true {
        didSet { UserDefaults.standard.set(instant, forKey: "instantStatus"); shownKey = nil; candidate = nil }
    }
    @Published private(set) var storingFaces = false
    static let faces: [(page: Int, clock: Int, activity: Activity)] = [(0, 984, .working), (1, 986, .waiting), (2, 988, .done)]

    /// What each of the three faces currently holds ("session name|state"), remembered between launches.
    private var slotKeys: [String] = (UserDefaults.standard.stringArray(forKey: "faceKeys") ?? []).count == 3
        ? UserDefaults.standard.stringArray(forKey: "faceKeys")! : ["", "", ""]
    private var slotUsed: [Date] = [.distantPast, .distantPast, .distantPast]
    private var shownSince = Date.distantPast
    /// Joystick mode: you choose the session on screen (joystick left/right, or the Display menu) instead of
    /// the display taking turns by itself.
    @Published var manual: Bool = UserDefaults.standard.object(forKey: "manualFlip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(manual, forKey: "manualFlip"); candidate = nil }
    }
    private var firstSeen: [String: Date] = [:]
    private var beforeCompact: [String: Activity] = [:]
    private var focusID: String?
    private var wasWaiting = Set<String>()
    /// Sessions in the order they first appeared, so flipping through them is predictable.
    private var stable: [SessionInfo] { sessions.sorted { (firstSeen[$0.id] ?? .distantPast) < (firstSeen[$1.id] ?? .distantPast) } }

    /// Moves the display to the next (+1) or previous (-1) session.
    func flip(_ step: Int) {
        let list = stable
        guard manual, !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == focusID } ?? 0
        let n = list[((i + step) % list.count + list.count) % list.count]
        focusID = n.id
        device?.lab("flip \(step > 0 ? "next" : "previous") -> \(n.title)")
    }
    private var slotReadyAt: [Date] = [.distantPast, .distantPast, .distantPast]
    static let settleAfterStore: TimeInterval = 3
    /// How long each session stays on screen when several are taking turns.
    static let dwell: TimeInterval = 5
    private var shownSlot: Int? = UserDefaults.standard.object(forKey: "faceShown") as? Int

    /// Stores a picture in a face that is not on screen. Nothing else is sent until the MiniToo has settled.
    private func storeHidden(_ device: MiniToo, slot victim: Int, key: String, blob: Data, failed: (() -> Void)? = nil) {
        let f = Self.faces[victim]
        let clean = "{\"Command\":\"Channel/CleanCustom\",\"CustomPageIndex\":\(f.page),\"ClockId\":\(f.clock),\"ParentClockId\":0,\"ParentItemId\":\"\",\"DeviceId\":0}"
        guard device.sendRaw([0x01] + Array(clean.utf8)) else { retryAfter = Date().addingTimeInterval(3); failed?(); return }
        storingFaces = true
        slotKeys[victim] = ""
        UserDefaults.standard.set(slotKeys, forKey: "faceKeys")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            device.storeFace(page: f.page, clockId: f.clock, blob: blob) { ok in
                guard let self else { return }
                self.storingFaces = false
                if ok {
                    self.slotKeys[victim] = key; self.slotUsed[victim] = Date()
                    self.slotReadyAt[victim] = Date().addingTimeInterval(Self.settleAfterStore)
                    // …and nothing at all is sent meanwhile: not another picture, not a switch to a different
                    // face. The MiniToo is still saving, and disturbing it then is when LOADING slips out.
                    self.retryAfter = Date().addingTimeInterval(Self.settleAfterStore)
                    UserDefaults.standard.set(self.slotKeys, forKey: "faceKeys")
                } else { self.retryAfter = Date().addingTimeInterval(6); failed?() }
            }
        }
    }

    // MARK: the clock, shown when no session is active

    /// Show the time when no Claude session is active.
    @Published var showClock: Bool = UserDefaults.standard.object(forKey: "idleClock") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showClock, forKey: "idleClock") }
    }
    /// The clock is an animation with one frame per minute, each frame held for 60 seconds. It is stored in a hidden
    /// face and switched to exactly as its first minute begins; a fresh one replaces it before it runs out.
    static let clockFrames = 12
    private var clockNext: (start: Int, key: String)?
    private var mirrorMinute = 0

    private func driveClock(_ device: MiniToo) {
        if showing != nil { showing = nil }
        guard showClock, !storingFaces else { return }
        let now = Date(), t = now.timeIntervalSince1970, m = Int(t / 60)
        guard !device.busy, now >= retryAfter, device.link != .notPaired else { return }
        device.keepOpen = true
        var shownStart: Int? = nil
        if let k = shownKey, k.hasPrefix("clock|") { shownStart = Int(k.dropFirst(6)) }
        if shownStart != nil, m != mirrorMinute, let f = StatusArt.clockFrame(now) {     // keep the mirror's clock in step
            mirrorMinute = m
            device.setMirror(frames: [f], ms: 500, label: "Clock")
        }

        if let n = clockNext {
            guard let slot = slotKeys.firstIndex(of: n.key) else { clockNext = nil; return }
            let late = t - Double(n.start * 60)
            guard slotReadyAt[slot] <= now, late >= 0 else { return }          // wait for its minute to begin
            clockNext = nil
            guard late < 4 else { return }                                      // missed the moment: make another
            device.lab("show face \(slot + 1): \(n.key)")
            device.rawFailed = { [weak self] in self?.shownKey = nil }
            if device.sendRaw(MiniToo.faceSelectCommand(clockId: Self.faces[slot].clock)) {
                shownKey = n.key; shownSlot = slot; shownSince = now; slotUsed[slot] = now
                UserDefaults.standard.set(slot, forKey: "faceShown")
            }
            return
        }
        // make a new one when nothing is showing the time, or the one on screen is about to run out
        if let st = shownStart, m < st + Self.clockFrames - 3 { return }
        let start = m + (t - Double(m * 60) < 40 ? 1 : 2)
        let frames = (0..<Self.clockFrames).compactMap { StatusArt.clockFrame(Date(timeIntervalSince1970: Double((start + $0) * 60))) }
        guard frames.count == Self.clockFrames, let blob = Blob.make(frames: frames, ms: 60_000, quality: 0.6),
              let victim = (0..<3).filter({ $0 != shownSlot }).min(by: { slotUsed[$0] < slotUsed[$1] }) else { return }
        let key = "clock|\(start)"
        clockNext = (start, key)
        storeHidden(device, slot: victim, key: key, blob: blob) { [weak self] in self?.clockNext = nil }
    }

    /// Forgets what the faces hold, so each status is stored afresh the next time it's needed
    /// (for when the MiniToo has lost them, e.g. the phone app replaced a face).
    func storeFaces() {
        slotKeys = ["", "", ""]; UserDefaults.standard.set(slotKeys, forKey: "faceKeys")
        shownKey = nil; candidate = nil
    }

    @Published private(set) var sessions: [SessionInfo] = []
    @Published private(set) var showing: String?      // id of the session on the display

    let home: URL
    var eventsFolder: URL { home.appendingPathComponent("events", isDirectory: true) }
    var hookScript: URL { home.appendingPathComponent("hook.sh") }

    private weak var device: MiniToo?
    private var timer: Timer?
    private var shownKey: String?
    private var candidate: (key: String, since: Date)?
    private var retryAfter = Date.distantPast
    private var blobs: [String: Data] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        home = base.appendingPathComponent("Tessera", isDirectory: true)
        enabled = UserDefaults.standard.object(forKey: "liveStatus") as? Bool ?? true
    }

    func start(device: MiniToo) {
        guard timer == nil else { return }
        self.device = device
        let fm = FileManager.default
        try? fm.createDirectory(at: eventsFolder, withIntermediateDirectories: true)
        for f in (try? fm.contentsOfDirectory(at: eventsFolder, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
        installHookScript()
        bar = SessionMenuBar(live: self)
        bar?.setShown(menuBar)
        island = NotchIsland(live: self)
        island?.setShown(notch)
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// The script Claude Code's hooks call. It only hands the event over; it never blocks or fails a session.
    private func installHookScript() {
        let script = """
        #!/bin/sh
        # Tessera status hook: passes a Claude Code event to Tessera. Does nothing unless Tessera is running.
        d="$HOME/Library/Application Support/Tessera/events"
        [ -d "$d" ] || exit 0
        pgrep -qx Tessera || exit 0
        t="$d/.$$.tmp"
        cat > "$t" 2>/dev/null || exit 0
        # the claude process behind this event (skipping the shells in between), so Tessera can find its app
        p=$PPID; n=0
        while [ "$n" -lt 4 ]; do
          c=$(ps -o comm= -p "$p" 2>/dev/null) || break
          case "${c##*/}" in sh|bash|zsh|dash|-sh|-bash|-zsh) p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ');; *) break;; esac
          n=$((n+1))
        done
        mv -f "$t" "$d/$$-$(date +%s)-p$p.json" 2>/dev/null
        exit 0

        """
        if (try? String(contentsOf: hookScript, encoding: .utf8)) != script { try? script.write(to: hookScript, atomically: true, encoding: .utf8) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hookScript.path)
    }

    private func tick() {
        ingest()
        prune()
        pruneBoard()
        if !runLab() { drive() }
        writeState()
    }

    /// Lab mode, for working out new MiniToo commands: while `lab/hold` exists, live pushes pause and each line
    /// of `lab/queue.txt` ("<hex payload>" or "wait <seconds>") is sent in turn; replies land in `lab/log.txt`.
    private var labSteps: [String] = []
    private var labNext = Date.distantPast
    private func runLab() -> Bool {
        let fm = FileManager.default, lab = home.appendingPathComponent("lab", isDirectory: true)
        guard fm.fileExists(atPath: lab.appendingPathComponent("hold").path) else {
            device?.labLog = home.appendingPathComponent("activity.log"); labSteps = []; return false     // everyday log
        }
        device?.labLog = lab.appendingPathComponent("log.txt")
        device?.keepOpen = true
        let queue = lab.appendingPathComponent("queue.txt")
        if let text = try? String(contentsOf: queue, encoding: .utf8) {
            try? fm.removeItem(at: queue)
            labSteps += text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        guard !labSteps.isEmpty, Date() >= labNext, let device, !device.busy else { return true }
        let step = labSteps.removeFirst()
        if step.hasPrefix("wait ") { labNext = Date().addingTimeInterval(Double(step.dropFirst(5)) ?? 1); device.lab("… " + step); return true }
        if step.hasPrefix("face ") {                    // face <page> <clockId> <activity>
            let parts = step.split(separator: " ")
            if parts.count >= 4, let page = Int(parts[1]), let clock = Int(parts[2]), let act = Activity(rawValue: String(parts[3])),
               let blob = StatusArt.blob(act, title: parts.count > 4 ? parts[4...].joined(separator: " ") : "Claude") {
                device.storeFace(page: page, clockId: clock, blob: blob)
            } else { device.lab("! bad face step: " + step) }
            labNext = Date().addingTimeInterval(1)
            return true
        }
        var bytes = [UInt8](); var i = step.startIndex
        while let j = step.index(i, offsetBy: 2, limitedBy: step.endIndex), let b = UInt8(step[i..<j], radix: 16) { bytes.append(b); i = j }
        if !bytes.isEmpty { _ = device.sendRaw(bytes) }
        labNext = Date().addingTimeInterval(0.3)
        return true
    }

    /// Mirrors what Tessera currently believes into state.json, for troubleshooting and for other tools to read.
    private var lastState = ""
    private func writeState() {
        let rows = sessions.map { ["title": $0.title, "activity": $0.activity.rawValue, "onDisplay": $0.id == showing] as [String: Any] }
        let state: [String: Any] = ["enabled": enabled, "sessions": rows, "deviceError": device?.lastError ?? "", "display": device?.mirrorLabel ?? ""]
        guard let d = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: d, encoding: .utf8), text != lastState else { return }
        lastState = text
        try? d.write(to: home.appendingPathComponent("state.json"), options: .atomic)
    }

    private func ingest() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: eventsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "json" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()) }
            .sorted { $0.1 < $1.1 }
        guard !files.isEmpty else { return }
        var list = sessions, all = board
        for (url, when) in files {
            defer { try? fm.removeItem(at: url) }
            guard let d = try? Data(contentsOf: url), let e = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let sid = e["session_id"] as? String else { continue }
            let event = e["hook_event_name"] as? String ?? ""
            if event == "SessionEnd" { list.removeAll { $0.id == sid }; all.removeAll { $0.id == sid }; continue }
            let title = Self.title(for: e)
            device?.lab("event \(event) \(e["tool_name"] as? String ?? "") [\(title.prefix(24))] -> \(Activity.from(event: e)?.rawValue ?? "-")")
            guard var activity = Activity.from(event: e) else { continue }
            // Tidying up a long conversation ("compacting") can happen while a session is idle. Afterwards the
            // session goes back to what it was doing before, which for an idle session means Done, not Working.
            if event == "PreCompact" { beforeCompact[sid] = (list.first { $0.id == sid } ?? all.first { $0.id == sid })?.activity ?? .done }
            if event == "PostCompact" { activity = beforeCompact.removeValue(forKey: sid) ?? .done }
            let pid = Self.pid(from: url)
            Self.apply(sid: sid, event: event, activity: activity, title: title, when: when, pid: pid, to: &list)
            Self.apply(sid: sid, event: event, activity: activity, title: title, when: when, pid: pid, to: &all)
            if firstSeen[sid] == nil { firstSeen[sid] = when }
        }
        sessions = list.sorted { $0.updated > $1.updated }
        if all != board { board = all }
    }

    private static func apply(sid: String, event: String, activity: Activity, title: String, when: Date, pid: Int32?, to list: inout [SessionInfo]) {
        guard let i = list.firstIndex(where: { $0.id == sid }) else {
            list.append(SessionInfo(id: sid, title: title, activity: activity, updated: when, since: when, pid: pid)); return
        }
        // A finished session only comes back to life on a new prompt or a new tool call; a
        // straggling "tool finished" report that lands after the turn ended must not revive it.
        if list[i].activity == .done, !list[i].quiet, event != "UserPromptSubmit", event != "PreToolUse", event != "PermissionRequest" { return }
        let before = list[i].phase, wasQuiet = list[i].quiet
        list[i].activity = activity; list[i].updated = when; list[i].quiet = false
        if list[i].phase != before || wasQuiet { list[i].since = when }
        if event == "UserPromptSubmit" || event == "Stop" { list[i].title = title }
        if let pid { list[i].pid = pid }
    }

    /// The claude process id the hook put in the event's file name ("…-p1234.json").
    private static func pid(from url: URL) -> Int32? {
        let name = url.deletingPathExtension().lastPathComponent
        guard let r = name.range(of: "-p", options: .backwards) else { return nil }
        return Int32(name[r.upperBound...]).flatMap { $0 > 1 ? $0 : nil }
    }

    // MARK: the menu bar

    /// Every session, kept much longer than the MiniToo's list: Done and Waiting stay until you get to them.
    @Published private(set) var board: [SessionInfo] = []
    /// The menu bar dots are for Macs without a notch; with one, the notch island does the job (both can be on).
    @Published var menuBar: Bool = UserDefaults.standard.object(forKey: "menuBar") as? Bool
        ?? !NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } {
        didSet { UserDefaults.standard.set(menuBar, forKey: "menuBar"); bar?.setShown(menuBar) }
    }
    private var bar: SessionMenuBar?
    @Published var notch: Bool = UserDefaults.standard.object(forKey: "notchIsland") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notch, forKey: "notchIsland"); island?.setShown(notch) }
    }
    private var island: NotchIsland?

    private func pruneBoard() {
        let now = Date()
        var all = board
        for i in all.indices where all[i].phase == .working && now.timeIntervalSince(all[i].updated) > 12 * 60 {
            // working but silent for twelve minutes: it was interrupted or closed without saying so
            all[i].activity = .done; all[i].quiet = true; all[i].since = all[i].updated
        }
        all.removeAll { now.timeIntervalSince($0.updated) > 4 * 3600 }
        if all != board { board = all }
    }

    /// Brings the session's app to the front, and puts the session on the MiniToo when the joystick picks it.
    @discardableResult
    func jump(to s: SessionInfo) -> Bool {
        if manual, sessions.contains(where: { $0.id == s.id }) { focusID = s.id }
        // A session in the Claude app opens right where it is, through the app's own session link.
        if let local = Self.desktopSession(for: s.id), let url = URL(string: "claude://code/continue?session=\(local)") {
            return NSWorkspace.shared.open(url)
        }
        guard let pid = s.pid, let app = Self.app(for: pid) else { return false }
        return app.activate()
    }

    /// The Claude app's own id ("local_…") for a Claude Code session, from the record the app keeps for each of its
    /// sessions. Sessions started elsewhere (Terminal, an editor) have no record.
    private static var desktopIDs: [String: String] = [:]
    static func desktopSession(for cli: String) -> String? {
        if let hit = desktopIDs[cli] { return hit }
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Claude/claude-code-sessions", isDirectory: true)
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in walk where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            guard let d = try? Data(contentsOf: url), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let local = o["sessionId"] as? String, local.hasPrefix("local_") else { continue }
            for key in ["cliSessionId", "lastAssistantCliSessionId"] { if let c = o[key] as? String { desktopIDs[c] = local } }
        }
        return desktopIDs[cli]
    }

    /// The app a claude process runs in: the first ordinary app among its parents (Terminal, the Claude app, an editor…).
    static func app(for pid: Int32) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<24 where p > 1 {
            if let a = NSRunningApplication(processIdentifier: p), a.activationPolicy == .regular { return a }
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, p]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            p = info.kp_eproc.e_ppid
        }
        return nil
    }

    private func prune() {
        let now = Date()
        // Done lingers a few minutes; a session waiting for you stays; one that has said nothing for a while
        // (interrupted or closed without reporting it) is dropped rather than left showing Working for ever.
        let kept = sessions.filter { now.timeIntervalSince($0.updated) < ($0.activity == .done ? 180 : $0.activity == .waiting ? 1800 : 300) }
        if kept.count != sessions.count { sessions = kept }
    }

    /// The session worth showing: one that needs you, else the most recently active, else the most recently finished.
    private var target: SessionInfo? {
        if let w = sessions.first(where: { $0.activity == .waiting }) { return w }
        if instant { return sessions.first }          // otherwise whichever session did something most recently
        // calm mode stays with the session already on screen while it is still busy, instead of
        // hopping between sessions each time one of them does something
        // …but only while that session keeps showing signs of life, so a session that went quiet
        // (interrupted, or closed without saying so) can't hold the screen
        if calm, let cur = sessions.first(where: { $0.id == showing && $0.activity != .done }),
           Date().timeIntervalSince(cur.updated) < 90 { return cur }
        return sessions.first { $0.activity != .done } ?? sessions.first
    }

    private func drive() {
        guard enabled, let device else { return }
        if instant, sessions.isEmpty { driveClock(device); return }
        guard let s = target else { if showing != nil, sessions.isEmpty { showing = nil }; return }
        if instant {
            // Each picture (state + session name) is stored in a face that is NOT on screen, then switched to.
            // Storing a hidden face and switching faces are both silent, so LOADING never shows.
            // With several sessions the display takes turns, a few seconds each; one that needs you takes over.
            guard !storingFaces else { return }
            let now = Date()
            func entry(_ x: SessionInfo) -> (key: String, s: SessionInfo) {
                let cat: Activity = x.activity == .waiting ? .waiting : x.activity == .done ? .done : .working
                return (x.title + "|" + cat.rawValue, x)
            }
            let want: [(key: String, s: SessionInfo)]
            if manual {
                // Joystick mode: the screen stays on the session you chose. Its neighbours' pictures are kept
                // ready in the other two faces, so a flick left or right is an instant switch.
                let list = stable
                let waitingNow = Set(list.filter { $0.activity == .waiting }.map { $0.id })
                if let w = list.first(where: { waitingNow.contains($0.id) && !wasWaiting.contains($0.id) }) { focusID = w.id }   // needs you: jump to it once
                wasWaiting = waitingNow
                if focusID == nil || !list.contains(where: { $0.id == focusID }) { focusID = sessions.first?.id }
                let i = list.firstIndex { $0.id == focusID } ?? 0
                var picks = list.isEmpty ? [] : [list[i]]
                if list.count > 1 { picks.append(list[(i + 1) % list.count]) }
                if list.count > 2 { picks.append(list[(i - 1 + list.count) % list.count]) }
                want = picks.map(entry)
            } else {
                var pool = sessions.filter { $0.activity == .waiting }
                if pool.isEmpty { pool = sessions }
                want = pool.prefix(3).map(entry)
            }
            guard !want.isEmpty, !device.busy, now >= retryAfter, device.link != .notPaired else { return }
            device.keepOpen = true
            // A face is only switched to once the MiniToo has had a moment to finish saving it: switching the
            // instant the last piece lands is when its LOADING screen could still slip through.
            let ready = want.filter { w in slotKeys.firstIndex(of: w.key).map { slotReadyAt[$0] <= now } ?? false }

            // 1. what should be on screen right now
            let current = ready.firstIndex { $0.key == shownKey }
            var next: (key: String, s: SessionInfo)? = nil
            if manual { if let f = ready.first(where: { $0.s.id == focusID }), f.key != shownKey { next = f } }
            else if current == nil { next = ready.first }
            else if ready.count > 1, now.timeIntervalSince(shownSince) >= Self.dwell { next = ready[(current! + 1) % ready.count] }
            if let n = next, let slot = slotKeys.firstIndex(of: n.key) {
                device.lab("show face \(slot + 1): \(n.key)")
                device.rawFailed = { [weak self] in self?.shownKey = nil }          // never sent: try again
                if device.sendRaw(MiniToo.faceSelectCommand(clockId: Self.faces[slot].clock)) {
                    shownKey = n.key; showing = n.s.id; shownSlot = slot; shownSince = now; slotUsed[slot] = now
                    let parts = n.key.split(separator: "|"), act = Activity(rawValue: String(parts.last ?? "")) ?? .working
                    if let blob = blobs[n.key] ?? StatusArt.blob(act, title: n.s.title) {
                        blobs[n.key] = blob
                        device.setMirror(blob: blob, label: "\(n.s.title) · \(act.label)")
                    }
                    UserDefaults.standard.set(slot, forKey: "faceShown")
                } else { retryAfter = now.addingTimeInterval(3) }
                return
            }
            if let c = current, showing != ready[c].s.id { showing = ready[c].s.id }

            // 2. store one missing picture in a face that is neither on screen nor needed
            guard let miss = want.first(where: { !slotKeys.contains($0.key) }) else { return }
            if candidate?.key != miss.key { candidate = (miss.key, now) }
            guard now.timeIntervalSince(candidate!.since) >= (miss.s.activity == .waiting ? 0.0 : 0.6) else { return }
            let wanted = Set(want.map { $0.key })
            guard let victim = (0..<3).filter({ $0 != shownSlot && !wanted.contains(slotKeys[$0]) }).min(by: { slotUsed[$0] < slotUsed[$1] }),
                  let cat = Activity(rawValue: String(miss.key.split(separator: "|").last ?? "")),
                  let blob = blobs[miss.key] ?? StatusArt.blob(cat, title: miss.s.title) else { return }
            if blobs.count > 60 { blobs.removeAll() }
            blobs[miss.key] = blob
            storeHidden(device, slot: victim, key: miss.key, blob: blob)
            return
        }
        let shown: Activity = !calm || s.activity == .waiting || s.activity == .done ? s.activity : .working
        let key = s.title + "|" + shown.rawValue + (calm ? "|still" : "")
        guard key != shownKey else { return }
        let now = Date()
        if candidate?.key != key { candidate = (key, now) }
        let settle = s.activity == .waiting ? 0.0 : calm ? 1.5 : s.activity == .done ? 0.0 : 0.35   // skip states that flash past
        guard now.timeIntervalSince(candidate!.since) >= settle, !device.busy, now >= retryAfter else { return }
        guard device.link != .notPaired else { return }
        let blob: Data
        if let cached = blobs[key] { blob = cached }
        else if let made = calm ? StatusArt.stillBlob(shown, title: s.title) : StatusArt.blob(shown, title: s.title) {
            if blobs.count > 60 { blobs.removeAll() }
            blobs[key] = made; blob = made
        } else { return }
        device.keepOpen = true
        let sid = s.id
        device.push(blob) { [weak self] ok in
            guard let self else { return }
            if ok { self.shownKey = key; self.showing = sid } else { self.retryAfter = Date().addingTimeInterval(6) }
        }
    }

    /// The session's name: the title Claude gave it if the transcript has one, else its folder.
    static func title(for e: [String: Any]) -> String {
        if let path = e["transcript_path"] as? String, let h = FileHandle(forReadingAtPath: path) {
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            let span: UInt64 = 400_000
            try? h.seek(toOffset: size > span ? size - span : 0)
            if let tail = try? h.readToEnd() {
                let text = String(decoding: tail, as: UTF8.self)
                for line in text.split(separator: "\n").reversed() where line.contains("\"custom-title\"") || line.contains("\"customTitle\"") {
                    if let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                       let t = o["customTitle"] as? String, !t.isEmpty { return t }
                }
            }
        }
        let folder = URL(fileURLWithPath: e["cwd"] as? String ?? "").lastPathComponent
        return folder.isEmpty || folder.hasPrefix("scratch-") ? "Claude session" : folder
    }
}
