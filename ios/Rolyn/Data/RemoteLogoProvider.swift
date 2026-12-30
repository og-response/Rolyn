import Foundation
import ImageIO

actor RemoteLogoProvider: LogoProvider {

    typealias ConsentCheck = @Sendable () async -> Bool

    private enum ServerLookup {
        case logo(Data)
        case notFound
        case unavailable
    }

    private let session: URLSession
    private let cacheDirectory: URL
    private let isLookupAllowed: ConsentCheck

    init(
        session: URLSession? = nil,
        isLookupAllowed: @escaping ConsentCheck = {
            await MainActor.run { AppSettings.shared.brandLogoLookup }
        }
    ) {
        self.isLookupAllowed = isLookupAllowed
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 8
            configuration.timeoutIntervalForResource = 15
            configuration.waitsForConnectivity = false
            configuration.httpMaximumConnectionsPerHost = 4
            configuration.httpAdditionalHeaders = [
                "User-Agent": "Rolyn/1.0 (brand logo lookup; iOS)"
            ]
            self.session = URLSession(configuration: configuration)
        }
        // v6 stores only thumbnails, invalidating older full-resolution downloads.
        let caches = URL.cachesDirectory.appending(path: "BrandLogos-v6", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        cacheDirectory = caches
    }

    func logo(forBrand name: String) async -> Data? {
        await logo(forBrand: name, domainHint: nil)
    }

    private func logo(forBrand name: String, domainHint explicitHint: String?) async -> Data? {
        if let local = BundledBrandLogos.data(for: name) { return local }
        guard await requestIsAllowed() else { return nil }
        let domainHint = explicitHint ?? BrandDomainGuesser.knownDomain(for: name)
        // Skip generic names with no resolvable brand domain (e.g. "Groceries").
        let hasTarget = domainHint != nil || !BrandDomainGuesser.candidates(for: name).isEmpty
        guard hasTarget, let cacheKey = BrandDomainGuesser.cacheKey(for: name) else { return nil }
        if let cached = cachedLogo(key: cacheKey) { return cached }
        if isFreshMiss(key: cacheKey) { return nil }

        switch await fetchServerLogo(
            for: name.trimmingCharacters(in: .whitespacesAndNewlines),
            domainHint: domainHint
        ) {
        case .logo(let data):
            guard await requestIsAllowed() else { return nil }
            store(data, key: cacheKey)
            return data
        case .notFound:
            storeMiss(key: cacheKey)
            return nil
        case .unavailable:
            storeRetry(key: cacheKey)
            return nil
        }
    }

    func warmKnownBrands(_ brands: [BrandCatalog.Brand], batchSize: Int = 6) async {
        guard await requestIsAllowed() else { return }
        let marker = cacheDirectory.appending(path: "catalog-v2.complete")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }

        let knownBrands = brands.filter { BrandDomainGuesser.isSafeDomain($0.domain) }
        let safeBatchSize = max(1, min(batchSize, 8))
        var start = 0
        while start < knownBrands.count, !Task.isCancelled {
            let end = min(start + safeBatchSize, knownBrands.count)
            let batch = Array(knownBrands[start..<end])
            await withTaskGroup(of: Void.self) { group in
                for brand in batch {
                    group.addTask { [weak self] in
                        await self?.warm(brand)
                    }
                }
            }
            start = end
        }

        guard await requestIsAllowed() else { return }
        try? Data().write(to: marker, options: .atomic)
    }

    private func warm(_ brand: BrandCatalog.Brand) async {
        guard let nameKey = BrandDomainGuesser.cacheKey(for: brand.name),
              let domainKey = BrandDomainGuesser.cacheKey(for: brand.domain)
        else { return }
        if let cached = cachedLogo(key: domainKey) {
            store(cached, key: nameKey)
            return
        }
        guard let data = await logo(forBrand: brand.name, domainHint: brand.domain) else { return }
        store(data, key: domainKey)
    }

    // MARK: - Images

    private func fetchServerLogo(for name: String, domainHint: String? = nil) async -> ServerLookup {
        guard await requestIsAllowed() else { return .unavailable }
        guard let request = RolynLogoServer.request(for: name, domainHint: domainHint) else {
            return .notFound
        }
        do {
            let (data, response) = try await boundedData(for: request, maximumBytes: 8_000_000)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            if http.statusCode == 404 { return .notFound }
            guard http.statusCode == 200,
                  data.count >= 200,
                  data.count <= 8_000_000,
                  http.mimeType?.lowercased().hasPrefix("image/") == true,
                  let normalized = Self.normalizedLogo(data) else { return .unavailable }
            return .logo(normalized)
        } catch {
            return .unavailable
        }
    }

    nonisolated static func normalizedLogo(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let pixelWidth = width.intValue
        let pixelHeight = height.intValue
        guard pixelWidth >= 24, pixelHeight >= 24,
              pixelWidth <= 4_096, pixelHeight <= 4_096,
              Int64(pixelWidth) * Int64(pixelHeight) <= 16_777_216 else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 192,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    // MARK: - Network and cache

    private func requestIsAllowed() async -> Bool {
        guard !Task.isCancelled else { return false }
        return await isLookupAllowed()
    }

    /// Stops reading at the cap instead of buffering an arbitrarily large
    /// response before checking its size.
    private func boundedData(
        for request: URLRequest,
        maximumBytes: Int
    ) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        let expected = response.expectedContentLength
        guard expected < 0 || expected <= Int64(maximumBytes) else {
            throw URLError(.dataLengthExceedsMaximum)
        }

        var data = Data()
        if expected > 0 {
            data.reserveCapacity(min(Int(expected), maximumBytes))
        }
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumBytes else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            data.append(byte)
        }
        return (data, response)
    }

    private func cacheURL(key: String) -> URL {
        cacheDirectory.appending(path: "\(key).img")
    }

    // Validated once on store; AvatarImageCache rejects anything corrupt on read.
    private func cachedLogo(key: String) -> Data? {
        let url = cacheURL(key: key)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              Date.now.timeIntervalSince(modified) < 7 * 24 * 60 * 60,
              let data = try? Data(contentsOf: url) else { return nil }
        return data
    }

    private func store(_ data: Data, key: String) {
        try? data.write(to: cacheURL(key: key), options: .atomic)
        try? FileManager.default.removeItem(at: missURL(key: key))
        try? FileManager.default.removeItem(at: retryURL(key: key))
        trimDiskCache()
    }

    /// Evict oldest downloaded files; bundled artwork is never touched.
    private func trimDiskCache() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: cacheDirectory,
            includingPropertiesForKeys: Array(keys)) else { return }
        let files = urls.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var total = files.reduce(0) { $0 + $1.1 }
        var count = files.count
        for (url, size, _) in files {
            guard total > 20 * 1024 * 1024 || count > 2000 else { break }
            if (try? FileManager.default.removeItem(at: url)) != nil { total -= size; count -= 1 }
        }
    }

    // MARK: - Negative cache

    private static let missTTL: TimeInterval = 12 * 60 * 60
    /// A server that is down or erroring must not be asked again on every
    /// list rebuild, so a transient failure is remembered briefly too.
    private static let retryTTL: TimeInterval = 10 * 60

    private func missURL(key: String) -> URL {
        cacheDirectory.appending(path: "\(key).miss")
    }

    private func retryURL(key: String) -> URL {
        cacheDirectory.appending(path: "\(key).retry")
    }

    private func isFreshMiss(key: String) -> Bool {
        isFresh(missURL(key: key), ttl: Self.missTTL) || isFresh(retryURL(key: key), ttl: Self.retryTTL)
    }

    private func isFresh(_ url: URL, ttl: TimeInterval) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let stamp = attributes[.modificationDate] as? Date else { return false }
        guard Date.now.timeIntervalSince(stamp) < ttl else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }

    private func storeMiss(key: String) {
        try? Data().write(to: missURL(key: key), options: .atomic)
    }

    private func storeRetry(key: String) {
        try? Data().write(to: retryURL(key: key), options: .atomic)
    }

}

struct DisabledLogoProvider: LogoProvider {
    func logo(forBrand name: String) async -> Data? { BundledBrandLogos.data(for: name) }
}
