import Foundation
import Security

/// The record that lets PearPort install the developer image on this iPhone.
///
/// A computer makes it and puts it in the Documents folder. It gives far-reaching access
/// to the iPhone, so it moves to the Keychain, stays on this device and is never logged.
enum PairingRecord {
    private static let file = URL.documentsDirectory.appending(path: "PairingRecord.plist")
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "PairingRecord"]
    }

    /// Moves a new record to the Keychain. The file only goes once the copy is safe.
    static func moveToKeychain() {
        guard let record = try? Data(contentsOf: file) else { return }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = record
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess, load() == record else {
            Log.write("Pairing record: not moved to the Keychain (\(status))")
            return
        }
        try? FileManager.default.removeItem(at: file)
        Log.write("Pairing record: moved to the Keychain")
    }

    static func load() -> Data? {
        var item = query
        item[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
}
