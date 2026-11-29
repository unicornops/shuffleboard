import AppKit
import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var appState: AppState
    @State private var serverInput = ""
    @FocusState private var serverFieldFocused: Bool

    /// The address typed, read by `ServerAddress` (#215): HTTPS only, cut back to the server if a page was pasted.
    private var parsedAddress: Result<ServerAddress, ServerAddressError> {
        ServerAddress.parse(serverInput)
    }

    private var serverAddress: ServerAddress? {
        try? parsedAddress.get()
    }

    /// What to say under the field: why the address can't be used, or that `http://` will be HTTPS.
    private var addressNote: String? {
        switch parsedAddress {
        case let .failure(error):
            error.hint

        case let .success(address) where address.upgradedFromHTTP:
            String(localized: "Shuffleboard only connects over HTTPS, so it will use https://\(address.displayName).")

        case .success:
            nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 28) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 56, weight: .medium))
                    .foregroundStyle(.tint)
                    .symbolEffect(.variableColor.iterative)

                Text(appState.isLoggedIn ? "Add Account" : "Shuffleboard")
                    .font(.title.weight(.semibold))

                Text(
                    appState.isLoggedIn
                        ? "Sign in to another account. You can switch between accounts from the account menu."
                        : "Sign in with your Nextcloud server to view and manage your Deck boards."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                // All of it, on as many lines as it takes: a longer translation was cut off after one line (#162).
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Server URL")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("https://your-nextcloud.com", text: $serverInput)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.URL)
                        .focused($serverFieldFocused)
                        .onSubmit { signIn() }
                        .accessibilityIdentifier("server address")
                    if let addressNote {
                        Text(addressNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("server address note")
                    }
                }
                .frame(width: 320)

                if let msg = appState.errorMessage {
                    errorMessage(msg)
                }

                Button {
                    signIn()
                } label: {
                    Group {
                        if appState.isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.9)
                        } else {
                            SwiftUI.Label("Sign In with Browser", systemImage: "safari")
                        }
                    }
                    .frame(width: 320, height: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isLoading || serverAddress == nil)
                .accessibilityIdentifier("sign in")
                .keyboardShortcut(.return, modifiers: .command)

                if appState.isLoggedIn, !appState.isLoading {
                    Button("Cancel") {
                        appState.cancelAddingAccount()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                if appState.isLoading, let pending = appState.pendingSignIn {
                    waiting(for: pending)
                }
            }
            .padding(40)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 20, y: 10)

            Spacer()

            Text("""
            Credentials are stored securely in the Keychain.
            Shuffleboard is an unofficial client, not affiliated with Nextcloud.
            """)
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360)
            .padding(.bottom, 24)
        }
        .frame(minWidth: 480, minHeight: 480)
        .onAppear {
            serverFieldFocused = true
        }
    }

    /// Why signing in didn't work, in body text with a warning sign rather than as small red text (#215). AppState
    /// reads it out to VoiceOver when it appears.
    private func errorMessage(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("sign-in error")
        }
        .font(.callout)
        .frame(width: 320, alignment: .leading)
    }

    /// While the browser sign-in is under way: which server, and the sign-in page again in case its tab was closed.
    private func waiting(for pending: PendingSignIn) -> some View {
        VStack(spacing: 8) {
            Text("Finish signing in to \(pending.server) in your browser, then come back here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let pageURL = pending.pageURL {
                HStack(spacing: 12) {
                    Button("Open the Sign-In Page Again") {
                        appState.reopenSignInPage()
                    }
                    Button("Copy Link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(pageURL.absoluteString, forType: .string)
                    }
                    .help("Copy the sign-in page's address, to open it in another browser")
                }
                .buttonStyle(.link)
                .controlSize(.small)
            }
            Button("Cancel") {
                appState.cancelLogin()
            }
            .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: 320)
    }

    private func signIn() {
        guard let address = serverAddress, !appState.isLoading else { return }
        appState.startBrowserLogin(address)
    }
}

#Preview {
    LoginView()
        .previewEnvironment()
}
