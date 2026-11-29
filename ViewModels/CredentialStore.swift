//
//  CredentialStore.swift
//  WatchTFM
//
//  Verificador local de la contraseña de perfil (PBKDF2) guardado en el Keychain.
//  La contraseña en claro nunca se persiste.
//

import Foundation
import Security
import CommonCrypto

/// Sal + hash PBKDF2-HMAC-SHA256 de una contraseña.
struct PasswordVerifier: Codable, Equatable {
    let salt: Data
    let hash: Data
    let iterations: Int

    static let saltLength = 16
    static let hashLength = 32

    static func make(password: String, iterations: Int = 100_000) -> PasswordVerifier {
        let salt = randomBytes(count: saltLength)
        let hash = derive(password: password, salt: salt, iterations: iterations)
        return PasswordVerifier(salt: salt, hash: hash, iterations: iterations)
    }

    func matches(_ password: String) -> Bool {
        let candidate = PasswordVerifier.derive(password: password, salt: salt, iterations: iterations)
        guard candidate.count == hash.count, !hash.isEmpty else { return false }
        // Comparación en tiempo constante.
        var difference: UInt8 = 0
        for (a, b) in zip(candidate, hash) {
            difference |= a ^ b
        }
        return difference == 0
    }

    private static func derive(password: String, salt: Data, iterations: Int) -> Data {
        let passwordLength = password.utf8.count
        var derived = [UInt8](repeating: 0, count: hashLength)
        let status = salt.withUnsafeBytes { saltBuffer -> Int32 in
            // `withCString` da un puntero válido también para la cadena vacía.
            password.withCString { passwordPointer in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     passwordPointer, passwordLength,
                                     saltBuffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                     UInt32(max(iterations, 1)),
                                     &derived, hashLength)
            }
        }
        // Un fallo de derivación devuelve un hash vacío, que nunca coincide.
        return status == kCCSuccess ? Data(derived) : Data()
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes falló: \(status)")
        return Data(bytes)
    }
}

protocol CredentialStoring {
    func loadVerifier() -> PasswordVerifier?
    func save(_ verifier: PasswordVerifier) throws
    func delete()
}

enum CredentialStoreError: Error, Equatable {
    case keychain(OSStatus)
}

/// Guarda el `PasswordVerifier` (JSON) como `kSecClassGenericPassword` accesible solo
/// con el dispositivo desbloqueado y sin sincronizar ni migrar a otros dispositivos.
final class KeychainCredentialStore: CredentialStoring {
    private let service: String
    private let account: String

    init(service: String = "com.pictowatch.profile", account: String = "profilePasswordVerifier") {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func loadVerifier() -> PasswordVerifier? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(PasswordVerifier.self, from: data)
    }

    func save(_ verifier: PasswordVerifier) throws {
        let data = try JSONEncoder().encode(verifier)
        SecItemDelete(baseQuery as CFDictionary)
        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
