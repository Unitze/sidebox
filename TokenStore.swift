import Foundation
import Security

enum TokenStore: String {
  case github, cider
  enum Failure: Error { case keychain }

  var query: [String: NSObject] {
    [
      kSecClass as String: kSecClassGenericPassword as NSString,
      kSecAttrService as String: "local.sidebox.mac.\(rawValue)" as NSString,
      kSecAttrAccount as String: (self == .github ? "personal-access-token" : "playback-token")
        as NSString,
    ]
  }
  func read() throws -> String {
    var match = query
    match[kSecReturnData as String] = NSNumber(value: true)
    var result: CFTypeRef?
    guard SecItemCopyMatching(match as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty
    else { throw Failure.keychain }
    return value
  }
  func store(_ token: String) throws {
    let values = [kSecValueData as String: Data(token.utf8) as NSData]
    var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      var attributes = query
      attributes[kSecValueData as String] = Data(token.utf8) as NSData
      attributes[kSecAttrAccessible as String] =
        kSecAttrAccessibleWhenUnlockedThisDeviceOnly as NSString
      status = SecItemAdd(attributes as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Failure.keychain }
  }
  func remove() throws {
    let result = SecItemDelete(query as CFDictionary)
    guard result == errSecSuccess || result == errSecItemNotFound else {
      throw Failure.keychain
    }
  }
}
