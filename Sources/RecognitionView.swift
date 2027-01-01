import SwiftUI
import UIKit
import VisionKit
import PhotosUI
import Photos
import UniformTypeIdentifiers

enum FileCategory: String, CaseIterable {
    case image = "图片", video = "视频", audio = "音频", document = "文档", spreadsheet = "表格", presentation = "演示文稿", ebook = "电子书"
    var icon: String {
        switch self {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .document: return "doc.text"
        case .spreadsheet: return "tablecells"
        case .presentation: return "rectangle.on.rectangle"
        case .ebook: return "book"
        }
    }
    var types: [UTType] {
        switch self {
        case .image: return [.image]
        case .video: return [.movie]
        case .audio: return [.audio]
        case .document: return [.pdf, .plainText] + ["docx","odt","md"].compactMap { UTType(filenameExtension: $0) }
        case .spreadsheet: return ["csv","tsv","xlsx","ods"].compactMap { UTType(filenameExtension: $0) }
        case .presentation: return ["pptx","odp"].compactMap { UTType(filenameExtension: $0) }
        case .ebook: return ["epub"].compactMap { UTType(filenameExtension: $0) }
        }
    }
    func accepts(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return types.contains { type.conforms(to: $0) }
    }
}
struct RecognitionView: View {
    var onResult: (URL) -> Void
    @State private var scanning = false
    @State private var pages: [UIImage] = []
    @State private var mode: ScanEngine.Mode = .photocopy
    @State private var photo: PhotosPickerItem?
    @State private var recognized = ""
    @State private var link = ""
    @State private var status = ""
    @State private var downloaded: [URL] = []
    @FocusState private var editing: Bool
    @State private var downloadTask: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var preview: UIImage?
    @State private var recognizing = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LayoutMetrics.sectionGap) {
                    Button {
                        if VNDocumentCameraViewController.isSupported { scanning = true }
                        else { status = "当前设备不支持文稿扫描" }
                    } label: { Label("扫描文稿", systemImage: "doc.viewfinder") }.buttonStyle(AppButtonStyle(prominent: true)).disabled(recognizing)
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("导入照片", systemImage: "photo")
                    }.buttonStyle(AppButtonStyle()).disabled(recognizing)
                    if !pages.isEmpty {
                        Picker("扫描效果", selection: $mode) {
                            Text("彩色").tag(ScanEngine.Mode.color)
                            Text("灰度").tag(ScanEngine.Mode.grayscale)
                            Text("复印件").tag(ScanEngine.Mode.photocopy)
                        }.pickerStyle(.segmented)
                        if let preview { Image(uiImage: preview).resizable().scaledToFit().clipShape(LayoutMetrics.cardShape).frame(maxWidth: .infinity, maxHeight: 240) }
                        Text("\(pages.count) 页")
                        Button {
                            do { onResult(try Library.store(try ScanEngine.pdf(pages, mode: mode), name: "扫描文稿")); status = "已保存到文件" }
                            catch { status = error.localizedDescription }
                        } label: { Text("生成 PDF") }.buttonStyle(AppButtonStyle())
                        Button {
                            let images = pages
                            recognizing = true
                            Task {
                                defer { recognizing = false }
                                do {
                                    recognized = try await Task.detached { try images.map { try ScanEngine.recognize($0) }.joined(separator: "\n\n") }.value
                                    status = recognized.isEmpty ? "没有识别到文字" : ""
                                } catch { status = error.localizedDescription }
                            }
                        } label: { Text(recognizing ? "正在识别…" : "识别文字") }.buttonStyle(AppButtonStyle()).disabled(recognizing)
                    }
                    if !recognized.isEmpty {
                        Text(recognized).textSelection(.enabled).card()
                        ShareLink(item: recognized) { Label("分享文字", systemImage: "square.and.arrow.up") }
                            .buttonStyle(AppButtonStyle())
                    }
                    linkSection
                    if !status.isEmpty { Text(status).font(.subheadline) }
                }.padding(LayoutMetrics.pageInset).frame(maxWidth: LayoutMetrics.contentWidth).frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        editing = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 17, weight: .medium))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .tint(.primary)
                    .accessibilityLabel("收起键盘")
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("识别")
        }.sheet(isPresented: $scanning) {
            DocumentScanner { result in
                scanning = false
                switch result {
                case .success(let images): if !images.isEmpty { pages = images; recognized = "" }
                case .failure(let error): status = error.localizedDescription
                }
            }
        }.onChange(of: pages) { _, _ in updatePreview() }
        .onChange(of: mode) { _, _ in updatePreview() }
        .onChange(of: photo) { _, item in
            guard item != nil else { return }
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    pages = [image]; recognized = ""
                } else { status = "无法读取这张照片" }
                photo = nil
            }
        }
    }
    private var linkSection: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.gap) {
            Text("链接下载").font(.headline)
            HStack(spacing: LayoutMetrics.gap) {
                TextField("粘贴分享链接", text: $link, axis: .vertical)
                    .lineLimit(1...4).focused($editing)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .padding(.horizontal, LayoutMetrics.cardInset).padding(.vertical, LayoutMetrics.gap)
                    .frame(minHeight: 44)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                PasteButton(payloadType: String.self) { values in
                    if let value = values.first { link = value; status = "" }
                }
                .labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(Theme.fill).disabled(downloadTask != nil)
            }
            Text(LinkResolver.platform(of: link)).font(.subheadline)
            Button { download() } label: { Text("解析并下载") }
                .buttonStyle(AppButtonStyle(prominent: true))
                .disabled(downloadTask != nil || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if downloadTask != nil {
                ProgressView(value: min(max(progress, 0), 1)) { Text("正在解析和下载") }
                Button("取消", role: .cancel) { downloadTask?.cancel() }.buttonStyle(AppButtonStyle())
            }
            if !downloaded.isEmpty {
                Text("已下载 \(downloaded.count) 个文件").font(.subheadline)
                ResultActions(files: downloaded)
            }
        }.card()
    }
    func updatePreview() {
        preview = pages.first.map { ScanEngine.filtered($0, mode: mode) }
    }
    func download() {
        let text = link
        editing = false
        status = ""; downloaded = []; progress = 0
        downloadTask = Task {
            defer { downloadTask = nil }
            do {
                let items = try await LinkResolver.resolve(text)
                var watermarked = false
                for (index, item) in items.enumerated() {
                    let (file, marked) = try await LinkResolver.download(item) { value in
                        Task { @MainActor in progress = (Double(index) + value) / Double(items.count) }
                    }
                    watermarked = watermarked || marked
                    downloaded.append(file); onResult(file)
                }
                status = watermarked ? "已保存到文件。注意：没有取到无水印版本，这次下载的带水印。" : "已保存到文件"
            } catch {
                status = Task.isCancelled ? "已取消" : error.localizedDescription
            }
        }
    }
}
