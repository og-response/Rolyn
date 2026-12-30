import Foundation

enum LogoAPIKeys {
    /// The publishable key and backend host are injected at build time and are
    /// intentionally absent from source control. If either is not configured,
    /// remote logo lookup is off.
    static var logoServerAnonKey: String? { infoValue(for: "LOGO_SERVER_ANON_KEY") }
    static var logoServerHost: String? { infoValue(for: "LOGO_SERVER_HOST") }

    private static func infoValue(for key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum RolynLogoServer {
    /// Built from the injected host. The generic Supabase Edge Function path
    /// stays in code because it reveals nothing beyond the app name.
    private static var endpoint: URL? {
        guard let host = LogoAPIKeys.logoServerHost else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/functions/v1/Rolyn-logo"
        return components.url
    }

    static func request(for brandName: String, domainHint: String? = nil) -> URLRequest? {
        let registry = BrandRegistry.exact(brandName)
            ?? BrandRegistry.brands.first(where: { $0.domain == brandName.lowercased() })
        let name = registry?.name ?? brandName.trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = registry?.domain ?? domainHint ?? BrandDomainGuesser.domain(for: brandName)
        guard (2...40).contains(name.count),
              registry != nil || name.filter(\.isNumber).count < 3,
              let domain, BrandDomainGuesser.isSafeDomain(domain),
              let key = LogoAPIKeys.logoServerAnonKey,
              var components = endpoint.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        else { return nil }
        components.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "domain", value: domain)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }
}
