import Foundation
import CoreGraphics

struct Item: Identifiable, Codable, Equatable {
    var id: String          // file name without the extension
    var name: String
    var created: Date
    var frames: Int
    var ms: Int

    var detail: String {
        frames <= 1 ? "Still" : "\(frames) frames · \(String(format: "%.1f", Double(frames * ms) / 1000)) s loop"
    }
}

/// Everything that can be pushed again later. Each item is one ready-to-send `.minitoo` file in
/// ~/Library/Application Support/Tessera/Library, plus an index that holds the display names.
/// Any `.minitoo` file dropped into that folder shows up on the next launch.
final class Library: ObservableObject {
    @Published private(set) var items: [Item] = []

    let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("index.json") }
    private var cache: [String: [CGImage]] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("Tessera/Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".minitoo") }

    private func load() {
        var known: [Item] = []
        if let d = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode([Item].self, from: d) { known = saved }
        known.removeAll { !FileManager.default.fileExists(atPath: file($0.id).path) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for n in names where n.hasSuffix(".minitoo") {
            let id = String(n.dropLast(".minitoo".count))
            guard !known.contains(where: { $0.id == id }),
                  let d = try? Data(contentsOf: file(id)), let parsed = Blob.parse(d) else { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: file(id).path)
            known.append(Item(id: id, name: id, created: (attrs?[.modificationDate] as? Date) ?? Date(), frames: parsed.frames.count, ms: parsed.ms))
            cache[id] = parsed.frames
        }
        items = known.sorted { $0.created > $1.created }
        save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: indexURL, options: .atomic) }
    }

    @discardableResult
    func add(name: String, blob: Data) -> Item? {
        guard let parsed = Blob.parse(blob) else { return nil }
        let id = UUID().uuidString
        do { try blob.write(to: file(id), options: .atomic) } catch { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = Item(id: id, name: clean.isEmpty ? "Untitled" : clean, created: Date(), frames: parsed.frames.count, ms: parsed.ms)
        cache[id] = parsed.frames
        items.insert(item, at: 0)
        save()
        return item
    }

    func blob(_ item: Item) -> Data? { try? Data(contentsOf: file(item.id)) }

    func frames(_ item: Item) -> [CGImage] {
        if let f = cache[item.id] { return f }
        let f = blob(item).flatMap { Blob.parse($0) }?.frames ?? []
        cache[item.id] = f
        return f
    }

    func rename(_ item: Item, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = items.firstIndex(of: item) else { return }
        items[i].name = clean
        save()
    }

    func delete(_ item: Item) {
        try? FileManager.default.removeItem(at: file(item.id))
        cache[item.id] = nil
        items.removeAll { $0.id == item.id }
        save()
    }
}
