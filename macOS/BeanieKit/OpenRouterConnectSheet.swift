import SwiftUI
import BeanieKitCore

/// Saves the OpenRouter key into the Keychain from inside the app. The key is typed into a secure field, saved, and
/// cleared from the view; it is never displayed, logged or read back.
struct OpenRouterConnectSheet: View {
    var dismiss: () -> Void
    @State private var key = ""
    @State private var presence: OpenRouterKeyStore.Presence?
    @State private var confirmReplace = false
    @State private var message: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect OpenRouter").font(WorkshopType.heading).accessibilityAddTraits(.isHeader)
            Text("Paste your OpenRouter key. BeanieKit keeps it in your Keychain and hands it only to the OpenRouter worker during a run you approve. It is never shown again.")
                .font(WorkshopType.caption).fixedSize(horizontal: false, vertical: true)
            if presence == .present {
                Label("A key is already saved. Saving a new one replaces it after you confirm.", systemImage: "key.fill")
                    .font(WorkshopType.caption).accessibilityIdentifier("openrouter.present")
            }
            SecureField("sk-or-…", text: $key)
                .workshopField().frame(minWidth: 360)
                .accessibilityLabel("OpenRouter key").accessibilityIdentifier("openrouter.key")
                .onSubmit { save(replace: false) }
            if let message {
                Text(message).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("openrouter.message")
            }
            HStack {
                Spacer()
                Button("Cancel") { key = ""; dismiss() }.keyboardShortcut(.cancelAction)
                Button(saving ? "Saving…" : "Save key") { save(replace: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("openrouter.save")
            }
        }
        .padding(20)
        .task { presence = await Task.detached { OpenRouterKeyStore.presence() }.value }
        .confirmationDialog("Replace the saved OpenRouter key?", isPresented: $confirmReplace) {
            Button("Replace key", role: .destructive) { save(replace: true) }
            Button("Keep the saved key", role: .cancel) {}
        } message: {
            Text("The old key is deleted from the Keychain. macOS may ask you to allow this once.")
        }
    }

    private func save(replace: Bool) {
        guard !saving else { return }
        let typed = key
        saving = true; message = nil
        Task {
            // Keychain calls block, so they run off the main actor.
            let result: Result<Void, OpenRouterKeyStore.SaveError> = await Task.detached {
                do { try OpenRouterKeyStore.save(typed, replace: replace); return .success(()) }
                catch let error as OpenRouterKeyStore.SaveError { return .failure(error) }
                catch { return .failure(.keychain(-1)) }
            }.value
            saving = false
            switch result {
            case .success: key = ""; dismiss()
            case .failure(.needsConfirmation): confirmReplace = true
            case .failure(let error): message = error.errorDescription
            }
        }
    }
}
