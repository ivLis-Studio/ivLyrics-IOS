import SwiftUI
import UIKit

/// A song's cover. The one before stays until the next has loaded and then fades into it, so a new song doesn't
/// begin with an empty frame.
struct CoverImage: View {
    private struct Cover {
        let url: URL
        let image: UIImage
        /// Puts the newest cover on top while two of them are drawn.
        let order: Int
    }

    let url: URL?
    let contentMode: ContentMode
    let fadeSeconds: Double
    @State private var shown: Cover?

    init(url: URL?, contentMode: ContentMode = .fit, fadeSeconds: Double = 0.24) {
        self.url = url
        self.contentMode = contentMode
        self.fadeSeconds = fadeSeconds
        // A cover that is already at hand is there with the first frame.
        _shown = State(initialValue: url.flatMap { url in
            CoverStore.recent(url).map { Cover(url: url, image: $0, order: 0) }
        })
    }

    var body: some View {
        ZStack {
            if let shown {
                Image(uiImage: shown.image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .id(shown.order)
                    .zIndex(Double(shown.order))
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeInOut(duration: fadeSeconds)),
                        // Leaves once the next cover hides it, or the page would shine through both.
                        removal: .opacity.animation(.easeOut(duration: 0.2).delay(fadeSeconds))
                    ))
            }
        }
        .task(id: url) {
            guard let url, let image = await CoverStore.load(url), !Task.isCancelled else { return }
            show(url, image)
        }
        .task(id: url) {
            // On a slow connection, or without a cover, the old one doesn't stay beside the next title for long.
            guard let shown, shown.url != url else { return }
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled, self.shown?.url == shown.url else { return }
            withAnimation { self.shown = nil }
        }
    }

    private func show(_ url: URL, _ image: UIImage) {
        guard shown?.url != url else { return }
        withAnimation { shown = Cover(url: url, image: image, order: (shown?.order ?? 0) + 1) }
    }
}

/// The frame behind a cover, which is all there is to see of a song without one.
struct CoverPlaceholder: View {
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color(red: 34.0 / 255.0, green: 35.0 / 255.0, blue: 40.0 / 255.0))
            .overlay {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.2))
                    .foregroundStyle(.white.opacity(0.2))
                    .accessibilityHidden(true)
            }
    }
}

/// The covers shown last. The page, its background and the turned screen share one download of each.
@MainActor
enum CoverStore {
    private static let covers: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 4
        return cache
    }()
    private static var loading: [URL: Task<UIImage?, Never>] = [:]

    static func recent(_ url: URL) -> UIImage? {
        covers.object(forKey: url as NSURL)
    }

    static func load(_ url: URL) async -> UIImage? {
        if let image = recent(url) { return image }
        if let running = loading[url] { return await running.value }
        let task = Task {
            defer { loading[url] = nil }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil as UIImage? }
            covers.setObject(image, forKey: url as NSURL)
            return image
        }
        loading[url] = task
        return await task.value
    }
}
