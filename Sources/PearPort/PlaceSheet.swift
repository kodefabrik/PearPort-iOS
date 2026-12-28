import MapKit
import PearPortKit
import SwiftUI
import UniformTypeIdentifiers

/// The sheet over the map: search, the place that is selected, or a route.
struct PlaceSheet: View {
    let map: MapController
    let simulator: Simulator
    let planner: RoutePlanner
    let player: RoutePlayer
    let position: SheetPosition

    @State private var search = PlaceSearch()
    @State private var height = Self.small
    @State private var isChoosingFile = false
    @FocusState private var isTyping: Bool

    private static let small = PresentationDetent.height(80)
    private static let middle = PresentationDetent.fraction(SheetPosition.middle)

    var body: some View {
        VStack(spacing: 0) {
            if planner.isOpen {
                RouteCard(planner: planner, player: player, simulator: simulator)
                    .transition(.blurReplace)
            } else if let place = map.selection {
                PlaceCard(place: place, map: map, simulator: simulator) { startRoute(to: place) }
                    .transition(.blurReplace)
            } else {
                SearchField(text: $search.text, isTyping: $isTyping) { submit() }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                suggestions
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.smooth(duration: 0.25), value: map.selection == nil)
        .animation(.smooth(duration: 0.25), value: planner.isOpen)
        .background {
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
                    position.top = $0
                }
        }
        .onChange(of: map.pinsDropped) {
            isTyping = false
            height = Self.middle
        }
        .onChange(of: map.selection == nil) { _, isGone in
            if isGone, !planner.isOpen { height = Self.small }
        }
        .onChange(of: planner.isOpen) { _, isOpen in
            isTyping = false
            height = isOpen ? Self.middle : Self.small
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
        if search.text.isEmpty {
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

    /// What to do without a search.
    private var start: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                StartRow(title: "Draw a Route", systemImage: "arrow.triangle.turn.up.right.diamond.fill") {
                    planner.open()
                }
                Divider().padding(.leading, 56)
                StartRow(title: "Open a Route File", systemImage: "folder") { isChoosingFile = true }
            }
            .background(.fill.quaternary, in: .rect(cornerRadius: 20))
            Hint("To choose a place, tap it, or touch and hold the map.", systemImage: "mappin")
                .padding(.horizontal, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
    }

    /// Leads from where the iPhone is now to this place, or starts at it if it is there.
    private func startRoute(to place: Place) {
        let end = Coordinate(place.coordinate)
        let current = (simulator.place?.coordinate ?? map.reportedLocation?.coordinate).map { Coordinate($0) }
        let points = [current, end].compactMap(\.self)
        planner.open(with: points.first?.distance(to: end) ?? 0 > 20 ? points : [end])
        map.deselect()
        map.fit(points)
    }

    private func open(_ file: Result<URL, any Error>) {
        do {
            try planner.open(file.get())
            map.fit(planner.route?.points ?? [])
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
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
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
            if problem.needsImage {
                Button("Install") { Task { await simulator.installImage() } }
                Button("Cancel", role: .cancel) {}
            }
        } message: { problem in
            Text(problem.message)
        }
    }
}
