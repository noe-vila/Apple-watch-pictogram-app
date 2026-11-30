import Foundation
@testable import WatchTFM

/// `CredentialStoring` en memoria (sin Keychain). `saveError` hace fallar `save`.
final class InMemoryCredentialStore: CredentialStoring {
    var verifier: PasswordVerifier?
    var saveError: Error?

    private(set) var saveCallCount = 0
    private(set) var deleteCallCount = 0

    init(verifier: PasswordVerifier? = nil) {
        self.verifier = verifier
    }

    func loadVerifier() -> PasswordVerifier? {
        verifier
    }

    func save(_ verifier: PasswordVerifier) throws {
        saveCallCount += 1
        if let saveError = saveError { throw saveError }
        self.verifier = verifier
    }

    func delete() {
        deleteCallCount += 1
        verifier = nil
    }
}
