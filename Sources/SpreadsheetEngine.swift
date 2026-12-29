import Foundation
import ZIPFoundation

enum SpreadsheetEngine {
    static func export(_ source: URL, to destination: URL) throws {
        let archive = try Archive(url: source, accessMode: .read)
        func read(_ entry: Entry, delegate: XMLParserDelegate) throws {
            guard entry.uncompressedSize <= 16_000_000 else { throw Engine.Failure.unsupported }
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            guard parser.parse() else { throw Engine.Failure.unsupported }
        }
        let strings = SharedStrings()
        if let entry = archive["xl/sharedStrings.xml"] { try read(entry, delegate: strings) }
        let sheets = archive.filter { $0.path.hasPrefix("xl/worksheets/sheet") && $0.path.hasSuffix(".xml") }
        guard sheets.count == 1, let sheet = sheets.first else { throw Engine.Failure.unsupported }
        let reader = Cells(strings.values)
        try read(sheet, delegate: reader)
        guard !reader.invalid else { throw Engine.Failure.unsupported }
        let separator = destination.pathExtension == "tsv" ? "\t" : ","
        let result = reader.rows.map { row in row.map { value in
            "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: separator) }.joined(separator: "\r\n")
        try result.write(to: destination, atomically: true, encoding: .utf8)
    }
    final class SharedStrings: NSObject, XMLParserDelegate {
        var values: [String] = []
        var value = "", reading = false
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String]) {
            if elementName == "si" { value = "" }
            if elementName == "t" { reading = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if reading { value += string } }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if elementName == "t" { reading = false }
            if elementName == "si" { values.append(value) }
        }
    }
    final class Cells: NSObject, XMLParserDelegate {
        let strings: [String]
        var rows: [[String]] = [], row: [String] = []
        var value = "", type = "", reading = false, column = 0, invalid = false
        init(_ strings: [String]) { self.strings = strings }
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String]) {
            if elementName == "row" {
                row = []
                if let number = Int(attributes["r"] ?? ""), number > rows.count + 1 {
                    if number > 100000 { invalid = true; parser.abortParsing(); return }
                    while rows.count < number - 1 { rows.append([]) }
                }
            }
            if elementName == "c" {
                value = ""; type = attributes["t"] ?? ""
                column = 0
                for scalar in (attributes["r"] ?? "").unicodeScalars {
                    guard (65...90).contains(scalar.value) else { break }
                    column = column * 26 + Int(scalar.value - 64)
                    if column > 16384 { invalid = true; parser.abortParsing(); return }
                }
                column = max(0, column - 1)
            }
            if elementName == "v" || elementName == "t" { reading = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if reading { value += string } }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if elementName == "v" || elementName == "t" { reading = false }
            if elementName == "c" {
                if type == "s" {
                    guard let index = Int(value), strings.indices.contains(index) else { invalid = true; parser.abortParsing(); return }
                    value = strings[index]
                }
                if column < row.count { invalid = true; parser.abortParsing(); return }
                while row.count < column { row.append("") }
                row.append(value)
            }
            if elementName == "row" { rows.append(row) }
        }
    }
}
