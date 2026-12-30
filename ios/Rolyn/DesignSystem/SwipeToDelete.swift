import SwiftUI
import UIKit

private final class PanCatcherView: UIView {
    var onBegan: () -> Void = {}
    var onChanged: (CGFloat) -> Void = { _ in }
    var onEnded: (CGFloat, CGFloat) -> Void = { _, _ in }

    private lazy var pan: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
        recognizer.delegate = self
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        return recognizer
    }()

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            pan.view?.removeGestureRecognizer(pan)
        } else if pan.view == nil, let host = scrollAncestor() {
            host.addGestureRecognizer(pan)
        }
    }

    private func scrollAncestor() -> UIView? {
        var candidate: UIView? = superview
        while let current = candidate {
            if current is UIScrollView { return current }
            candidate = current.superview
        }
        return superview
    }

    @objc private func handle(_ recognizer: UIPanGestureRecognizer) {
        let dx = recognizer.translation(in: self).x
        switch recognizer.state {
        case .began:
            onBegan()
            onChanged(dx)
        case .changed:
            onChanged(dx)
        case .ended, .cancelled, .failed:
            onEnded(dx, recognizer.velocity(in: self).x)
        default:
            break
        }
    }
}

extension PanCatcherView: UIGestureRecognizerDelegate {
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
        guard bounds.contains(pan.location(in: self)) else { return false }
        let velocity = pan.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) * 1.2
    }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

private struct HorizontalPanCatcher: UIViewRepresentable {
    let onBegan: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> PanCatcherView {
        let view = PanCatcherView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: PanCatcherView, context: Context) {
        uiView.onBegan = onBegan
        uiView.onChanged = onChanged
        uiView.onEnded = onEnded
    }
}

struct SwipeToDeleteRow<Content: View>: View {
    let rowID: UUID
    @Binding var openRow: UUID?
    let lifts: Bool
    let onDelete: () async -> Bool
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var dragOrigin: CGFloat = 0
    @State private var rowSize: CGSize = .zero
    @State private var isDeleting = false
    @State private var isPastFullSwipe = false

    private let buttonWidth: CGFloat = 60
    private let buttonSpacing: CGFloat = 8
    private let edgeInset: CGFloat = 8
    private let buttonCorner: CGFloat = 16

    init(
        rowID: UUID,
        openRow: Binding<UUID?>,
        lifts: Bool = false,
        onDelete: @escaping () async -> Bool,
        @ViewBuilder content: () -> Content
    ) {
        self.rowID = rowID
        self._openRow = openRow
        self.lifts = lifts
        self.onDelete = onDelete
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            contentLayer
                .offset(x: offset)
            deleteButton
                .padding(.vertical, verticalInset)
                .padding(.trailing, edgeInset)
                .offset(x: offset - openOffset)
        }
        .clipped()
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { rowSize = proxy.size }
                    .onChange(of: proxy.size) { _, size in rowSize = size }
            }
        }
        .background {
            HorizontalPanCatcher(
                onBegan: { dragOrigin = offset },
                onChanged: { dx in panChanged(dx) },
                onEnded: { dx, velocity in panEnded(dx, velocity: velocity) }
            )
        }
        .zIndex(offset == 0 ? 0 : 1)
        .onChange(of: openRow) { _, current in
            guard current != rowID, offset != 0, !isDeleting else { return }
            close(clearsOpenRow: false)
        }
        .accessibilityAction(named: Text("Delete")) { commitDelete() }
    }

    private var contentLayer: some View {
        content
            .overlay {
                if offset < -1 {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                }
            }
    }

    private var deleteButton: some View {
        Button(action: commitDelete) {
            Image(systemName: "trash.fill")
                .font(DS.Font.system(size: 19, weight: .semibold))
                .foregroundStyle(DS.Colors.background)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    DS.Colors.spent,
                    in: RoundedRectangle(cornerRadius: buttonCorner, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: buttonCorner, style: .continuous))
        .frame(width: buttonWidth)
        .frame(maxHeight: .infinity)
        .opacity(iconOpacity)
        .accessibilityLabel("Delete")
        .accessibilityHidden(offset > -24)
    }

    private var panelWidth: CGFloat { buttonSpacing + buttonWidth + edgeInset }

    private var openOffset: CGFloat { -panelWidth }

    private var verticalInset: CGFloat { lifts ? 10 : 8 }

    private var fullSwipeOffset: CGFloat {
        -max(rowSize.width * 0.5, 140)
    }

    private var stretchOffset: CGFloat {
        -max(rowSize.width * 0.85, 240)
    }

    private var iconOpacity: Double {
        Double(min(max((-offset - 12) / 20, 0), 1))
    }

    private func panChanged(_ dx: CGFloat) {
        guard !isDeleting else { return }
        offset = clamped(dragOrigin + dx)
        if offset < 0, openRow != rowID {
            openRow = rowID
        }
        updateFullSwipe()
    }

    private func panEnded(_ dx: CGFloat, velocity: CGFloat) {
        guard !isDeleting else { return }

        if isPastFullSwipe || clamped(dragOrigin + dx) <= fullSwipeOffset {
            commitDelete()
            return
        }
        let projected = dragOrigin + dx + velocity * 0.12
        if projected < openOffset * 0.45 {
            open()
        } else {
            close()
        }
    }

    private func updateFullSwipe() {
        let past = offset <= fullSwipeOffset
        guard past != isPastFullSwipe else { return }
        HapticsEngine.shared.keyTap()
        withAnimation(DS.Motion.snappy) { isPastFullSwipe = past }
    }

    private func clamped(_ proposed: CGFloat) -> CGFloat {
        if proposed > 0 {
            return rubberband(proposed, dimension: 60)
        }
        let limit = stretchOffset
        guard proposed < limit else { return proposed }
        return limit + rubberband(proposed - limit, dimension: max(rowSize.width * 0.5, 120))
    }

    private func open() {
        if offset > openOffset * 0.5 {
            HapticsEngine.shared.keyTap()
        }
        withAnimation(settleAnimation) { offset = openOffset }
        dragOrigin = openOffset
        openRow = rowID
    }

    private func close(clearsOpenRow: Bool = true) {
        withAnimation(settleAnimation) {
            offset = 0
            isPastFullSwipe = false
        }
        dragOrigin = 0
        if clearsOpenRow, openRow == rowID {
            openRow = nil
        }
    }

    private func commitDelete() {
        guard !isDeleting else { return }
        isDeleting = true
        HapticsEngine.shared.action()

        Task {
            withAnimation(exitAnimation) { offset = -max(rowSize.width, 320) }
            if !reduceMotion {
                try? await Task.sleep(nanoseconds: 140_000_000)
            }
            let deleted = await onDelete()
            isDeleting = false
            if deleted {
                if openRow == rowID { openRow = nil }
                offset = 0
                dragOrigin = 0
                isPastFullSwipe = false
            } else {
                close()
            }
        }
    }

    private func rubberband(_ distance: CGFloat, dimension: CGFloat) -> CGFloat {
        let constant: CGFloat = 0.55
        return (distance * dimension * constant)
            / (dimension + constant * abs(distance))
    }

    private var settleAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.12)
            : DS.Motion.spring
    }

    private var exitAnimation: Animation {
        reduceMotion ? .linear(duration: 0.01) : .easeIn(duration: 0.18)
    }
}
