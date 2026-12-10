import SwiftUI

/// How the app moves: its speed, the blur of a sliding page, and the curve
/// pages slide on, over a small copy of it all moving.
struct AnimationSettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let motion = MotionSettings.shared

    var body: some View {
        @Bindable var motion = motion
        PaperForm {
            Section {
                dial("Speed", value: $motion.speed, in: MotionSettings.speeds, step: 0.05,
                     reading: motion.speed.formatted(.number.precision(.fractionLength(0...2))) + "×",
                     low: "tortoise", high: "hare")
                dial("Motion Blur", value: $motion.blur, in: 0...1, step: 0.05,
                     reading: motion.blur == 0 ? "Off" : motion.blur.formatted(.percent.precision(.fractionLength(0))),
                     low: "circle", high: "circle.dotted")
            }

            Section {
                curves
                CurveGraph(curve: motion.bezier) { drawn in
                    motion.custom = drawn
                    if motion.curve != .custom { motion.curve = .custom }
                }
                .frame(height: 210)
                .padding(.vertical, 8)
            } footer: {
                if let bezier = motion.bezier { Text(bezier.label).monospacedDigit() }
            }
        }
        .contentMargins(.top, 20, for: .scrollContent)
        // Stays in sight, whichever setting is being changed.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                SlidePreview(speed: motion.speed, blur: motion.blur, bezier: motion.bezier)
                    .frame(height: 152)
                    .clipShape(.rect(cornerRadius: Theme.Radius.hero, style: .continuous))
                    .accessibilityHidden(true)
                if reduceMotion {
                    Text("Reduce Motion is on in iOS Settings, so pages don't slide.")
                        .font(.footnote)
                        .foregroundStyle(.inkMuted)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 8)
            .background(Color.paper)
        }
        .navigationTitle("Animation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Reset") {
                    Haptics.tap()
                    withAnimation(Theme.Motion.snappy) { motion.reset() }
                }
                .disabled(motion.isStandard)
            }
        }
    }

    private func dial(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                      reading: String, low: String, high: String) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(title).foregroundStyle(.ink)
                Spacer()
                Text(reading).foregroundStyle(.inkMuted).monospacedDigit()
            }
            // Stepped here: given the step, the slider draws a dot for each.
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range) {
                Text(title)
            } minimumValueLabel: {
                Image(systemName: low).foregroundStyle(.inkFaint)
            } maximumValueLabel: {
                Image(systemName: high).foregroundStyle(.inkFaint)
            }
            .tint(.clay)
            .accessibilityValue(reading)
        }
        .padding(.vertical, 6)
    }

    private var curves: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(MotionCurve.allCases) { curve in
                    let isPicked = motion.curve == curve
                    Button {
                        Haptics.tap(0.5)
                        withAnimation(Theme.Motion.snappy) { motion.curve = curve }
                    } label: {
                        VStack(spacing: 8) {
                            CurveShape(curve: curve == .custom ? motion.custom : curve.bezier)
                                .stroke(isPicked ? Color.clay : .inkMuted,
                                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .frame(width: 34, height: 26)
                            Text(curve.title)
                                .font(.caption.weight(isPicked ? .semibold : .regular))
                                .foregroundStyle(isPicked ? Color.ink : .inkMuted)
                                .lineLimit(1)
                        }
                        .frame(minWidth: 74)
                        .padding(.vertical, 12)
                        .background(Color.ink.opacity(isPicked ? 0.12 : 0.04), in: .rect(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }
}

// MARK: - Curve

/// How far along a movement is (up) at each moment of it (across).
private struct CurveShape: Shape {
    /// Nil draws a spring's.
    let curve: Bezier?

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            if let curve {
                path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                              control1: rect.point(curve.x1, curve.y1), control2: rect.point(curve.x2, curve.y2))
            } else {
                for step in 1...60 {
                    let t = Double(step) / 60
                    path.addLine(to: rect.point(t, 1 - exp(-8 * t) * (1 + 8 * t)))
                }
            }
        }
    }
}

/// The curve, large, with its two handles to pull.
private struct CurveGraph: View {
    let curve: Bezier?
    let onChange: (Bezier) -> Void

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 14, dy: 14)
            ZStack {
                Path { path in
                    for line in 0...4 {
                        let at = Double(line) / 4
                        path.move(to: rect.point(at, 0)); path.addLine(to: rect.point(at, 1))
                        path.move(to: rect.point(0, at)); path.addLine(to: rect.point(1, at))
                    }
                }
                .stroke(Color.hairline, lineWidth: 0.5)

                CurveShape(curve: curve).path(in: rect)
                    .stroke(Color.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))

                if let curve {
                    handle(from: rect.point(0, 0), at: rect.point(curve.x1, curve.y1)) {
                        let at = rect.value(at: $0)
                        onChange(Bezier(at.x, at.y, curve.x2, curve.y2))
                    }
                    handle(from: rect.point(1, 1), at: rect.point(curve.x2, curve.y2)) {
                        let at = rect.value(at: $0)
                        onChange(Bezier(curve.x1, curve.y1, at.x, at.y))
                    }
                }
            }
            .coordinateSpace(.named("graph"))
        }
        .accessibilityHidden(true)
    }

    private func handle(from anchor: CGPoint, at point: CGPoint, move: @escaping (CGPoint) -> Void) -> some View {
        ZStack {
            Path { $0.move(to: anchor); $0.addLine(to: point) }
                .stroke(Color.clay.opacity(0.6), lineWidth: 1.5)
                .allowsHitTesting(false)
            Circle()
                .fill(Color.clay)
                .frame(width: 20, height: 20)
                .frame(width: 48, height: 48)
                .contentShape(.circle)
                .position(point)
                // Ahead of the form's own scroll.
                .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("graph"))
                    .onChanged { move($0.location) })
        }
    }
}

private extension CGRect {
    /// Where `x`, `y` falls, from 0, 0 at the bottom left to 1, 1.
    func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: minX + width * CGFloat(x), y: maxY - height * CGFloat(y))
    }

    func value(at point: CGPoint) -> (x: Double, y: Double) {
        func tidy(_ value: CGFloat) -> Double { (Double(min(max(value, 0), 1)) * 100).rounded() / 100 }
        return (tidy((point.x - minX) / width), tidy((maxY - point.y) / height))
    }
}

// MARK: - Preview

/// Three pages in small, sliding back and forth as the app's own do.
private struct SlidePreview: UIViewRepresentable {
    // Passed in so a change to any of them plays it again.
    let speed: Double
    let blur: Double
    let bezier: Bezier?

    func makeUIView(context: Context) -> Stage { Stage() }

    func updateUIView(_ stage: Stage, context: Context) { stage.play(after: 0.25) }

    static func dismantleUIView(_ stage: Stage, coordinator: ()) { stage.stop() }

    final class Stage: UIView {
        private let exposure = ExposureView()
        private let strip = UIView()
        private let pages: [UIView]
        private var isAtEnd = false
        private var playing: Task<Void, Never>?

        init() {
            pages = AppTab.allCases.prefix(3).map { Self.page($0) }
            super.init(frame: .zero)
            clipsToBounds = true
            isUserInteractionEnabled = false
            addSubview(exposure)
            exposure.addSubview(strip)
            pages.forEach(strip.addSubview)
        }

        required init?(coder: NSCoder) { fatalError("not from a nib") }

        override func layoutSubviews() {
            super.layoutSubviews()
            exposure.frame = bounds
            strip.bounds = CGRect(origin: .zero, size: bounds.size)
            strip.center = CGPoint(x: bounds.midX, y: bounds.midY)
            for (index, page) in pages.enumerated() {
                page.frame = bounds.offsetBy(dx: CGFloat(index) * bounds.width, dy: 0)
            }
        }

        func play(after delay: Double) {
            playing?.cancel()
            playing = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                while !Task.isCancelled {
                    guard let self else { return }
                    self.slide()
                    try? await Task.sleep(for: .seconds(PageMotion.length(2) + 1))
                }
            }
        }

        func stop() { playing?.cancel() }

        private func slide() {
            guard bounds.width > 0, window != nil else { return }
            let end = -2 * bounds.width
            let (from, to) = isAtEnd ? (end, 0) : (0, end)
            isAtEnd.toggle()
            exposure.expose()
            strip.layer.transform = CATransform3DMakeTranslation(to, 0, 0)
            strip.layer.add(PageMotion.slide(from: from, to: to, over: 2), forKey: "slide")
        }

        /// A tab's title, and a few of its rows, in outline.
        private static func page(_ tab: AppTab) -> UIView {
            let page = UIView()
            // Solid: it's drawn over itself to blur.
            page.backgroundColor = UIColor(Color.paperRaised)
            let title = UILabel()
            let serif = UIFont.systemFont(ofSize: 24, weight: .bold).fontDescriptor.withDesign(.serif)
            title.font = serif.map { UIFont(descriptor: $0, size: 24) }
            title.textColor = UIColor(Color.ink)
            title.text = tab == .companies ? "Aurora" : tab.title
            title.frame = CGRect(x: 20, y: 14, width: 240, height: 32)
            page.addSubview(title)

            let tints: [Color] = [.slate, .clay, .olive]
            for row in 0..<2 {
                let y = 60 + CGFloat(row) * 42
                let tint = UIColor(tints[(row + (AppTab.allCases.firstIndex(of: tab) ?? 0)) % 3])
                block(CGRect(x: 20, y: y, width: 30, height: 30), tint.withAlphaComponent(0.75),
                      radius: tab == .activity ? 15 : 9, in: page)
                let width = CGFloat([150, 118, 136][(row * 2 + title.text!.count) % 3])
                block(CGRect(x: 64, y: y + 5, width: width, height: 8), UIColor(Color.ink).withAlphaComponent(0.8),
                      radius: 4, in: page)
                block(CGRect(x: 64, y: y + 19, width: width * 0.6, height: 6), UIColor(Color.inkFaint),
                      radius: 3, in: page)
            }
            return page
        }

        private static func block(_ frame: CGRect, _ color: UIColor, radius: CGFloat, in page: UIView) {
            let block = UIView(frame: frame)
            block.backgroundColor = color
            block.layer.cornerRadius = radius
            block.layer.cornerCurve = .continuous
            page.addSubview(block)
        }
    }
}
