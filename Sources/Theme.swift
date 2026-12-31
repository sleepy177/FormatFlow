import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 统一的颜色与形状：按钮一律胶囊形，容器一律 cardShape。
enum Theme {
    /// 用于文字和图标，浅色深一些、深色亮一些，保证对比度。
    static let accent = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.45, green: 0.72, blue: 1, alpha: 1)
            : UIColor(red: 0, green: 0.32, blue: 0.76, alpha: 1)
    })
    /// 主按钮底色，配白字。
    static let fill = Color(red: 0, green: 0.35, blue: 0.82)
}

struct AppButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(configuration: configuration, prominent: prominent)
    }
}

private struct AppButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(prominent ? Color.white : Theme.accent)
            .padding(.horizontal, LayoutMetrics.cardInset)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(prominent ? Theme.fill : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(prominent ? 0 : 0.14), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(LayoutMetrics.cardInset)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: LayoutMetrics.cardShape)
            .overlay(LayoutMetrics.cardShape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// 结果文件的分享与保存到相册。
struct ResultActions: View {
    let files: [URL]
    @State private var note = ""
    @State private var saving = false
    private var media: [URL] {
        files.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return type.conforms(to: .movie) || type.conforms(to: .image)
        }
    }
    var body: some View {
        VStack(spacing: LayoutMetrics.gap) {
            if !media.isEmpty {
                Button(saving ? "正在保存…" : "保存到相册") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            for url in media { try await MediaAlbum.save(url) }
                            note = "已保存到相册"
                        } catch { note = error.localizedDescription }
                    }
                }.buttonStyle(AppButtonStyle(prominent: true)).disabled(saving)
            }
            ShareLink(items: files) { Label("分享或导出", systemImage: "square.and.arrow.up") }
                .buttonStyle(AppButtonStyle())
            if !note.isEmpty { Text(note).font(.subheadline) }
        }
        .onChange(of: files) { _, _ in note = "" }
    }
}
