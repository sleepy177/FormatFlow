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
    private var media: [URL] { files.filter(MediaAlbum.isMedia) }
    var body: some View {
        VStack(spacing: LayoutMetrics.gap) {
            if !media.isEmpty {
                AlbumSaveButton(files: media, compact: false)
            }
            ShareLink(items: files) { Label("分享或导出", systemImage: "square.and.arrow.up") }
                .buttonStyle(AppButtonStyle())
        }
    }
}

struct AlbumSaveButton: View {
    let files: [URL]
    let compact: Bool
    @State private var saving = false
    @State private var saved = false
    @State private var feedback = 0
    @State private var failure: String?
    @State private var denied = false
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button {
            guard !saving else { return }
            saving = true
            saved = false
            Task {
                defer { saving = false }
                var count = 0
                do {
                    for url in files { try await MediaAlbum.save(url); count += 1 }
                    saved = true
                    feedback += 1
                } catch {
                    denied = error is MediaAlbum.Denied
                    failure = (count > 0 ? "已保存 \\(count) 个文件。 " : "") + error.localizedDescription
                }
            }
        } label: {
            if saving { ProgressView().frame(minWidth: 44, minHeight: 44) }
            else if compact {
                Image(systemName: saved ? "checkmark" : "square.and.arrow.down")
                    .frame(minWidth: 44, minHeight: 44)
            } else {
                Label(saved ? "已保存到相册" : "保存到相册", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .disabled(saving || saved)
        .accessibilityLabel(saved ? "已保存到相册" : "保存到相册")
        .sensoryFeedback(.success, trigger: feedback)
        .onChange(of: files) { _, _ in saved = false }
        .alert("保存失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            if denied {
                Button("前往设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            Button("确定", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }
}
