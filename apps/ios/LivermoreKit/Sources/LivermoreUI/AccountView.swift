import LivermoreKit
import SwiftUI

struct AccountView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Opened from the Account button (revamp C3): it has a Done button.
    var asSheet = false
    @State private var confirmAgentOff = false

    /// `-demoChangePassword`: the sample account shows the Change password
    /// row, for screenshots. The screen sends nothing until it is submitted.
    private static var showsChangePasswordInDemo: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-demoChangePassword")
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if session.isDemo { SampleDataNotice() }
                    if case .signedIn(let user) = session.state {
                        Section {
                            AdaptiveRow(spacing: 14) {
                                let name = user.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? user.email
                                Text(String(name.prefix(1)).uppercased())
                                    .font(.title2.weight(.bold)).foregroundStyle(.white)
                                    .frame(width: 56, height: 56)
                                    .background(Color.brandFill, in: Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(name).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                    if name != user.email {
                                        Text(user.email).font(.subheadline).foregroundStyle(.inkSecondary)
                                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                    }
                                    if let tier = session.tier { Tag("\(tier.capitalized) plan", tint: .brand) }
                                }
                            }
                            .padding(.vertical, 4)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Section {
                        NavigationLink {
                            BrokerageView()
                        } label: {
                            Label("Brokerage", systemImage: "building.columns")
                        }
                    } footer: {
                        Group {
                            Text("Link Robinhood, Charles Schwab or another broker to see your holdings and size trades against your account.")
                        }
                        .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                    }
                    // Revamp C3: the Agent tab is gone, but nothing may keep
                    // running that its user cannot stop. While the agent is on,
                    // this one row turns it off; when it is off, it is not here.
                    if session.agent.profile?.enabled == true {
                        Section {
                            Button {
                                confirmAgentOff = true
                            } label: {
                                Label("Portfolio agent is on", systemImage: "sparkles")
                            }
                            .accessibilityIdentifier("agent-on-row")
                        } footer: {
                            Group {
                                Text("It checks your watchlist and holdings in the background and can email you. Tap to turn it off.")
                            }
                            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                        }
                    }
                    if session.isSignedIn, !session.isDemo || Self.showsChangePasswordInDemo {
                        Section {
                            NavigationLink {
                                ChangePasswordView()
                            } label: {
                                Label("Change password", systemImage: "key")
                            }
                            .accessibilityIdentifier("change-password-link")
                        }
                    }
                    if let saved = session.biometricEmail {
                        let biometry = session.biometry
                        Section {
                            Toggle(isOn: Binding(get: { true }, set: { if !$0 { session.turnOffBiometricSignIn() } })) {
                                Label("Sign in with \(biometry?.name ?? "Face ID")", systemImage: biometry?.symbol ?? "faceid")
                            }
                            .accessibilityIdentifier("biometric-toggle")
                        } footer: {
                            Group {
                                Text("The password for \(saved) is kept in this device's Keychain and released only after \(biometry?.name ?? "Face ID"). Turning this off deletes it.")
                            }
                            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                        }
                    }
                    Section {
                        Button("Sign out", role: .destructive) {
                            session.signOut()
                        }
                        .accessibilityIdentifier("sign-out-button")
                    }
                }
                // Every card on the app's own surface (F4; finishes K12).
                .listRowBackground(Color.surface)
                .labelStyle(AdaptiveLabelStyle()) // F3, AC1
            }
            .screenBackground()
            .navigationTitle("Account")
            .toolbar {
                if asSheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .confirmationDialog("Turn off the portfolio agent?", isPresented: $confirmAgentOff, titleVisibility: .visible) {
                Button("Turn off", role: .destructive) {
                    Task { await session.agent.update(enabled: false) }
                }
            } message: {
                Text("It stops checking your stocks in the background and stops emailing you about them.")
            }
            .task {
                if session.isSignedIn, session.agent.profile == nil { await session.agent.loadProfile() }
            }
        }
    }
}
