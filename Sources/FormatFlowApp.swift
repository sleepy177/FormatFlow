import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import AVFoundation
import PDFKit
import UIKit

@main struct FormatFlowApp: App {
    var body: some Scene { WindowGroup { Home().tint(Theme.accent) } }
}
struct Home: View {
    @Namespace private var categoryTransition
    @State private var source: URL?
    @State private var selectedFormat: String?
    @State private var pendingDeletion: [URL] = []
    @State private var fileError: String?
    @State private var confirmingDeletion = false
    @State private var categoryTypes: [UTType] = [.item]
    @State private var results: [URL] = Library.list()
    @State private var output: URL?
    @State private var importing = false
    @State private var busy = false
    @State private var message = ""
    var body: some View {
        TabView {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: LayoutMetrics.sectionGap) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: LayoutMetrics.gap)], spacing: LayoutMetrics.gap) {
                            ForEach(FileCategory.allCases, id: \.self) { category in
                                NavigationLink {
                                    CategoryDetail(category: category, source: source, output: output, busy: busy, message: message, onConvert: convert) {
                                        guard !busy else { return }; categoryTypes = category.types; importing = true
                                    }
                                    .navigationTransition(.zoom(sourceID: category.rawValue, in: categoryTransition))
                                } label: {
                                    VStack(alignment: .leading, spacing: 12) {
                                        Image(systemName: category.icon)
                                            .font(.title2.weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                            .frame(width: LayoutMetrics.iconSize, height: LayoutMetrics.iconSize, alignment: .center)
                                            .accessibilityHidden(true)
                                        Text(category.rawValue).font(.headline)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                                    .padding(LayoutMetrics.cardInset)
                                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: LayoutMetrics.cardShape)
                                    .overlay(LayoutMetrics.cardShape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                    .contentShape(LayoutMetrics.cardShape)
                                }.buttonStyle(.plain)
                                .matchedTransitionSource(id: category.rawValue, in: categoryTransition)
                            }
                        }
                        if let source {
                            Text(source.lastPathComponent).font(.headline)
                            ForEach(Engine.routes(source), id: \.self) { format in
                                Button { selectedFormat = format } label: {
                                    HStack { Text("转为 " + format.uppercased()); Spacer(); Image(systemName: selectedFormat == format ? "checkmark.circle.fill" : "circle") }
                                }.buttonStyle(AppButtonStyle()).disabled(busy)
                            }
                            if Engine.routes(source).isEmpty { Text("此格式暂未支持转换") }
                    if let selectedFormat, Engine.routes(source).contains(selectedFormat) {
                        Button("开始转换为 " + selectedFormat.uppercased()) { convert(source, selectedFormat) }.buttonStyle(AppButtonStyle(prominent: true)).disabled(busy)
                    }
                        }
                        if busy { ProgressView("正在转换") }
                        if let output { ResultActions(files: [output]) }
                        Text(message)
                    }.padding(LayoutMetrics.pageInset).frame(maxWidth: LayoutMetrics.contentWidth).frame(maxWidth: .infinity)
                }
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle("转换")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { categoryTypes = [.item]; importing = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("导入文件").disabled(busy)
                    }
                }
            }
            .toolbar(.visible, for: .tabBar)
            .tabItem { Label("转换", systemImage: "arrow.trianglehead.clockwise.rotate.90") }
            RecognitionView { _ in results = Library.list() }.tabItem { Label("识别", systemImage: "viewfinder") }
            NavigationStack {
                List {
                    ForEach(results, id: \.self) { url in
                        HStack(spacing: LayoutMetrics.gap) {
                            Text(url.lastPathComponent)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if MediaAlbum.isMedia(url) {
                                AlbumSaveButton(files: [url], compact: true)
                            }
                            ShareLink(item: url) {
                                Image(systemName: "square.and.arrow.up")
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("分享或导出")
                        }
                    }
                        .onDelete { offsets in
                            pendingDeletion = offsets.map { results[$0] }
                            confirmingDeletion = true
                        }
                }
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .overlay { if results.isEmpty { ContentUnavailableView("暂无文件", systemImage: "folder") } }
                .onAppear { results = Library.list() }
                .navigationTitle("文件")
                .confirmationDialog("删除所选文件？", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                    Button("删除", role: .destructive) {
                        for url in pendingDeletion {
                            do { try FileManager.default.removeItem(at: url); if output == url { output = nil } }
                            catch { fileError = error.localizedDescription }
                        }
                        pendingDeletion = []; results = Library.list()
                    }
                    Button("取消", role: .cancel) { pendingDeletion = [] }
                }
                .alert("文件操作失败", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) { Button("确定") { fileError = nil } } message: { Text(fileError ?? "") }
            }.tabItem { Label("文件", systemImage: "folder") }
            NavigationStack {
                Form {
                    Section("支持范围") {
                        ForEach(["图片","视频","音频","文档","表格","演示文稿","电子书"], id: \.self) { Text($0) }
                    }
                    Text("首版仅开放已实现的转换路径，其余格式开发中。")
                }
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .navigationTitle("设置")
            }.tabItem { Label("设置", systemImage: "gearshape") }
        }.fileImporter(isPresented: $importing, allowedContentTypes: categoryTypes) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let local = folder.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.copyItem(at: url, to: local)
                source = local; output = nil; selectedFormat = nil; message = ""
            } catch { if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription } }
        }
    }
    func convert(_ url: URL, _ format: String) {
        guard !busy, source == url, Engine.routes(url).contains(format) else { return }
        busy = true; output = nil; message = ""
        Task {
            do { let converted = try Library.store(try await Engine.convert(url, format)); output = converted; results = Library.list(); message = "转换完成" }
            catch { message = error.localizedDescription }
            busy = false
        }
    }
}
struct CategoryDetail: View {
    let category: FileCategory
    let source: URL?
    let output: URL?
    let busy: Bool
    let message: String
    let onConvert: (URL, String) -> Void
    let onImport: () -> Void
    @State private var selectedFormat: String?
    private var matched: URL? { source.flatMap { category.accepts($0) ? $0 : nil } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LayoutMetrics.sectionGap) {
                Image(systemName: category.icon)
                    .font(.system(size: 48, weight: .medium))
                    .accessibilityHidden(true)
                Button(action: onImport) {
                    Label("导入" + category.rawValue, systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: LayoutMetrics.controlHeight)
                }.buttonStyle(AppButtonStyle(prominent: true)).disabled(busy)
                if let source = matched {
                    Text(source.lastPathComponent).font(.headline)
                    ForEach(Engine.routes(source), id: \.self) { format in
                        Button { selectedFormat = format } label: {
                            HStack { Text("转为 " + format.uppercased()); Spacer(); Image(systemName: selectedFormat == format ? "checkmark.circle.fill" : "circle") }
                        }.buttonStyle(AppButtonStyle()).disabled(busy)
                    }
                    if Engine.routes(source).isEmpty { Text("此格式暂未支持转换") }
                    if let selectedFormat, Engine.routes(source).contains(selectedFormat) {
                        Button("开始转换为 " + selectedFormat.uppercased()) { onConvert(source, selectedFormat) }.buttonStyle(AppButtonStyle(prominent: true)).disabled(busy)
                    }
                } else {
                    Text("选择文件后即可查看支持的转换格式。").font(.subheadline)
                }
                if busy { ProgressView("正在转换") }
                if matched != nil {
                    if let output { ResultActions(files: [output]) }
                    if !message.isEmpty { Text(message) }
                }
            }.padding(LayoutMetrics.pageInset)
                .frame(maxWidth: LayoutMetrics.contentWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(category.rawValue)
        .onChange(of: source) { _, _ in selectedFormat = nil }
        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        // Keep the tab bar managed by the parent TabView; hiding it here caused
        // visibility state to leak after popping the zoom destination.
    }
}
enum Engine {
    static let images = ["jpg","jpeg","png","heic","tiff","bmp","webp","gif"]
    static func routes(_ url: URL) -> [String] {
        let ext = url.pathExtension.lowercased()
        if images.contains(ext) { return ["jpg","png","heic","tiff","pdf"].filter { $0 != ext } }
        if ["mov","mp4","m4v"].contains(ext) { return ["mp4","mov","m4a"].filter { $0 != ext } }
        if ["wav","mp3","aac","m4a","aiff","flac"].contains(ext) { return ext == "m4a" ? [] : ["m4a"] }
        if ext == "pdf" { return ["txt"] }
        return StructuredEngine.routes(ext)
    }
    static func convert(_ url: URL, _ format: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension(format)
        if StructuredEngine.routes(url.pathExtension.lowercased()).contains(format) {
            try StructuredEngine.convert(url, to: dest)
        } else if images.contains(url.pathExtension.lowercased()) && format == "pdf" {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) == 1, let image = UIImage(contentsOfFile: url.path) else { throw Failure.unsupported }
            try PDFTools.imagesToPDF([image], destination: dest)
        } else if images.contains(url.pathExtension.lowercased()) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) == 1,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let type = UTType(filenameExtension: format),
                  let writer = CGImageDestinationCreateWithURL(dest as CFURL, type.identifier as CFString, 1, nil) else { throw Failure.unsupported }
            CGImageDestinationAddImageFromSource(writer, source, 0, nil)
            guard CGImageDestinationFinalize(writer) else { throw Failure.unsupported }
            _ = image
        } else if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url), let text = pdf.string, !text.isEmpty else { throw Failure.unsupported }
            try text.write(to: dest, atomically: true, encoding: .utf8)
        } else {
            let asset = AVURLAsset(url: url)
            let preset = format == "m4a" ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.unsupported }
            let type: AVFileType = format == "m4a" ? .m4a : format == "mov" ? .mov : .mp4
            guard session.supportedFileTypes.contains(type) else { throw Failure.unsupported }
            try await session.export(to: dest, as: type)
        }
        return dest
    }
    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { "无法转换此文件，可能包含不支持的编码、动画或扫描内容。" }
    }
}
