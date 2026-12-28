import AppIntents
import IdeaCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(CaptureModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var picksFolder = false
    @State private var key = ""
    @State private var address = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.mac != nil {
                        Picker("Keep notes on", selection: keepsOnMac) {
                            Text("Your Mac").tag(true)
                            Text("This iPhone").tag(false)
                        }
                    }
                    if let vault = model.macVault {
                        LabeledContent("Vault", value: vault)
                    } else {
                        LabeledContent("Folder", value: model.phoneVault ?? "Not chosen")
                        Button(model.phoneVault == nil ? "Choose Folder" : "Change Folder") { picksFolder = true }
                    }
                } header: {
                    Text("Obsidian vault")
                } footer: {
                    Text(model.macVault == nil
                        ? "Pick the folder that has your vault's name. Your notes go into a folder called \(Note.home), sorted by topic once they've sparkled."
                        : "Notes go straight into the \(Note.home) folder of the vault on your Mac, sorted by topic. Nothing has to be synced.")
                }

                Section {
                    if let mac = model.mac {
                        LabeledContent("Mac", value: mac.host() ?? "")
                        Button("Disconnect", role: .destructive) { Task { await model.saveMac("") } }
                    } else {
                        TextField("Address", text: $address)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.done)
                            .onSubmit(saveMac)
                        Button("Connect", action: saveMac)
                            .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("Sparkle with your Mac")
                } footer: {
                    Text("Free and private. Your Mac writes down what you said and deletes the recording. Its AI then adds a title, summary, action items, topic and links. When the Mac can't be reached, ideas wait here.")
                }

                Section {
                    if model.hasKey {
                        LabeledContent("API key", value: "Saved")
                        Button("Remove Key", role: .destructive) { Task { await model.saveKey("") } }
                    } else {
                        SecureField("API key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit(saveKey)
                        Button("Save Key", action: saveKey)
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Link("Get a Key", destination: URL(string: "https://platform.claude.com/keys/api-keys")!)
                    }
                } header: {
                    Text("Or with Claude")
                } footer: {
                    Text("Paid, and only used when no Mac is connected. Claude gets your words and the names of your folders and notes, but never what's inside your other notes. The key stays on this iPhone.")
                }

                Section {
                    ShortcutsLink().shortcutsLinkStyle(.dark)
                } header: {
                    Text("Action Button")
                } footer: {
                    Text("In the Settings app, open Action Button, swipe to Shortcut and choose Capture Idea. Press once to start recording and again to save.")
                }

                if model.macVault == nil {
                    Section {
                        Text("In Shortcuts, make an automation for when \(appName) is closed. Have it run GitSync's sync action, and set it to run immediately.")
                    } header: {
                        Text("Sync to GitHub")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .fileImporter(isPresented: $picksFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): Task { await model.chooseVault(url) }
                case .failure(let error): model.message = error.localizedDescription
                }
            }
        }
    }

    private var keepsOnMac: Binding<Bool> {
        Binding(get: { model.macVault != nil }, set: { onMac in Task { await model.keepNotes(onMac: onMac) } })
    }

    private func saveMac() {
        Task {
            await model.saveMac(address)
            if model.mac != nil { address = "" }
        }
    }

    private func saveKey() {
        let new = key
        key = ""
        Task { await model.saveKey(new) }
    }
}
