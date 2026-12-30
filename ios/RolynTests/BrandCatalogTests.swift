import UIKit
import XCTest
@testable import Rolyn

final class BrandCatalogTests: XCTestCase {

    private var allBrands: [BrandCatalog.Brand] {
        BrandCatalog.groups.flatMap(\.brands)
    }

    func testDomainsAreSafe() {
        for brand in allBrands {
            XCTAssertTrue(
                BrandDomainGuesser.isSafeDomain(brand.domain),
                "Domain \"\(brand.domain)\" (\(brand.name)) fails the provider check"
            )
        }
    }

    func testEveryDomainTakesTheDirectPath() {
        for brand in allBrands {
            XCTAssertEqual(
                BrandDomainGuesser.candidates(for: brand.domain), [brand.domain],
                "\"\(brand.name)\" would fall through to search instead of a direct request"
            )
        }
    }

    func testBrandIdsAreUnique() {
        let ids = allBrands.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testGroupsAreNamedAndFilled() {
        XCTAssertFalse(BrandCatalog.groups.isEmpty)
        let titles = BrandCatalog.groups.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        for group in BrandCatalog.groups {
            XCTAssertFalse(group.brands.isEmpty, "Empty group \"\(group.title)\"")
        }
    }

    func testMonogramIsOneUppercaseLetter() {
        for brand in allBrands {
            XCTAssertEqual(brand.monogram.count, 1)
            XCTAssertEqual(brand.monogram, brand.monogram.uppercased())
        }
    }

    func testEmptyQueryReturnsEverything() {
        XCTAssertEqual(BrandCatalog.groups(matching: " ").count, BrandCatalog.groups.count)
    }

    func testSearchFindsBrandByName() {
        let found = BrandCatalog.groups(matching: "nike")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.brands.map(\.name), ["Nike"])
    }

    func testSearchIgnoresPunctuationAndCase() {
        XCTAssertEqual(BrandCatalog.groups(matching: "H&M").first?.brands.first?.name, "H&M")
        XCTAssertEqual(BrandCatalog.groups(matching: "hm").first?.brands.first?.name, "H&M")
    }

    func testSearchMatchesDomain() {
        let found = BrandCatalog.groups(matching: "zabka")
        XCTAssertEqual(found.first?.brands.first?.name, "Żabka")
    }

    func testTitleMatchKeepsWholeGroup() {
        let found = BrandCatalog.groups(matching: "crypto")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.brands.count, BrandCatalog.groups.first { $0.title == "Crypto" }?.brands.count)
    }

    func testUnknownQueryFindsNothing() {
        XCTAssertTrue(BrandCatalog.groups(matching: "zzzz").isEmpty)
    }

    func testReceiptNameCanonicalizesLegalEntity() {
        XCTAssertEqual(BrandCatalog.canonicalReceiptName(in: "BIEDRONKA SP. Z O.O."), "Biedronka")
        XCTAssertEqual(BrandCatalog.canonicalReceiptName(in: "zabka"), "Żabka")
        XCTAssertEqual(BrandCatalog.canonicalReceiptName(in: "ZABKA MARKET 12"), "Żabka")
    }

    func testReceiptNamePrefersLongerBrand() {
        XCTAssertEqual(BrandCatalog.canonicalReceiptName(in: "Uber Eats Warszawa"), "Uber Eats")
        XCTAssertEqual(BrandCatalog.canonicalReceiptName(in: "Uber trip"), "Uber")
    }

    func testReceiptNameIgnoresPaymentNetworksAndShortTokensInsideWords() {
        XCTAssertNil(BrandCatalog.canonicalReceiptName(in: "Shopping"))
        XCTAssertNil(BrandCatalog.canonicalReceiptName(in: "Payment card"))
        XCTAssertNil(BrandCatalog.canonicalReceiptName(in: "Adobe Stock"))
        XCTAssertNil(BrandCatalog.canonicalReceiptName(in: "Receipt"))
    }

    func testReceiptCustomWordsCoverShopsNotCardNetworks() {
        XCTAssertTrue(BrandCatalog.receiptCustomWords.contains("Żabka"))
        XCTAssertTrue(BrandCatalog.receiptCustomWords.contains("Biedronka"))
        XCTAssertFalse(BrandCatalog.receiptCustomWords.contains("Visa"))
        XCTAssertFalse(BrandCatalog.receiptCustomWords.contains("Adobe"))
    }
}

@MainActor
final class BrandLogoInspectorTests: XCTestCase {

    private func image(
        width: CGFloat,
        height: CGFloat,
        opaque: Bool,
        draw: (CGContext, CGRect) -> Void
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = opaque
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            draw(context.cgContext, bounds)
        }
    }

    func testUberEatsFillsTileAndFashionBrandsAreBundled() throws {
        try XCTSkipUnless(BundledBrandLogos.areAvailable, BundledBrandLogos.missingNote)
        for name in ["Uber Eats", "H&M", "Mango"] {
            XCTAssertNotNil(BrandDomainGuesser.logoQuery(for: name))
            let data = try XCTUnwrap(BundledBrandLogos.data(for: name), name)
            let image = try XCTUnwrap(UIImage(data: data), name)
            if name == "Uber Eats" {
                XCTAssertTrue(BrandLogoInspector.render(for: image).fillsTile,
                              "Rounded app icons must not get a second inset")
            }
        }
    }

    func testStatementAliasesReturnOnlyPublicCanonicalNames() {
        let examples = [
            "HM PL0001 /Warszawa DATA TRANSAKCJI: 2026-09-01": "H&M",
            "MANGO WARSZAWA CENTRUM": "Mango",
            "JMP S.A. BIEDRONKA /WARSZAWA": "Biedronka",
            "STORE.SUPERCELL.COM": "Supercell",
            "UBER * EATS PENDI /AMSTERDAM": "Uber Eats",
            "KAUFLAND 1000": "Kaufland",
            "WWW.RESERVED.COM": "Reserved",
        ]
        for (raw, canonical) in examples {
            XCTAssertEqual(BrandDomainGuesser.logoQuery(for: raw), canonical)
            if BundledBrandLogos.areAvailable { XCTAssertNotNil(BundledBrandLogos.data(for: canonical)) }
        }
        XCTAssertNil(BrandDomainGuesser.logoQuery(for: "Unknown personal transfer 12345678901234567890123456"))
        XCTAssertGreaterThanOrEqual(BrandRegistry.brands.count, 147)
        XCTAssertEqual(Set(BrandRegistry.brands.map(\.id)).count, BrandRegistry.brands.count)
    }

    func testCategoryStoreProvidesBrandArtworkToStatisticsAndPreservesCustomImages() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        var category = Rolyn.Category(id: UUID(), name: "Mango", icon: "bag.fill", colorHex: 0xFF0000)
        try await store.save(category)
        let loaded = try await store.all(workspaceId: nil) as [Rolyn.Category]
        XCTAssertEqual(loaded.first?.imageData, BundledBrandLogos.data(for: "Mango"))
        category.imageData = Data([1, 2, 3])
        try await store.save(category)
        let custom = try await store.all(workspaceId: nil) as [Rolyn.Category]
        XCTAssertEqual(custom.first?.imageData, category.imageData)
    }

    func testWhiteOfficialWordmarkHasContrastingBacking() throws {
        try XCTSkipUnless(BundledBrandLogos.areAvailable, BundledBrandLogos.missingNote)
        let data = try XCTUnwrap(BundledBrandLogos.data(for: "Supercell"))
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertNotNil(BrandLogoInspector.render(for: image).background)
    }

    func testDownloadedLogoIsReducedBeforeCaching() throws {
        let original = image(width: 1024, height: 512, opaque: true) { context, bounds in
            UIColor.red.setFill()
            context.fill(bounds)
        }
        let png = try XCTUnwrap(original.pngData())
        let reduced = try XCTUnwrap(RemoteLogoProvider.normalizedLogo(png))
        let decoded = try XCTUnwrap(UIImage(data: reduced)?.cgImage)
        XCTAssertEqual(decoded.width, 192)
        XCTAssertEqual(decoded.height, 96)
        XCTAssertNil(RemoteLogoProvider.normalizedLogo(Data([1, 2, 3])))
    }

    func testFullBleedLogoIsKeptWhole() {
        let logo = image(width: 100, height: 100, opaque: true) { context, bounds in
            UIColor.red.setFill()
            context.fill(bounds)
        }
        let render = BrandLogoInspector.render(for: logo)

        XCTAssertEqual(render.image.size, logo.size)
        XCTAssertNotNil(render.background)
    }

    func testIconWithOwnPaddingIsCroppedToContent() {
        let logo = image(width: 100, height: 100, opaque: true) { context, bounds in
            UIColor.white.setFill()
            context.fill(bounds)
            UIColor.orange.setFill()
            context.fill(bounds.insetBy(dx: 25, dy: 25))
        }
        let render = BrandLogoInspector.render(for: logo)

        XCTAssertLessThan(render.image.size.width, logo.size.width * 0.75)
        XCTAssertLessThan(render.image.size.height, logo.size.height * 0.75)
        XCTAssertNotNil(render.background)
    }

    func testTransparentMarkIsCroppedAndHasNoBackground() {
        let logo = image(width: 100, height: 100, opaque: false) { context, bounds in
            UIColor.blue.setFill()
            context.fillEllipse(in: bounds.insetBy(dx: 20, dy: 20))
        }
        let render = BrandLogoInspector.render(for: logo)

        XCTAssertLessThan(render.image.size.width, logo.size.width * 0.85)
        XCTAssertNil(render.background)
    }

    func testWideWordmarkKeepsItsAspectRatio() {
        let logo = image(width: 240, height: 60, opaque: true) { context, bounds in
            UIColor.white.setFill()
            context.fill(bounds)
            UIColor.green.setFill()
            context.fill(bounds.insetBy(dx: 20, dy: 10))
        }
        let render = BrandLogoInspector.render(for: logo)

        XCTAssertGreaterThan(render.image.size.width, render.image.size.height * 2)
        XCTAssertNotNil(render.background)
    }
}
