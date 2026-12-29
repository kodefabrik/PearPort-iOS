import MapKit
import PearPortKit
import SwiftUI
import UniformTypeIdentifiers

/// The sheet over the map: search, the place that is selected, or a route.
struct PlaceSheet: View {
    let map: MapController
    @Bindable var search: PlaceSearch
    let simulator: Simulator
    let planner: RoutePlanner
    let player: RoutePlayer
    let position: SheetPosition

    @State private var height = Self.small
    @State private var isChoosingFile = false
    @FocusState private var isTyping: Bool

    private static let small = PresentationDetent.height(80)
    private static let middle = PresentationDetent.fraction(SheetPosition.middle)

    var body: some View {
        VStack(spacing: 0) {
            if let place = map.selection, !search.isInFront {
                PlaceCard(
                    place: place, map: map, simulator: simulator, hasRoute: planner.isOpen,
                    teleport: { await teleport(to: place) }, startRoute: { await startRoute(to: place) },
                    addToRoute: { addToRoute(place) }
                )
                .transition(.blurReplace)
            } else if planner.isOpen, !search.isInFront {
                RouteCard(map: map, planner: planner, player: player, simulator: simulator)
                    .transition(.blurReplace)
            } else {
                HStack(spacing: 8) {
                    SearchField(text: $search.text, isTyping: $isTyping) { submit() }
                    if search.isInFront {
                        Button { search.isInFront = false } label: { RoundIcon("xmark") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close Search")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                suggestions
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.smooth(duration: 0.25), value: map.selection == nil)
        .animation(.smooth(duration: 0.25), value: planner.isOpen)
        .animation(.smooth(duration: 0.25), value: search.isInFront)
        .background {
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
                    position.top = $0
                }
        }
        .onChange(of: map.pinsDropped) {
            isTyping = false
            search.isInFront = false
            height = Self.middle
        }
        .onChange(of: search.isInFront) { _, isInFront in
            isTyping = false
            guard isInFront else { return height = Self.middle }
            height = .large
            Task {
                // The field has to be there before it can have the keyboard.
                try? await Task.sleep(for: .milliseconds(100))
                isTyping = search.isInFront
            }
        }
        .onChange(of: map.selection == nil) { _, isGone in
            if isGone, !planner.isOpen { height = Self.small }
        }
        .onChange(of: planner.isOpen) { _, isOpen in
            isTyping = false
            search.isInFront = false
            height = isOpen || map.selection != nil ? Self.middle : Self.small
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.geoJSON, .json], onCompletion: open)
        .onChange(of: isTyping) { _, isTyping in
            guard isTyping else { return }
            search.prefer(map.view.region)
            height = .large
        }
        .onChange(of: height) { _, height in
            if height != .large { isTyping = false }
        }
        .presentationDetents([Self.small, Self.middle, .large], selection: $height)
        .presentationBackgroundInteraction(.enabled)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled()
        .problemAlert(simulator)
    }

    @ViewBuilder private var suggestions: some View {
        if search.text.isEmpty, planner.isOpen {
            Hint("Search a place to add it to the route, or to teleport there.", systemImage: "magnifyingglass")
                .padding(20)
        } else if search.text.isEmpty {
            start
        } else {
            List {
                if let place = search.coordinates {
                    SuggestionRow(title: place.coordinateText, detail: "Coordinates") { open(place) }
                }
                ForEach(search.suggestions, id: \.self) { suggestion in
                    SuggestionRow(title: suggestion.title, detail: suggestion.subtitle) {
                        open(suggestion)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    /// What to do without a search. It scrolls, so that it makes room in the closed sheet.
    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 0) {
                    StartRow(
                        title: "Teleport", detail: "Drop a pin and jump there", systemImage: "location.fill"
                    ) { map.dropPin() }
                    Divider().padding(.leading, 56)
                    StartRow(
                        title: "Draw a Route", detail: "Walk, ride or drive along streets",
                        systemImage: "arrow.triangle.turn.up.right.diamond.fill"
                    ) {
                        map.deselect()
                        planner.open(from: simulator.knownLocation)
                    }
                    Divider().padding(.leading, 56)
                    StartRow(
                        title: "Open a Route File", detail: "GeoJSON, also from a computer",
                        systemImage: "folder.fill"
                    ) { isChoosingFile = true }
                }
                .background(.fill.quaternary, in: .rect(cornerRadius: 20))
                Hint("You can also tap a place, or touch and hold the map.", systemImage: "mappin")
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Jumps there. A route ends, but only once that worked.
    private func teleport(to place: Place) async {
        player.pause()
        guard await simulator.teleport(to: place), planner.isOpen else { return }
        player.reset()
        planner.close()
    }

    /// Goes on to this place after the last point, also on the way.
    private func addToRoute(_ place: Place) {
        planner.add(Coordinate(place.coordinate))
        map.deselect()
        map.fit(planner.stops)
    }

    /// Leads from where the iPhone is now to this place, or starts at it if it is there.
    private func startRoute(to place: Place) async {
        let here = await simulator.whereabouts()
        // Closed in the meantime.
        guard map.selection?.isSamePoint(as: place) == true else { return }
        planner.open()
        planner.add(Coordinate(place.coordinate))
        planner.setOrigin(here)
        if here == nil { simulator.problem = .unknownLocation }
        map.deselect()
        map.fit(planner.stops)
    }

    private func open(_ file: Result<URL, any Error>) {
        do {
            try planner.open(file.get())
            map.deselect()
            map.fit(planner.drawing.lines.flatMap(\.path))
        } catch {
            simulator.problem = .init(
                title: "Couldn't Open This File", message: error.localizedDescription)
        }
    }

    /// The search key opens the first suggestion.
    private func submit() {
        if let place = search.coordinates {
            open(place)
        } else if let first = search.suggestions.first {
            open(first)
        }
    }

    private func open(_ suggestion: MKLocalSearchCompletion) {
        Task {
            do {
                if let place = try await search.place(for: suggestion) { open(place) }
            } catch {
                simulator.problem = .init(
                    title: "Couldn't Open This Place", message: error.localizedDescription)
            }
        }
    }

    private func open(_ place: Place) {
        search.text = ""
        map.select(place)
        map.show(place.coordinate)
    }
}

private struct SearchField: View {
    @Binding var text: String
    let isTyping: FocusState<Bool>.Binding
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search or enter coordinates", text: $text)
                .focused(isTyping)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(submit)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(.fill.tertiary, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { isTyping.wrappedValue = true }
    }
}

private struct StartRow: View {
    let title: String
    let detail: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct SuggestionRow: View {
    let title: String
    let detail: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}

extension View {
    /// Shows what went wrong, with a way to repair it if there is one.
    fileprivate func problemAlert(_ simulator: Simulator) -> some View {
        let isPresented = Binding {
            simulator.problem != nil
        } set: { isPresented in
            if !isPresented { simulator.problem = nil }
        }
        return alert(
            simulator.problem?.title ?? "", isPresented: isPresented, presenting: simulator.problem
        ) { problem in
            if problem.canInstallImage {
                Button("Install") { Task { await simulator.installImage() } }
            }
            if problem.needsComputer {
                Button("Show Instructions") { UIApplication.shared.open(Simulator.Problem.instructions) }
            }
            if problem.canInstallImage || problem.needsComputer {
                Button("Cancel", role: .cancel) {}
            }
        } message: { problem in
            Text(problem.message)
        }
    }
}
