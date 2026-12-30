import UIKit
import XCTest
@testable import Rolyn

final class IconCatalogTests: XCTestCase {

    func testEverySymbolResolvesToSystemSymbol() {
        for group in IconCatalog.symbolGroups {
            for symbol in group.symbols {
                XCTAssertNotNil(
                    UIImage(systemName: symbol),
                    "SF Symbol \"\(symbol)\" from group \"\(group.title)\" does not exist"
                )
            }
        }
    }

    func testGroupsHaveNoInternalDuplicates() {
        for group in IconCatalog.symbolGroups {
            XCTAssertEqual(
                Set(group.symbols).count, group.symbols.count,
                "Duplicate icon inside group \"\(group.title)\""
            )
        }
        for group in IconCatalog.emojiGroups {
            let values = group.items.map(\.value)
            XCTAssertEqual(Set(values).count, values.count, "Duplicate emoji in \"\(group.title)\"")
        }
    }

    func testGroupTitlesAreUnique() {
        let symbolTitles = IconCatalog.symbolGroups.map(\.title)
        XCTAssertEqual(Set(symbolTitles).count, symbolTitles.count)
        let emojiTitles = IconCatalog.emojiGroups.map(\.title)
        XCTAssertEqual(Set(emojiTitles).count, emojiTitles.count)
    }

    func testEmojiDetection() {
        for group in IconCatalog.emojiGroups {
            for item in group.items {
                XCTAssertTrue(IconCatalog.isEmoji(item.value), "\"\(item.value)\" not recognized as emoji")
                XCTAssertFalse(item.name.isEmpty)
            }
        }
        for group in IconCatalog.symbolGroups {
            for symbol in group.symbols {
                XCTAssertFalse(IconCatalog.isEmoji(symbol), "\"\(symbol)\" mistaken for emoji")
            }
        }
        XCTAssertFalse(IconCatalog.isEmoji(""))
    }

    func testEmptyQueryReturnsEverything() {
        XCTAssertEqual(IconCatalog.symbolGroups(matching: "").count, IconCatalog.symbolGroups.count)
        XCTAssertEqual(IconCatalog.emojiGroups(matching: "  ").count, IconCatalog.emojiGroups.count)
    }

    func testTitleMatchKeepsWholeGroup() {
        let found = IconCatalog.symbolGroups(matching: "food")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.symbols.count, IconCatalog.symbolGroups.first?.symbols.count)
    }

    func testSymbolMatchTrimsGroupToHits() {
        let found = IconCatalog.symbolGroups(matching: "pawprint")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.title, "Pets")
        XCTAssertEqual(found.first?.symbols, ["pawprint.fill"])
    }

    func testSearchIgnoresPunctuation() {
        let found = IconCatalog.symbolGroups(matching: "cup and saucer")
        XCTAssertEqual(found.first?.symbols, ["cup.and.saucer.fill"])
    }

    func testEmojiSearchMatchesName() {
        let found = IconCatalog.emojiGroups(matching: "sushi")
        XCTAssertEqual(found.first?.items.map(\.value), ["🍣"])
    }

    func testUnknownQueryFindsNothing() {
        XCTAssertTrue(IconCatalog.symbolGroups(matching: "zzzz").isEmpty)
        XCTAssertTrue(IconCatalog.emojiGroups(matching: "zzzz").isEmpty)
    }
}

final class PhotoIconDraftTests: XCTestCase {

    private func image(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .image { context in
                UIColor.red.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
    }

    func testDefaultFrameFillsSquareAndCentres() {
        let draft = PhotoIconDraft(image: image(width: 200, height: 100))
        let frame = draft.frame(in: 256)

        XCTAssertEqual(frame.width, 512, accuracy: 0.01)
        XCTAssertEqual(frame.height, 256, accuracy: 0.01)
        XCTAssertEqual(frame.minX, -128, accuracy: 0.01)
        XCTAssertEqual(frame.minY, 0, accuracy: 0.01)
        XCTAssertTrue(frame.contains(CGRect(x: 0, y: 0, width: 256, height: 256)))
    }

    func testZoomAndOffsetMoveTheCrop() {
        var draft = PhotoIconDraft(image: image(width: 100, height: 100))
        draft.zoom = 2
        draft.offsetX = 1
        draft.offsetY = -1
        let frame = draft.frame(in: 256)

        XCTAssertEqual(frame.width, 512, accuracy: 0.01)
        XCTAssertEqual(frame.minX, 0, accuracy: 0.01)     // −128 + 128
        XCTAssertEqual(frame.minY, -256, accuracy: 0.01)  // −128 − 128
    }

    func testRenderedIsSquareJPEG() throws {
        let draft = PhotoIconDraft(image: image(width: 400, height: 200))
        let data = try XCTUnwrap(draft.rendered(side: 128))
        let rendered = try XCTUnwrap(UIImage(data: data))

        XCTAssertEqual(rendered.size.width, 128, accuracy: 0.01)
        XCTAssertEqual(rendered.size.height, 128, accuracy: 0.01)
    }

    func testPreparedDownscalesLargePhotos() throws {
        let data = try XCTUnwrap(image(width: 3000, height: 1500).pngData())
        let prepared = try XCTUnwrap(PhotoIconDraft.prepared(data, maxSide: 1024))

        XCTAssertEqual(prepared.size.width, 1024, accuracy: 1)
        XCTAssertEqual(prepared.size.height, 512, accuracy: 1)
    }

    func testPreparedKeepsSmallPhotosAsIs() throws {
        let data = try XCTUnwrap(image(width: 300, height: 200).pngData())
        let prepared = try XCTUnwrap(PhotoIconDraft.prepared(data, maxSide: 1024))

        XCTAssertEqual(prepared.size.width, 300, accuracy: 1)
        XCTAssertEqual(prepared.size.height, 200, accuracy: 1)
    }
}
