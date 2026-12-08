import SwiftUI
import ImageIO
import UniformTypeIdentifiers

@main
enum Main {
    static func main() {
        let a = CommandLine.arguments
        // Tessera --render <image> <out.png> [sharp|chunky|line] [fill|fit]   converts without opening a window
        if a.count >= 4, a[1] == "--render" {
            var s = PixelSettings()
            if a.count > 4 { s.style = PixelStyle.allCases.first { $0.rawValue.lowercased().hasPrefix(a[4].lowercased()) } ?? .sharp }
            if a.count > 5 { s.fit = a[5].lowercased() == "fit" ? .fit : .fill }
            guard let src = Pixelator.load(URL(fileURLWithPath: a[2])), let out = Pixelator.render(src, s),
                  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[3]) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                FileHandle.standardError.write("could not convert \(a[2])\n".data(using: .utf8)!); exit(1)
            }
            CGImageDestinationAddImage(dest, out, nil)
            exit(CGImageDestinationFinalize(dest) ? 0 : 1)
        }
        // Tessera --clock <out.png>   draws the idle clock's picture for the current time
        if a.count >= 3, a[1] == "--clock" {
            guard let img = StatusArt.clockFrame(Date()),
                  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
            CGImageDestinationAddImage(dest, img, nil)
            exit(CGImageDestinationFinalize(dest) ? 0 : 1)
        }
        // Tessera --status-frames <folder> [title]   writes every status animation frame as <state>_<n>.png
        if a.count >= 3, a[1] == "--status-frames" {
            let title = a.count > 3 ? a[3] : "Tessera"
            try? FileManager.default.createDirectory(atPath: a[2], withIntermediateDirectories: true)
            for act in Activity.allCases {
                for (i, f) in StatusArt.frames(act, title: title).enumerated() {
                    let url = URL(fileURLWithPath: a[2]).appendingPathComponent(String(format: "%@_%02d.png", act.rawValue, i))
                    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
                    CGImageDestinationAddImage(dest, f, nil)
                    CGImageDestinationFinalize(dest)
                }
            }
            exit(0)
        }
        // Tessera --status-sheet <out.png> [title]   draws every status animation's frames into one picture
        if a.count >= 3, a[1] == "--status-sheet" {
            let title = a.count > 3 ? a[3] : "Divoom device setup"
            let picks = [0, 3, 6, 9]
            let w = Pixelator.width, h = Pixelator.height
            guard let ctx = CGContext(data: nil, width: w * picks.count, height: h * Activity.allCases.count, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { exit(1) }
            for (row, act) in Activity.allCases.enumerated() {
                let frames = StatusArt.frames(act, title: title)
                for (col, i) in picks.enumerated() where i < frames.count {
                    ctx.draw(frames[i], in: CGRect(x: col * w, y: (Activity.allCases.count - 1 - row) * h, width: w, height: h))
                }
                let kb = (StatusArt.blob(act, title: title)?.count ?? 0) / 1024
                print("\(act.label): \(kb) KB")
            }
            guard let img = ctx.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
            CGImageDestinationAddImage(dest, img, nil)
            exit(CGImageDestinationFinalize(dest) ? 0 : 1)
        }
        // `kill`/`pkill` (how the app gets restarted after a rebuild) must not cut an upload short either
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { MiniToo.settleBeforeExit(); exit(0) }
        term.resume()
        TesseraApp.main()
    }
}

struct TesseraApp: App {
    @StateObject private var device = MiniToo()
    @StateObject private var library = Library()
    @StateObject private var composer = ComposerModel()
    @StateObject private var live = LiveStatus()
    @StateObject private var music = MusicRoute()

    var body: some Scene {
        WindowGroup("Tessera") {
            ContentView()
                .environmentObject(device)
                .environmentObject(library)
                .environmentObject(composer)
                .environmentObject(live)
                .environmentObject(music)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in music.stop(); MiniToo.settleBeforeExit() }
                .frame(minWidth: 1040, minHeight: 780)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Image…") { composer.choose() }.keyboardShortcut("o")
            }
            CommandMenu("Display") {
                Button("Push to Display") { composer.push(to: device) }
                    .keyboardShortcut(.return).disabled(composer.output == nil || device.busy)
                Button("Save to Library") { composer.save(to: library) }
                    .keyboardShortcut("s").disabled(composer.output == nil)
                Divider()
                Toggle("Live Claude Status", isOn: $live.enabled).keyboardShortcut("l")
                Toggle("Show Claude Sessions in the Menu Bar", isOn: $live.menuBar)
                Toggle("Show Claude Sessions on the Notch", isOn: $live.notch)
                Toggle("Choose the Session with the Joystick", isOn: $live.manual)
                Button("Next Session") { live.flip(1) }.keyboardShortcut("]").disabled(!live.manual)
                Button("Previous Session") { live.flip(-1) }.keyboardShortcut("[").disabled(!live.manual)
                Toggle("Show the Time When No Session Is Active", isOn: $live.showClock)
                Toggle("Silent Status (No LOADING)", isOn: $live.instant)
                Button("Refresh Status Pictures on the MiniToo") { live.storeFaces() }.disabled(device.busy || live.storingFaces)
                Toggle("Calm Status (Fewer Updates, No Animation)", isOn: $live.calm).disabled(live.instant)
                Toggle("Play Chrome's Sound on the MiniToo", isOn: $music.enabled).keyboardShortcut("m", modifiers: [.command, .shift])
                Menu("Preview a Status") {
                    ForEach(Activity.allCases) { act in
                        Button(act.label) { if let b = StatusArt.blob(act, title: "Preview") { device.push(b) } }
                    }
                }.disabled(device.busy)
                Divider()
                Button("Show Library Folder") { NSWorkspace.shared.open(library.folder) }
            }
        }
    }
}
