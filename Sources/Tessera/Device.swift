import Foundation
import IOBluetooth
import ImageIO
import UniformTypeIdentifiers

/// Talks to a Divoom MiniToo over Bluetooth Classic (RFCOMM channel 1).
///
/// Frame:  01 | len u16 LE (= payload + 2) | payload | checksum u16 LE (sum of len + payload) | 02
/// Upload: announce `8b 00 <total u32 LE>`, wait for the `04 8b 55` reply, then stream
///         `8b 01 <total u32 LE> <index u16 LE> <up to 256 bytes>` chunks.
/// The channel is opened for each push and closed afterwards, so the phone app can still connect in between.
final class MiniToo: NSObject, ObservableObject, IOBluetoothRFCOMMChannelDelegate {
    enum Link { case unknown, notPaired, disconnected, ready }

    @Published var link: Link = .unknown
    @Published var deviceName = "MiniToo"
    @Published var progress: Double? = nil      // nil when idle
    @Published var status: String? = nil
    @Published var lastError: String? = nil
    /// Screen brightness, 0–100. Changing it sends the new level to the MiniToo straight away.
    @Published var brightness: Double = UserDefaults.standard.object(forKey: "brightness") as? Double ?? 100 {
        didSet { if brightness != oldValue { UserDefaults.standard.set(brightness, forKey: "brightness"); queueBrightness() } }
    }

    private static let channelID: BluetoothRFCOMMChannelID = 1
    private static let chunkSize = 256
    private static let pace: TimeInterval = 0.006
    /// While sound is streaming to the MiniToo it has less room for picture data, and an upload it can't
    /// keep up with leaves it stuck on its LOADING screen, so pieces go out more gently then.
    private static let gentlePace: TimeInterval = 0.025

    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var blob = [UInt8]()
    private var index = 0
    private var offset = 0
    private var inbox = Data()
    private var acked = false
    private var allSent = false
    private var streamTimer: Timer?
    private var watchdog: Timer?
    private var completion: ((Bool) -> Void)?
    private var brightnessDue = false
    private var brightnessTimer: Timer?
    private var idleTimer: Timer?
    private var opening = false

    var busy: Bool { progress != nil }

    // MARK: mirror

    /// What Tessera last put on the MiniToo's screen. The MiniToo can't report its own screen, so this is a
    /// record of what was sent; it won't know about changes made with the MiniToo's buttons or the phone app.
    @Published private(set) var mirror: [CGImage] = []
    @Published private(set) var mirrorMS = 500
    @Published private(set) var mirrorLabel = ""

    func setMirror(blob: Data, label: String) {
        if let p = Blob.parse(blob) { setMirror(frames: p.frames, ms: p.ms, label: label) }
    }

    func setMirror(frames: [CGImage], ms: Int, label: String) {
        guard !frames.isEmpty else { return }
        mirror = frames; mirrorMS = ms; mirrorLabel = label
        // also kept as a picture file (3x, sharp pixels), so the screen can be looked at without the window
        let f = frames[frames.count > 1 ? frames.count * 6 / 10 : 0], k = 3
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tessera/display.png")
        guard let ctx = CGContext(data: nil, width: f.width * k, height: f.height * k, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .none
        ctx.draw(f, in: CGRect(x: 0, y: 0, width: f.width * k, height: f.height * k))
        guard let big = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, big, nil)
        CGImageDestinationFinalize(dest)
    }

    private(set) var address: String?
    private(set) static weak var shared: MiniToo?
    override init() { super.init(); MiniToo.shared = self }

    /// Quitting halfway through an upload leaves the MiniToo frozen on its LOADING screen until it is
    /// switched off and on, so every way out of the app waits here for the upload in flight to finish.
    static func settleBeforeExit() {
        let deadline = Date().addingTimeInterval(9)
        while let d = shared, d.busy || d.opening, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        shared?.keepOpen = false
        shared?.release()
        Joystick.shared?.stop()
    }

    /// Live status pushes many times a minute, so it keeps the channel open instead of reconnecting each time.
    var keepOpen = false

    /// Lets go of the channel so the phone app can connect again.
    func release() {
        guard !busy, let c = channel else { return }
        channel = nil
        c.setDelegate(nil)
        _ = c.close()
    }

    /// Looks the MiniToo up among the Mac's paired Bluetooth devices.
    func refresh() {
        guard !busy else { return }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let match = paired.first { ($0.name ?? "").localizedCaseInsensitiveContains("minitoo") }
            ?? paired.first { ($0.name ?? "").localizedCaseInsensitiveContains("divoom") }
        if let d = match {
            device = d
            address = d.addressString
            deviceName = (d.name ?? "MiniToo").replacingOccurrences(of: "-Audio", with: "")
            link = d.isConnected() ? .ready : .disconnected
        } else {
            device = nil
            link = .notPaired
        }
    }

    // MARK: brightness

    /// The MiniToo sets an exact level only through its JSON command (`01` + JSON text).
    /// Its short `0x32` command just steps through presets, so it isn't used.
    private func queueBrightness() {
        brightnessDue = true
        guard brightnessTimer == nil else { return }          // at most one send every 80 ms while dragging
        let t = Timer(timeInterval: 0.08, repeats: false) { [weak self] _ in self?.brightnessTimer = nil; self?.flushBrightness() }
        RunLoop.main.add(t, forMode: .common)
        brightnessTimer = t
    }

    private func flushBrightness() {
        guard brightnessDue, !opening, !busy else { return }   // never mid-upload: the change goes out when the upload ends
        if let c = channel, c.isOpen() {
            brightnessDue = false
            let json = "{\"Command\":\"Channel/SetBrightness\",\"Brightness\":\(Int(brightness.rounded()))}"
            if !send([0x01] + Array(json.utf8)) { lastError = "Couldn't reach the MiniToo to change brightness." }
            idleTimer?.invalidate()
            let t = Timer(timeInterval: 4, repeats: false) { [weak self] _ in
                guard let self, !self.keepOpen else { return }
                self.release()                                 // hand the channel back once the slider is left alone
            }
            RunLoop.main.add(t, forMode: .common)
            idleTimer = t
            return
        }
        guard !busy else { return }
        refresh()
        guard let d = device, d.isConnected() else {
            brightnessDue = false
            lastError = "The MiniToo isn't connected, so brightness wasn't changed."
            return
        }
        channel = nil
        var ch: IOBluetoothRFCOMMChannel? = nil
        guard d.openRFCOMMChannelAsync(&ch, withChannelID: Self.channelID, delegate: self) == kIOReturnSuccess else {
            brightnessDue = false
            lastError = "Couldn't open the control channel. Close the Divoom app on your phone and try again."
            return
        }
        channel = ch
        opening = true
        // If the MiniToo never answers, give up rather than leaving the slider and pushes stuck.
        let t = Timer(timeInterval: 5, repeats: false) { [weak self] _ in
            guard let self, self.opening else { return }
            self.opening = false
            self.brightnessDue = false
            let c = self.channel
            self.channel = nil
            c?.setDelegate(nil)
            _ = c?.close()
            self.lastError = "The MiniToo didn't answer, so brightness wasn't changed. Move the slider again to retry."
        }
        RunLoop.main.add(t, forMode: .common)
    }

    func push(_ data: Data, done: ((Bool) -> Void)? = nil) {
        guard !busy else { return }
        if opening { done?(false); return }                    // a brightness change is mid-connect; the caller retries
        refresh()
        completion = done
        lastError = nil
        guard let d = device else { finish(false, "No MiniToo is paired with this Mac. Pair it in System Settings → Bluetooth."); return }
        blob = [UInt8](data); index = 0; offset = 0; inbox = Data(); acked = false; allSent = false
        progress = 0
        status = "Connecting…"
        if !d.isConnected(), d.openConnection() != kIOReturnSuccess {
            finish(false, "Couldn't reach the MiniToo. Is it switched on and nearby?"); return
        }
        if let open = channel, open.isOpen() {           // already connected: go straight to the upload
            status = "Sending…"
            arm(8, "The MiniToo didn't answer. Close the Divoom app on your phone and try again.")
            if !sendStart() { finish(false, "The connection dropped while sending.") }
            return
        }
        channel = nil
        var ch: IOBluetoothRFCOMMChannel? = nil
        let r = d.openRFCOMMChannelAsync(&ch, withChannelID: Self.channelID, delegate: self)
        guard r == kIOReturnSuccess else {
            finish(false, "Couldn't open the control channel. Close the Divoom app on your phone and try again."); return
        }
        channel = ch
        arm(8, "The MiniToo didn't answer. Close the Divoom app on your phone and try again.")
    }

    // MARK: channel events

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        lab("(channel open complete, status \(error))")
        if opening {                                           // opened for a brightness change, not an upload
            opening = false
            if error == kIOReturnSuccess {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.flushBrightness()
                    if let p = self?.pendingRaw { self?.pendingRaw = nil; _ = self?.sendRaw(p) }
                }
            } else {
                channel = nil; brightnessDue = false
                if pendingRaw != nil { pendingRaw = nil; rawFailed?() }
                lastError = "Couldn't open the control channel. Close the Divoom app on your phone and try again."
            }
            return
        }
        guard busy else { return }
        guard error == kIOReturnSuccess else {
            finish(false, "Couldn't open the control channel. Close the Divoom app on your phone and try again."); return
        }
        status = "Sending…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.busy, !self.acked else { return }
            self.inbox = Data()
            if !self.sendStart() { self.finish(false, "The connection dropped while sending.") }
        }
    }

    /// Lab: when set, everything the MiniToo says is appended here as hex (for working out new commands).
    var labLog: URL?
    /// Called when a command that was waiting for the channel to open never got sent.
    var rawFailed: (() -> Void)?
    private var pendingRaw: [UInt8]?
    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()
    func lab(_ line: String) {
        let stamp = Self.clock.string(from: Date())
        guard let url = labLog, let d = (stamp + " " + line + "\n").data(using: .utf8) else { return }
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 400_000 { try? FileManager.default.removeItem(at: url) }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(d); try? h.close() } else { try? d.write(to: url) }
    }
    /// Lab: sends one raw command over the channel live status already holds open.
    func sendRaw(_ payload: [UInt8]) -> Bool {
        if !busy, !opening, !(channel?.isOpen() ?? false) {      // nothing open: connect, then send
            refresh()
            guard let d = device, d.isConnected() else { lab("! MiniToo not connected"); return false }
            channel = nil
            var ch: IOBluetoothRFCOMMChannel? = nil
            guard d.openRFCOMMChannelAsync(&ch, withChannelID: Self.channelID, delegate: self) == kIOReturnSuccess else { lab("! open failed"); return false }
            channel = ch; opening = true; pendingRaw = payload
            lab("(opening channel)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.opening, self.pendingRaw != nil else { return }
                self.lab("! channel never opened; giving up on this command")
                self.opening = false; self.pendingRaw = nil
                let c = self.channel; self.channel = nil; c?.setDelegate(nil); _ = c?.close()
                self.rawFailed?()
            }
            return true
        }
        guard !busy, !opening, let c = channel, c.isOpen() else { lab("! not sent: busy \(busy) opening \(opening) channel \(channel == nil ? "nil" : (channel!.isOpen() ? "open" : "not open")) keepOpen \(keepOpen)"); return false }
        let ok = send(payload)
        lab("> " + payload.prefix(40).map { String(format: "%02x", $0) }.joined() + (payload.count > 40 ? "… (\(payload.count) bytes)" : "") + (ok ? "" : "  WRITE FAILED"))
        return ok
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        if labLog != nil {
            let d = Data(bytes: dataPointer, count: dataLength)
            if d.range(of: Data([0x04, 0xf7, 0x55])) == nil || d.count > 20 { lab("< " + d.map { String(format: "%02x", $0) }.joined()) }
        }
        guard busy else { return }
        inbox.append(Data(bytes: dataPointer, count: dataLength))
        if faceJSON != nil, !acked {
            if faceStage == 1, inbox.range(of: Data([0x04, 0xbd, 0x55, 0x30])) != nil {          // "send me that file"
                faceStage = 2; inbox = Data()
                arm(8, "The MiniToo asked for the picture but didn't get ready for it.")
                if !send([0xbe, 0x00] + totalBytes + [UInt8(faceId.count)] + faceId) { finish(false, "The connection dropped while sending.") }
            } else if faceStage == 2, inbox.range(of: Data([0x04, 0xbe, 0x55, 0x00])) != nil {   // "ready, send the pieces"
                acked = true; inbox = Data()
                watchdog?.invalidate()
                let t = Timer(timeInterval: MusicRoute.miniTooIsPlaying() ? Self.gentlePace : 0.01, repeats: true) { [weak self] _ in self?.sendNextChunk() }
                RunLoop.main.add(t, forMode: .common)
                streamTimer = t
            }
            return
        }
        if !acked, inbox.range(of: Data([0x04, 0x8b, 0x55])) != nil {
            acked = true
            inbox = Data()
            watchdog?.invalidate()
            let t = Timer(timeInterval: MusicRoute.miniTooIsPlaying() ? Self.gentlePace : Self.pace, repeats: true) { [weak self] _ in self?.sendNextChunk() }
            RunLoop.main.add(t, forMode: .common)
            streamTimer = t
        } else if allSent, inbox.range(of: Data([0xbd, 0x55, 0x13])) != nil {
            finish(true, nil)
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        lab("(channel closed by the MiniToo or the Mac)")
        opening = false
        if busy { finish(false, "The connection dropped while sending.") } else { channel = nil }
    }

    // MARK: storing a picture in one of the MiniToo's three custom faces

    private var faceJSON: [UInt8]?
    private var faceId = [UInt8]()
    private var faceStage = 0
    private var chunkOp: UInt8 = 0x8b

    /// Stores an animation in a custom face (page 0–2, ClockId 984/986/988). Once stored, the face can be
    /// shown with `selectFace` without sending any picture data, so the MiniToo never shows LOADING for it.
    func storeFace(page: Int, clockId: Int, blob: Data, done: ((Bool) -> Void)? = nil) {
        guard !busy, !opening else { done?(false); return }
        let id = "tessera-\(page)-\(Int(Date().timeIntervalSince1970) % 1_000_000)"
        let json = "{\"Command\":\"Channel/SetCustom\",\"CustomPageIndex\":\(page),\"CustomId\":0,\"FileId\":\"\(id)\",\"ClockId\":\(clockId),\"ParentClockId\":0,\"ParentItemId\":\"\",\"LcdIndependence\":0,\"LcdIndex\":0,\"Language\":\"en\",\"DeviceId\":0}"
        faceJSON = [0x01] + Array(json.utf8)
        faceId = Array(id.utf8)
        lab("(storing face page \(page), \(blob.count) bytes, id \(id))")
        push(blob) { [weak self] ok in self?.lab("(store face finished: \(ok))"); done?(ok) }
    }

    static func faceSelectCommand(clockId: Int) -> [UInt8] {
        [0x01] + Array("{\"Command\":\"Channel/SetClockSelectId\",\"ClockId\":\(clockId),\"DeviceId\":0,\"ParentClockId\":0,\"ParentItemId\":\"\",\"PageIndex\":0,\"LcdIndependence\":0,\"LcdIndex\":0,\"Language\":\"en\"}".utf8)
    }

    private func sendStart() -> Bool {
        if let j = faceJSON { faceStage = 1; chunkOp = 0xbe; return send(j) }
        chunkOp = 0x8b
        return send([0x8b, 0x00] + totalBytes)
    }

    // MARK: sending

    private var totalBytes: [UInt8] {
        let t = UInt32(blob.count)
        return [UInt8(t & 0xff), UInt8((t >> 8) & 0xff), UInt8((t >> 16) & 0xff), UInt8(t >> 24)]
    }

    private func sendNextChunk() {
        guard busy, offset < blob.count else { return }
        let n = min(Self.chunkSize, blob.count - offset)
        let ok = send([chunkOp, 0x01] + totalBytes + [UInt8(index & 0xff), UInt8(index >> 8)] + Array(blob[offset..<offset + n]))
        guard ok else { finish(false, "The connection dropped while sending."); return }
        offset += n; index += 1
        progress = Double(offset) / Double(blob.count)
        if offset >= blob.count {
            streamTimer?.invalidate(); streamTimer = nil
            allSent = true
            // the MiniToo normally confirms within a second; after a longer silence treat it as done, since every
            // chunk was accepted. Nothing new is sent while waiting, so the MiniToo is never interrupted mid-picture.
            let t = Timer(timeInterval: 5, repeats: false) { [weak self] _ in self?.finish(true, nil) }
            RunLoop.main.add(t, forMode: .common)
            watchdog = t
        }
    }

    private func send(_ payload: [UInt8]) -> Bool {
        guard let c = channel else { return false }
        let n = payload.count + 2
        let body = [UInt8(n & 0xff), UInt8(n >> 8)] + payload
        let sum = body.reduce(0) { $0 + Int($1) }
        var frame: [UInt8] = [0x01] + body + [UInt8(sum & 0xff), UInt8((sum >> 8) & 0xff), 0x02]
        let mtu = max(Int(c.getMTU()), 64)
        var off = 0
        while off < frame.count {
            let len = min(mtu, frame.count - off)
            let r = frame[off...].withUnsafeMutableBufferPointer { c.writeSync($0.baseAddress, length: UInt16(len)) }
            if r != kIOReturnSuccess { return false }
            off += len
        }
        return true
    }

    private func arm(_ seconds: TimeInterval, _ message: String) {
        watchdog?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.finish(false, message) }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private func finish(_ ok: Bool, _ message: String?) {
        streamTimer?.invalidate(); streamTimer = nil
        watchdog?.invalidate(); watchdog = nil
        progress = nil
        if ok, faceJSON == nil, !blob.isEmpty { setMirror(blob: Data(blob), label: "Pushed picture") }   // a face store is off screen
        blob = []
        faceJSON = nil; faceStage = 0
        if !(ok && keepOpen) {
            let c = channel
            channel = nil
            c?.setDelegate(nil)
            _ = c?.close()
        }
        status = ok ? "On the display" : nil
        lastError = ok ? nil : message
        let done = completion
        completion = nil
        done?(ok)
        refresh()
        flushBrightness()
    }
}
