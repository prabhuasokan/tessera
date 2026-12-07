import Foundation
import IOBluetooth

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
            if !send([0x8b, 0x00] + totalBytes) { finish(false, "The connection dropped while sending.") }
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
        if opening {                                           // opened for a brightness change, not an upload
            opening = false
            if error == kIOReturnSuccess {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.flushBrightness() }
            } else {
                channel = nil; brightnessDue = false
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
            if !self.send([0x8b, 0x00] + self.totalBytes) { self.finish(false, "The connection dropped while sending.") }
        }
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard busy else { return }
        inbox.append(Data(bytes: dataPointer, count: dataLength))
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
        opening = false
        if busy { finish(false, "The connection dropped while sending.") } else { channel = nil }
    }

    // MARK: sending

    private var totalBytes: [UInt8] {
        let t = UInt32(blob.count)
        return [UInt8(t & 0xff), UInt8((t >> 8) & 0xff), UInt8((t >> 16) & 0xff), UInt8(t >> 24)]
    }

    private func sendNextChunk() {
        guard busy, offset < blob.count else { return }
        let n = min(Self.chunkSize, blob.count - offset)
        let ok = send([0x8b, 0x01] + totalBytes + [UInt8(index & 0xff), UInt8(index >> 8)] + Array(blob[offset..<offset + n]))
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
        blob = []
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
