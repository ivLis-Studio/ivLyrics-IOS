import SwiftUI
import UIKit

/// Where a dragged row stands among the others. The heights include the gap to the next row.
struct SettingsReorderPlaces {
    var heights: [CGFloat]

    /// A row can be dragged as far as the first and the last place.
    func limits(of index: Int) -> ClosedRange<CGFloat> {
        -heights[..<index].reduce(0, +)...heights[(index + 1)...].reduce(0, +)
    }

    /// A row makes way as soon as the dragged one covers half of it. Waiting for the middle of the dragged row
    /// instead would keep it from ever reaching the ends of the list.
    func place(of index: Int, moved offset: CGFloat) -> Int {
        var place = index
        var passed: CGFloat = 0
        if offset > 0 {
            while place < heights.count - 1, offset > passed + heights[place + 1] / 2 {
                place += 1
                passed += heights[place]
            }
        } else {
            while place > 0, -offset > passed + heights[place - 1] / 2 {
                place -= 1
                passed += heights[place]
            }
        }
        return place
    }

    /// How far the row has moved once it stands at its new place.
    func distance(from index: Int, to destination: Int) -> CGFloat {
        if destination > index { return heights[(index + 1)...destination].reduce(0, +) }
        return -heights[destination..<index].reduce(0, +)
    }
}

/// The one row that is being dragged. Another finger can touch a second handle or a switch meanwhile, and the
/// list can lose or gain rows under the finger.
struct SettingsReorderDrag: Equatable {
    private(set) var id: String?
    private(set) var target = 0
    /// The list already has its new order and the row only glides to its place.
    private(set) var settling = false

    /// False while another row is being dragged.
    mutating func begin(_ id: String, at index: Int) -> Bool {
        guard self.id == nil || settling else { return false }
        self = SettingsReorderDrag(id: id, target: index)
        return true
    }

    struct Step {
        var offset: CGFloat
        var target: Int
        /// The row stands at the first or the last place, so the page has no reason to scroll on.
        var first: Bool
        var last: Bool
    }

    /// How far the row follows the finger and the place it would take, or nil when it is no longer being dragged.
    func step(_ id: String, at index: Int, by translation: CGFloat, in places: SettingsReorderPlaces) -> Step? {
        guard self.id == id, !settling, places.heights.indices.contains(index) else { return nil }
        let limits = places.limits(of: index)
        let offset = min(limits.upperBound, max(limits.lowerBound, translation))
        return Step(offset: offset, target: places.place(of: index, moved: offset),
                    first: translation <= limits.lowerBound, last: translation >= limits.upperBound)
    }

    mutating func makeRoom(at target: Int) { self.target = target }

    /// The place the row was dropped at.
    mutating func drop(_ id: String, at index: Int, in places: SettingsReorderPlaces) -> Int? {
        guard self.id == id, !settling else { return nil }
        guard places.heights.indices.contains(index), places.heights.indices.contains(target) else {
            self = SettingsReorderDrag()
            return nil
        }
        settling = true
        return target
    }

    mutating func settled(_ id: String) {
        if self.id == id, settling { self = SettingsReorderDrag() }
    }

    /// A row came or went, so the places the drag counted with are gone. True when that ended it.
    mutating func listChanged() -> Bool {
        guard id != nil, !settling else { return false }
        self = SettingsReorderDrag()
        return true
    }
}

/// Rows of one group that can be dragged into another order by the handle at their start.
/// VoiceOver moves them with the actions "move up" and "move down".
struct SettingsReorderGroup<Item: Identifiable, Row: View>: View where Item.ID == String {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var items: [Item]
    /// Both places are counted in the given items.
    var onMove: (_ from: Int, _ to: Int) -> Void
    @ViewBuilder var row: (_ item: Item, _ lifted: Bool, _ handle: SettingsDragHandle) -> Row

    @State private var drag = SettingsReorderDrag()
    @State private var offset: CGFloat = 0
    @State private var heights: [String: CGFloat] = [:]

    var body: some View {
        SettingsGroup {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item, drag.id == item.id, handle(for: item, at: index))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[item.id] = $0 }
                    .offset(y: displacement(of: item.id, at: index))
                    .zIndex(drag.id == item.id ? 1 : 0)
                    .accessibilityActions {
                        if index > 0 { Button(settings.t("accessibility.move_up")) { move(index, index - 1) } }
                        if index < items.count - 1 { Button(settings.t("accessibility.move_down")) { move(index, index + 1) } }
                    }
            }
        }
        .onChange(of: items.map(\.id)) { _, _ in
            if drag.listChanged() { offset = 0 }
        }
    }

    private func move(_ from: Int, _ to: Int) {
        withAnimation(SettingsMotion.change(reduceMotion)) { onMove(from, to) }
    }

    private func handle(for item: Item, at index: Int) -> SettingsDragHandle {
        SettingsDragHandle(
            began: {
                guard drag.begin(item.id, at: index) else { return false }
                offset = 0
                return true
            },
            moved: { translation in
                guard let step = drag.step(item.id, at: index, by: translation, in: places) else { return nil }
                offset = step.offset
                guard step.target != drag.target else { return .init(changed: false, first: step.first, last: step.last) }
                withAnimation(SettingsMotion.change(reduceMotion)) { drag.makeRoom(at: step.target) }
                return .init(changed: true, first: step.first, last: step.last)
            },
            ended: {
                guard let destination = drag.drop(item.id, at: index, in: places) else { return }
                // The list takes the new order at once, where the rows already stand. Only the dragged row still has a
                // way to go, and nothing that happens meanwhile can change what was moved.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    offset -= places.distance(from: index, to: destination)
                    if destination != index { onMove(index, destination) }
                }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                    offset = 0
                } completion: {
                    drag.settled(item.id)
                }
            }
        )
    }

    private var places: SettingsReorderPlaces {
        SettingsReorderPlaces(heights: items.map { (heights[$0.id] ?? 0) + SettingsMetrics.rowGap })
    }

    private func displacement(of id: String, at index: Int) -> CGFloat {
        guard let source = items.firstIndex(where: { $0.id == drag.id }) else { return 0 }
        if id == drag.id { return offset }
        let height = places.heights[source]
        if index > source, index <= drag.target { return -height }
        if index < source, index >= drag.target { return height }
        return 0
    }
}

/// Three lines, as in the system's lists, that lift their row as soon as they are touched. Near the edge of the screen the page
/// scrolls along.
struct SettingsDragHandle: UIViewRepresentable {
    @Environment(\.settingsPalette) private var palette
    /// False when another row is being dragged already.
    var began: () -> Bool
    /// Movement since the start, in the page's own coordinates; nil when the row is no longer being dragged.
    var moved: (CGFloat) -> Progress?
    var ended: () -> Void

    struct Progress {
        /// The row has just changed its place.
        var changed = false
        /// The row stands at the first or the last place.
        var first = false
        var last = false
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIImageView(image: UIImage(systemName: "line.3.horizontal",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)))
        view.contentMode = .center
        view.isUserInteractionEnabled = true
        view.isAccessibilityElement = false
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        press.minimumPressDuration = 0
        press.delegate = context.coordinator
        view.addGestureRecognizer(press)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        view.tintColor = UIColor(palette.text4)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.stopScrolling() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SettingsDragHandle
        private weak var scrollView: UIScrollView?
        private var start: CGFloat = 0
        private var active = false
        private var progress = Progress()
        private var link: CADisplayLink?
        private weak var press: UILongPressGestureRecognizer?
        private let feedback = UISelectionFeedbackGenerator()

        init(_ parent: SettingsDragHandle) { self.parent = parent }

        /// The handle decides before the page does, so dragging never scrolls by itself.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }

        @objc func changed(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began:
                guard parent.began() else { return }
                active = true
                progress = Progress()
                var candidate = press.view?.superview
                while let view = candidate, !(view is UIScrollView) { candidate = view.superview }
                scrollView = candidate as? UIScrollView
                self.press = press
                start = position(press)
                feedback.prepare()
                feedback.selectionChanged()
                let link = CADisplayLink(target: self, selector: #selector(scrollAtEdge(_:)))
                link.add(to: .main, forMode: .common)
                self.link = link
            case .changed:
                if active { report(press) }
            case .ended, .cancelled, .failed:
                guard active else { return }
                active = false
                stopScrolling()
                parent.ended()
            default:
                break
            }
        }

        func stopScrolling() {
            link?.invalidate()
            link = nil
        }

        /// Content coordinates move along while the page scrolls under a resting finger.
        private func position(_ press: UILongPressGestureRecognizer) -> CGFloat {
            press.location(in: scrollView ?? press.view?.window).y
        }

        private func report(_ press: UILongPressGestureRecognizer) {
            guard let next = parent.moved(position(press) - start) else { return stopScrolling() }
            progress = next
            if next.changed { feedback.selectionChanged() }
        }

        @objc private func scrollAtEdge(_ link: CADisplayLink) {
            guard let scrollView, let press else { return }
            let inset = scrollView.adjustedContentInset
            let place = press.location(in: scrollView).y - scrollView.contentOffset.y
            let zone: CGFloat = 56
            let top = inset.top + zone - place
            let bottom = place - (scrollView.bounds.height - inset.bottom - zone)
            let push = bottom > 0 ? min(bottom, zone) : (top > 0 ? -min(top, zone) : 0)
            guard push != 0, !(push < 0 ? progress.first : progress.last) else { return }
            let lowest = max(-inset.top, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
            let speed = push / zone * 520 * CGFloat(link.targetTimestamp - link.timestamp)
            let next = min(lowest, max(-inset.top, scrollView.contentOffset.y + speed))
            guard next != scrollView.contentOffset.y else { return }
            scrollView.contentOffset.y = next
            report(press)
        }
    }
}
