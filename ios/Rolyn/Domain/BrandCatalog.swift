import Foundation

enum BrandCatalog {

    struct Brand: Identifiable, Hashable {
        var id: String { "\(name)|\(domain)" }
        let name: String
        let domain: String
        var monogram: String { String(name.prefix(1)).uppercased() }
    }

    struct Group: Identifiable, Hashable {
        var id: String { title }
        let title: String
        let brands: [Brand]
    }

    private static func brand(_ name: String, _ domain: String) -> Brand {
        Brand(name: name, domain: domain)
    }

    static func groups(matching query: String) -> [Group] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            if normalized(group.title).contains(needle) { return group }
            let hits = group.brands.filter {
                normalized($0.name).contains(needle) || normalized($0.domain).contains(needle)
            }
            return hits.isEmpty ? nil : Group(title: group.title, brands: hits)
        }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    static let groups: [Group] = [
        .init(title: "Banks & fintech", brands: [
            brand("Revolut", "revolut.com"),
            brand("Wise", "wise.com"),
            brand("PayPal", "paypal.com"),
            brand("N26", "n26.com"),
            brand("Monzo", "monzo.com"),
            brand("mBank", "mbank.pl"),
            brand("PKO BP", "pkobp.pl"),
            brand("Santander", "santander.pl"),
            brand("ING", "ing.pl"),
            brand("Millennium", "bankmillennium.pl"),
            brand("Pekao", "pekao.com.pl"),
            brand("Alior", "aliorbank.pl"),
            brand("Klarna", "klarna.com"),
        ]),
        .init(title: "Payment", brands: [
            brand("Visa", "visa.com"),
            brand("Mastercard", "mastercard.com"),
            brand("Apple Pay", "apple.com"),
            brand("Google Pay", "pay.google.com"),
            brand("Stripe", "stripe.com"),
            brand("BLIK", "blik.com"),
            brand("Przelewy24", "przelewy24.pl"),
            brand("American Express", "americanexpress.com"),
        ]),
        .init(title: "Crypto", brands: [
            brand("Binance", "binance.com"),
            brand("Coinbase", "coinbase.com"),
            brand("Kraken", "kraken.com"),
            brand("Bitcoin", "bitcoin.org"),
            brand("Ethereum", "ethereum.org"),
            brand("Tether", "tether.to"),
            brand("Ledger", "ledger.com"),
            brand("Bybit", "bybit.com"),
        ]),
        .init(title: "Groceries", brands: [
            brand("Biedronka", "biedronka.pl"),
            brand("Lidl", "lidl.pl"),
            brand("Żabka", "zabka.pl"),
            brand("Auchan", "auchan.pl"),
            brand("Carrefour", "carrefour.pl"),
            brand("Kaufland", "kaufland.pl"),
            brand("Aldi", "aldi.pl"),
            brand("Netto", "netto.pl"),
            brand("Dino", "marketdino.pl"),
            brand("Rossmann", "rossmann.pl"),
        ]),
        .init(title: "Shops", brands: [
            brand("Amazon", "amazon.com"),
            brand("Allegro", "allegro.pl"),
            brand("IKEA", "ikea.com"),
            brand("Zalando", "zalando.pl"),
            brand("Media Markt", "mediamarkt.pl"),
            brand("Empik", "empik.com"),
            brand("x-kom", "x-kom.pl"),
            brand("AliExpress", "aliexpress.com"),
            brand("Temu", "temu.com"),
            brand("Decathlon", "decathlon.pl"),
        ]),
        .init(title: "Food & delivery", brands: [
            brand("Uber Eats", "ubereats.com"),
            brand("Glovo", "glovoapp.com"),
            brand("Wolt", "wolt.com"),
            brand("Pyszne.pl", "pyszne.pl"),
            brand("McDonald's", "mcdonalds.com"),
            brand("KFC", "kfc.pl"),
            brand("Burger King", "burgerking.pl"),
            brand("Starbucks", "starbucks.com"),
            brand("Domino's", "dominos.pl"),
            brand("Costa Coffee", "costacoffee.pl"),
        ]),
        .init(title: "Transport", brands: [
            brand("Uber", "uber.com"),
            brand("Bolt", "bolt.eu"),
            brand("FREE NOW", "free-now.com"),
            brand("Koleo", "koleo.pl"),
            brand("PKP Intercity", "intercity.pl"),
            brand("Jakdojade", "jakdojade.pl"),
            brand("Orlen", "orlen.pl"),
            brand("Shell", "shell.pl"),
            brand("BP", "bp.com"),
            brand("Circle K", "circlek.pl"),
            brand("Panek", "panek.eu"),
            brand("Traficar", "traficar.pl"),
        ]),
        .init(title: "Travel", brands: [
            brand("Booking.com", "booking.com"),
            brand("Airbnb", "airbnb.com"),
            brand("Ryanair", "ryanair.com"),
            brand("Wizz Air", "wizzair.com"),
            brand("LOT", "lot.com"),
            brand("Lufthansa", "lufthansa.com"),
            brand("Skyscanner", "skyscanner.net"),
            brand("Kiwi.com", "kiwi.com"),
            brand("Tripadvisor", "tripadvisor.com"),
            brand("Trivago", "trivago.com"),
        ]),
        .init(title: "Streaming", brands: [
            brand("Netflix", "netflix.com"),
            brand("Spotify", "spotify.com"),
            brand("YouTube", "youtube.com"),
            brand("Apple Music", "music.apple.com"),
            brand("Disney+", "disneyplus.com"),
            brand("HBO Max", "max.com"),
            brand("Prime Video", "primevideo.com"),
            brand("Twitch", "twitch.tv"),
            brand("SoundCloud", "soundcloud.com"),
            brand("Tidal", "tidal.com"),
            brand("Canal+", "canalplus.com"),
            brand("Player", "player.pl"),
        ]),
        .init(title: "Services", brands: [
            brand("Google", "google.com"),
            brand("Apple", "apple.com"),
            brand("Microsoft", "microsoft.com"),
            brand("OpenAI", "openai.com"),
            brand("Notion", "notion.so"),
            brand("Zoom", "zoom.us"),
            brand("Dropbox", "dropbox.com"),
            brand("Adobe", "adobe.com"),
            brand("GitHub", "github.com"),
            brand("Figma", "figma.com"),
            brand("Slack", "slack.com"),
            brand("Canva", "canva.com"),
        ]),
        .init(title: "Mobile & internet", brands: [
            brand("Orange", "orange.pl"),
            brand("Play", "play.pl"),
            brand("Plus", "plus.pl"),
            brand("T-Mobile", "t-mobile.pl"),
            brand("Vodafone", "vodafone.com"),
            brand("UPC", "upc.pl"),
            brand("Netia", "netia.pl"),
            brand("Vectra", "vectra.pl"),
        ]),
        .init(title: "Fashion & sport", brands: [
            brand("Zara", "zara.com"),
            brand("H&M", "hm.com"),
            brand("Nike", "nike.com"),
            brand("Adidas", "adidas.com"),
            brand("Reserved", "reserved.com"),
            brand("Sinsay", "sinsay.com"),
            brand("Vinted", "vinted.pl"),
            brand("Uniqlo", "uniqlo.com"),
            brand("Zalando Lounge", "zalando-lounge.pl"),
            brand("Medicover Sport", "medicoversport.pl"),
        ]),
        .init(title: "Health", brands: [
            brand("Medicover", "medicover.pl"),
            brand("LUX MED", "luxmed.pl"),
            brand("Doz.pl", "doz.pl"),
            brand("Gemini", "aptekagemini.pl"),
            brand("Znany Lekarz", "znanylekarz.pl"),
        ]),
    ]

    /// Shop names fed to Vision as `customWords` so OCR prefers "Żabka" over
    /// "Zabka" / "ZABKA". Payment networks and software brands stay out — they
    /// print on every receipt and would steal the merchant.
    static var receiptCustomWords: [String] {
        receiptNeedles.map(\.name)
    }

    /// Longest catalog shop that appears as a whole token in `text`.
    /// "BIEDRONKA SP. Z O.O." → "Biedronka"; "Shopping" does not become "ING".
    static func canonicalReceiptName(in text: String) -> String? {
        let haystack = receiptNormalizer.normalize(text)
        guard !haystack.isEmpty else { return nil }
        return receiptNeedles.first { _, needle in
            matchesReceiptToken(haystack: haystack, needle: needle)
        }?.name
    }

    private static let receiptShopGroupTitles: Set<String> = [
        "Groceries", "Shops", "Food & delivery", "Transport",
        "Fashion & sport", "Health", "Mobile & internet",
    ]

    private static let receiptNormalizer = MerchantNormalizer()

    private static let receiptNeedles: [(name: String, needle: String)] = {
        let normalizer = MerchantNormalizer()
        return groups
            .filter { receiptShopGroupTitles.contains($0.title) }
            .flatMap(\.brands)
            .compactMap { brand -> (name: String, needle: String)? in
                let needle = normalizer.normalize(brand.name)
                return needle.isEmpty ? nil : (brand.name, needle)
            }
            .sorted { lhs, rhs in
                let leftWords = lhs.needle.split(separator: " ").count
                let rightWords = rhs.needle.split(separator: " ").count
                return leftWords == rightWords
                    ? lhs.needle.count > rhs.needle.count
                    : leftWords > rightWords
            }
    }()

    private static func matchesReceiptToken(haystack: String, needle: String) -> Bool {
        haystack == needle
            || haystack.hasPrefix(needle + " ")
            || haystack.hasSuffix(" " + needle)
            || haystack.contains(" " + needle + " ")
    }
}
