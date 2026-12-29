import ImageIO
import SwiftUI

/// Loads pictures once, makes them the size they are shown in, and keeps them in memory.
/// The system's own image view gives up for good when a picture scrolls away while loading, and keeps every picture at full size.
enum ImageStore {
    private static let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 160_000_000
        return c
    }()
    private static func key(_ address: String, _ pixels: Int) -> NSString { "\(pixels)|\(address)" as NSString }

    static func ready(_ address: String?, _ pixels: Int) -> UIImage? { address.flatMap { memory.object(forKey: key($0, pixels)) } }

    /// nil when there is no picture at the address, or when nobody waits for it any more.
    static func load(_ address: String, _ pixels: Int) async -> UIImage? {
        if let old = ready(address, pixels) { return old }
        guard let url = Web.url(address) else { return nil }
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000) }
            if Task.isCancelled { return nil }
            var request = URLRequest(url: url, timeoutInterval: 20)
            // Posters do not change. What is on the device already is good enough.
            request.cachePolicy = .returnCacheDataElseLoad
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { continue }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status >= 500 || status == 429 { continue }
            guard status < 400, let image = shrink(data, pixels) else { return nil }
            memory.setObject(image, forKey: key(address, pixels), cost: Int(image.size.width * image.size.height * image.scale * image.scale) * 4)
            return image
        }
        return nil
    }

    private static func shrink(_ data: Data, _ pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// A picture from the web that fades in when it arrives.
struct Picture<Other: View>: View {
    let address: String?
    let mode: ContentMode
    let pixels: Int
    let label: String?
    let other: () -> Other
    @State private var image: UIImage?
    @State private var from: String?

    init(address: String?, mode: ContentMode = .fill, pixels: Int = 700, label: String? = nil, @ViewBuilder other: @escaping () -> Other) {
        self.address = address
        self.mode = mode
        self.pixels = pixels
        self.label = label
        self.other = other
    }

    var body: some View {
        // Something already in memory shows at once, without a flash of empty space.
        let now = from == address ? image : ImageStore.ready(address, pixels)
        ZStack {
            if let now { Image(uiImage: now).resizable().aspectRatio(contentMode: mode).accessibilityLabel(label ?? "").accessibilityHidden(label == nil).transition(.opacity) }
            else { other() }
        }
        .task(id: address) {
            guard let address, from != address || image == nil else { return }
            if let old = ImageStore.ready(address, pixels) { image = old; from = address; return }
            let new = await ImageStore.load(address, pixels)
            guard !Task.isCancelled, let new else { return }
            withAnimation(.easeOut(duration: 0.3)) { image = new; from = address }
        }
    }
}

extension Picture where Other == Color {
    init(address: String?, mode: ContentMode = .fill, pixels: Int = 700) {
        self.init(address: address, mode: mode, pixels: pixels) { Color.clear }
    }
}
