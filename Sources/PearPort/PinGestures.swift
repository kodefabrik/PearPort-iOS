import MapKit

/// Touch and hold to drop a pin, or to pick one up. In both cases it follows the finger.
///
/// This replaces the dragging in MapKit, which misses the edge of a selected pin because
/// the pin is drawn larger than its view.
@MainActor
final class PinGestures: NSObject {
    var dropped: (CLLocationCoordinate2D) -> Void = { _ in }
    var dragged: (CLLocationCoordinate2D) -> Void = { _ in }
    /// Called at the end, also for a pin that was only just dropped.
    var released: (_ isNewPin: Bool) -> Void = { _ in }

    var isEnabled = true {
        didSet { [drop, pickUp].forEach { $0.isEnabled = isEnabled } }
    }

    private struct Drag {
        var finger: CGPoint
        let tip: CGPoint
        let start: CLLocationCoordinate2D
        var hasMoved = false
    }

    private let map: MKMapView
    private let pin: MKPointAnnotation
    private let drop = UILongPressGestureRecognizer()
    private let pickUp = UILongPressGestureRecognizer()
    private var drag: Drag?

    init(map: MKMapView, pin: MKPointAnnotation) {
        self.map = map
        self.pin = pin
        super.init()
        drop.minimumPressDuration = 0.4
        // The short wait keeps the pin in place when a finger that moves the map happens
        // to start on it.
        pickUp.minimumPressDuration = 0.15
        for gesture in [drop, pickUp] {
            gesture.addTarget(self, action: #selector(changed))
            gesture.delegate = self
            map.addGestureRecognizer(gesture)
        }
    }

    @objc private func changed(_ gesture: UILongPressGestureRecognizer) {
        let finger = gesture.location(in: map)
        switch gesture.state {
        case .began:
            if gesture === drop {
                dropped(map.convert(finger, toCoordinateFrom: map))
            } else {
                UIImpactFeedbackGenerator(style: .medium, view: map).impactOccurred()
            }
            // Otherwise the map could move along.
            map.isScrollEnabled = false
            drag = Drag(
                finger: finger, tip: map.convert(pin.coordinate, toPointTo: map), start: pin.coordinate)
        case .changed:
            follow(finger)
        default:
            map.isScrollEnabled = true
            guard let drag else { return }
            self.drag = nil
            if drag.hasMoved {
                if gesture.state == .ended {
                    dragged(pin.coordinate)
                } else {
                    pin.coordinate = drag.start
                }
            }
            released(gesture === drop)
        }
    }

    private func follow(_ finger: CGPoint) {
        guard var drag else { return }
        if !drag.hasMoved {
            // A resting finger is never completely still.
            guard hypot(finger.x - drag.finger.x, finger.y - drag.finger.y) > 6 else { return }
            // Counting from here keeps the pin from jumping by those first points.
            drag.finger = finger
            drag.hasMoved = true
            self.drag = drag
        }
        let tip = CGPoint(
            x: drag.tip.x + finger.x - drag.finger.x, y: drag.tip.y + finger.y - drag.finger.y)
        pin.coordinate = map.convert(tip, toCoordinateFrom: map)
    }

    /// Whether a point is on the pin as it is drawn, with some room around it.
    private func isOnPin(_ point: CGPoint) -> Bool {
        guard map.annotations.contains(where: { $0 === pin }) else { return false }
        let tip = map.convert(pin.coordinate, toPointTo: map)
        let height: CGFloat = map.view(for: pin)?.isSelected == true ? 90 : 48
        let width = height * 0.9
        return CGRect(x: tip.x - width / 2, y: tip.y - height, width: width, height: height + 14)
            .contains(point)
    }
}

extension PinGestures: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        isOnPin(touch.location(in: map)) == (gesture === pickUp)
    }
}
