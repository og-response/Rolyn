import SwiftUI

/// An unconditionally opaque frame used only while iOS is taking the app
/// switcher snapshot. It deliberately has no unlock task or animation.
struct AppPrivacyCover: View {
    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()
            Image(systemName: "lock.fill")
                .font(DS.Font.system(size: 28, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .accessibilityHidden(true)
    }
}

/// What covers the app while it is locked.
///
/// Opaque on purpose — the point is that balances are not readable, so no
/// glass and no blur of the real screen, which the app switcher would still
/// capture.
struct AppLockView: View {
    let lock: AppLock

    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "lock.fill")
                    .font(DS.Font.system(size: 30, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: 76, height: 76)
                    .dsSurfaceCircle()

                Text("Rolyn is locked")
                    .font(DS.Font.system(size: 20, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)

                if let message = lock.lastFailureMessage {
                    Text(message)
                        .font(DS.Font.system(size: 14))
                        .foregroundStyle(DS.Colors.textSecondary)
                }

                Button {
                    Task { await lock.unlock() }
                } label: {
                    Text("Unlock")
                }
                .buttonStyle(.dsPrimaryCompact)
                .padding(.top, 4)
            }
        }
        // The prompt comes up on its own, so the usual case is one glance and
        // no tap at all.
        .task { await lock.unlock() }
    }
}
