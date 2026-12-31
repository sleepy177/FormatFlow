import Foundation
import ZIPFoundation
import UIKit

enum StructuredEngine {
    static func routes(_ ext: String) -> [String] {
        switch ext {
        case "csv": return ["tsv"]
        case "tsv": return ["csv"]
        case "xlsx": return ["csv","tsv","txt"]
        case "ods","pptx","odp","epub","docx","odt": return ["txt"]
        case "txt","md": return ["pdf"]
        default: return []
        }
    }
    static func convert(_ url: URL, to dest: URL) throws {
        let ext = url.pathExtension.lowercased()
        if ext == "xlsx" && ["csv","tsv"].contains(dest.pathExtension) {
            try SpreadsheetEngine.export(url, to: dest)
            return
        }
        if ext == "csv" || ext == "tsv" {
            let input = try readText(url)
            let rows = try parse(input, separator: ext == "csv" ? "," : "\t")
            let sep = dest.pathExtension == "csv" ? "," : "\t"
            let result = rows.map { row in row.map { field in
                if field.contains(sep) || field.contains("\"") || field.contains("\n") || field.contains("\r") {
                    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return field
            }.joined(separator: sep) }.joined(separator: "\r\n")
            try result.write(to: dest, atomically: true, encoding: .utf8)
            return
        }
        if ext == "txt" || ext == "md" {
            let string = try readText(url)
            let font = UIFont.systemFont(ofSize: 12)
            let storage = NSTextStorage(string: string, attributes: [.font: font])
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
            try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: dest) { context in
                var offset = 0
                repeat {
                    let container = NSTextContainer(size: CGSize(width: 523, height: 770))
                    layout.addTextContainer(container)
                    let range = layout.glyphRange(for: container)
                    context.beginPage()
                    layout.drawBackground(forGlyphRange: range, at: CGPoint(x: 36, y: 36))
                    layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: 36, y: 36))
                    offset = NSMaxRange(range)
                    if range.length == 0 { break }
                } while offset < layout.numberOfGlyphs
            }
            return
        }
        let archive = try Archive(url: url, accessMode: .read)
        let entries = archive.filter { entry in
            let p = entry.path
            switch ext {
            case "pptx": return p.hasPrefix("ppt/slides/slide") && p.hasSuffix(".xml")
            case "docx": return p == "word/document.xml"
            case "xlsx": return p == "xl/sharedStrings.xml" || (p.hasPrefix("xl/worksheets/sheet") && p.hasSuffix(".xml"))
            case "ods","odp","odt": return p == "content.xml"
            case "epub": return p.hasSuffix(".xhtml") || p.hasSuffix(".html")
            default: return false
            }
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var sections: [String] = []
        var total = 0
        for entry in entries {
            guard entry.uncompressedSize <= 16_000_000 else { throw Engine.Failure.unsupported }
            var data = Data()
            _ = try archive.extract(entry) { chunk in
                total += chunk.count
                guard total <= 64_000_000 else { throw Engine.Failure.unsupported }
                data.append(chunk)
            }
            let reader = TextReader()
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = reader
            guard parser.parse() else { throw Engine.Failure.unsupported }
            sections.append(reader.text)
        }
        guard !sections.isEmpty else { throw Engine.Failure.unsupported }
        try sections.joined(separator: "\n\n").write(to: dest, atomically: true, encoding: .utf8)
    }
    /// 兼容 UTF-8（含 BOM）、UTF-16（含 BOM）和中文常见的 GB18030。
    static func readText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard var text = utf16 ? String(data: data, encoding: .utf16)
            : String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb) else { throw Engine.Failure.unsupported }
        if text.hasPrefix("\u{FEFF}") { text.unicodeScalars.removeFirst() }
        return text
    }
    static func parse(_ input: String, separator: Character) throws -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var iterator = Array(input).makeIterator()
        var next = iterator.next()
        while let c = next {
            next = iterator.next()
            if c == "\"" {
                if quoted && next == "\"" { field.append(c); next = iterator.next() }
                else { quoted.toggle() }
            } else if !quoted && c == separator { row.append(field); field = "" }
            else if !quoted && (c == "\n" || c == "\r" || c == "\r\n") {
                row.append(field); rows.append(row); row = []; field = ""
                if c == "\r" && next == "\n" { next = iterator.next() }
            } else { field.append(c) }
        }
        guard !quoted else { throw Engine.Failure.unsupported }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
    final class TextReader: NSObject, XMLParserDelegate {
        var text = ""
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if ["p","a:p","w:p","text:p","row","tr","v","t","h1","h2"].contains(elementName) { text += "\n" }
        }
    }
}
