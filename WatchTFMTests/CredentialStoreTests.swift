import XCTest
@testable import WatchTFM

/// `PasswordVerifier` (PBKDF2) y `KeychainCredentialStore`. Los verificadores usan
/// `iterations: 1_000` por velocidad salvo el test del valor por defecto.
final class CredentialStoreTests: XCTestCase {

    // MARK: - PasswordVerifier

    func testVerifierMatchesSamePassword() {
        let verifier = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        XCTAssertTrue(verifier.matches("secreto"))
    }

    func testVerifierRejectsDifferentPassword() {
        let verifier = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        XCTAssertFalse(verifier.matches("Secreto"))
        XCTAssertFalse(verifier.matches("secreto "))
        XCTAssertFalse(verifier.matches(""))
    }

    func testRandomSaltsDiffer() {
        let a = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        let b = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        XCTAssertNotEqual(a.salt, b.salt)
        XCTAssertNotEqual(a.hash, b.hash)
        XCTAssertTrue(a.matches("secreto"))
        XCTAssertTrue(b.matches("secreto"))
    }

    func testVerifierShape() {
        let verifier = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        XCTAssertEqual(verifier.salt.count, 16)
        XCTAssertEqual(verifier.hash.count, 32)
        XCTAssertEqual(verifier.iterations, 1_000)
        XCTAssertNotEqual(verifier.hash, Data("secreto".utf8))
    }

    func testDefaultIterations() {
        XCTAssertEqual(PasswordVerifier.make(password: "secreto").iterations, 100_000)
    }

    func testEmptyAndUnicodePasswords() {
        let empty = PasswordVerifier.make(password: "", iterations: 1_000)
        XCTAssertTrue(empty.matches(""))
        XCTAssertFalse(empty.matches("a"))

        let unicode = PasswordVerifier.make(password: "contraseña🔑", iterations: 1_000)
        XCTAssertTrue(unicode.matches("contraseña🔑"))
        XCTAssertFalse(unicode.matches("contrasena🔑"))
    }

    func testIterationsAreBoundToHash() {
        let verifier = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        let tampered = PasswordVerifier(salt: verifier.salt, hash: verifier.hash, iterations: 1_001)
        XCTAssertFalse(tampered.matches("secreto"))
    }

    func testCodableRoundTrip() throws {
        let verifier = PasswordVerifier.make(password: "secreto", iterations: 1_000)
        let decoded = try JSONDecoder().decode(PasswordVerifier.self, from: JSONEncoder().encode(verifier))
        XCTAssertEqual(decoded, verifier)
        XCTAssertTrue(decoded.matches("secreto"))
    }

    // MARK: - KeychainCredentialStore

    func testKeychainRoundTrip() throws {
        // Cuenta propia para no tocar el verificador real de la app.
        let store = KeychainCredentialStore(account: "test-\(UUID().uuidString)")
        defer { store.delete() }
        XCTAssertNil(store.loadVerifier())

        let first = PasswordVerifier.make(password: "uno", iterations: 1_000)
        do {
            try store.save(first)
        } catch CredentialStoreError.keychain(let status) where status == errSecMissingEntitlement {
            throw XCTSkip("Keychain no disponible en este entorno (errSecMissingEntitlement)")
        }
        XCTAssertEqual(store.loadVerifier(), first)

        let second = PasswordVerifier.make(password: "dos", iterations: 1_000)
        try store.save(second)
        XCTAssertEqual(store.loadVerifier(), second, "save sustituye al anterior")

        store.delete()
        XCTAssertNil(store.loadVerifier())
    }
}
