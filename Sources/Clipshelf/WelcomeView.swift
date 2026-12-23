import AppKit
import ServiceManagement
import SwiftUI

/// Shown once, on first launch: the shortcut, direct paste, and open at login.
struct WelcomeView: View {
    @ObservedObject var settings: Settings
    let onDone: () -> Void
    @State private var canPaste = Paster.canPaste
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Welcome to Clipshelf").font(.largeTitle.bold())
                Text("Everything you copy, one shortcut away.").font(.title3).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 18) {
                step("keyboard", "Open your shelf anywhere",
                     "Press \(settings.activateShortcut?.display ?? "your shortcut") in any app. Pick a card and press Return to paste it.")
                HStack(alignment: .top, spacing: 14) {
                    icon(canPaste ? "checkmark.circle.fill" : "hand.tap", tint: canPaste ? .green : .accentColor)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Paste straight into your app").font(.headline)
                        Text(canPaste
                             ? "Accessibility access is on, so Clipshelf can press ⌘V for you."
                             : "Clipshelf needs Accessibility access to press ⌘V for you. Without it, items are only copied.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !canPaste {
                            Button("Allow Accessibility Access…") {
                                Paster.askForAccessibility()
                                Paster.openAccessibilitySettings()
                            }
                            .padding(.top, 2)
                        }
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    icon("power", tint: .accentColor)
                    Toggle(isOn: $launchAtLogin) {
                        Text("Open at login").font(.headline)
                        Text("Keep collecting your clipboard from the moment you log in.")
                    }
                    .toggleStyle(.switch)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                }
                step("lock.shield", "Private by design",
                     "Your history stays on this Mac. Passwords that apps mark as concealed are never saved.")
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.5)))

            Button(action: onDone) {
                Text("Get Started").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(width: 520)
        .onReceive(timer) { _ in canPaste = Paster.canPaste }
    }

    private func icon(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.title2)
            .foregroundStyle(tint)
            .frame(width: 30)
            .accessibilityHidden(true)
    }

    private func step(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            icon(symbol, tint: .accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
