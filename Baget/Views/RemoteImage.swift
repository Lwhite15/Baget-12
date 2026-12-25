import SwiftUI
import UIKit
import Vision
import CoreImage
import CryptoKit

/// A product photo ready to show. `lifted` means the product was cut out of its background
/// (transparent around it), so it sits on the app's own dark tile; otherwise it's the photo as-is,
/// shown as a rounded picture on that same tile. `dark` marks a dark product (black bottle, dark shoe),
/// which gets a brighter spotlight so it doesn't disappear.
struct ProductPhoto {
    let image: UIImage
    let lifted: Bool
    var dark = false
    /// Set when the only cut-out we have is the plain white knock-out, whose edges can come out ragged: the store's own
    /// photo on white. Big tiles show this instead; small ones still use the cut-out, where it doesn't show.
    var onWhite: UIImage? = nil
    /// The near-white around that photo, so the tile behind it matches exactly (store "white" is often a light grey).
    var backdrop: UIColor = .white

    init(image: UIImage, lifted: Bool, dark: Bool = false, onWhite: UIImage? = nil) {
        self.image = image; self.lifted = lifted; self.dark = dark; self.onWhite = onWhite
        if let onWhite { backdrop = Self.edgeColor(onWhite) ?? .white }
    }

    /// The average color of the photo's light border pixels.
    private static func edgeColor(_ img: UIImage) -> UIColor? {
        guard let cg = img.cgImage else { return nil }
        let n = 48
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var sum = [0, 0, 0], count = 0
        for y in 0..<n {
            for x in 0..<n where x == 0 || y == 0 || x == n - 1 || y == n - 1 {
                let i = (y * n + x) * 4
                guard min(px[i], px[i + 1], px[i + 2]) > 226 else { continue }
                for c in 0..<3 { sum[c] += Int(px[i + c]) }
                count += 1
            }
        }
        guard count > n else { return nil }
        func v(_ c: Int) -> CGFloat { CGFloat(sum[c]) / CGFloat(count) / 255 }
        return UIColor(red: v(0), green: v(1), blue: v(2), alpha: 1)
    }
}

extension Notification.Name {
    /// Posted (object: the photo URL) when a product's cut-out is ready to replace the plain photo shown first.
    static let bagetPhotoUpdated = Notification.Name("baget.photoUpdated")
}

/// Product photos from store pages (used by Plate). The cleaned-up version is cached on disk,
/// so the cut-out runs once per photo, not every time a tile appears.
///
/// A photo shows as soon as it downloads (plain, just downsized and trimmed); the slow cut-out runs afterwards and
/// swaps in when it's done (`bagetPhotoUpdated`). Tiles used to sit on a letter placeholder until the cut-out finished.
@MainActor
final class ImageCache {
    static let shared = ImageCache()
    private let memory = NSCache<NSURL, Box>()
    private var failed: Set<URL> = []
    private var inFlight: [URL: Task<ProductPhoto?, Never>] = [:]
    private final class Box { let photo: ProductPhoto; init(_ p: ProductPhoto) { photo = p } }

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 10 * 1024 * 1024, diskCapacity: 100 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    nonisolated private static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("product-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() { memory.countLimit = 150 }

    func cached(_ url: URL) -> ProductPhoto? { memory.object(forKey: url as NSURL)?.photo }

    func load(_ url: URL) async -> ProductPhoto? {
        if let hit = cached(url) { return hit }
        if failed.contains(url) { return nil }
        if let t = inFlight[url] { return await t.value }
        let session = self.session
        let task = Task<ProductPhoto?, Never> {
            let key = Self.key(url)
            // Already cleaned up on an earlier run?
            if let p = await Task.detached(priority: .userInitiated, operation: { Self.readDisk(key) }).value { return p }
            var req = URLRequest(url: url)
            req.setValue("image/jpeg,image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return nil }
            guard let quick = await Task.detached(priority: .userInitiated, operation: { Self.quick(data) }).value else { return nil }
            // The cut-out, in the background: swap it in when it's ready.
            Task { @MainActor [weak self] in
                guard let done = await Task.detached(priority: .utility, operation: { Self.process(data, key: key) }).value else { return }
                self?.memory.setObject(Box(done), forKey: url as NSURL)
                NotificationCenter.default.post(name: .bagetPhotoUpdated, object: url)
            }
            return quick
        }
        inFlight[url] = task
        let photo = await task.value
        inFlight[url] = nil
        if let photo { memory.setObject(Box(photo), forKey: url as NSURL) } else { failed.insert(url) }
        return photo
    }

    // MARK: Off the main thread

    nonisolated private static func key(_ url: URL) -> String {
        SHA256.hash(data: Data(("v4:" + url.absoluteString).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func readDisk(_ key: String) -> ProductPhoto? {
        let lifted = dir.appendingPathComponent("\(key)-cut.png")
        let white = UIImage(contentsOfFile: dir.appendingPathComponent("\(key)-white.jpg").path)
        if let img = UIImage(contentsOfFile: lifted.path) { return ProductPhoto(image: img, lifted: true, onWhite: white) }
        let dark = dir.appendingPathComponent("\(key)-dark.png")
        if let img = UIImage(contentsOfFile: dark.path) { return ProductPhoto(image: img, lifted: true, dark: true, onWhite: white) }
        let flat = dir.appendingPathComponent("\(key)-flat.jpg")
        if let img = UIImage(contentsOfFile: flat.path) { return ProductPhoto(image: img, lifted: false) }
        return nil
    }

    /// The plain photo, downsized and trimmed: fast enough to show the moment it downloads.
    nonisolated private static func quick(_ data: Data) -> ProductPhoto? {
        guard let raw = UIImage(data: data), raw.size.width >= 120, raw.size.height >= 120 else { return nil }
        let img = raw.preparingThumbnail(of: fit(raw.size, max: 800)) ?? raw
        // Most store photos are shot on white: lifting that off is quick, so the tile looks right from the start.
        if let cut = knockOutWhite(img), let look = visibility(cut) {
            return ProductPhoto(image: cut, lifted: true, dark: look.brightness <= 0.28, onWhite: trimWhite(img) ?? img)
        }
        return ProductPhoto(image: trimWhite(img) ?? img, lifted: false)
    }

    /// Downsizes, then tries to cut the product out of its background. Saves whichever result it gets.
    nonisolated private static func process(_ data: Data, key: String) -> ProductPhoto? {
        guard let raw = UIImage(data: data), raw.size.width >= 120, raw.size.height >= 120 else { return nil }
        let img = raw.preparingThumbnail(of: fit(raw.size, max: 1000)) ?? raw
        // Vision's cut-out first (it handles any background), then the plain white knock-out.
        var cut: UIImage?
        if let c = lift(img), let look = visibility(c), look.coverage > 0.12 { cut = c }
        var white: UIImage?
        if cut == nil {
            cut = knockOutWhite(img)
            if cut != nil { white = trimWhite(img) ?? img }
        }
        if let cut, let look = visibility(cut), let png = cut.pngData() {
            let dark = look.brightness <= 0.28
            try? png.write(to: dir.appendingPathComponent("\(key)-\(dark ? "dark" : "cut").png"), options: .atomic)
            if let jpg = white?.jpegData(compressionQuality: 0.9) { try? jpg.write(to: dir.appendingPathComponent("\(key)-white.jpg"), options: .atomic) }
            return ProductPhoto(image: cut, lifted: true, dark: dark, onWhite: white)
        }
        let flat = trimWhite(img) ?? img
        if let jpg = flat.jpegData(compressionQuality: 0.85) { try? jpg.write(to: dir.appendingPathComponent("\(key)-flat.jpg"), options: .atomic) }
        return ProductPhoto(image: flat, lifted: false)
    }

    /// Cuts the main subject out with Vision, cropped tight to it. Nil when there's no clear subject
    /// (or the subject fills the whole frame, like a scene, which looks better left as a photo).
    nonisolated private static func lift(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let obs = request.results?.first, !obs.allInstances.isEmpty,
              let buffer = try? obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: true)
        else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let share = Double(w * h) / Double(max(1, cg.width * cg.height))
        guard share > 0.005, share < 0.97 else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let out = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: out)
    }

    /// How much of a cut-out is actually visible, and how bright that part is (0 to 1).
    nonisolated private static func visibility(_ img: UIImage) -> (coverage: Double, brightness: Double)? {
        guard let cg = img.cgImage else { return nil }
        let w = 64, h = 64
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var seen = 0, light = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3])
            guard a > 128 else { continue }
            seen += 1
            // Un-premultiply, then perceived brightness.
            let r = Double(px[i]) / a, g = Double(px[i + 1]) / a, b = Double(px[i + 2]) / a
            light += min(1, 0.299 * r + 0.587 * g + 0.114 * b)
        }
        guard seen > 0 else { return (0, 0) }
        return (Double(seen) / Double(w * h), light / Double(seen))
    }

    /// Lifts a product off a plain white (or near-white) studio background: every near-white pixel connected
    /// to the photo's edge becomes transparent, with a soft edge, and the result is cropped to the product.
    /// Nil when the photo isn't on white, or nothing sensible is left (a white product on white, a scene).
    nonisolated static func knockOutWhite(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w >= 60, h >= 60 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        func bg(_ i: Int) -> Bool {
            let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
            return min(r, g, b) > 226 && max(r, g, b) - min(r, g, b) < 20
        }
        // The border has to be mostly white, or this isn't a studio shot.
        var border: [Int] = []
        for x in 0..<w { border.append(x); border.append((h - 1) * w + x) }
        for y in 1..<(h - 1) { border.append(y * w); border.append(y * w + w - 1) }
        let whiteEdge = border.filter(bg)
        guard Double(whiteEdge.count) / Double(border.count) > 0.8 else { return nil }
        // Flood fill the background from the edge.
        var clear = [Bool](repeating: false, count: w * h)
        var stack = whiteEdge
        for i in whiteEdge { clear[i] = true }
        @inline(__always) func visit(_ n: Int) { if !clear[n] && bg(n) { clear[n] = true; stack.append(n) } }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0 { visit(i - 1) }
            if x < w - 1 { visit(i + 1) }
            if y > 0 { visit(i - w) }
            if y < h - 1 { visit(i + w) }
        }
        var minX = w, minY = h, maxX = -1, maxY = -1, kept = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                if clear[i] {
                    px[i * 4] = 0; px[i * 4 + 1] = 0; px[i * 4 + 2] = 0; px[i * 4 + 3] = 0
                    continue
                }
                kept += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                // Soften the edge: light pixels touching the background fade out a little.
                let touches = (x > 0 && clear[i - 1]) || (x < w - 1 && clear[i + 1]) || (y > 0 && clear[i - w]) || (y < h - 1 && clear[i + w])
                if touches {
                    let lum = (Int(px[i * 4]) + Int(px[i * 4 + 1]) + Int(px[i * 4 + 2])) / 3
                    if lum > 190 {
                        let a = max(60, 255 - (lum - 190) * 3)
                        for c in 0..<3 { px[i * 4 + c] = UInt8(Int(px[i * 4 + c]) * a / 255) }
                        px[i * 4 + 3] = UInt8(a)
                    }
                }
            }
        }
        let share = Double(kept) / Double(w * h)
        guard share > 0.01, share < 0.95, maxX > minX, maxY > minY else { return nil }
        guard let out = ctx.makeImage() else { return nil }
        let pad = Int(Double(max(maxX - minX, maxY - minY)) * 0.03)
        let rect = CGRect(x: max(0, minX - pad), y: max(0, minY - pad),
                          width: min(w, maxX + pad + 1) - max(0, minX - pad), height: min(h, maxY + pad + 1) - max(0, minY - pad))
        guard let cropped = out.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }

    /// Crops away plain white or near-white margins so the product fills the tile.
    nonisolated private static func trimWhite(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        func blank(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return px[i] > 242 && px[i + 1] > 242 && px[i + 2] > 242
        }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) where !blank(x, y) {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX > minX, maxY > minY else { return nil }
        let pad = Int(Double(max(maxX - minX, maxY - minY)) * 0.04)
        let rect = CGRect(x: max(0, minX - pad), y: max(0, minY - pad),
                          width: min(w, maxX + pad) - max(0, minX - pad), height: min(h, maxY + pad) - max(0, minY - pad))
        guard rect.width < CGFloat(w) * 0.98 || rect.height < CGFloat(h) * 0.98, let cropped = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }

    nonisolated private static func fit(_ s: CGSize, max m: CGFloat) -> CGSize {
        let scale = min(1, m / max(s.width, s.height, 1))
        return CGSize(width: s.width * scale, height: s.height * scale)
    }
}
