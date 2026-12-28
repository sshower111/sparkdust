import IdeaCore
import SwiftUI

struct HomeView: View {
    private enum Page: Hashable {
        case ideas
        case note(Idea.ID)
    }

    @Environment(CaptureModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var showsSettings = false
    @State private var path: [Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            CaptureScreen(
                phase: model.phase,
                transcript: model.transcript,
                level: model.level,
                isJustSaved: model.finished != nil,
                toggle: { Task { await model.toggle() } },
                discard: { Task { await model.discard() } }
            )
            .toolbar {
                if model.phase == .idle {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Ideas", systemImage: "list.bullet") { path = [.ideas] }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                reminder
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .ideas: ideas
                case .note(let id):
                    // Looked up each time, so the note updates once it reaches the vault.
                    if let idea = model.ideas.first(where: { $0.id == id }) {
                        IdeaDetail(idea: idea, vaultName: model.vaultName, isTidying: model.tidying == id)
                    }
                }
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
        .task { if UserDefaults.standard.string(forKey: "sample") == "ideas" { path = [.ideas] } }
        #endif
    }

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
            remove: { idea in Task { await model.remove(idea) } }
        )
        .navigationTitle("Ideas")
    }

    private var showsMessage: Binding<Bool> {
        Binding(
            get: { model.message != nil && model.phase == .idle && !showsSettings },
            set: { if !$0 { model.message = nil } }
        )
    }
}

struct IdeaList: View {
    let ideas: [Idea]
    let needsVault: Bool
    let chooseVault: () -> Void
    let open: (Idea) -> Void
    let remove: (Idea) -> Void

    var body: some View {
        List {
            // One line for the whole list, instead of the same warning on every idea.
            if needsVault, !ideas.isEmpty {
                Button("Choose your Obsidian vault to save these", action: chooseVault)
                    .listRowSeparator(.hidden)
            }
            ForEach(IdeaDay.group(ideas)) { day in
                Section {
                    ForEach(day.ideas) { idea in
                        Button { open(idea) } label: { IdeaRow(idea: idea, showsProblem: !needsVault) }
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) { remove(idea) }
                            }
                    }
                } header: {
                    Text(DayName.text(for: day.id))
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if ideas.isEmpty {
                ContentUnavailableView {
                    Text("No ideas yet")
                } description: {
                    Text("Go back, tap the brain and say what's on your mind.")
                } actions: {
                    if needsVault { Button("Choose Obsidian Vault", action: chooseVault) }
                }
            }
        }
    }
}

private enum DayName {
    static func text(for day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }
}

/// Saved ideas show only their words and time. A status appears only when something is wrong.
private struct IdeaRow: View {
    let idea: Idea
    let showsProblem: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(idea.tidy?.title ?? idea.transcript)
                .font(.body)
                .lineLimit(2)
            Text(idea.createdAt, format: .dateTime.hour().minute())
                .font(.footnote)
                .foregroundStyle(.secondary)
            if showsProblem, idea.status == .waiting, let problem = idea.problem {
                Text(problem)
                    .font(.footnote.weight(.semibold))
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct IdeaDetail: View {
    let idea: Idea
    let vaultName: String?
    var isTidying = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsOriginal = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let tidy = idea.tidy {
                    note(tidy).transition(.opacity)
                } else {
                    words(idea.transcript)
                }
                if isTidying {
                    Label { Text("Tidying up…") } icon: { ProgressView() }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if let obsidianLink {
                    Link("Open in Obsidian", destination: obsidianLink)
                } else {
                    Text(idea.problem ?? "Waiting to be saved to your vault.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: idea.tidy)
        }
        .navigationTitle(idea.createdAt.formatted(.dateTime.month().day().hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.title3)
            .lineSpacing(4)
            .textSelection(.enabled)
    }

    private func note(_ tidy: CleanedIdea) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(tidy.title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            words(tidy.text)
            if !tidy.actionItems.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Action items").font(.headline).accessibilityAddTraits(.isHeader)
                    // They are ticked off in Obsidian, so these are only marks.
                    ForEach(Array(tidy.actionItems.enumerated()), id: \.offset) { _, item in
                        Label(item, systemImage: "circle").labelStyle(.titleAndIcon)
                    }
                }
            }
            DisclosureGroup("What you said", isExpanded: $showsOriginal) {
                Text(idea.transcript)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }
            .tint(.secondary)
        }
    }

    private var obsidianLink: URL? {
        guard let vaultName, let path = idea.notePath else { return nil }
        var link = URLComponents(string: "obsidian://open")
        link?.queryItems = [URLQueryItem(name: "vault", value: vaultName), URLQueryItem(name: "file", value: path)]
        return link?.url
    }
}

#Preview("Ideas") {
    NavigationStack {
        IdeaList(ideas: [
            Idea(transcript: "Gym app that times the rest between sets.", status: .saved, notePath: "Sparkdust/2026-12-28 Gym app.md"),
            Idea(createdAt: .now.addingTimeInterval(-86400), transcript: "Say why I took a screenshot, so I still know the next day.",
                 status: .waiting, problem: "The vault folder can't be opened. Choose it again in Settings."),
        ], needsVault: false, chooseVault: {}, open: { _ in }, remove: { _ in })
        .navigationTitle("Ideas")
    }
}

#Preview("Empty") {
    NavigationStack {
        IdeaList(ideas: [], needsVault: true, chooseVault: {}, open: { _ in }, remove: { _ in }).navigationTitle("Ideas")
    }
}
