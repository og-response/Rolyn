import StoreKit
import SwiftUI

struct CoffeeView: View {
    @State private var store: CoffeeStore
    @State private var contentHeight: CGFloat = 460
    @Environment(\.purchase) private var purchase

    private static let menuHeight = DS.Size.primaryButton * 3 + DS.Spacing.s * 2

    init(store: CoffeeStore? = nil) {
        _store = State(initialValue: store ?? .shared)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Spacing.l) {
                        Text("Rolyn is free: no limits, no ads, no subscription. If it helps you, you can buy me a coffee. It unlocks nothing, because everything is already open.")
                            .font(DS.Font.role(.body))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        menu
                        caption
                            .font(DS.Font.role(.label))
                            .foregroundStyle(store.outcome == .thanks ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                            .opacity(store.menu == .open ? 1 : 0)
                            .accessibilityHidden(store.menu != .open)
                            .accessibilityIdentifier("coffee.note")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.vertical, DS.Spacing.m)
                    .animation(DS.Motion.snappy, value: store.outcome)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentSize.height + geometry.contentInsets.top
                } action: { _, height in
                    contentHeight = height
                }
            }
            .navigationTitle("Buy me a coffee")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
        }
        .overlay { CoffeeConfetti(cups: store.cups) }
        .presentationDetents([.height(contentHeight)])
        .task { await store.load() }
        .onDisappear { store.clearOutcome() }
        .onChange(of: store.cups) { HapticsEngine.shared.action() }
    }

    @ViewBuilder private var menu: some View {
        switch store.menu {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: Self.menuHeight)
        case .closed:
            VStack(spacing: DS.Spacing.m) {
                Text("The App Store didn't answer.")
                    .font(DS.Font.role(.body))
                    .foregroundStyle(DS.Colors.textSecondary)
                Button("Try again") { Task { await store.load() } }
                    .buttonStyle(.dsPrimaryCompact)
            }
            .frame(maxWidth: .infinity, minHeight: Self.menuHeight)
        case .open:
            VStack(spacing: DS.Spacing.s) {
                ForEach(Coffee.allCases) { coffee in
                    if let price = store.price(of: coffee) { option(coffee, price: price) }
                }
            }
        }
    }

    private func option(_ coffee: Coffee, price: String) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            Task { await store.buy(coffee) { try await purchase($0) } }
        } label: {
            HStack(spacing: DS.Spacing.s) {
                Image(systemName: coffee.icon)
                    .font(DS.Font.role(.title))
                    .foregroundStyle(DS.Colors.Icon.orange)
                    .frame(width: DS.Size.childIcon)
                Text(coffee.title)
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: DS.Spacing.s)
                Text(price)
                    .font(DS.Font.role(.amount))
                    .monospacedDigit()
                    .opacity(store.buying == coffee ? 0 : 1)
                    .overlay { if store.buying == coffee { ProgressView().tint(DS.Colors.onForest) } }
                    .foregroundStyle(DS.Colors.onForest)
                    .padding(.horizontal, DS.Spacing.m)
                    .frame(height: DS.Size.chip)
                    .background(DS.Colors.forest, in: Capsule())
            }
            .padding(.leading, DS.Spacing.m)
            .padding(.trailing, (DS.Size.primaryButton - DS.Size.chip) / 2)
            .frame(height: DS.Size.primaryButton)
            .dsSurface(in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.dsPressable)
        .disabled(store.buying != nil || !store.canPay)
        .opacity(isDimmed(coffee) ? 0.5 : 1)
        .animation(DS.Motion.quick, value: store.buying)
        .accessibilityLabel("\(coffee.title), \(price)")
        .accessibilityIdentifier("coffee.\(coffee.rawValue)")
    }

    private func isDimmed(_ coffee: Coffee) -> Bool {
        !store.canPay || (store.buying != nil && store.buying != coffee)
    }

    private var heart: Text {
        Text(Image(systemName: "heart.fill")).foregroundStyle(DS.Colors.Icon.pink)
    }

    private var caption: Text {
        switch store.outcome {
        case .thanks: Text("Thank you for the coffee \(heart) \(AppInfo.authorName)")
        case .waiting: Text("Your coffee is waiting for approval. Thank you.")
        case .failed: Text("The payment didn't go through. Please try again.")
        case nil: store.canPay ? Text("Have a lovely day.") : Text("Purchases are turned off on this device.")
        }
    }
}
