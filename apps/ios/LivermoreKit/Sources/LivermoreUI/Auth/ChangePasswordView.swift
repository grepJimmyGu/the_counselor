import LivermoreKit
import SwiftUI

/// Changing the password while signed in: the current one, then a new one.
struct ChangePasswordView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var isCurrentRevealed = false
    @State private var isRevealed = true
    @State private var isBusy = false
    @State private var keyboardIsUp = false
    @State private var errorMessage: String?
    @State private var didChange = false

    private var broken: [PasswordRule] {
        guard case .signedIn(let user) = session.state else { return [] }
        return PasswordPolicy.violations(
            password, email: user.email.isEmpty ? nil : user.email, displayName: user.displayName
        )
    }

    private var canSubmit: Bool {
        !current.isEmpty && broken.isEmpty && password == confirmation && !isBusy
    }

    var body: some View {
        Form {
            Group {
                Section {
                    PasswordRow(placeholder: "Current password", text: $current, isRevealed: $isCurrentRevealed, showsLabel: false)
                        .accessibilityIdentifier("current-password-field")
                } header: {
                    Group {
                        Text("Current password")
                    }
                    .sectionByline() // F4: a section header is a byline
                } footer: {
                    Group {
                        Text("Asked again so that an unlocked phone is not enough to change it.")
                    }
                    .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                }
                Section {
                    NewPasswordRows(
                        password: $password, confirmation: $confirmation, isRevealed: $isRevealed,
                        placeholder: "New password", labelsFirst: false, onSubmit: submit
                    )
                } header: {
                    Group {
                        Text("New password")
                    }
                    .sectionByline() // F4: a section header is a byline
                } footer: {
                    Group {
                        if let errorMessage, !errorMessage.isEmpty {
                            Text(errorMessage)
                                .foregroundStyle(.loss)
                                .accessibilityIdentifier("change-password-error")
                        }
                    }
                    .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                }
                PasswordChecklist(password: password, confirmation: confirmation, broken: broken)
                Section {
                    Button(action: submit) {
                        HStack(spacing: 8) {
                            if isBusy { ProgressView().tint(.white) }
                            Text("Change password")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canSubmit)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("change-password-button")
                } footer: {
                    Group {
                        Text("Changing your password signs the app out on every other device. This one stays signed in.")
                    }
                    .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                }
            }
            // Every card on the app's own surface (F4; finishes K12).
            .listRowBackground(Color.surface)
        }
        .screenBackground()
        .navigationTitle("Change password")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if keyboardIsUp, !password.isEmpty {
                PasswordProgress(broken: broken, confirmed: confirmation.isEmpty ? nil : confirmation == password)
            }
        }
        .onKeyboardChange { keyboardIsUp = $0 }
        .onChange(of: current) { _, _ in if !isBusy { errorMessage = nil } }
        .onChange(of: password) { _, _ in if !isBusy { errorMessage = nil } }
        .alert("Password changed", isPresented: $didChange) {
            Button("OK") { dismiss() }
        } message: {
            Text("Use the new password the next time you sign in.")
        }
    }

    private func submit() {
        guard canSubmit else { return }
        isBusy = true
        errorMessage = nil
        Task {
            do throws(SignInError) {
                try await session.changePassword(current: current, new: password)
                didChange = true
            } catch {
                errorMessage = error.message(whileTryingTo: "change your password")
            }
            isBusy = false
        }
    }
}
