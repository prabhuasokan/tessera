import SwiftUI
import Combine
import UniformTypeIdentifiers

// MARK: - palette (shared with Kinema)

enum Ink {
    static let bg0 = Color(red: 0.04, green: 0.05, blue: 0.09)
    static let bg1 = Color(red: 0.07, green: 0.06, blue: 0.14)
    static let mint = Color(red: 0.36, green: 0.96, blue: 0.78)
    static let violet = Color(red: 0.62, green: 0.48, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.74, blue: 0.33)
    static let rose = Color(red: 1.0, green: 0.42, blue: 0.52)
    static let dim = Color.white.opacity(0.55)
}

struct Panel<Content: View>: View {
    var title: String; var symbol: String; var tint: Color = Ink.mint
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 12, weight: .semibold))
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(1.2).foregroundStyle(Ink.dim)
                Spacer()
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.09)))
    }
}

struct Pill: View {
    var text: String; var tint: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6).shadow(color: tint, radius: 3)
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

struct Glass: ButtonStyle {
    var tint: Color; var filled = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 13).padding(.vertical, 7)
            .foregroundStyle(filled ? Color.black : tint)
            .background(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.14)), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(filled ? 0 : 0.35)))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
    }
}

/// A 160×128 picture drawn with hard pixel edges, playing if it has more than one frame.
struct ScreenImage: View {
    var frames: [CGImage]; var ms: Int = 500
    var body: some View {
        if frames.count > 1 {
            let step = Double(max(ms, 20)) / 1000
            TimelineView(.periodic(from: .now, by: step)) { t in
                picture(frames[Int(t.date.timeIntervalSinceReferenceDate / step) % frames.count])
            }
        } else if let f = frames.first {
            picture(f)
        } else {
            Rectangle().fill(.black).aspectRatio(160.0 / 128.0, contentMode: .fit)
        }
    }
    private func picture(_ cg: CGImage) -> some View {
        Image(decorative: cg, scale: 1).interpolation(.none).resizable().aspectRatio(160.0 / 128.0, contentMode: .fit)
    }
}

// MARK: - composer state

final class ComposerModel: ObservableObject {
    @Published var source: CGImage?
    @Published var name = ""
    @Published var settings = PixelSettings() { didSet { if settings != oldValue { render() } } }
    @Published private(set) var output: CGImage?
    @Published var note: String?

    func load(_ url: URL) {
        guard let img = Pixelator.load(url) else { note = "That file isn't a picture Tessera can read."; return }
        name = url.deletingPathExtension().lastPathComponent
        adopt(img)
    }

    func load(_ data: Data) {
        guard let img = Pixelator.load(data) else { note = "That isn't a picture Tessera can read."; return }
        if name.isEmpty { name = "Dropped image" }
        adopt(img)
    }

    private func adopt(_ img: CGImage) {
        source = img
        note = nil
        render()
    }

    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let url = p.url { load(url) }
    }

    func clear() { source = nil; output = nil; name = ""; note = nil }

    private func render() {
        guard let s = source else { output = nil; return }
        output = Pixelator.render(s, settings)
    }

    func push(to device: MiniToo) {
        guard let o = output, let blob = Blob.make(frames: [o]) else { return }
        note = nil
        device.push(blob)
    }

    func save(to library: Library) {
        guard let o = output, let blob = Blob.make(frames: [o]) else { return }
        note = library.add(name: name, blob: blob) != nil ? "Saved “\(name.isEmpty ? "Untitled" : name)” to the library" : "Couldn't save to the library."
    }
}

// MARK: - root

struct ContentView: View {
    @EnvironmentObject var device: MiniToo
    @EnvironmentObject var composer: ComposerModel
    @EnvironmentObject var live: LiveStatus
    @EnvironmentObject var music: MusicRoute
    private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Ink.bg0, Ink.bg1], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            Circle().fill(Ink.violet.opacity(0.16)).frame(width: 520).blur(radius: 140).offset(x: 420, y: -260)
            Circle().fill(Ink.mint.opacity(0.10)).frame(width: 460).blur(radius: 150).offset(x: -420, y: 300)

            VStack(spacing: 14) {
                header
                HStack(alignment: .top, spacing: 14) {
                    Composer()
                    VStack(spacing: 14) {
                        MirrorPanel().frame(height: 214)
                        LibraryPanel()
                        SessionsPanel().frame(height: 176)
                    }
                    .frame(width: 380)
                }
                footer
            }
            .padding(18)
        }
        .foregroundStyle(.white)
        .onAppear {
            device.refresh(); live.start(device: device); music.start()
            let stick = Joystick()
            stick.address = { [weak device] in device?.address }
            stick.onFlick = { [weak live] step in live?.flip(step) }
            stick.start()
        }
        .onReceive(tick) { _ in device.refresh() }
    }

    var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.grid.3x3.fill").font(.system(size: 20))
                .foregroundStyle(LinearGradient(colors: [Ink.mint, Ink.violet], startPoint: .top, endPoint: .bottom))
            Text("Tessera").font(.system(size: 20, weight: .bold, design: .rounded))
            statusPill
            Spacer()
            if let p = device.progress {
                Text(device.status ?? "Sending…").font(.system(size: 12)).foregroundStyle(Ink.dim)
                ProgressView(value: p).progressViewStyle(.linear).tint(Ink.mint).frame(width: 160)
                Text("\(Int(p * 100))%").font(.system(size: 12)).foregroundStyle(Ink.dim).monospacedDigit().frame(width: 36, alignment: .trailing)
            }
            HStack(spacing: 6) {
                Image(systemName: "sun.min.fill").font(.system(size: 11)).foregroundStyle(Ink.dim)
                Slider(value: $device.brightness, in: 0...100, step: 1).tint(Ink.amber).controlSize(.small).frame(width: 120)
                Image(systemName: "sun.max.fill").font(.system(size: 13)).foregroundStyle(Ink.amber)
                Text("\(Int(device.brightness))").font(.system(size: 11)).monospacedDigit().foregroundStyle(Ink.dim).frame(width: 24, alignment: .trailing)
            }
            .disabled(device.link == .notPaired)
            .help("MiniToo screen brightness")
            .padding(.trailing, 6)
            HStack(spacing: 6) {
                Image(systemName: music.playing ? "speaker.wave.2.fill" : "music.note").font(.system(size: 12))
                    .foregroundStyle(music.playing ? Ink.violet : Ink.dim).frame(width: 18)
                Toggle(isOn: $music.enabled) { Text("Music").font(.system(size: 12, weight: .medium)) }
                    .toggleStyle(.switch).controlSize(.small).tint(Ink.violet)
                if music.enabled {
                    Slider(value: $music.volume, in: 0...1).tint(Ink.violet).controlSize(.small).frame(width: 70)
                }
            }
            .help(music.enabled
                  ? "Chrome's sound plays on the MiniToo; everything else stays on your Mac's speakers. The slider is the music volume. \(music.note)"
                  : "Play Chrome's sound (YouTube Music) on the MiniToo while everything else stays on your Mac's speakers.")
            .padding(.trailing, 6)
            Toggle(isOn: $live.enabled) { Text("Live Claude status").font(.system(size: 12, weight: .medium)) }
                .toggleStyle(.switch).controlSize(.small).tint(Ink.mint)
                .help("Show what your Claude sessions are doing on the MiniToo. While this is on, Tessera keeps hold of the MiniToo's control channel.")
        }
        .frame(height: 30)
    }

    @ViewBuilder var statusPill: some View {
        switch device.link {
        case .ready: Pill(text: "\(device.deviceName) · connected", tint: Ink.mint)
        case .disconnected: Pill(text: "\(device.deviceName) · not connected", tint: Ink.amber)
        case .notPaired: Pill(text: "No MiniToo paired", tint: Ink.rose)
        case .unknown: Pill(text: "Looking for MiniToo…", tint: Ink.dim)
        }
    }

    var footer: some View {
        HStack(spacing: 6) {
            if let e = device.lastError ?? music.problem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.amber)
                Text(e).textSelection(.enabled)
            } else if let n = composer.note {
                Image(systemName: "info.circle.fill").foregroundStyle(Ink.violet)
                Text(n)
            } else if !device.busy, let s = device.status {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.mint)
                Text(s)
            }
            Spacer()
            Text("Only one controller at a time: close the Divoom phone app while pushing.").foregroundStyle(Ink.dim)
        }
        .font(.system(size: 11)).lineLimit(1).frame(height: 16)
    }
}

// MARK: - composer

struct Composer: View {
    @EnvironmentObject var model: ComposerModel
    @EnvironmentObject var device: MiniToo
    @EnvironmentObject var library: Library
    @State private var hovering = false

    var body: some View {
        Panel(title: "Compose", symbol: "wand.and.stars", tint: Ink.violet) {
            stage
            if model.source != nil { controls }
            HStack(spacing: 8) {
                Button { model.choose() } label: { Label(model.source == nil ? "Choose image…" : "Replace…", systemImage: "photo") }
                    .buttonStyle(Glass(tint: Ink.violet))
                if model.source != nil {
                    Button { model.clear() } label: { Label("Clear", systemImage: "xmark") }.buttonStyle(Glass(tint: Ink.dim))
                }
                Spacer(minLength: 0)
                Button { model.save(to: library) } label: { Label("Save to library", systemImage: "tray.and.arrow.down") }
                    .buttonStyle(Glass(tint: Ink.violet)).disabled(model.output == nil)
                Button { model.push(to: device) } label: { Label("Push to display", systemImage: "arrow.up.forward.app.fill") }
                    .buttonStyle(Glass(tint: Ink.mint, filled: true)).disabled(model.output == nil || device.busy)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $hovering) { providers in
            guard let p = providers.first else { return false }
            if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.load(url) } }
                }
            } else {
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data { DispatchQueue.main.async { model.load(data) } }
                }
            }
            return true
        }
    }

    /// The MiniToo's screen, at whatever size the window allows.
    var stage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.45))
            if let out = model.output {
                ScreenImage(frames: [out])
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.14)))
                    .shadow(color: Ink.violet.opacity(0.35), radius: 28)
                    .padding(22)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 34, weight: .light))
                        .foregroundStyle(hovering ? Ink.mint : Ink.dim)
                    Text("Drop a picture here").font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text("Tessera turns it into 160 × 128 pixel art for the MiniToo").font(.system(size: 12)).foregroundStyle(Ink.dim)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(hovering ? Ink.mint : .white.opacity(model.output == nil ? 0.18 : 0.06),
                          style: StrokeStyle(lineWidth: hovering ? 2 : 1, dash: model.output == nil ? [6, 5] : [])))
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                row("Style") {
                    Picker("", selection: $model.settings.style) { ForEach(PixelStyle.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
                row("Framing") {
                    Picker("", selection: $model.settings.fit) { ForEach(FitMode.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 110)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 14) {
                row("Colours") {
                    Slider(value: $model.settings.colors, in: 4...64, step: 1).tint(Ink.violet).frame(width: 150)
                    Text("\(Int(model.settings.colors))").font(.system(size: 11)).monospacedDigit().foregroundStyle(Ink.dim).frame(width: 20, alignment: .trailing)
                }
                if model.settings.fit == .fill {
                    row("Position") {
                        Slider(value: $model.settings.focus, in: 0...1).tint(Ink.violet).frame(width: 130)
                    }
                }
                if model.settings.style != .line {
                    row("Vivid") {
                        Slider(value: $model.settings.vivid, in: 0...2).tint(Ink.violet).frame(width: 100)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Text("Name").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.dim)
                TextField("Untitled", text: $model.name).textFieldStyle(.plain).font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.dim)
            content()
        }
    }
}

// MARK: - library

struct LibraryPanel: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var device: MiniToo
    @State private var selected: String?
    @State private var renaming: Item?
    @State private var newName = ""
    @State private var deleting: Item?

    private var selection: Item? { library.items.first { $0.id == selected } }

    var body: some View {
        Panel(title: "Library · \(library.items.count)", symbol: "square.stack.3d.up.fill", tint: Ink.mint) {
            if library.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 28, weight: .light)).foregroundStyle(Ink.dim)
                    Text("Nothing saved yet").font(.system(size: 13, weight: .semibold))
                    Text("Pictures you save show up here, ready to push again.").font(.system(size: 11)).foregroundStyle(Ink.dim).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(library.items) { item in
                            ItemCard(item: item, frames: library.frames(item), selected: selected == item.id, canPush: !device.busy) { push(item) }
                                .onTapGesture(count: 2) { selected = item.id; push(item) }
                                .onTapGesture { selected = item.id }
                                .contextMenu {
                                    Button("Push to Display") { push(item) }.disabled(device.busy)
                                    Button("Rename…") { newName = item.name; renaming = item }
                                    Divider()
                                    Button("Delete…", role: .destructive) { deleting = item }
                                }
                        }
                    }
                    .padding(.trailing, 4)
                }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(selection?.name ?? "Pick something to push").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(selection?.detail ?? "Double-click a tile to push it straight away").font(.system(size: 10)).foregroundStyle(Ink.dim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { if let s = selection { push(s) } } label: { Label("Push", systemImage: "arrow.up.forward.app.fill") }
                        .buttonStyle(Glass(tint: Ink.mint, filled: true)).disabled(selection == nil || device.busy)
                }
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { if let r = renaming { library.rename(r, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let d = deleting { if selected == d.id { selected = nil }; library.delete(d) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("This removes it from the library for good. Whatever is on the MiniToo's screen stays there.")
        }
    }

    private func push(_ item: Item) {
        guard !device.busy, let blob = library.blob(item) else { return }
        selected = item.id
        device.push(blob)
    }
}

struct ItemCard: View {
    var item: Item; var frames: [CGImage]; var selected: Bool; var canPush: Bool
    var push: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ScreenImage(frames: frames, ms: item.ms)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if hover && canPush {
                        Button(action: push) { Image(systemName: "arrow.up.forward.app.fill").font(.system(size: 13, weight: .semibold)) }
                            .buttonStyle(.plain).foregroundStyle(.black).padding(7)
                            .background(Ink.mint, in: Circle()).shadow(color: Ink.mint.opacity(0.6), radius: 6).padding(6)
                            .help("Push to the display")
                    }
                }
                .overlay(alignment: .topLeading) {
                    if item.frames > 1 {
                        Image(systemName: "play.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                            .padding(5).background(.black.opacity(0.55), in: Circle()).padding(5)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(item.detail).font(.system(size: 10)).foregroundStyle(Ink.dim).lineLimit(1)
            }
        }
        .padding(8)
        .background(.white.opacity(selected ? 0.09 : (hover ? 0.07 : 0.04)), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(selected ? Ink.mint : .white.opacity(0.08), lineWidth: selected ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

// MARK: - Claude sessions

/// A live copy of what Tessera last put on the MiniToo's screen.
struct MirrorPanel: View {
    @EnvironmentObject var device: MiniToo

    var body: some View {
        Panel(title: "On the MiniToo", symbol: "display", tint: Ink.violet) {
            HStack(alignment: .center, spacing: 14) {
                ScreenImage(frames: device.mirror, ms: device.mirrorMS)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
                    .frame(width: 190)
                VStack(alignment: .leading, spacing: 6) {
                    Text(device.mirror.isEmpty ? "Nothing sent yet" : device.mirrorLabel)
                        .font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text("What Tessera last sent. Changes made on the MiniToo itself don't show here.")
                        .font(.system(size: 10)).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

struct SessionsPanel: View {
    @EnvironmentObject var live: LiveStatus

    var body: some View {
        Panel(title: "Claude sessions", symbol: "bolt.horizontal.circle.fill", tint: Ink.amber) {
            if live.sessions.isEmpty {
                Text(live.enabled ? "Nothing yet. A session shows up here, and on the MiniToo, as soon as it does something."
                                  : "Live status is off. Turn it on to show what your Claude sessions are doing.")
                    .font(.system(size: 11)).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(live.sessions) { s in
                            let t = s.activity.tint, tint = Color(red: t.r / 255, green: t.g / 255, blue: t.b / 255)
                            HStack(spacing: 8) {
                                Circle().fill(tint).frame(width: 7, height: 7).shadow(color: tint, radius: 3)
                                Text(s.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                if live.showing == s.id && live.enabled {
                                    Image(systemName: "display").font(.system(size: 9)).foregroundStyle(Ink.mint).help("On the MiniToo now")
                                }
                                Spacer(minLength: 4)
                                Text(s.activity.label).font(.system(size: 11)).foregroundStyle(tint).lineLimit(1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
            }
        }
    }
}
