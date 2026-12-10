import SwiftUI

/// The sign-in screen: the word and one button. The app is gated behind a Gmail connection —
/// everything (companies, sent state, profile) is keyed to the signed-in address.
struct LoginView: View {
    @Environment(GmailAuthStore.self) private var gmail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false

    var body: some View {
        // Centred exactly where the launch screen has it, so the word holds
        // still from the first frame to the list it becomes the title of.
        Wordmark()
            .overlay(alignment: .bottom) {
                button
                    .opacity(hasArrived ? 1 : 0)
                    .offset(y: hasArrived || reduceMotion ? 0 : 12)
            }
            .task {
                // After the word's letters have come in.
                try? await Task.sleep(for: .seconds(0.9))
                withAnimation(.smooth(duration: 0.9)) { hasArrived = true }
            }
            // Connecting hands off to a Google sheet and comes back minutes later in
            // the worst case, so the outcome is announced rather than only shown.
            .sensoryFeedback(trigger: gmail.errorMessage != nil) { _, failed in
                failed ? .error : nil
            }
            .sensoryFeedback(trigger: gmail.isConnected) { _, connected in
                connected ? .success : nil
            }
            .messageAlert("Couldn't connect Gmail", message: gmail.errorMessage) {
                gmail.errorMessage = nil
            }
    }

    private var button: some View {
        Button {
            Haptics.press()
            Task { await gmail.connect() }
        } label: {
            SignInLabel(isBusy: gmail.isConnecting)
        }
        .buttonStyle(SignInPress())
        .disabled(gmail.isConnecting)
        .accessibilityLabel(gmail.isConnecting ? "Connecting" : "Sign in with Gmail")
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
    }
}

/// A press dims the button; it never changes size.
private struct SignInPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0.08 : 0.3), value: configuration.isPressed)
    }
}

/// A capsule of dark glass, still until it's tapped. While Google is being
/// asked, the light crossing the word above crosses the button too, on the
/// same clock: through its words and along its edge.
private struct SignInLabel: View {
    let isBusy: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 56

    var body: some View {
        TimelineView(.animation(paused: !isBusy || reduceMotion)) { timeline in
            let light = LaunchTitle.aurora(at: isBusy && !reduceMotion ? LaunchClock.tick(timeline.date) : LaunchClock.time)
            ZStack {
                words("Sign in with Gmail", isShown: !isBusy)
                    .foregroundStyle(Color.ink)
                words("Connecting…", isShown: isBusy)
                    .foregroundStyle(Color.inkMuted)
                // As wide as the button, so the words and the edge catch the
                // same light at the same moment.
                Rectangle().fill(light)
                    .mask { words("Connecting…", isShown: isBusy) }
            }
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .glassEffect(.regular.tint(Color.paper.opacity(0.4)), in: .capsule)
            .overlay {
                ZStack {
                    Capsule().strokeBorder(Color.ink.opacity(0.14), lineWidth: 1)
                    Capsule().strokeBorder(light, lineWidth: 1.25)
                        .opacity(isBusy ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
            .background {
                Capsule().stroke(light, lineWidth: 6)
                    .blur(radius: 14)
                    .opacity(isBusy ? 0.55 : 0)
            }
            .contentShape(.capsule)
        }
        .animation(.smooth(duration: 0.45), value: isBusy)
    }

    /// One label leaves before the other arrives, so they're never read over
    /// each other.
    private func words(_ text: String, isShown: Bool) -> some View {
        Text(text)
            .opacity(isShown ? 1 : 0)
            .animation(isShown ? .easeOut(duration: 0.3).delay(0.16) : .easeOut(duration: 0.14), value: isShown)
    }
}
