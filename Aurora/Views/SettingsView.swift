import SwiftUI

/// Settings: who you are, the Gmail connection when it needs mending, and the
/// few things there are to set.
struct SettingsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(ProfileStore.self) private var store
    @Environment(JobStore.self) private var jobStore
    @Environment(GmailAuthStore.self) private var gmail
    @Environment(ReplySync.self) private var replySync

    @State private var isEditingProfile = false
    @State private var isReconnecting = false
    @State private var confirmingSignOut = false
    @State private var isExporting = false
    @State private var isShowingShortcutHelp = false
    /// Held here rather than in the guide, whose own state doesn't survive the
    /// trip to Shortcuts and back.
    @State private var shortcutTest = ShortcutTest()

    var body: some View {
        NavigationStack {
            PaperForm {
                accountSection
                if replySync.needsReconnect { reconnectSection }
                Section {
                    NavigationLink { SharingSettingsView() } label: { row("Sharing & Keys", "lock.shield") }
                    NavigationLink { AnimationSettingsView() } label: { row("Animation", "slowmo") }
                    button("Export Data", "square.and.arrow.down") { isExporting = true }
                    button("Writing Shortcut", "sparkles") {
                        shortcutTest = ShortcutTest()
                        isShowingShortcutHelp = true
                    }
                }
                Section {
                    Button(role: .destructive) { confirmingSignOut = true } label: {
                        Text("Sign Out").foregroundStyle(Color.danger)
                    }
                } footer: {
                    Text(Self.version)
                }
            }
            .tabTitle(.settings)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit Profile", systemImage: "pencil") { isEditingProfile = true }
                        .tint(.ink)
                }
            }
            .sheet(isPresented: $isEditingProfile) {
                EditProfileSheet(profile: store.profile)
            }
            .sheet(isPresented: $isExporting) {
                DataExportView()
            }
            .sheet(isPresented: $isShowingShortcutHelp) {
                ShortcutSetupView(test: shortcutTest)
            }
            // Signing out drops the Gmail connection, and getting it back means
            // the whole Google sign-in again — so it asks, as Settings does.
            .confirmAlert("Sign out of Gmail?",
                          message: "Nothing you've saved is deleted.",
                          confirmLabel: "Sign Out", role: .destructive,
                          isPresented: $confirmingSignOut) { signOut() }
        }
    }

    // MARK: - Account

    /// Who's signed in, at the top — the way Settings opens on your account.
    private var accountSection: some View {
        let profile = store.profile
        let name = profile.name.trimmingCharacters(in: .whitespaces)
        let role = profile.isWorking && !profile.position.isEmpty
            ? [profile.position, profile.company].filter { !$0.isEmpty }.joined(separator: " at ")
            : (profile.isStudying && !profile.college.isEmpty ? "Student at \(profile.college)" : nil)
        return Section {
            // The avatar sits above the text at large sizes, where beside it the
            // text ran to six lines against a 60-point circle.
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                          : AnyLayout(HStackLayout(spacing: 14))) {
                HaloMark(text: name.isEmpty ? (gmail.connectedEmail ?? "?") : name, size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name.isEmpty ? "Add your name" : name)
                        .displayFont(22)
                        .foregroundStyle(name.isEmpty ? Color.inkMuted : Color.ink)
                        .lineLimit(2)
                    if let email = gmail.connectedEmail {
                        // May wrap at large text sizes: an address cut to "realary…"
                        // identifies nothing, and this is the one place it's shown.
                        Text(email)
                            .font(.subheadline)
                            .foregroundStyle(.inkMuted)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    if let role {
                        Text(role)
                            .font(.caption)
                            .foregroundStyle(.inkFaint)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.vertical, 4)

            .contentShape(.rect)
            .onTapGesture { isEditingProfile = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Edits your profile")
        } footer: {
            if profile.resumeLink.isEmpty {
                Text("No resume link yet: {Resume-Link} sends blank.")
            }
        }
    }

    // MARK: - Gmail

    /// The one repair this app can need: a sign-in that expired, or one that
    /// can't read mail, which only a fresh consent can grant. Reconnecting
    /// keeps the same account and the same data.
    private var reconnectSection: some View {
        Section {
            Button { reconnect() } label: {
                HStack {
                    row("Reconnect Gmail", "exclamationmark.triangle.fill", tint: .statusInvalid)
                    if isReconnecting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isReconnecting)
        } footer: {
            Text("Replies can't be read until you sign in to Gmail again.")
        }
    }

    // MARK: - Rows

    private func row(_ title: String, _ systemImage: String, tint: Color = .inkMuted) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(minWidth: 24)
            Text(title).foregroundStyle(.ink)
        }
        .padding(.vertical, 4)
    }

    private func button(_ title: String, _ systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack {
                row(title, systemImage)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.inkFaint)
            }
            .contentShape(.rect)
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Aurora \(short) (\(build))"
    }

    // MARK: - Actions

    private func reconnect() {
        Haptics.press()
        isReconnecting = true
        Task {
            await gmail.connect()
            isReconnecting = false
            // Check straight away with the new sign-in, which also clears the
            // warning above rather than leaving it until the next sync.
            if gmail.errorMessage == nil {
                await jobStore.syncReplies(using: replySync)
            }
        }
    }

    private func signOut() {
        Haptics.press()
        UndoCoordinator.shared.dismiss()
        store.reset()
        jobStore.userEmail = nil
        gmail.disconnect()
    }
}

// MARK: - Edit Profile

/// The profile, as a sheet: the same fields onboarding asks for, with Cancel
/// (asking first if anything changed) and Save.
private struct EditProfileSheet: View {
    @Environment(ProfileStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let original: Profile
    @State private var draft: Profile

    init(profile: Profile) {
        original = profile
        _draft = State(initialValue: profile)
    }

    var body: some View {
        NavigationStack {
            PaperForm {
                ProfileFields(profile: $draft)
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .discardableEdits(draft != original)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if store.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                            .disabled(draft == original)
                    }
                }
            }
        }
    }

    /// Only close once the write actually lands. A failed save keeps the sheet
    /// open on the values typed, with the alert saying why, rather than closing
    /// on a profile that was never stored.
    private func save() {
        Task {
            store.profile = draft
            if await store.save() {
                Haptics.success()
                dismiss()
            } else {
                Haptics.failure()
                store.profile = original
            }
        }
    }
}
