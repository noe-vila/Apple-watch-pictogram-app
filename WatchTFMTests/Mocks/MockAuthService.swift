import Foundation
import FirebaseAuth
@testable import WatchTFM

struct MockError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// `AuthServiceProtocol` falso. Las completions se llaman de forma síncrona en el hilo
/// del llamador con los resultados configurados; `idToken()` devuelve `tokenResult`. `currentUser` siempre es `nil`
/// (no se puede construir un `FirebaseAuth.User`); la sesión se simula con `currentUserID`.
final class MockAuthService: AuthServiceProtocol {
    var currentUserID: String?
    var currentUser: User? { nil }

    // Resultados configurables
    var signInError: Error?
    var createUserError: Error?
    var sendPasswordResetError: Error?
    var signOutError: Error?
    var updatePasswordError: Error?
    var tokenResult: Result<String, Error> = .success("token-abc")

    // Llamadas capturadas
    private(set) var signInCalls: [(email: String, password: String)] = []
    private(set) var createUserCalls: [(email: String, password: String)] = []
    private(set) var sendPasswordResetCalls: [String] = []
    private(set) var signOutCallCount = 0
    private(set) var updatePasswordCalls: [String] = []
    private(set) var idTokenCallCount = 0

    init(currentUserID: String? = nil) {
        self.currentUserID = currentUserID
    }

    func signIn(email: String, password: String, completion: @escaping (Error?) -> Void) {
        signInCalls.append((email, password))
        completion(signInError)
    }

    func createUser(email: String, password: String, completion: @escaping (Error?) -> Void) {
        createUserCalls.append((email, password))
        completion(createUserError)
    }

    func sendPasswordReset(email: String, completion: @escaping (Error?) -> Void) {
        sendPasswordResetCalls.append(email)
        completion(sendPasswordResetError)
    }

    func signOut() throws {
        signOutCallCount += 1
        if let signOutError = signOutError { throw signOutError }
    }

    /// Igual que `FirebaseAuthService`: sin usuario no hace nada y nunca llama a `completion`.
    func updatePassword(to newPassword: String, completion: @escaping (Error?) -> Void) {
        updatePasswordCalls.append(newPassword)
        guard currentUserID != nil else { return }
        completion(updatePasswordError)
    }

    /// Igual que `FirebaseAuthService`: sin usuario lanza `AuthServiceError.notAuthenticated`.
    func idToken() async throws -> String {
        idTokenCallCount += 1
        guard currentUserID != nil else { throw AuthServiceError.notAuthenticated }
        return try tokenResult.get()
    }
}
