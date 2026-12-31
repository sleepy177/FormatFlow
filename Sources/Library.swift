import Foundation

/// 结果文件保存在 Documents，重启后仍然存在。
enum Library {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func store(_ source: URL, name: String? = nil, ext: String? = nil) throws -> URL {
        let base = name ?? source.deletingPathExtension().lastPathComponent
        let suffix = ext ?? source.pathExtension
        var target = folder.appendingPathComponent(base).appendingPathExtension(suffix)
        var index = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(base) \(index)").appendingPathExtension(suffix)
            index += 1
        }
        try FileManager.default.moveItem(at: source, to: target)
        return target
    }

    static func list() -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return files.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            .sorted { date($0) > date($1) }
    }
}
