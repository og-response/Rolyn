import SwiftUI
import UIKit

struct BrandLogoRender {
    let image: UIImage
    let background: Color?
    /// The source is an opaque, full-bleed mark (an app icon), so it should fill
    /// the tile edge to edge rather than being padded on a backing colour.
    let fillsTile: Bool
    var roundedTile: Bool = false
}

@MainActor
enum BrandLogoInspector {
    private final class Box {
        let render: BrandLogoRender
        init(_ render: BrandLogoRender) { self.render = render }
    }

    private static let cache: NSCache<UIImage, Box> = {
        let cache = NSCache<UIImage, Box>()
        cache.countLimit = 96
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    static func removeAll() { cache.removeAllObjects() }
    private static let mapSide = 32

    static func render(for image: UIImage) -> BrandLogoRender {
        if let cached = cache.object(forKey: image) { return cached.render }
        let render = inspect(image)
        let sourceCost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        let renderCost = render.image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(Box(render), forKey: image, cost: sourceCost + renderCost)
        return render
    }

    private static func inspect(_ image: UIImage) -> BrandLogoRender {
        guard let cgImage = image.cgImage, let map = map(cgImage) else {
            return BrandLogoRender(image: image, background: nil, fillsTile: false)
        }

        let corners = [
            map.pixel(0, 0),
            map.pixel(mapSide - 1, 0),
            map.pixel(0, mapSide - 1),
            map.pixel(mapSide - 1, mapSide - 1),
        ]

        let isOpaque = corners.allSatisfy { $0.alpha > 0.9 }
        let background = isOpaque ? average(corners) : nil
        let hasUniformBackground = background.map { background in
            corners.allSatisfy { $0.isClose(to: background) }
        } ?? false

        let visiblePixels = (0..<mapSide).flatMap { y in (0..<mapSide).map { x in map.pixel(x, y) } }
            .filter { $0.alpha > 0.5 }
        let whiteWordmark = !isOpaque && !visiblePixels.isEmpty && visiblePixels.allSatisfy {
            $0.red > 0.85 && $0.green > 0.85 && $0.blue > 0.85
        }
        let bounds = contentBounds(map, background: hasUniformBackground ? background : nil)
        // Rounded app icons have transparent corners but solid coloured shoulders.
        // Treat those as tiles, not wordmarks that need another inset/background.
        let alphaBounds = contentBounds(map, background: nil)
        let shoulders = [(0.12, 0.12), (0.88, 0.12), (0.12, 0.88), (0.88, 0.88)].map { x, y in
            map.pixel(min(mapSide - 1, Int((alphaBounds.minX + alphaBounds.width * x) * CGFloat(mapSide))),
                      min(mapSide - 1, Int((alphaBounds.minY + alphaBounds.height * y) * CGFloat(mapSide))))
        }
        let roundedTile = !isOpaque && abs(alphaBounds.width - alphaBounds.height) < 0.1
            && shoulders.allSatisfy { $0.alpha > 0.9 && $0.isClose(to: shoulders[0]) }

        return BrandLogoRender(
            image: cropped(cgImage, to: bounds, scale: image.scale) ?? image,
            background: whiteWordmark ? .black : (hasUniformBackground ? background?.color : nil),
            fillsTile: isOpaque || roundedTile,
            roundedTile: roundedTile
        )
    }

    private static func contentBounds(_ map: PixelMap, background: Pixel?) -> CGRect {
        var minX = mapSide, minY = mapSide, maxX = -1, maxY = -1

        for y in 0..<mapSide {
            for x in 0..<mapSide {
                let pixel = map.pixel(x, y)
                let isContent: Bool
                if let background {
                    isContent = pixel.alpha > 0.15 && !pixel.isClose(to: background)
                } else {
                    isContent = pixel.alpha > 0.15
                }
                guard isContent else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }

        guard maxX >= minX, maxY >= minY else { return CGRect(x: 0, y: 0, width: 1, height: 1) }

        let side = CGFloat(mapSide)
        let left = max(0, CGFloat(minX) - 1) / side
        let top = max(0, CGFloat(minY) - 1) / side
        let right = min(side, CGFloat(maxX) + 2) / side
        let bottom = min(side, CGFloat(maxY) + 2) / side
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func cropped(_ cgImage: CGImage, to bounds: CGRect, scale: CGFloat) -> UIImage? {
        guard bounds.width < 0.98 || bounds.height < 0.98 else { return nil }

        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let rect = CGRect(
            x: (bounds.minX * width).rounded(.down),
            y: (bounds.minY * height).rounded(.down),
            width: max(1, (bounds.width * width).rounded(.up)),
            height: max(1, (bounds.height * height).rounded(.up))
        )
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped, scale: scale, orientation: .up)
    }

    private struct Pixel {
        var red: CGFloat
        var green: CGFloat
        var blue: CGFloat
        var alpha: CGFloat

        var color: Color { Color(red: red, green: green, blue: blue) }

        func isClose(to other: Pixel) -> Bool {
            abs(red - other.red) < 0.12
                && abs(green - other.green) < 0.12
                && abs(blue - other.blue) < 0.12
        }
    }

    private struct PixelMap {
        let bytes: [UInt8]
        let side: Int

        func pixel(_ x: Int, _ y: Int) -> Pixel {
            let offset = (y * side + x) * 4
            let alpha = CGFloat(bytes[offset + 3]) / 255
            guard alpha > 0 else { return Pixel(red: 0, green: 0, blue: 0, alpha: 0) }
            return Pixel(
                red: CGFloat(bytes[offset]) / 255 / alpha,
                green: CGFloat(bytes[offset + 1]) / 255 / alpha,
                blue: CGFloat(bytes[offset + 2]) / 255 / alpha,
                alpha: alpha
            )
        }
    }

    private static func map(_ cgImage: CGImage) -> PixelMap? {
        var bytes = [UInt8](repeating: 0, count: mapSide * mapSide * 4)
        guard let context = CGContext(
            data: &bytes,
            width: mapSide,
            height: mapSide,
            bitsPerComponent: 8,
            bytesPerRow: mapSide * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: mapSide, height: mapSide))
        return PixelMap(bytes: bytes, side: mapSide)
    }

    private static func average(_ pixels: [Pixel]) -> Pixel {
        let count = CGFloat(pixels.count)
        return Pixel(
            red: pixels.reduce(0) { $0 + $1.red } / count,
            green: pixels.reduce(0) { $0 + $1.green } / count,
            blue: pixels.reduce(0) { $0 + $1.blue } / count,
            alpha: 1
        )
    }
}

struct BrandLogoTile: View {
    let image: UIImage
    var side: CGFloat
    var cornerRadius: CGFloat?
    var neutralBackground: Color = .white

    var body: some View {
        let render = BrandLogoInspector.render(for: image)
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? side * 0.32, style: .continuous)

        Group {
            if render.fillsTile {
                // An opaque, full-bleed logo (app-icon style): fill the tile so
                // none of the backing shows around it. The original is used, not
                // the cropped copy, so the icon keeps its own composition.
                Image(uiImage: render.roundedTile ? render.image : image)
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
            } else {
                // A mark on transparency: give it room on a neutral tile.
                let inset = side * 0.14
                Image(uiImage: render.image)
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: side - inset * 2, height: side - inset * 2)
                    .frame(width: side, height: side)
                    .background(render.background ?? neutralBackground)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(DS.Colors.separator, lineWidth: 0.5))
    }
}
