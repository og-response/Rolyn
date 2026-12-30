import SwiftUI
import UIKit

struct PhotoIconDraft: Equatable {
    var image: UIImage
    var zoom: Double = 1
    var offsetX: Double = 0
    var offsetY: Double = 0

    static let zoomRange: ClosedRange<Double> = 1...3
    static let offsetRange: ClosedRange<Double> = -1...1

    func frame(in side: CGFloat) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else {
            return CGRect(origin: .zero, size: CGSize(width: side, height: side))
        }
        let fill = max(side / image.size.width, side / image.size.height) * zoom
        let size = CGSize(width: image.size.width * fill, height: image.size.height * fill)
        return CGRect(
            x: (side - size.width) / 2 + offsetX * side / 2,
            y: (side - size.height) / 2 + offsetY * side / 2,
            width: size.width,
            height: size.height
        )
    }

    func rendered(side: CGFloat = 256) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        let output = UIGraphicsImageRenderer(size: square.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(square)
            image.draw(in: frame(in: side))
        }
        return output.jpegData(compressionQuality: 0.9)
    }

    static func prepared(_ data: Data, maxSide: CGFloat = 1024) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }

        let scale = min(1, maxSide / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

struct PhotoIconPreview: View {
    let draft: PhotoIconDraft
    let side: CGFloat

    var body: some View {
        let rect = draft.frame(in: side)
        Image(uiImage: draft.image)
            .resizable()
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .frame(width: side, height: side, alignment: .topLeading)
            .clipped()
    }
}
