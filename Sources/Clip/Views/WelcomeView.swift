import Combine
import KeyboardShortcuts
import SwiftUI

/// First launch: how to open the shelf, the Accessibility permission, and the privacy promise.
struct WelcomeView: View {
    let onDone: () -> Void
    @State private var trusted = Paster.isTrusted
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Color.clipAccent)
                Text("Welcome to Clip").font(.system(size: 26, weight: .semibold))
                Text("A quiet shelf for everything you copy, with quick notes beside it.")
                    .foregroundStyle(.secondary)
            }

            Step(number: 1, title: "Open the shelf") {
                HStack(spacing: 6) {
                    Text("Press")
                    Text(KeyboardShortcuts.getShortcut(for: .toggleShelf)?.description ?? "⇧⌘V")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                    Text("anywhere. ← → to choose, ↵ to paste.")
                }
                .foregroundStyle(.secondary)
            }

            Step(number: 2, title: "Let Clip paste for you") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("macOS asks you to allow Accessibility so Clip can press ⌘V in the app you’re using. Clip never reads your screen or keystrokes.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Allow Accessibility…") {
                            Paster.requestTrust()
                            Paster.openAccessibilitySettings()
                        }
                        Text("After allowing, you may need to quit and reopen Clip.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Step(number: 3, title: "It stays on this Mac") {
                Text("No account, no cloud, no sync. Passwords from password managers are shown hidden and forgotten in a minute.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button(trusted ? "Start using Clip" : "Skip for now", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(32)
        .frame(width: 520, height: 560)
        .onReceive(timer) { _ in trusted = Paster.isTrusted }
    }
}

private struct Step<Content: View>: View {
    let number: Int
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.clipAccent.opacity(0.25)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold))
                content
            }
        }
    }
}
