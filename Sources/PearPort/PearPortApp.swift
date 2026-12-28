import SwiftUI

@main
struct PearPortApp: App {
    init() {
        Log.write("App opened")
        PairingRecord.moveToKeychain()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
