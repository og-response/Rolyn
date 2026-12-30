import SwiftUI
import UIKit

// A SwiftUI drag on a chart keeps the page's scroll view from panning, even as a simultaneous gesture.
struct ChartScrubGesture: UIGestureRecognizerRepresentable {
    enum Start {
        case horizontalDrag
        case hold
    }

    var start: Start
    var onChange: (CGPoint) -> Void
    var onEnd: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIGestureRecognizer {
        let recognizer: UIGestureRecognizer
        switch start {
        case .horizontalDrag:
            recognizer = UIPanGestureRecognizer()
        case .hold:
            let press = UILongPressGestureRecognizer()
            press.minimumPressDuration = 0.2
            press.allowableMovement = 10
            recognizer = press
        }
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onChange(context.converter.localLocation)
        default:
            onEnd()
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.15
        }
    }
}
