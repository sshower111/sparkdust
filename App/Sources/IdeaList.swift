import IdeaCore
import SwiftUI

/// All ideas, gathered by topic. Tapping a topic pulls its dust together and folds its ideas away.
struct IdeaList: View {
    let ideas: [Idea]
    let needsVault: Bool
    let chooseVault: () -> Void
    let open: (Idea) -> Void
    let remove: (Idea) -> Void
    let ask: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var folded: Set<IdeaTopic.ID> = []
    @State private var typed = ""
    @State private var index = IdeaSearch.Index([])
    @State private var isSearching = false
    @FocusState private var isTyping: Bool

    var body: some View {
        // Once for the whole list, not for every row.
        let found = IdeaSearch.canSearch(typed) ? IdeaSearch(typed, in: index) : nil
        // Above the list and not an inset of it, which would leave the list off its start when the search closes.
        ScrollViewReader { list in
            VStack(spacing: 0) {
                if isSearching { searchField }
                List {
                    // One line for the whole list, instead of the same warning on every idea.
                    if needsVault, !ideas.isEmpty {
                        Button("Choose your Obsidian vault to save these", action: chooseVault)
                            .listRowSeparator(.hidden)
                    }
                    if let found {
                        rows(found.about, areFound: true)
                        if !found.mentions.isEmpty {
                            Text(found.about.isEmpty ? "Only mentioned" : "Also mentioned")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.top, found.about.isEmpty ? 0 : 20)
                                .listRowSeparator(.hidden)
                                .accessibilityAddTraits(.isHeader)
                            rows(found.mentions, areFound: true)
                        }
                    }
                    ForEach(found == nil ? IdeaTopic.group(ideas) : []) { topic in
                        let isOpen = !folded.contains(topic.id)
                        Button { fold(topic) } label: { TopicRow(topic: topic, isOpen: isOpen) }
                            .buttonStyle(.plain)
                            .listRowSeparator(.hidden)
                            .listRowInsets(.vertical, 0)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityValue(isOpen ? "Open" : "Closed")
                            // With VoiceOver, there is no pulling.
                            .accessibilityAction(named: "Search your ideas") { search() }
                        if isOpen { rows(topic.ideas) }
                    }
                }
                .listStyle(.plain)
                // The last idea can be scrolled clear of the floating button.
                .contentMargins(.bottom, ideas.isEmpty ? 0 : 88, for: .scrollContent)
                .opacity(isSearching && found == nil ? 0.25 : 1)
                .overlay {
                    // Like in Spotlight, touching anything else closes the search while nothing is typed.
                    if isSearching, found == nil {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture(perform: endSearch)
                            .gesture(DragGesture(minimumDistance: 24).onEnded { if $0.translation.height < 0 { endSearch() } })
                            .accessibilityHidden(true)
                    }
                }
                .modifier(PullToSearch(isOn: !isSearching && !ideas.isEmpty, search: search))
                // An idea may be removed, or finish being tidied, in the middle of a search.
                .onChange(of: ideas) { _, ideas in if isSearching { index = IdeaSearch.Index(ideas) } }
                // The finger that pulled the search open often keeps moving, which must not close it again.
                .scrollDismissesKeyboard(.never)
                .onScrollPhaseChange { _, phase in if phase == .interacting, IdeaSearch.canSearch(typed) { isTyping = false } }
                .onChange(of: isTyping) { _, isTyping in if !isTyping, !IdeaSearch.canSearch(typed) { endSearch() } }
                .sensoryFeedback(.impact(weight: .light), trigger: isSearching) { _, now in now }
                .sensoryFeedback(.selection, trigger: folded)
                .overlay {
                    if ideas.isEmpty {
                        ContentUnavailableView {
                            Text("No ideas yet")
                        } description: {
                            Text("Swipe back, tap the brain and say what's on your mind.")
                        } actions: {
                            if needsVault { Button("Choose Obsidian Vault", action: chooseVault) }
                        }
                    } else if let found, found.isEmpty {
                        ContentUnavailableView.search(text: typed)
                    }
                }
            }
            // From the middle of the results back to the start of all ideas.
            .onChange(of: isSearching) { _, isSearching in
                if !isSearching, let first = IdeaTopic.group(ideas).first { list.scrollTo(first.id, anchor: .top) }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !ideas.isEmpty, !isSearching { askButton.transition(.opacity) }
        }
    }

    /// Floats at the bottom, where the thumb is.
    private var askButton: some View {
        Button(action: ask) {
            Label("Ask", systemImage: "text.bubble")
                .labelStyle(.iconOnly)
                .font(.system(size: 22))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .padding(.trailing, 20)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        SearchBar {
            TextField("Search your ideas", text: $typed)
                .focused($isTyping)
                .submitLabel(.search)
                .autocorrectionDisabled()
        } trailing: {
            Button(action: endSearch) {
                Label("Close search", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
        }
        .transition(.opacity)
        .onAppear { isTyping = true }
    }

    private func search() {
        index = IdeaSearch.Index(ideas)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { isSearching = true }
    }

    private func endSearch() {
        isTyping = false
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { (isSearching, typed) = (false, "") }
    }

    private func rows(_ ideas: [Idea], areFound: Bool = false) -> some View {
        ForEach(Array(ideas.enumerated()), id: \.element.id) { place, idea in
            Button {
                // Otherwise the keyboard covers the results again on the way back.
                isTyping = false
                open(idea)
            } label: {
                IdeaRow(idea: idea, showsProblem: !needsVault, age: Dust.age(place, of: ideas.count), isFirst: areFound && place == 0, isLast: place == ideas.count - 1)
            }
            .listRowSeparator(.hidden)
            .listRowInsets(.vertical, 0)
            .swipeActions {
                Button("Remove", systemImage: "trash", role: .destructive) { remove(idea) }
                    // Otherwise it takes on the app's tint, and its white trash can disappears.
                    .tint(.red)
            }
        }
    }

    private func fold(_ topic: IdeaTopic) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.55)) {
            if folded.remove(topic.id) == nil { folded.insert(topic.id) }
        }
    }
}

private struct SearchBar<Field: View, Trailing: View>: View {
    @ViewBuilder let field: Field
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            field
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            trailing
        }
        .frame(minHeight: 44)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.leading, 16)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// A light pull is enough, as for Spotlight on the Home Screen. The bar follows the finger, so it's clear what is coming.
/// The pull is kept in here, so the list isn't built again with every step of it.
private struct PullToSearch: ViewModifier {
    let isOn: Bool
    let search: () -> Void

    /// How far the list has to give way. The finger moves about 45 points for it.
    private static let enough = 14.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pull = 0.0
    /// Scrolling up through the list and past its start isn't meant as a search, and neither is a bounce.
    @State private var startedAtTop = false

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { old, phase, context in
                let distance = Self.distance(context.geometry)
                if phase == .interacting { startedAtTop = distance > -8 }
                // A quick pull can be past the limit, or over, before anything else is reported.
                if phase == .interacting || old == .interacting { check(distance) }
                if phase != .interacting { startedAtTop = false }
            }
            .onScrollGeometryChange(for: Double.self) { min(max(Self.distance($0), 0), Self.enough) } action: { _, distance in
                pull = distance
                check(distance)
            }
            .overlay(alignment: .top) {
                if isOn, startedAtTop, pull > 0 {
                    let progress = pull / Self.enough
                    SearchBar { Text("Search your ideas").foregroundStyle(.secondary) } trailing: { EmptyView() }
                        .opacity(progress)
                        .scaleEffect(reduceMotion ? 1 : 0.92 + 0.08 * progress)
                        .offset(y: reduceMotion ? 0 : -20 * (1 - progress))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private func check(_ distance: Double) {
        guard isOn, startedAtTop, distance >= Self.enough else { return }
        startedAtTop = false
        search()
    }

    /// How far the list is pulled past its start. Negative when it is scrolled down.
    private static func distance(_ geometry: ScrollGeometry) -> Double { -(geometry.contentOffset.y + geometry.contentInsets.top) }
}

private struct TopicRow: View {
    let topic: IdeaTopic
    let isOpen: Bool

    var body: some View {
        HStack(spacing: Dust.gap) {
            DustCluster(sparks: topic.ideas.map(\.id), spread: isOpen ? 1 : 0)
                .frame(width: Dust.width, height: Dust.width)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(topic.name ?? "Everything else")
                    .font(.title2.weight(.semibold))
                Text("\(topic.ideas.count) \(topic.ideas.count == 1 ? "idea" : "ideas")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 20)
        .padding(.bottom, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// How the sparks look, in a topic and next to its ideas.
private enum Dust {
    static let width = 60.0
    static let gap = 14.0
    static let blue = Color(red: 0.16, green: 0.36, blue: 0.95)

    /// From 0 for the newest idea of a topic to 1 for the oldest.
    static func age(_ place: Int, of count: Int) -> Double { count < 2 ? 0 : Double(place) / Double(count - 1) }
    static func radius(_ age: Double) -> Double { 4.2 - 1.9 * age }
    static func color(_ age: Double) -> Color { .white.mix(with: blue, by: age * 0.85) }
}

/// One spark for each idea of a topic, the newest the brightest. Open, they drift apart and hold on to each other.
/// Closed, they are a small ball of dust.
private struct DustCluster: View, @MainActor Animatable {
    let sparks: [UUID]
    var spread: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: Double {
        get { spread }
        set { spread = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { moment in
            Canvas { context, size in
                draw(in: context, size: size, time: reduceMotion ? 0 : moment.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func draw(in context: GraphicsContext, size: CGSize, time: Double) {
        // More than this would only be a blot.
        let shown = Array(sparks.prefix(30))
        let places = shown.indices.map { place(of: $0, among: shown, in: size, time: time) }
        for index in places.indices.dropFirst() {
            let nearest = places[..<index].min { distance($0, places[index]) < distance($1, places[index]) }!
            var line = Path()
            line.move(to: places[index])
            line.addLine(to: nearest)
            context.stroke(line, with: .color(Dust.blue.opacity(0.75 * spread)), lineWidth: 1)
        }
        for index in places.indices.reversed() {
            let age = Dust.age(index, of: shown.count)
            let radius = Dust.radius(age)
            let dot = CGRect(x: places[index].x - radius, y: places[index].y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: dot), with: .color(Dust.color(age)))
        }
    }

    private func place(of index: Int, among shown: [UUID], in size: CGSize, time: Double) -> CGPoint {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        guard shown.count > 1 else { return center }
        // The same idea always sits in the same spot, slightly out of line so it doesn't look like a pattern.
        let own = Double(shown[index].uuid.0) / 255, other = Double(shown[index].uuid.1) / 255
        let angle = Double(index) * 2.4 + own * 0.9 + time * 0.06
        let reach = (size.width / 2 - 6) * ((Double(index) + 0.5) / Double(shown.count)).squareRoot()
        let radius = reach * (0.3 + 0.7 * spread) * (0.86 + 0.14 * other)
        let drift = 1.6 * spread
        return CGPoint(
            x: center.x + cos(angle) * radius + sin(time * (0.5 + own * 0.4) + other * 6) * drift,
            y: center.y + sin(angle) * radius + cos(time * (0.4 + other * 0.4) + own * 6) * drift
        )
    }

    private func distance(_ first: CGPoint, _ second: CGPoint) -> Double { hypot(first.x - second.x, first.y - second.y) }
}

/// The title, what the idea is in a sentence, and the day. A status appears only when something is wrong.
private struct IdeaRow: View {
    let idea: Idea
    let showsProblem: Bool
    let age: Double
    /// Nothing above to be tied to.
    let isFirst: Bool
    let isLast: Bool

    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var titleMiddle = 21.0

    var body: some View {
        HStack(alignment: .top, spacing: Dust.gap) {
            // With very large text, the words need the room.
            if !textSize.isAccessibilitySize { thread.frame(width: Dust.width) }
            words
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    /// Ties the idea to its topic.
    private var thread: some View {
        Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: size.width / 2, y: isFirst ? titleMiddle : 0))
            line.addLine(to: CGPoint(x: size.width / 2, y: isLast ? titleMiddle : size.height))
            context.stroke(line, with: .color(Dust.blue.opacity(0.45)), lineWidth: 1)
            let radius = Dust.radius(age)
            context.fill(Path(ellipseIn: CGRect(x: size.width / 2 - radius, y: titleMiddle - radius, width: radius * 2, height: radius * 2)), with: .color(Dust.color(age)))
        }
        .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(idea.tidy?.title ?? (idea.hasWords ? idea.transcript : "Screenshot"))
                .font(.body.weight(.medium))
                .lineLimit(textSize.isAccessibilitySize ? 5 : 2)
            if let summary = idea.tidy?.summary, idea.tidy?.isTest != true {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(textSize.isAccessibilitySize ? 6 : 2)
            }
            Text(day)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if showsProblem, idea.status == .waiting, let problem = idea.problem {
                Text(problem)
                    .font(.footnote.weight(.semibold))
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var day: String {
        if Calendar.current.isDateInToday(idea.createdAt) { return idea.createdAt.formatted(.dateTime.hour().minute()) }
        if Calendar.current.isDateInYesterday(idea.createdAt) { return String(localized: "Yesterday") }
        return idea.createdAt.formatted(.dateTime.month().day())
    }
}

#Preview("Ideas") {
    NavigationStack {
        IdeaList(ideas: [
            Idea(transcript: "Gym app that times the rest between sets.", status: .saved, notePath: "Sparkdust/2026-12-28 Gym app.md"),
            Idea(createdAt: .now.addingTimeInterval(-86400), transcript: "Say why I took a screenshot, so I still know the next day.",
                 status: .waiting, problem: "The vault folder can't be opened. Choose it again in Settings."),
        ], needsVault: false, chooseVault: {}, open: { _ in }, remove: { _ in }, ask: {})
        .navigationTitle("Ideas")
    }
}

#Preview("Empty") {
    NavigationStack {
        IdeaList(ideas: [], needsVault: true, chooseVault: {}, open: { _ in }, remove: { _ in }, ask: {}).navigationTitle("Ideas")
    }
}
