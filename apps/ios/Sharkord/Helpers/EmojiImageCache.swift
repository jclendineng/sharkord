import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// custom emoji render inline inside Text, which needs a ready PlatformImage rather than an AsyncImage
@Observable
final class EmojiImageCache {
    static let shared = EmojiImageCache()

    // the point size is part of the key: a 14pt render reused at 44pt in the picker was blurry,
    // and a 44pt one reused in a message was needlessly heavy
    private struct Key: Hashable {
        let url: URL
        let pointSize: CGFloat
    }

    private var images: [Key: PlatformImage] = [:]

    @ObservationIgnored private var requested: Set<Key> = []

    func image(for url: URL, pointSize: CGFloat) -> PlatformImage? {
        // without the signature, which changes while the picture stays the same
        let key = Key(url: Self.unsigned(url), pointSize: pointSize)

        if let image = images[key] {
            return image
        }

        if requested.insert(key).inserted {
            // deferred so the state change never happens during the view update that asked
            Task {
                await load(key, from: url)
            }
        }

        return nil
    }

    private static func unsigned(_ url: URL) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil

        return components?.url ?? url
    }

    private func load(_ key: Key, from url: URL) async {
        guard
            let (data, _) = try? await URLSession.shared.data(from: url),
            let image = PlatformImage(data: data)
        else {
            // a failed fetch used to stay requested forever, so it was never tried again
            requested.remove(key)

            return
        }

        let scale = key.pointSize / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        #if os(macOS)
        images[key] = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)

            return true
        }
        #else
        images[key] = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        #endif
    }
}
