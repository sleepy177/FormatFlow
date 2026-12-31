import Foundation
import UniformTypeIdentifiers

/// 在设备本地解析公开分享链接。不登录、不绕过 DRM。
struct MediaCandidate {
    var url: URL
    var headers: [String: String] = [:]
    var title: String = "媒体"
    var watermarked = false
    /// 带水印的备用地址，只在无水印地址下载失败时使用。
    var fallback: URL? = nil
}

enum LinkError: LocalizedError {
    case noLink, youtube, noMedia, streamingOnly, tooLarge
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .noLink: return "没有在内容中找到链接"
        case .youtube: return "暂不支持 YouTube 链接"
        case .noMedia: return "没有找到可下载的视频。可能需要登录、是图文内容，或平台页面已改版。"
        case .streamingOnly: return "此链接是分段流媒体（m3u8），暂不支持下载"
        case .tooLarge: return "文件超过 1 GB，已取消"
        case .http(let code): return "服务器返回错误 \(code)"
        }
    }
}

enum LinkResolver {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// 从整段分享文案中提取第一个链接，并把 http 升级为 https。
    static func firstURL(in text: String) -> URL? {
        let pattern = #"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+"#
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var string = String(text[range])
        while let last = string.last, ".,;:!?)]'".contains(last) { string.removeLast() }
        guard var parts = URLComponents(string: string) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    static func matches(_ url: URL, _ domains: [String]) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func platform(of text: String) -> String {
        guard let url = firstURL(in: text) else { return "支持哔哩哔哩、抖音、小红书和视频直链" }
        if matches(url, ["douyin.com", "iesdouyin.com"]) { return "抖音" }
        if matches(url, ["xiaohongshu.com", "xhslink.com"]) { return "小红书" }
        if matches(url, ["bilibili.com", "b23.tv"]) { return "哔哩哔哩" }
        return "网页或直链"
    }

    static func resolve(_ text: String) async throws -> [MediaCandidate] {
        guard let url = firstURL(in: text) else { throw LinkError.noLink }
        if matches(url, ["youtube.com", "youtu.be"]) { throw LinkError.youtube }
        let page = try await load(url)
        let final = page.url
        if isMedia(page.mime, final) {
            return [MediaCandidate(url: final, title: final.deletingPathExtension().lastPathComponent)]
        }
        if matches(final, ["bilibili.com"]) { return [try await bilibili(final)] }
        if matches(final, ["douyin.com", "iesdouyin.com"]) { return try await douyin(final) }
        if matches(final, ["xiaohongshu.com"]) { return try await xiaohongshu(final) }
        return [try webPage(page.text, base: final)]
    }

    static func isMedia(_ mime: String, _ url: URL) -> Bool {
        if ["video/", "audio/", "image/"].contains(where: { mime.hasPrefix($0) }) { return true }
        return mime == "application/octet-stream" && ["mp4", "mov", "m4v", "m4a", "mp3"].contains(url.pathExtension.lowercased())
    }

    /// 只读取网页或 JSON 的正文；媒体文件只看响应头，留给下载器处理。
    private static func load(_ url: URL, headers: [String: String] = [:]) async throws -> (url: URL, mime: String, text: String) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, let final = http.url else { throw LinkError.noMedia }
        guard (200..<300).contains(http.statusCode) else { throw LinkError.http(http.statusCode) }
        let mime = http.mimeType?.lowercased() ?? ""
        guard mime.hasPrefix("text/") || mime.contains("json") else { return (final, mime, "") }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= 6_000_000 { break }
        }
        return (final, mime, String(decoding: data, as: UTF8.self))
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    /// 还原网页内嵌 JSON 字符串里的 \u002F 等转义。
    private static func unescape(_ value: String) -> String {
        let quoted = Data(("\"" + value + "\"").utf8)
        let decoded = (try? JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed)) as? String
        return (decoded ?? value).replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func json(_ address: String, headers: [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: address) else { throw LinkError.noMedia }
        let page = try await load(url, headers: headers)
        guard let object = try JSONSerialization.jsonObject(with: Data(page.text.utf8)) as? [String: Any],
              let data = object["data"] as? [String: Any] else { throw LinkError.noMedia }
        return data
    }

    private static func bilibili(_ url: URL) async throws -> MediaCandidate {
        guard let id = capture(#"/video/(BV[0-9A-Za-z]{10})"#, in: url.path) else { throw LinkError.noMedia }
        let headers = ["Referer": "https://www.bilibili.com/", "User-Agent": userAgent]
        let info = try await json("https://api.bilibili.com/x/web-interface/view?bvid=\(id)", headers: headers)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let number = Int(items?.first(where: { $0.name == "p" })?.value ?? "") ?? 1
        guard let pages = info["pages"] as? [[String: Any]], !pages.isEmpty,
              let cid = (pages[min(max(number, 1), pages.count) - 1]["cid"] as? NSNumber)?.int64Value else { throw LinkError.noMedia }
        let play = try await json("https://api.bilibili.com/x/player/playurl?bvid=\(id)&cid=\(cid)&qn=64&fnval=1&platform=html5&high_quality=1", headers: headers)
        guard let list = play["durl"] as? [[String: Any]], list.count == 1,
              let address = list[0]["url"] as? String, let media = secure(address) else { throw LinkError.noMedia }
        return MediaCandidate(url: media, headers: headers, title: info["title"] as? String ?? id)
    }

    private static func douyin(_ url: URL) async throws -> [MediaCandidate] {
        guard let id = capture(#"(?:video/|note/|slides/|modal_id=)(\d{8,})"#, in: url.absoluteString),
              let share = URL(string: "https://www.iesdouyin.com/share/\(url.path.contains("/note/") ? "note" : "video")/\(id)/") else { throw LinkError.noMedia }
        let page = try await load(share)
        guard let raw = capture(#"(?s)window\._ROUTER_DATA\s*=\s*(\{.*?\})\s*</script>"#, in: page.text),
              let root = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
              let item = find("item_list", in: root)?.first as? [String: Any] else { throw LinkError.noMedia }
        let headers = ["Referer": "https://www.douyin.com/"]
        let title = "抖音 " + id
        // 图文：images[].url_list 是无水印原图。
        if let images = item["images"] as? [[String: Any]], !images.isEmpty {
            let list = images.compactMap { image -> MediaCandidate? in
                guard let address = (image["url_list"] as? [String])?.first, let media = secure(address) else { return nil }
                return MediaCandidate(url: media, headers: headers, title: title)
            }
            guard !list.isEmpty else { throw LinkError.noMedia }
            return list
        }
        guard let video = item["video"] as? [String: Any],
              let play = video["play_addr"] as? [String: Any],
              let address = (play["url_list"] as? [String])?.first,
              let original = secure(address),
              let clean = secure(address.replacingOccurrences(of: "/playwm/", with: "/play/")) else { throw LinkError.noMedia }
        let changed = clean != original
        return [MediaCandidate(url: clean, headers: headers, title: title, fallback: changed ? original : nil)]
    }

    /// 在嵌套 JSON 中查找第一个指定名称的数组。
    private static func find(_ key: String, in value: Any) -> [Any]? {
        if let object = value as? [String: Any] {
            if let list = object[key] as? [Any], !list.isEmpty { return list }
            for child in object.values { if let found = find(key, in: child) { return found } }
        } else if let list = value as? [Any] {
            for child in list { if let found = find(key, in: child) { return found } }
        }
        return nil
    }

    /// 视频用 originVideoKey 取原片，图片用文件标识取原图，两者都不带平台水印。
    private static func xiaohongshu(_ url: URL) async throws -> [MediaCandidate] {
        let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        let page = try await load(url, headers: ["User-Agent": desktop])
        let html = page.text
        let headers = ["Referer": "https://www.xiaohongshu.com/"]
        let title = capture(#"<title[^>]*>([^<]+)</title>"#, in: html) ?? "小红书"
        if let raw = capture(#""originVideoKey"\s*:\s*"([^"]+)""#, in: html),
           let media = URL(string: "https://sns-video-bd.xhscdn.com/" + unescape(raw)) {
            return [MediaCandidate(url: media, headers: headers, title: title)]
        }
        if html.contains("\"masterUrl\"") {
            var item = try webPage(html, base: page.url)
            item.watermarked = true
            return [item]
        }
        guard let block = capture(#"(?s)"imageList"\s*:\s*(\[.*?\])\s*,\s*"(?:video|tagList|atUserList|interactInfo|lastUpdateTime|time|user|shareInfo)""#, in: html),
              let list = try? JSONSerialization.jsonObject(with: Data(block.replacingOccurrences(of: ":undefined", with: ":null").utf8)) as? [[String: Any]] else {
            var item = try webPage(try await load(url).text, base: page.url)
            item.watermarked = true
            return [item]
        }
        let images = list.compactMap { image -> MediaCandidate? in
            guard let address = (image["urlDefault"] as? String) ?? (image["url"] as? String),
                  let source = URL(string: address) else { return nil }
            var parts = source.pathComponents.filter { $0 != "/" }
            // 路径前两段是日期和签名，其后才是图片标识。
            if parts.count > 2, parts[0].count == 12, Int(parts[0]) != nil { parts.removeFirst(2) }
            let token = parts.joined(separator: "/").components(separatedBy: "!")[0]
            guard let media = URL(string: "https://ci.xiaohongshu.com/\(token)?imageView2/format/jpeg") else { return nil }
            return MediaCandidate(url: media, headers: headers, title: title, fallback: secure(address))
        }
        guard !images.isEmpty else { throw LinkError.noMedia }
        return images
    }

    /// 小红书和普通网页：读取页面公开声明的视频地址。
    private static func webPage(_ html: String, base: URL) throws -> MediaCandidate {
        let patterns = [
            #""masterUrl"\s*:\s*"([^"]+)""#,
            #"<meta[^>]+(?:property|name)=["']og:video(?::secure_url|:url)?["'][^>]+content=["']([^"']+)["']"#,
            #"<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']og:video(?::secure_url|:url)?["']"#,
            #"<(?:video|source)[^>]+src=["']([^"']+)["']"#
        ]
        let title = capture(#"<title[^>]*>([^<]+)</title>"#, in: html) ?? "网页视频"
        for pattern in patterns {
            guard let raw = capture(pattern, in: html),
                  let link = URL(string: unescape(raw), relativeTo: base),
                  let media = secure(link.absoluteString) else { continue }
            if media.pathExtension.lowercased() == "m3u8" { throw LinkError.streamingOnly }
            return MediaCandidate(url: media, headers: ["Referer": base.absoluteString], title: title)
        }
        throw LinkError.noMedia
    }

    private static func secure(_ address: String) -> URL? {
        guard var parts = URLComponents(string: address), parts.host != nil else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    static let sizeLimit: Int64 = 1_073_741_824

    static func download(_ media: MediaCandidate, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, Bool) {
        do { return (try await fetch(media, progress: progress), media.watermarked) }
        catch {
            guard !Task.isCancelled, let spare = media.fallback else { throw error }
            var other = media
            other.url = spare
            return (try await fetch(other, progress: progress), true)
        }
    }

    private static func fetch(_ media: MediaCandidate, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var request = URLRequest(url: media.url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        media.headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let observer = DownloadObserver(progress)
        let temp: URL
        let response: URLResponse
        do { (temp, response) = try await URLSession.shared.download(for: request, delegate: observer) }
        catch {
            if observer.exceeded { throw LinkError.tooLarge }
            throw error
        }
        guard let http = response as? HTTPURLResponse else { throw LinkError.noMedia }
        guard (200..<300).contains(http.statusCode) else { throw LinkError.http(http.statusCode) }
        let mime = http.mimeType?.lowercased() ?? ""
        let final = http.url ?? media.url
        guard isMedia(mime, final) else { throw LinkError.noMedia }
        let ext = mime == "application/octet-stream"
            ? final.pathExtension.lowercased()
            : UTType(mimeType: mime)?.preferredFilenameExtension ?? final.pathExtension.lowercased()
        let banned = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.newlines)
        let cleaned = media.title.components(separatedBy: banned).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return try Library.store(temp, name: String((cleaned.isEmpty ? "媒体" : cleaned).prefix(60)), ext: ext.isEmpty ? "mp4" : ext)
    }
}

final class DownloadObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?
    private(set) var exceeded = false
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [weak self, weak task] progress, _ in
            guard let self, let task else { return }
            if task.countOfBytesReceived > LinkResolver.sizeLimit { self.exceeded = true; task.cancel() }
            self.report(progress.fractionCompleted)
        }
    }
}
