import SwiftUI
import UIKit

// Baget's four moving moments: edges that glow while scouts hunt, a liked find that flies to Finds, numbers that roll,
// and a spinner that closes into a checkmark. All of them hold still when Reduce Motion is on.

// MARK: - Edge glow

/// The screen's edges glow while scouts are out hunting.
struct EdgeGlow: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if on {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { ctx in
                    let t = still ? 0 : ctx.date.timeIntervalSinceReferenceDate
                    let ring = AngularGradient(colors: [Theme.cyan, Theme.blue, FriendsBlue.fill, Theme.cyan.opacity(0.25), Theme.blue, Theme.cyan],
                                               center: .center, angle: .degrees((t * 55).truncatingRemainder(dividingBy: 360)))
                    let shape = RoundedRectangle(cornerRadius: 56, style: .continuous)
                    ZStack {
                        shape.strokeBorder(ring, lineWidth: 26).blur(radius: 22)
                        shape.strokeBorder(ring, lineWidth: 5).blur(radius: 4)
                    }
                    .opacity(0.72 + 0.28 * sin(t * 2.1))
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.9), value: on)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Ring to checkmark

/// Spins while a scout searches; when its finds land the ring closes, fills and draws its own checkmark.
struct HuntRing: View {
    let done: Bool
    var size: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var closed = false
    @State private var filled = false
    @State private var check = false

    var body: some View {
        ZStack {
            TimelineView(.animation(paused: closed || still)) { ctx in
                Circle().trim(from: 0, to: closed ? 1 : 0.26)
                    .stroke(closed ? Theme.green : Theme.cyan, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(still ? -90 : (ctx.date.timeIntervalSinceReferenceDate * 400).truncatingRemainder(dividingBy: 360)))
            }
            Circle().fill(Theme.green).scaleEffect(filled ? 1 : 0.01).opacity(filled ? 1 : 0)
            Tick().trim(from: 0, to: check ? 1 : 0)
                .stroke(Theme.accentInk, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .onAppear { if done { closed = true; filled = true; check = true } }
        .onChange(of: done) { _, d in
            guard d, !still else { closed = d; filled = d; check = d; return }
            withAnimation(.easeOut(duration: 0.45)) { closed = true }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.62).delay(0.4)) { filled = true }
            withAnimation(.easeOut(duration: 0.24).delay(0.6)) { check = true }
        }
        .accessibilityElement()
        .accessibilityLabel(done ? Text("Found something") : Text("Searching"))
    }

    private struct Tick: Shape {
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.width * 0.30, y: r.height * 0.52))
                p.addLine(to: CGPoint(x: r.width * 0.44, y: r.height * 0.66))
                p.addLine(to: CGPoint(x: r.width * 0.71, y: r.height * 0.37))
            }
        }
    }
}

// MARK: - Rolling numbers

extension View {
    /// Digits roll to their new value instead of jumping.
    func rolls(_ value: Int) -> some View { modifier(Rolls(value: value)) }
}

private struct Rolls: ViewModifier {
    let value: Int
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.contentTransition(still ? .identity : .numericText(value: Double(value))).animation(still ? nil : .snappy(duration: 0.45), value: value)
    }
}

// MARK: - A liked find flies to Finds

/// Where the last tap or swipe was, and what's in the air. `go` from any heart; the layer sits over the tabs.
@MainActor @Observable final class FindFlight {
    static let shared = FindFlight()
    struct Trip: Identifiable { let id = UUID(); let item: Item; let from: CGPoint }
    private(set) var trips: [Trip] = []
    @ObservationIgnored fileprivate var touch: CGPoint?

    func go(_ item: Item) {
        guard !UIAccessibility.isReduceMotionEnabled, let touch, trips.count < 4 else { return }
        trips.append(Trip(item: item, from: touch))
    }
    fileprivate func landed(_ id: UUID) { trips.removeAll { $0.id == id } }
}

struct FlightLayer: View {
    private var flight = FindFlight.shared
    var body: some View {
        GeometryReader { g in
            let safe = g.safeAreaInsets.bottom
            // The Finds tab: second of four, in the bar at the bottom.
            let to = CGPoint(x: g.size.width * 0.39, y: g.size.height + g.safeAreaInsets.top + safe - (safe > 0 ? 62 : 28))
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(flight.trips) { t in Flyer(trip: t, to: to) { flight.landed(t.id) } }
            }
            .ignoresSafeArea()
        }
        .background(TouchWatcher())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct Flyer: View {
    let trip: FindFlight.Trip
    let to: CGPoint
    let done: () -> Void
    @State private var t: CGFloat = 0
    @State private var pulse = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle().strokeBorder(Theme.cyan, lineWidth: 2.5).frame(width: 46, height: 46)
                .scaleEffect(pulse ? 1.25 : 0.4).opacity(pulse || t < 1 ? 0 : 0.9)
                .position(to)
            ProductThumb(item: trip.item, size: 64)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cyan, lineWidth: 2))
                .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
                .modifier(Arc(t: t, from: trip.from, to: to))
        }
        .onAppear {
            withAnimation(.timingCurve(0.45, 0.05, 0.55, 0.95, duration: 0.62)) { t = 1 } completion: {
                withAnimation(.easeOut(duration: 0.35)) { pulse = true } completion: { done() }
            }
        }
    }
}

/// Along a curve that rises first, shrinking on the way, like something tossed into a bag.
private struct Arc: ViewModifier, Animatable {
    var t: CGFloat
    let from: CGPoint
    let to: CGPoint
    nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

    func body(content: Content) -> some View {
        let top = CGPoint(x: (from.x + to.x) / 2 - 12, y: min(from.y, to.y) - 130), q = 1 - t
        return content
            .scaleEffect(1 - 0.72 * t).rotationEffect(.degrees(-14 * t))
            .opacity(t > 0.93 ? Double((1 - t) / 0.07) : 1)
            .position(x: q * q * from.x + 2 * q * t * top.x + t * t * to.x, y: q * q * from.y + 2 * q * t * top.y + t * t * to.y)
    }
}

/// Notes where a finger was, without ever taking the touch.
private struct TouchWatcher: UIViewRepresentable {
    final class Recognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { note(touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { note(touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { note(touches); state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        private func note(_ touches: Set<UITouch>) { if let p = touches.first?.location(in: nil) { FindFlight.shared.touch = p } }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    final class Anchor: UIView {
        private var mine: Recognizer?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let mine { mine.view?.removeGestureRecognizer(mine) }
            guard let window else { mine = nil; return }
            let r = Recognizer()
            r.cancelsTouchesInView = false; r.delaysTouchesBegan = false; r.delaysTouchesEnded = false; r.delegate = r
            window.addGestureRecognizer(r)
            mine = r
        }
    }
    func makeUIView(context: Context) -> Anchor { let v = Anchor(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Anchor, context: Context) {}
}
