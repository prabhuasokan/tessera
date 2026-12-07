import Foundation
import CoreAudio
import AudioToolbox
import Darwin

/// Plays one app's sound (Google Chrome, where YouTube Music lives) on the MiniToo while everything
/// else on the Mac stays on the normal output.
///
/// How: a Core Audio process tap captures Chrome's audio and mutes it on the Mac's own output; a private
/// aggregate device joins that tap to the MiniToo's speaker, and an IO callback copies one to the other.
final class MusicRoute: ObservableObject {
    static let sourceBundle = "com.google.Chrome"
    static let sourcePath = "/Google Chrome.app/"
    static let sourceName = "Chrome"

    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "musicRoute") {
        didSet { if enabled != oldValue { UserDefaults.standard.set(enabled, forKey: "musicRoute"); sync() } }
    }
    /// 0–1, applied to the music on its way to the MiniToo (the Mac's volume keys only move the Mac's own output).
    @Published var volume: Double = UserDefaults.standard.object(forKey: "musicVolume") as? Double ?? 0.7 {
        didSet { UserDefaults.standard.set(volume, forKey: "musicVolume"); gain.pointee = Float(volume * volume) }
    }
    @Published var note: String = ""          // short, shown next to the switch
    @Published var problem: String? = nil     // shown in the footer
    @Published var playing = false

    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var routed = [AudioObjectID]()    // Chrome's audio processes currently tapped
    private var routedOutput = ""             // MiniToo speaker UID in use
    private var timer: Timer?
    private var silentTicks = 0
    /// Until Tessera has actually heard Chrome (macOS has to allow it first), Chrome is left audible on the
    /// Mac as well, so a missing permission never leaves the music silent everywhere.
    private var heard = false
    private var mutingSource = false
    private var formatNote = ""
    private let queue = DispatchQueue(label: "tessera.music", qos: .userInteractive)

    // shared with the audio thread
    private let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private let peak = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private let shape = UnsafeMutablePointer<Int32>.allocate(capacity: 5)

    init() {
        gain.initialize(to: Float(volume * volume))
        peak.initialize(to: 0)
        shape.initialize(repeating: 0, count: 5)
    }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.sync() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        sync()
    }

    func stop() { teardown() }

    // MARK: keeping the route in step with what's running

    private func sync() {
        guard enabled else {
            if aggregate != kAudioObjectUnknown || tap != kAudioObjectUnknown { teardown() }
            note = ""; problem = nil; playing = false
            writeDiagnostics()
            return
        }
        guard let out = Self.miniTooOutput() else {
            teardown(); note = "MiniToo not connected"; problem = nil; playing = false
            writeDiagnostics(); return
        }
        let procs = Self.sourceProcesses()
        guard !procs.isEmpty else {
            teardown(); note = "waiting for \(Self.sourceName)"; problem = nil; playing = false
            writeDiagnostics(); return
        }
        if aggregate == kAudioObjectUnknown || procs != routed || out.uid != routedOutput || mutingSource != heard {
            teardown()
            if let e = build(processes: procs, outputUID: out.uid) {
                teardown(); note = "couldn't start"; problem = e
                writeDiagnostics(); return
            }
            routed = procs; routedOutput = out.uid; silentTicks = 0; problem = nil
        }
        let p = peak.pointee; peak.pointee = 0
        playing = p > 0.0005
        if playing { heard = true }                    // next pass rebuilds the route with Chrome muted on the Mac
        let chromeIsPlaying = procs.contains { Self.uint32($0, kAudioProcessPropertyIsRunningOutput) == 1 }
        if playing { silentTicks = 0 } else if chromeIsPlaying { silentTicks += 1 } else { silentTicks = 0 }
        note = playing ? "\(Self.sourceName) → MiniToo" : "\(Self.sourceName) is quiet"
        // Chrome says it is playing but nothing reaches us: macOS hasn't let Tessera listen to it.
        problem = !heard && silentTicks >= 8
            ? "If \(Self.sourceName) is playing but the MiniToo is silent, allow Tessera under System Settings → Privacy & Security → Screen & System Audio Recording, then switch Music off and on."
            : nil
        writeDiagnostics()
    }

    private func build(processes: [AudioObjectID], outputUID: String) -> String? {
        let desc = CATapDescription(stereoMixdownOfProcesses: processes)
        desc.uuid = UUID()
        desc.name = "Tessera music"
        desc.isPrivate = true
        desc.muteBehavior = heard ? .mutedWhenTapped : .unmuted   // silent on the Mac's own output only while Tessera is playing it
        mutingSource = heard
        var t = AudioObjectID(kAudioObjectUnknown)
        var r = AudioHardwareCreateProcessTap(desc, &t)
        guard r == noErr, t != kAudioObjectUnknown else { return "macOS wouldn't let Tessera listen to \(Self.sourceName) (error \(r))." }
        tap = t

        var fmt = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        r = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &fmt)
        guard r == noErr else { return "Couldn't read \(Self.sourceName)'s audio format (error \(r))." }
        guard fmt.mFormatID == kAudioFormatLinearPCM, fmt.mFormatFlags & kAudioFormatFlagIsFloat != 0, fmt.mBitsPerChannel == 32 else {
            return "\(Self.sourceName)'s audio is in a format Tessera doesn't handle."
        }
        let planar = fmt.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let srcChannels = max(Int(fmt.mChannelsPerFrame), 1)
        formatNote = "\(Int(fmt.mSampleRate)) Hz, \(srcChannels) ch, \(planar ? "planar" : "interleaved")"

        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Tessera music",
            kAudioAggregateDeviceUIDKey: "tessera-music-" + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        r = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &agg)
        guard r == noErr, agg != kAudioObjectUnknown else { return "Couldn't join \(Self.sourceName)'s sound to the MiniToo (error \(r))." }
        aggregate = agg

        let g = gain, pk = peak, sh = shape
        let block: AudioDeviceIOBlock = { _, inData, _, outData, _ in
            let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            let outs = UnsafeMutableAudioBufferListPointer(outData)
            for b in outs { if let p = b.mData { memset(p, 0, Int(b.mDataByteSize)) } }
            sh[4] &+= 1
            sh[0] = Int32(ins.count); sh[2] = Int32(outs.count)
            sh[1] = ins.count > 0 ? Int32(ins[ins.count - 1].mNumberChannels) : 0
            // the tap's streams come last in the input list, after anything the MiniToo itself offers
            let need = planar ? srcChannels : 1
            guard ins.count >= need else { return }
            let first = ins.count - need
            guard let p0 = ins[first].mData else { return }
            let perBuffer = planar ? 1 : srcChannels
            let frames = Int(ins[first].mDataByteSize) / (4 * perBuffer)
            sh[3] = outs.count > 0 ? Int32(outs[0].mNumberChannels) : 0
            let gv = g.pointee
            var top: Float = 0
            var outChannel = 0
            for b in outs {
                guard let dp = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let dch = max(Int(b.mNumberChannels), 1)
                let n = min(frames, Int(b.mDataByteSize) / (4 * dch))
                for c in 0..<dch {
                    let sc = min(outChannel, srcChannels - 1)      // mono source feeds both sides
                    outChannel += 1
                    if outChannel > 2 { continue }                 // only the first stereo pair
                    let sp: UnsafeMutablePointer<Float>
                    let stride: Int, offset: Int
                    if planar {
                        guard let q = ins[first + sc].mData else { continue }
                        sp = q.assumingMemoryBound(to: Float.self); stride = 1; offset = 0
                    } else {
                        sp = p0.assumingMemoryBound(to: Float.self); stride = srcChannels; offset = sc
                    }
                    var i = 0
                    while i < n {
                        let v = sp[i * stride + offset]
                        let a = v < 0 ? -v : v
                        if a > top { top = a }
                        dp[i * dch + c] = v * gv
                        i += 1
                    }
                }
            }
            if top > pk.pointee { pk.pointee = top }
        }
        var proc: AudioDeviceIOProcID?
        r = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, queue, block)
        guard r == noErr, let proc else { return "Couldn't start playing on the MiniToo (error \(r))." }
        ioProc = proc
        r = AudioDeviceStart(aggregate, proc)
        guard r == noErr else { return "Couldn't start playing on the MiniToo (error \(r))." }
        return nil
    }

    private func teardown() {
        if aggregate != kAudioObjectUnknown {
            if let p = ioProc { AudioDeviceStop(aggregate, p); AudioDeviceDestroyIOProcID(aggregate, p) }
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        ioProc = nil; aggregate = AudioObjectID(kAudioObjectUnknown); tap = AudioObjectID(kAudioObjectUnknown)
        routed = []; routedOutput = ""; peak.pointee = 0
    }

    /// A small status file, so the route can be checked without looking at the window.
    private func writeDiagnostics() {
        let d: [String: Any] = [
            "enabled": enabled, "note": note, "problem": problem ?? "", "playing": playing,
            "processes": routed.count, "heard": heard, "mutingChromeOnMac": mutingSource, "format": formatNote, "volume": volume,
            "buffers": "in \(shape[0]) (\(shape[1]) ch), out \(shape[2]) (\(shape[3]) ch)", "callbacks": Int(shape[4]),
        ]
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tessera/audio.json")
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: Core Audio lookups

    private static func objects(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>? = nil
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let r = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0) }
        guard r == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// The MiniToo's speaker (not its microphone, which would drop it into low-quality call mode).
    static func miniTooOutput() -> (id: AudioObjectID, uid: String)? {
        for d in objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) {
            guard let name = string(d, kAudioObjectPropertyName)?.lowercased(), name.contains("minitoo") || name.contains("divoom") else { continue }
            guard !objects(d, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty else { continue }
            if let uid = string(d, kAudioDevicePropertyDeviceUID) { return (d, uid) }
        }
        return nil
    }

    /// True while any sound is being sent to the MiniToo's speaker, by Tessera or by anything else on the Mac.
    static func miniTooIsPlaying() -> Bool {
        guard let out = miniTooOutput() else { return false }
        return uint32(out.id, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1
    }

    /// Every audio-producing process that belongs to Chrome (its sound comes from a helper process).
    static func sourceProcesses() -> [AudioObjectID] {
        objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).filter { p in
            if let b = string(p, kAudioProcessPropertyBundleID), b == sourceBundle || b.hasPrefix(sourceBundle + ".") { return true }
            guard let pid = uint32(p, kAudioProcessPropertyPID) else { return false }
            var buf = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(Int32(bitPattern: pid), &buf, UInt32(buf.count)) > 0 else { return false }
            return String(cString: buf).contains(sourcePath)
        }.sorted()
    }
}
