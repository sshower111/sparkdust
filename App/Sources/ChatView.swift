import IdeaCore
import PhotosUI
import SwiftUI

/// Questions about the ideas, answered from the notes by the AI on the user's Mac.
struct ChatView: View {
    let openNote: (IdeaNote) -> Void

    @Environment(CaptureModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns: [IdeaChat.Turn] = ChatView.sample
    @State private var question = ""
    /// The question the AI is working on, and what it has written so far.
    @State private var current: IdeaChat.Turn?
    @State private var problem: String?
    @State private var failures = 0
    /// Screenshots for the next question. They only go to the user's Mac, and nothing keeps them.
    @State private var picked: [PhotosPickerItem] = []
    /// The ones that are ready. Shrinking a large photo takes a moment.
    @State private var ready: [PhotosPickerItem: Data] = [:]
    /// The ones from the camera.
    @State private var taken: [Data] = []
    @State private var showsPhotos = false
    @State private var showsCamera = false
    @FocusState private var isTyping: Bool

    private var mac: URL? { model.mac }
    private var pictures: [Data] { picked.compactMap { ready[$0] } + taken }
    private var isLoading: Bool { picked.contains { ready[$0] == nil } }
    /// How many of the pictures may come from the library, next to the ones from the camera.
    private var mostPicked: Int { IdeaChat.mostPictures - taken.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                // The current one keeps its place when it is finished, so nothing jumps.
                ForEach(Array((turns + [current].compactMap(\.self)).enumerated()), id: \.offset) { _, turn in
                    VStack(alignment: .leading, spacing: 12) {
                        if !turn.pictures.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(Array(turn.pictures.enumerated()), id: \.offset) { Thumbnail(picture: $1, height: 96).equatable() }
                            }
                        }
                        asked(turn.question)
                        ZStack(alignment: .topLeading) {
                            if turn.answer.isEmpty { waiting.transition(.opacity) } else { AnswerText(text: turn.answer) }
                        }
                        sources(turn.notes)
                    }
                    .transition(.opacity)
                }
                if let problem {
                    Text(problem).font(.subheadline.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if mac == nil {
                ContentUnavailableView("Connect your Mac first", systemImage: "desktopcomputer",
                                       description: Text("Answers come from the AI on your Mac. Add its address in Settings."))
            } else if turns.isEmpty, current == nil, problem == nil {
                ContentUnavailableView {
                    Text("Ask your ideas")
                } description: {
                    Text("Like “What did I want to do in the garden?”")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if mac != nil {
                VStack(spacing: 0) {
                    field
                    if showsPhotos { photos }
                }
            }
        }
        // The photos take the place of the keyboard, and the other way around.
        .onChange(of: isTyping) { _, isTyping in if isTyping { show(photos: false) } }
        .onChange(of: picked) { before, now in Task { await load(now.filter { !before.contains($0) }) } }
        .fullScreenCover(isPresented: $showsCamera) {
            CameraView(room: mostPicked - picked.count) { photos in
                taken += photos
                showsCamera = false
                if !photos.isEmpty { show(photos: false) }
            }
        }
        .navigationTitle("Ask")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { Task { await model.question.cancel() } }
    }

    private func asked(_ question: String) -> some View {
        Text(question)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var waiting: some View {
        if reduceMotion {
            Label { Text("Looking through your ideas…") } icon: { ProgressView() }
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            DriftingDust()
                .accessibilityElement()
                .accessibilityLabel("Looking through your ideas")
        }
    }

    /// The notes behind an answer, so it can always be checked.
    @ViewBuilder private func sources(_ notes: [IdeaNote]) -> some View {
        if !notes.isEmpty {
            // Small and quiet, because the answer is what matters.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(notes, id: \.path) { note in
                    Button { openNote(note) } label: {
                        Label {
                            HStack(spacing: 0) {
                                Text(note.title)
                                // A long title is cut before its day is.
                                if let day = note.day { Text(", \(Self.short(day))").layoutPriority(1) }
                            }
                        } icon: {
                            Image(systemName: "doc.text")
                        }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(minHeight: 30)
                            .contentShape(.rect)
                    }
                    .accessibilityHint("Opens the note")
                }
            }
        }
    }

    /// The year only matters when it is another one.
    private static func short(_ day: Date) -> String {
        let format = Date.FormatStyle().month(.abbreviated).day()
        return day.formatted(Calendar.current.isDate(day, equalTo: .now, toGranularity: .year) ? format : format.year())
    }

    /// Made for talking: the button listens, and the keyboard only comes when the text is tapped.
    private var field: some View {
        let isListening = model.question.isListening
        return VStack(alignment: .leading, spacing: 0) {
            if !picked.isEmpty || !taken.isEmpty { attached }
            HStack(alignment: .bottom, spacing: 4) {
                plus
                if isListening {
                    Text(model.question.words.isEmpty ? "Listening…" : model.question.words)
                        .foregroundStyle(model.question.words.isEmpty ? .secondary : .primary)
                        .lineLimit(4)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .contentShape(.rect)
                        .onTapGesture { Task { await editSpoken() } }
                        .accessibilityHint("Stops listening, so you can change the words")
                } else {
                    TextField("Ask about your ideas", text: $question, axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.send)
                        .onSubmit { ask() }
                        .focused($isTyping)
                        // After Return, the field would keep the height of the line that isn't there.
                        .id(failures)
                        .padding(.vertical, 12)
                        // A field that grows would otherwise start a new line on Return.
                        .onChange(of: question) { _, text in
                            if text.contains("\n") {
                                question = text.replacingOccurrences(of: "\n", with: " ")
                                ask()
                            }
                        }
                }
                let canSend = isListening || !trimmed.isEmpty
                Button {
                    if isListening { Task { await askSpoken() } } else if canSend { ask() } else { listen() }
                } label: {
                    Label(canSend ? "Ask" : "Ask with your voice", systemImage: canSend ? "arrow.up" : "mic")
                        .labelStyle(.iconOnly)
                        .fontWeight(.semibold)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        // The only sign that it hears you, besides the words.
                        .background { Circle().fill(.white.opacity(isListening ? 0.08 + 0.22 * model.question.level : 0)).padding(4) }
                        .contentShape(.rect)
                }
                .animation(.smooth(duration: 0.15), value: model.question.level)
                .disabled(current != nil || isLoading)
            }
        }
        // Any larger, and the field would cover the answers.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 4)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .sensoryFeedback(trigger: isListening) { _, now in now ? .start : .stop }
    }

    private var plus: some View {
        Button {
            isTyping = false
            show(photos: !showsPhotos)
        } label: {
            Label(showsPhotos ? "Hide photos" : "Add pictures", systemImage: "plus")
                .labelStyle(.iconOnly)
                .fontWeight(.semibold)
                .rotationEffect(.degrees(showsPhotos ? 45 : 0))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .disabled(current != nil)
    }

    /// The camera, and recent pictures, where one tap attaches or removes one. iOS draws the pictures itself,
    /// so the app only ever gets the ones that are tapped, and doesn't need to ask for access.
    private var photos: some View {
        VStack(spacing: 0) {
            Button { showsCamera = true } label: {
                Label("Take photos", systemImage: "camera")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(.rect)
            }
            .disabled(picked.count >= mostPicked)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            Color.clear
                .frame(height: 260)
                .overlay {
                    PhotosPicker(selection: $picked, maxSelectionCount: max(1, mostPicked), selectionBehavior: .continuousAndOrdered,
                                 matching: .images, photoLibrary: .shared()) { EmptyView() }
                        .photosPickerStyle(.inline)
                        .photosPickerDisabledCapabilities([.search, .collectionNavigation, .stagingArea, .selectionActions])
                        .photosPickerAccessoryVisibility(.hidden, edges: .all)
                        .ignoresSafeArea(edges: .bottom)
                        .disabled(mostPicked == 0)
                        .opacity(mostPicked == 0 ? 0.3 : 1)
                }
        }
        .background { Color(.secondarySystemBackground).ignoresSafeArea(edges: .bottom) }
        .clipShape(PanelShape())
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func show(photos: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { showsPhotos = photos }
    }

    private var attached: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(picked.enumerated()), id: \.element) { index, item in
                    if let picture = ready[item] {
                        attachment(picture, number: index + 1) { picked.removeAll { $0 == item } }
                    } else {
                        ProgressView().frame(width: 54, height: 72)
                    }
                }
                ForEach(Array(taken.enumerated()), id: \.element) { index, picture in
                    attachment(picture, number: picked.count + index + 1) { taken.remove(at: index) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .clipShape(.rect(cornerRadius: 12))
        .padding(.horizontal, 8)
        .padding(.top, 12)
    }

    private func attachment(_ picture: Data, number: Int, remove: @escaping () -> Void) -> some View {
        Thumbnail(picture: picture, height: 72)
            .equatable()
            .overlay(alignment: .topTrailing) {
                RemoveButton(name: "Remove picture \(number)") { withAnimation(fade, remove) }
            }
            .transition(.opacity)
    }

    private func load(_ items: [PhotosPickerItem]) async {
        for item in items where ready[item] == nil {
            // Shrinking doesn't happen where the screen is drawn.
            let data = try? await item.loadTransferable(type: Data.self)
            let picture = await Task.detached { data.flatMap(Screenshot.prepared) }.value
            withAnimation(fade) {
                if let picture {
                    (ready[item], problem) = (picture, nil)
                } else if picked.contains(item) {
                    picked.removeAll { $0 == item }
                    problem = "That picture couldn't be read."
                }
            }
        }
    }

    private var trimmed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var fade: Animation? { reduceMotion ? nil : .smooth(duration: 0.5) }

    private func listen() {
        isTyping = false
        show(photos: false)
        problem = nil
        Task { if let trouble = await model.startQuestion() { problem = trouble } }
    }

    private func askSpoken() async {
        guard let spoken = await model.question.stop() else { return }
        guard !spoken.words.isEmpty else {
            withAnimation(fade) { problem = "Nothing heard. Tap the microphone and ask again." }
            return
        }
        await answer(spoken.words) { await model.betterWords(for: spoken) }
    }

    /// Puts what was said into the field, for changing a word by hand.
    private func editSpoken() async {
        guard let spoken = await model.question.stop() else { return }
        question = spoken.words
        isTyping = true
    }

    private func ask() {
        // Return also comes while an answer is being written, and then the question just stays.
        guard current == nil, !isLoading else { return }
        let asked = trimmed
        question = ""
        isTyping = false
        Task { await answer(asked) { asked } }
    }

    /// `heard` is on screen at once, and `better` may take a moment.
    private func answer(_ heard: String, better: () async -> String) async {
        guard let mac, current == nil, !heard.isEmpty else { return }
        let shown = pictures, items = picked, photos = taken
        show(photos: false)
        withAnimation(fade) { (current, problem, picked, taken) = (IdeaChat.Turn(question: heard, answer: "", notes: [], pictures: shown), nil, [], []) }
        var asked = heard
        do {
            let notes = try await model.vault.ideaNotes()
            asked = await better()
            let question = asked
            current = IdeaChat.Turn(question: question, answer: "", notes: [], pictures: shown)
            let turn = try await IdeaChat(server: mac).ask(question, pictures: shown, after: turns, in: notes) { @MainActor answer in
                guard answer != current?.answer else { return }
                withAnimation(current?.answer == "" ? fade : nil) { current = IdeaChat.Turn(question: question, answer: answer, notes: [], pictures: shown) }
            }
            withAnimation(fade) {
                turns.append(turn)
                current = nil
                ready = ready.filter { picked.contains($0.key) }
            }
        } catch {
            withAnimation(fade) {
                current = nil
                problem = (error as? CleanupFailure) == .macUnreachable
                    ? "Your Mac can't be reached. Check that it's on, then ask again." : error.localizedDescription
            }
            // So it doesn't have to be asked again.
            failures += 1
            if question.isEmpty { question = asked }
            if picked.isEmpty, taken.isEmpty { (picked, taken) = (items, photos) }
        }
    }

    private static var sample: [IdeaChat.Turn] {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "sample") == "chat" {
            let garden = IdeaNote(name: "2026-12-11 Balcony tomatoes", topic: "Garden", path: "", text: "")
            return [
                IdeaChat.Turn(question: "Where should the tomatoes go?", answer: "On the left side of the balcony, because it gets sun until two.", notes: [garden]),
                IdeaChat.Turn(question: "Anything to do first?", answer: "Yes, two things:\n- Ask the landlord about weight limits\n- Look for used pots", notes: [garden, IdeaNote(name: "2026-12-14 Pots for the balcony", topic: "Garden", path: "b", text: "")]),
            ]
        }
        #endif
        return []
    }
}

/// A picture is only unpacked again when it is another one, not with every new word of an answer.
struct Thumbnail: View, @MainActor Equatable {
    let picture: Data
    let height: CGFloat

    var body: some View {
        if let image = UIImage(data: picture) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: height * 0.75, height: height, alignment: .top)
                .clipShape(.rect(cornerRadius: 12))
                // The cut-off sides of a wide picture would cover the next one's button.
                .allowsHitTesting(false)
                .accessibilityLabel("Picture")
        }
    }
}

struct RemoveButton: View {
    let name: String
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            Label(name, systemImage: "xmark")
                .labelStyle(.iconOnly)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(.black.opacity(0.7), in: .circle)
                .frame(width: 40, height: 40, alignment: .topTrailing)
                .padding(4)
                .contentShape(.rect)
        }
    }
}

/// Round at the top, and open at the bottom, so the pictures reach the edge of the screen.
private struct PanelShape: Shape {
    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 200))
    }
}

#Preview {
    NavigationStack { ChatView(openNote: { _ in }) }.environment(CaptureModel.shared)
}
