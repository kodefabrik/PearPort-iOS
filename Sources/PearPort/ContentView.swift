import SwiftUI

/// A plain screen for testing the connection. The map replaces it later.
struct ContentView: View {
    @State private var test = ConnectionTest()

    var body: some View {
        NavigationStack {
            List {
                Section("Without network") {
                    LabeledContent("Reported", value: reported)
                    Button("Set to Eiffel Tower") {
                        Task { await test.setLocationWithoutNetwork() }
                    }
                    Button("Check") { Task { await test.checkWithoutNetwork() } }
                    Button("Clear") { Task { await test.clearLocationWithoutNetwork() } }
                }
                Section("Over Wi-Fi") {
                    Button("Connect") { Task { await test.connect() } }
                    Button("Install Developer Image") { Task { await test.installImage() } }
                        .disabled(!test.isConnected)
                    Button("Disconnect", role: .destructive) { Task { await test.disconnect() } }
                        .disabled(!test.isConnected)
                    Button("Set to Eiffel Tower") { Task { await test.setLocation() } }
                        .disabled(!test.isConnected)
                    Button("Clear") { Task { await test.clearLocation() } }
                        .disabled(!test.isConnected)
                }
                Section("Log") {
                    ForEach(test.log.indices.reversed(), id: \.self) { index in
                        Text(test.log[index])
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
            .disabled(test.isBusy)
            .navigationTitle("PearPort")
            .toolbar {
                if test.isBusy { ProgressView() }
                Menu("More", systemImage: "ellipsis") {
                    Button("Copy Log", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = test.log.joined(separator: "\n")
                    }
                    Button("Clear Log", systemImage: "trash", role: .destructive) { test.clearLog() }
                }
            }
        }
    }

    private var reported: String {
        guard let coordinate = test.reported?.coordinate else { return "Unknown" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(4))
        return "\(coordinate.latitude.formatted(format)), \(coordinate.longitude.formatted(format))"
    }
}
