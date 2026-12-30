import Foundation

enum IconCatalog {

    struct SymbolGroup: Identifiable, Hashable {
        var id: String { title }
        let title: String
        let symbols: [String]
    }

    struct Emoji: Identifiable, Hashable {
        var id: String { value }
        let value: String
        let name: String
    }

    struct EmojiGroup: Identifiable, Hashable {
        var id: String { title }
        let title: String
        let items: [Emoji]
    }

    static func isEmoji(_ icon: String) -> Bool {
        !icon.isEmpty && !icon.allSatisfy(\.isASCII)
    }

    static let allIcons: Set<String> = Set(
        symbolGroups.flatMap(\.symbols) + emojiGroups.flatMap { $0.items.map(\.value) }
    )

    static func symbolGroups(matching query: String) -> [SymbolGroup] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return symbolGroups }
        return symbolGroups.compactMap { group in
            if normalized(group.title).contains(needle) { return group }
            let hits = group.symbols.filter { normalized($0).contains(needle) }
            return hits.isEmpty ? nil : SymbolGroup(title: group.title, symbols: hits)
        }
    }

    static func emojiGroups(matching query: String) -> [EmojiGroup] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return emojiGroups }
        return emojiGroups.compactMap { group in
            if normalized(group.title).contains(needle) { return group }
            let hits = group.items.filter { normalized($0.name).contains(needle) }
            return hits.isEmpty ? nil : EmojiGroup(title: group.title, items: hits)
        }
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static let symbolGroups: [SymbolGroup] = [
        .init(title: "Food", symbols: [
            "fork.knife", "cup.and.saucer.fill", "mug.fill", "takeoutbag.and.cup.and.straw.fill",
            "carrot.fill", "birthday.cake.fill", "popcorn.fill",
            "wineglass.fill", "waterbottle.fill",
        ]),
        .init(title: "Groceries", symbols: [
            "cart.fill", "basket.fill", "storefront.fill", "bag.fill", "refrigerator.fill",
        ]),
        .init(title: "Transport", symbols: [
            "car.fill", "bus.fill", "tram.fill", "train.side.front.car", "bicycle",
            "fuelpump.fill", "parkingsign.circle.fill", "car.side.fill", "figure.walk", "scooter",
        ]),
        .init(title: "Travel", symbols: [
            "airplane", "suitcase.fill", "bed.double.fill", "globe.europe.africa.fill",
            "beach.umbrella.fill", "mountain.2.fill", "map.fill", "ticket.fill",
        ]),
        .init(title: "Utilities", symbols: [
            "bolt.fill", "flame.fill", "drop.fill", "thermometer.medium", "wifi",
            "antenna.radiowaves.left.and.right", "lightbulb.fill", "powerplug.fill", "trash.fill",
        ]),
        .init(title: "Health", symbols: [
            "cross.case.fill", "pills.fill", "syringe.fill", "stethoscope", "heart.fill",
            "bandage.fill", "cross.vial.fill", "eye.fill", "ear.fill",
        ]),
        .init(title: "Sport", symbols: [
            "figure.run", "dumbbell.fill", "figure.pool.swim", "figure.yoga", "soccerball",
            "basketball.fill", "tennis.racket", "figure.skiing.downhill", "medal.fill",
        ]),
        .init(title: "Beauty", symbols: [
            "comb.fill", "scissors", "sparkles", "mouth.fill", "nose.fill",
            "hand.raised.fill", "figure.dress.line.vertical.figure",
        ]),
        .init(title: "Clothing", symbols: [
            "tshirt.fill", "shoe.fill", "eyeglasses", "handbag.fill", "crown.fill", "applewatch",
        ]),
        .init(title: "Entertainment", symbols: [
            "tv.fill", "gamecontroller.fill", "theatermasks.fill", "music.note", "film.fill",
            "play.circle.fill", "headphones", "slider.horizontal.3",
        ]),
        .init(title: "Education", symbols: [
            "book.fill", "graduationcap.fill", "pencil", "books.vertical.fill", "globe",
            "brain.head.profile", "character.book.closed.fill", "studentdesk",
        ]),
        .init(title: "Kids", symbols: [
            "figure.and.child.holdinghands", "teddybear.fill", "stroller.fill", "textformat.abc",
            "puzzlepiece.fill", "balloon.fill",
        ]),
        .init(title: "Pets", symbols: [
            "pawprint.fill", "dog.fill", "cat.fill", "bird.fill", "fish.fill",
            "hare.fill", "tortoise.fill", "ant.fill",
        ]),
        .init(title: "Home", symbols: [
            "house.fill", "sofa.fill", "lamp.desk.fill", "washer.fill", "fan.fill",
            "bathtub.fill", "sink.fill", "key.fill",
        ]),
        .init(title: "Repair", symbols: [
            "wrench.and.screwdriver.fill", "hammer.fill", "screwdriver.fill",
            "paintbrush.pointed.fill", "ruler.fill", "wrench.adjustable.fill",
        ]),
        .init(title: "Tech", symbols: [
            "iphone", "laptopcomputer", "desktopcomputer", "keyboard.fill", "computermouse.fill",
            "printer.fill", "headphones", "applewatch", "airpods",
        ]),
        .init(title: "Gifts", symbols: [
            "gift.fill", "gift.circle.fill", "heart.circle.fill", "party.popper.fill",
            "balloon.2.fill", "sparkles",
        ]),
        .init(title: "Charity", symbols: [
            "hands.clap.fill", "heart.fill", "hand.raised.fill", "person.3.fill",
            "flag.fill", "shield.fill",
        ]),
        .init(title: "Work", symbols: [
            "briefcase.fill", "building.2.fill", "person.badge.clock.fill", "doc.text.fill",
            "calendar.badge.clock", "clock.fill",
        ]),
        .init(title: "Freelance", symbols: [
            "laptopcomputer", "hammer.fill", "paintbrush.fill", "camera.fill",
            "ruler.fill", "wrench.adjustable.fill",
        ]),
        .init(title: "Business", symbols: [
            "chart.bar.fill", "chart.pie.fill", "briefcase.circle.fill", "signature",
            "building.columns.fill", "chart.xyaxis.line",
        ]),
        .init(title: "Finance", symbols: [
            "creditcard.fill", "banknote.fill", "chart.line.uptrend.xyaxis", "wallet.bifold.fill",
            "list.clipboard.fill", "percent", "arrow.up.right", "bitcoinsign",
            "hryvniasign", "dollarsign", "eurosign", "polishzlotysign",
            "sterlingsign", "turkishlirasign",
        ]),
        .init(title: "Sales", symbols: [
            "tag.fill", "barcode", "qrcode", "shippingbox.fill", "arrow.left.arrow.right",
        ]),
        .init(title: "Cashback", symbols: [
            "arrow.uturn.backward.circle.fill", "percent", "star.circle.fill",
            "gift.circle.fill", "plusminus.circle.fill",
        ]),
        .init(title: "Subscriptions", symbols: [
            "repeat.circle.fill", "app.fill", "phone.fill",
            "person.crop.circle.badge.checkmark", "arrow.triangle.2.circlepath",
        ]),
        .init(title: "Streaming", symbols: [
            "play.rectangle.fill", "music.note", "film.fill", "tv.fill", "headphones", "waveform",
        ]),
        .init(title: "Delivery", symbols: [
            "shippingbox.fill", "bicycle", "takeoutbag.and.cup.and.straw.fill",
            "box.truck.fill", "bag.fill",
        ]),
        .init(title: "Other", symbols: [
            "star.fill", "bookmark.fill", "folder.fill", "doc.fill", "questionmark.circle.fill",
            "ellipsis.circle.fill", "square.grid.2x2.fill", "circle.grid.3x3.fill", "archivebox.fill",
        ]),
    ]

    private static func emoji(_ value: String, _ name: String) -> Emoji {
        Emoji(value: value, name: name)
    }

    static let emojiGroups: [EmojiGroup] = [
        .init(title: "Food", items: [
            emoji("🍔", "burger"), emoji("🍕", "pizza"), emoji("🍣", "sushi"), emoji("🥗", "salad"),
            emoji("🍜", "noodles"), emoji("🥐", "bakery"), emoji("☕️", "coffee"), emoji("🍺", "beer"),
            emoji("🍷", "wine"), emoji("🍰", "cake"), emoji("🍎", "fruit"), emoji("🛒", "groceries"),
        ]),
        // Everyday products people name a category after. Without these the
        // keyword table has an answer for "banana" or "tomato" and has to
        // discard it, because the emoji it points at is not in the catalog.
        .init(title: "Products", items: [
            emoji("🍌", "banana"), emoji("🍅", "tomato"), emoji("🥔", "potato"),
            emoji("🥒", "cucumber"), emoji("🌽", "corn"), emoji("🍇", "grapes"),
            emoji("🍓", "strawberry"), emoji("🍋", "lemon"), emoji("🍞", "bread"),
            emoji("🧀", "cheese"), emoji("🥛", "milk"), emoji("🥚", "egg"),
            emoji("🥩", "meat"), emoji("🍗", "chicken"), emoji("🍫", "chocolate"),
            emoji("🍦", "icecream"), emoji("🥤", "drink"), emoji("🍟", "fastfood"),
        ]),
        .init(title: "Transport", items: [
            emoji("🚗", "car"), emoji("🚕", "taxi"), emoji("🚌", "bus"), emoji("🚇", "metro"),
            emoji("🚆", "train"), emoji("🚲", "bike"), emoji("🛴", "scooter"), emoji("⛽️", "fuel"),
            emoji("🅿️", "parking"), emoji("🛵", "delivery"),
        ]),
        .init(title: "Travel", items: [
            emoji("✈️", "flight"), emoji("🧳", "luggage"), emoji("🏨", "hotel"), emoji("🏖", "beach"),
            emoji("🗺", "map"), emoji("⛰", "mountains"), emoji("🎫", "ticket"), emoji("🌍", "world"),
        ]),
        .init(title: "Home", items: [
            emoji("🏠", "home"), emoji("🛋", "furniture"), emoji("🛏", "bed"), emoji("🧹", "cleaning"),
            emoji("🧺", "laundry"), emoji("🔑", "rent"), emoji("💡", "light"), emoji("🚿", "water"),
            emoji("🔥", "gas"), emoji("🔌", "electricity"),
        ]),
        .init(title: "Health", items: [
            emoji("💊", "pills"), emoji("🩺", "doctor"), emoji("🦷", "dental"), emoji("🏥", "hospital"),
            emoji("💉", "vaccine"), emoji("🧬", "lab"), emoji("👓", "glasses"), emoji("🧠", "therapy"),
        ]),
        .init(title: "Sport", items: [
            emoji("🏃", "running"), emoji("🏋️", "gym"), emoji("🧘", "yoga"), emoji("🏊", "swimming"),
            emoji("⚽️", "football"), emoji("🏀", "basketball"), emoji("🎾", "tennis"), emoji("🎿", "ski"),
        ]),
        .init(title: "Beauty", items: [
            emoji("💇", "haircut"), emoji("💅", "nails"), emoji("💄", "makeup"), emoji("🧴", "cosmetics"),
            emoji("🧖", "spa"), emoji("🪒", "shaving"),
        ]),
        .init(title: "Clothing", items: [
            emoji("👕", "clothes"), emoji("👟", "sneakers"), emoji("👗", "dress"), emoji("👜", "bag"),
            emoji("🧢", "cap"), emoji("⌚️", "watch"), emoji("💍", "jewellery"),
        ]),
        .init(title: "Entertainment", items: [
            emoji("🎬", "cinema"), emoji("🎮", "games"), emoji("🎵", "music"), emoji("🎭", "theatre"),
            emoji("📺", "tv"), emoji("🎧", "podcast"), emoji("🎤", "concert"), emoji("🎨", "art"),
        ]),
        .init(title: "Education", items: [
            emoji("📚", "books"), emoji("🎓", "university"), emoji("✏️", "school"), emoji("💻", "courses"),
            emoji("🔬", "science"), emoji("🗣", "languages"),
        ]),
        .init(title: "Kids & Pets", items: [
            emoji("🧸", "toys"), emoji("👶", "baby"), emoji("🍼", "childcare"), emoji("🐶", "dog"),
            emoji("🐱", "cat"), emoji("🐟", "petfood"), emoji("🦴", "vet"), emoji("🐾", "pets"),
        ]),
        .init(title: "Work", items: [
            emoji("💼", "work"), emoji("🏢", "office"), emoji("🖥", "freelance"), emoji("📈", "business"),
            emoji("🧾", "invoice"), emoji("🛠", "tools"), emoji("📷", "photo"), emoji("✍️", "writing"),
        ]),
        .init(title: "Finance", items: [
            emoji("💳", "card"), emoji("💵", "cash"), emoji("🏦", "bank"), emoji("📊", "investments"),
            emoji("₿", "crypto"), emoji("💰", "savings"), emoji("🧮", "taxes"), emoji("📉", "loss"),
        ]),
        .init(title: "Gifts", items: [
            emoji("🎁", "gift"), emoji("🎉", "party"), emoji("❤️", "charity"), emoji("🎂", "birthday"),
            emoji("💐", "flowers"), emoji("🤝", "donation"),
        ]),
        .init(title: "Other", items: [
            emoji("⭐️", "favourite"), emoji("📦", "delivery"), emoji("🔄", "subscription"),
            emoji("📱", "phone"), emoji("🛜", "internet"), emoji("🎯", "goal"),
            emoji("❓", "unknown"), emoji("🧩", "misc"),
        ]),
    ]
}
