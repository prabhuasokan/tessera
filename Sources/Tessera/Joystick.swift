import Foundation

/// The MiniToo's joystick doesn't speak on the control channel, but as a Bluetooth speaker it sends the Mac
/// "next track" / "previous track" when flicked right / left. macOS notes each one in its Bluetooth log, so
/// this follows that log and reports the flicks.
final class Joystick {
    static var shared: Joystick?
    private var process: Process?
    private var buffer = Data()
    var onFlick: ((Int) -> Void)?            // +1 = next, -1 = previous
    var address: () -> String? = { nil }     // the MiniToo's Bluetooth address, to ignore other devices

    func start() {
        guard process == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "compact", "--predicate",
                       "process == \"bluetoothd\" AND eventMessage CONTAINS \"Received AVRCP\""]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            DispatchQueue.main.async { self?.consume(d) }
        }
        do { try p.run(); process = p; Joystick.shared = self } catch { process = nil }
    }

    func stop() {
        process?.terminate()
        process = nil
    }

    private func consume(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0a) {
            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard line.contains("Received AVRCP") else { continue }
            if let a = address() {
                let hex = { (s: String) in s.lowercased().filter { $0.isHexDigit } }
                guard hex(line).contains(hex(a)) else { continue }
            }
            if line.contains("Next Track") { onFlick?(1) } else if line.contains("Previous Track") { onFlick?(-1) }
        }
    }
}
