import ImageIO
import SwiftUI

struct WatchDocumentViewer: View {
    let manifest: DocumentManifest
    @ObservedObject var receiver: WatchDocumentReceiver

    @StateObject private var pageLoader = WatchPageImageLoader()
    @State private var pageIndex = 0
    @State private var zoom = 1.0

    var body: some View {
        GeometryReader { proxy in
            let imageHeight = max(88, proxy.size.height - 52)

            VStack(spacing: 4) {
                HStack {
                    Text("\(pageIndex + 1)/\(manifest.pageCount)")
                    Spacer()
                    Text("\(Int(zoom * 100))%")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                ScrollView([.horizontal, .vertical]) {
                    pageContent(width: proxy.size.width, height: imageHeight)
                }
                .frame(height: imageHeight)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 4))

                HStack(spacing: 6) {
                    pageButton(systemName: "chevron.left", disabled: pageIndex == 0) {
                        pageIndex = max(0, pageIndex - 1)
                    }

                    zoomButton(systemName: "minus.magnifyingglass", disabled: zoom <= 1.0) {
                        zoom = max(1.0, zoom - 0.25)
                    }

                    zoomButton(systemName: "plus.magnifyingglass", disabled: zoom >= 4.0) {
                        zoom = min(4.0, zoom + 0.25)
                    }

                    pageButton(systemName: "chevron.right", disabled: pageIndex >= manifest.pageCount - 1) {
                        pageIndex = min(manifest.pageCount - 1, pageIndex + 1)
                    }
                }
                .frame(height: 32)
            }
        }
        .navigationTitle(manifest.title)
        .onAppear {
            loadPage()
        }
        .onChange(of: pageIndex) { _, _ in
            loadPage()
        }
    }

    private func loadPage() {
        pageLoader.load(url: receiver.pageURL(for: manifest, pageIndex: pageIndex))
    }

    private func pageContent(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color.black
            if let cgImage = pageLoader.cgImage {
                Image(decorative: cgImage, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .frame(width: max(1, width * zoom), height: max(1, height * zoom))
            } else if pageLoader.isLoading {
                ProgressView()
            } else {
                Text("Page unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: max(1, width * zoom), height: max(1, height * zoom))
    }

    private func pageButton(systemName: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(Color.white.opacity(disabled ? 0.04 : 0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .foregroundStyle(disabled ? .secondary : .primary)
        .contentShape(Rectangle())
    }

    private func zoomButton(systemName: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .foregroundStyle(disabled ? .secondary : .primary)
        .contentShape(Rectangle())
    }
}

@MainActor
private final class WatchPageImageLoader: ObservableObject {
    @Published var cgImage: CGImage?
    @Published var isLoading = false

    private var task: Task<Void, Never>?

    func load(url: URL) {
        task?.cancel()
        isLoading = true
        cgImage = nil

        task = Task {
            let loadedImage = await Task.detached(priority: .userInitiated) {
                let options: [CFString: Any] = [
                    kCGImageSourceShouldCache: true,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
                    return nil as CGImage?
                }
                return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
            }.value

            guard !Task.isCancelled else { return }
            cgImage = loadedImage
            isLoading = false
        }
    }

    deinit {
        task?.cancel()
    }
}
