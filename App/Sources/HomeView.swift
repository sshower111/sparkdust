import IdeaCore
import SwiftUI

struct HomeView: View {
    private enum Page: Hashable {
        case ideas
        case note(Idea.ID)
        /// One that isn't on this phone.
        case noteOnMac(IdeaNote)
        case chat
    }

    @Environment(CaptureModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl
    @State private var showsSettings = false
    @State private var path: [Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            CaptureScreen(
                phase: model.phase,
                transcript: model.transcript,
                level: model.level,
                screenshot: model.screenshot,
                isJustSaved: model.finished != nil,
                notice: model.notice,
                toggle: { Task { await model.toggle() } },
                discard: { Task { await model.discard() } },
                openIdeas: { if path.isEmpty { path = [.ideas] } }
            )
            .safeAreaInset(edge: .bottom) {
                reminder
                    .multilineTextAlignment(.center)
                    // Next to the floating button, or above it when the words are large.
                    .padding(.horizontal, needsButton && !textSize.isAccessibilitySize ? 92 : 24)
                    .padding(.bottom, needsButton && textSize.isAccessibilitySize ? 76 : 8)
            }
            .overlay(alignment: .bottomTrailing) {
                if needsButton, model.phase == .idle {
                    FloatingButton(title: "Ideas", symbol: "list.bullet") { path = [.ideas] }.transition(.opacity)
                }
            }
            .navigationDestination(for: Page.self) { page in
                Group {
                    switch page {
                    case .ideas: ideas
                    case .chat: ChatView(openNote: open)
                    case .note(let id):
                        // Looked up each time, so the note updates once it reaches the vault.
                        if let idea = model.ideas.first(where: { $0.id == id }) {
                            IdeaDetail(idea: idea, phoneVault: model.phoneVault, isTidying: model.tidying == id)
                        }
                    case .noteOnMac(let note): MacNote(note: note)
                    }
                }
                .goesBackWithSwipe()
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .alert(
            model.needsMicrophone ? "Microphone is off" : "Something needs your attention",
            isPresented: showsMessage,
            presenting: model.message
        ) { _ in
            if model.needsMicrophone, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
                Button("Not Now", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { Text($0) }
        .onChange(of: model.phase) { _, phase in
            if phase != .idle {
                showsSettings = false
                path = []
            }
        }
        .task(id: model.finished) {
            guard let finished = model.finished else { return }
            // Let the dust drift away first. A new recording in the meantime cancels this.
            guard (try? await Task.sleep(for: VoiceBrain.burstTime)) != nil else { return }
            path = [.ideas, .note(finished)]
            // The brain forms again out of sight, behind the note.
            try? await Task.sleep(for: .seconds(0.5))
            model.didShowFinished()
        }
        #if DEBUG
        .task {
            switch UserDefaults.standard.string(forKey: "sample") {
            case "ideas": path = [.ideas]
            case "settings": showsSettings = true
            case "chat", "listening": path = [.ideas, .chat]
            default: break
            }
        }
        #endif
    }

    /// A swipe opens the ideas. For people who can't swipe like that, there is a button.
    private var needsButton: Bool { hasVoiceOver || hasSwitchControl }

    /// Only there when ideas can't reach the vault.
    @ViewBuilder private var reminder: some View {
        if model.phase == .idle {
            if model.vaultName == nil {
                Button("Choose your Obsidian vault") { showsSettings = true }
                    .font(.subheadline.weight(.semibold))
            } else if model.ideas.contains(where: { $0.problem != nil }) {
                Button("Some ideas aren't in your vault yet") { path = [.ideas] }
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var ideas: some View {
        IdeaList(
            ideas: model.ideas,
            needsVault: model.vaultName == nil,
            chooseVault: { showsSettings = true },
            open: { path.append(.note($0.id)) },
            remove: { idea in Task { await model.remove(idea) } },
            ask: { path.append(.chat) }
        )
        .navigationTitle("Ideas")
        .toolbar {
            Button("Settings", systemImage: "gearshape") { showsSettings = true }
        }
    }

    /// In the app if it can be, and in Obsidian otherwise.
    private func open(_ note: IdeaNote) {
        if let idea = model.ideas.first(where: { $0.notePath == note.path }) {
            path.append(.note(idea.id))
        } else if model.macVault != nil {
            path.append(.noteOnMac(note))
        } else if let link = VaultFolder.link(to: note.path, in: model.phoneVault) {
            openURL(link)
        }
    }

    private var showsMessage: Binding<Bool> {
        Binding(
            get: { model.message != nil && model.phase == .idle && !showsSettings },
            set: { if !$0 { model.message = nil } }
        )
    }
}

struct IdeaDetail: View {
    let idea: Idea
    let phoneVault: String?
    var isTidying = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(CaptureModel.self) private var model
    @State private var showsOriginal = false
    @State private var picture: UIImage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 12))
                        .frame(maxHeight: 320)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(idea.tidy?.picture ?? "Your screenshot")
                }
                // On top of each other, so the tidy note takes the place of the spoken words without a jump.
                ZStack(alignment: .topLeading) {
                    if let tidy = idea.tidy {
                        note(tidy).transition(.blurReplace)
                    } else {
                        NoteWords(text: idea.transcript).transition(.blurReplace)
                    }
                }
                if !isTidying, let obsidianLink {
                    Link("Open in Obsidian", destination: obsidianLink).transition(.opacity)
                } else {
                    // Large words need the line for themselves.
                    let line = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
                    line {
                        Text(state).contentTransition(.opacity)
                        if isTidying { SparklingThreads().transition(.opacity) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: idea.tidy)
            .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: isTidying)
        }
        .task(id: idea.id) { picture = await model.picture(of: idea) }
        .navigationTitle(idea.createdAt.formatted(.dateTime.month().day().hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var state: String {
        // Nobody has to wait for the tidying: the words are safe on the phone.
        if isTidying { return "Saved. Sparkling" }
        return idea.status == .saved ? "In your vault." : idea.problem ?? "Waiting to be saved to your vault."
    }

    private func note(_ tidy: CleanedIdea) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(tidy.title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            NoteText(text: tidy.text)
            if !tidy.actionItems.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Action items").font(.headline).accessibilityAddTraits(.isHeader)
                    // They are ticked off in Obsidian, so these are only marks.
                    ForEach(Array(tidy.actionItems.enumerated()), id: \.offset) { _, item in
                        Label(item, systemImage: "circle").labelStyle(.titleAndIcon)
                    }
                }
            }
            // Only for comparing while testing. A released app shows just the note.
            #if DEBUG
            if idea.hasWords { original }
            #endif
        }
    }

    private var original: some View {
        DisclosureGroup("What you said", isExpanded: $showsOriginal) {
            Text(idea.heardOnPhone.map { "Your Mac heard:\n\(idea.transcript)\n\nYour iPhone heard:\n\($0)" } ?? idea.transcript)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
        }
        .tint(.secondary)
    }

    private var obsidianLink: URL? {
        // Obsidian on this phone doesn't have the notes that went straight to the Mac.
        idea.isOnMac == true ? nil : idea.notePath.flatMap { VaultFolder.link(to: $0, in: phoneVault) }
    }
}

/// Paragraphs, and lists whose lines stay clear of the numbers.
private struct NoteText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(TextBlock.blocks(of: text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let text): NoteWords(text: text)
                case .list(let items, let numbered):
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            GridRow {
                                Text(numbered ? "\(index + 1)." : "•")
                                    .font(.title3.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                                NoteWords(text: item)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}

private struct NoteWords: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.title3)
            .lineSpacing(4)
            .textSelection(.enabled)
    }
}

/// A note from the vault on the Mac, just for reading.
private struct MacNote: View {
    let note: IdeaNote

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(Array(NotePart.parts(of: note.text).enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .title(let text): Text(text).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    case .heading(let text): Text(text).font(.headline).accessibilityAddTraits(.isHeader)
                    case .summary(let text): NoteWords(text: text).foregroundStyle(.secondary)
                    case .text(let text): NoteText(text: text)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .navigationTitle(note.day?.formatted(.dateTime.month().day()) ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}
