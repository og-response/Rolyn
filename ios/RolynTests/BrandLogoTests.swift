import XCTest
import Synchronization
@testable import Rolyn

final class BrandDomainGuesserTests: XCTestCase {

    func testKnownBrandsMapToRealDomains() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Nike"), "nike.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Biedronka"), "biedronka.pl")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Bolt"), "bolt.eu")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Glovo"), "glovoapp.com")
    }

    func testUnknownSingleWordFallsBackToDotCom() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Wikipedia"), "wikipedia.com")
    }

    func testCaseAndWhitespaceIgnored() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "  NIKE  "), "nike.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "nIkE"), "nike.com")
    }

    func testMultiWordNamesCollapse() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Uber Eats"), "ubereats.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "H&M"), "handm.com")
    }

    func testPolishBrandAliases() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Żabka"), "zabka.pl")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "zappka"), "zabka.pl")
        XCTAssertEqual(BrandDomainGuesser.candidates(for: "Jakdojade"), ["jakdojade.pl"])
        XCTAssertEqual(BrandDomainGuesser.candidates(for: "MPK Kraków"), ["mpk.krakow.pl"])
        XCTAssertEqual(BrandDomainGuesser.candidates(for: "MKP Krakow"), ["mpk.krakow.pl"])
    }

    func testLocalCompanyCandidatesIncludePolishAndCityDomains() {
        XCTAssertEqual(
            BrandDomainGuesser.candidates(for: "XYZ Gdańsk"),
            ["xyz.gdansk.pl", "xyz-gdansk.pl", "xyzgdansk.pl", "xyzgdansk.com"]
        )
    }

    func testGenericCategoryNamesAreSkipped() {
        XCTAssertNil(BrandDomainGuesser.domain(for: "Groceries"))
        XCTAssertNil(BrandDomainGuesser.domain(for: "transport"))
        XCTAssertNil(BrandDomainGuesser.domain(for: "food"))
        XCTAssertNil(BrandDomainGuesser.domain(for: "Other"))
    }

    func testLogoQueryOnlyKnownShops() {
        XCTAssertEqual(BrandDomainGuesser.logoQuery(for: "Biedronka"), "Biedronka")
        XCTAssertEqual(BrandDomainGuesser.logoQuery(for: "  Żabka  "), "Żabka")
        XCTAssertNil(BrandDomainGuesser.logoQuery(for: "Groceries"))
        XCTAssertNil(BrandDomainGuesser.logoQuery(for: "Corner Cafe"))
        XCTAssertNil(BrandDomainGuesser.logoQuery(for: nil))
    }

    func testTooShortIsSkipped() {
        XCTAssertNil(BrandDomainGuesser.domain(for: ""))
        XCTAssertNil(BrandDomainGuesser.domain(for: "A"))
        XCTAssertNil(BrandDomainGuesser.domain(for: "  "))
    }

    func testExplicitDomainKept() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "nike.com"), "nike.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "https://www.zara.com/pl"), "zara.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "shop.example.co.uk"), "shop.example.co.uk")
    }

    func testPunctuationOnlyIsSkipped() {
        XCTAssertNil(BrandDomainGuesser.domain(for: "!!!"))
        XCTAssertNil(BrandDomainGuesser.domain(for: "123"), "digits with no letters are not a brand")
    }

    func testMalformedDomainFallsBackToSlug() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "shop."), "shop.com")
    }

    /// An everyday category word is not a company: "coffee" must not send a
    /// request anywhere, even though a coffee-shop chain is called that.
    func testEverydayCategoryWordsNeverReachTheNetwork() {
        for name in ["coffee", "rent", "subscriptions", "salary", "taxi", "medicine", "groceries"] {
            XCTAssertNil(BrandDomainGuesser.domain(for: name), "\"\(name)\" is a category, not a brand")
            XCTAssertEqual(BrandDomainGuesser.candidates(for: name), [], "\"\(name)\"")
        }
    }

    /// Any ordinary noun is a category name — typing one must not fire a
    /// network search for a company logo.
    func testOrdinaryNounsNeverReachTheNetwork() {
        for name in ["banana", "tomato", "bread", "milk", "cheese", "gym"] {
            XCTAssertNil(BrandDomainGuesser.domain(for: name), "\"\(name)\"")
            XCTAssertEqual(BrandDomainGuesser.candidates(for: name), [], "\"\(name)\"")
        }
    }

    /// A company named after a word stays a company: the brand tables are
    /// consulted before the dictionary, so "Apple" is not fruit here.
    func testKnownBrandsOutrankTheDictionary() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Apple"), "apple.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Żabka"), "zabka.pl")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Bolt"), "bolt.eu")
    }

    /// The block must not swallow real brands.
    func testBrandsStillResolveAfterTheCategoryBlock() {
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Nike"), "nike.com")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Żabka"), "zabka.pl")
        XCTAssertEqual(BrandDomainGuesser.domain(for: "Bolt"), "bolt.eu")
    }

    func testKnownDomainOnlyReturnsExactMatches() {
        XCTAssertEqual(BrandDomainGuesser.knownDomain(for: "Nike"), "nike.com")
        XCTAssertNil(BrandDomainGuesser.knownDomain(for: "Wikipedia"))
    }
}

final class LogoSourceTests: XCTestCase {

    func testLogoRequestAsksTheFunctionWithNameAndDomain() throws {
        guard let host = LogoAPIKeys.logoServerHost else { return }
        let request = try XCTUnwrap(RolynLogoServer.request(for: "Żabka"))
        let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(request.url?.host, host)
        XCTAssertEqual(request.url?.path, "/functions/v1/Rolyn-logo")
        XCTAssertEqual(items.first { $0.name == "domain" }?.value, "zabka.pl")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "apikey"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.httpBody)
    }

    func testUnknownMerchantIsLookedUpByGuessedDomain() throws {
        guard LogoAPIKeys.logoServerHost != nil else { return }
        let request = try XCTUnwrap(RolynLogoServer.request(for: "Blue Bottle"))
        let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "domain" }?.value, "bluebottle.com")
    }

    func testPrivateNamesCannotLeaveDevice() {
        for name in ["My account 112233", "PrivateSyntheticAccount112233", "Mango 12345678901234567890123456"] {
            XCTAssertNil(RolynLogoServer.request(for: name, domainHint: "mango.com"))
        }
    }

}

final class LogoProviderTests: XCTestCase {

    private static let unbundledBrand = "Slack"

    @MainActor
    func testRemoteLookupIsOnByDefault() {
        XCTAssertTrue(AppSettings.brandLogoLookupDefault)
    }

    func testDisabledProviderReturnsOnlyBundledLogos() async throws {
        try XCTSkipUnless(BundledBrandLogos.areAvailable, BundledBrandLogos.missingNote)
        let provider = DisabledLogoProvider()
        let unbundled = await provider.logo(forBrand: Self.unbundledBrand)
        let bundled = await provider.logo(forBrand: "Nike")
        XCTAssertNil(unbundled)
        XCTAssertNotNil(bundled)
    }

    func testRemoteProviderSkipsGenericNames() async {
        let provider = RemoteLogoProvider(
            session: Self.failingSession(),
            isLookupAllowed: { true }
        )
        let data = await provider.logo(forBrand: "Groceries")
        XCTAssertNil(data)
    }

    func testRemoteProviderReturnsNilOnNetworkFailure() async {
        let provider = RemoteLogoProvider(
            session: Self.failingSession(),
            isLookupAllowed: { true }
        )
        let data = await provider.logo(forBrand: "SomeUnlikelyBrandName12345")
        XCTAssertNil(data, "a network error must not crash the screen")
    }

    func testRemoteProviderDoesNotRequestWithoutConsent() async {
        XCTAssertNotNil(
            BrandRegistry.exact(Self.unbundledBrand),
            "a brand the server does not know is never requested, consent or not"
        )
        BlockingURLProtocol.reset()
        let provider = RemoteLogoProvider(
            session: Self.failingSession(),
            isLookupAllowed: { false }
        )

        let logo = await provider.logo(forBrand: Self.unbundledBrand)
        XCTAssertNil(logo)
        XCTAssertEqual(BlockingURLProtocol.requestCount, 0)
    }

    private static func failingSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BlockingURLProtocol.self]
        configuration.timeoutIntervalForRequest = 1
        return URLSession(configuration: configuration)
    }
}

private final class BlockingURLProtocol: URLProtocol {
    private static let requestCounter = Mutex(0)

    static var requestCount: Int {
        requestCounter.withLock { $0 }
    }

    static func reset() {
        requestCounter.withLock { $0 = 0 }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCounter.withLock { $0 += 1 }
        guard let url = request.url, let client else { return }
        let response = HTTPURLResponse(
            url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension BundledBrandLogos {
    static var areAvailable: Bool { data(for: "Mango") != nil }
    static let missingNote = "The logos of other companies are not in the repository."
}

final class BundledBrandLogoCoverageTests: XCTestCase {
    func testEveryRegistryBrandShipsALogoExceptKnownGaps() throws {
        try XCTSkipUnless(BundledBrandLogos.areAvailable, BundledBrandLogos.missingNote)
        let gaps: Set<String> = ["Santander", "Przelewy24", "Domino's", "Orlen", "Panek", "Slack", "Plus", "UPC", "Sinsay", "Znany Lekarz"]
        let missing = BrandRegistry.brands.map(\.name).filter { !gaps.contains($0) && BundledBrandLogos.data(for: $0) == nil }
        XCTAssertEqual(missing, [])
    }
}
