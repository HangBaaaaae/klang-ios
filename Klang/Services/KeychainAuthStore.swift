import CryptoKit
import Foundation
import Security
import WebKit

/// Stores Google / YouTube Music session cookies securely in iOS Keychain
/// and generates authenticated `SAPISIDHASH` headers for InnerTube requests.
@MainActor
final class KeychainAuthStore: ObservableObject {
    static let shared = KeychainAuthStore()

    @Published private(set) var isSignedIn: Bool = false
    @Published private(set) var accountHint: String = ""

    private let service = "dev.hangbaaaae.klang.ytm.auth"
    private let cookieAccount = "cookie_header"
    private let sapisidAccount = "sapisid"
    private let hintAccount = "account_hint"

    private var cachedCookie: String?
    private var cachedSapisid: String?

    private init() {
        loadFromKeychain()
    }

    func saveSession(cookieHeader: String, sapisid: String, hint: String = "YouTube Music 연동됨") {
        cachedCookie = cookieHeader
        cachedSapisid = sapisid
        writeKeychain(account: cookieAccount, value: cookieHeader)
        writeKeychain(account: sapisidAccount, value: sapisid)
        writeKeychain(account: hintAccount, value: hint)
        accountHint = hint
        isSignedIn = !cookieHeader.isEmpty && !sapisid.isEmpty
    }

    func signOut() {
        cachedCookie = nil
        cachedSapisid = nil
        deleteKeychain(account: cookieAccount)
        deleteKeychain(account: sapisidAccount)
        deleteKeychain(account: hintAccount)
        accountHint = ""
        isSignedIn = false

        // Clear WKWebView cookies so signing in again allows switching Google accounts cleanly
        let dataTypes: Set<String> = [WKWebsiteDataTypeCookies, WKWebsiteDataTypeSessionStorage, WKWebsiteDataTypeLocalStorage]
        WKWebsiteDataStore.default().removeData(ofTypes: dataTypes, modifiedSince: .distantPast) {}
    }

    nonisolated func authHeadersSnapshot() -> (cookie: String, authorization: String)? {
        guard let cookie = readKeychainRaw(account: cookieAccount),
              let sapisid = readKeychainRaw(account: sapisidAccount),
              !cookie.isEmpty, !sapisid.isEmpty else {
            return nil
        }
        let ts = Int(Date().timeIntervalSince1970)
        let origin = "https://music.youtube.com"
        let raw = "\(ts) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(raw.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (cookie: cookie, authorization: "SAPISIDHASH \(ts)_\(hex)")
    }

    private func loadFromKeychain() {
        let cookie = readKeychainRaw(account: cookieAccount) ?? ""
        let sapisid = readKeychainRaw(account: sapisidAccount) ?? ""
        let hint = readKeychainRaw(account: hintAccount) ?? ""
        cachedCookie = cookie.isEmpty ? nil : cookie
        cachedSapisid = sapisid.isEmpty ? nil : sapisid
        accountHint = hint.isEmpty ? "YouTube Music 연동됨" : hint
        isSignedIn = !cookie.isEmpty && !sapisid.isEmpty
    }

    private func writeKeychain(account: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private nonisolated func readKeychainRaw(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
