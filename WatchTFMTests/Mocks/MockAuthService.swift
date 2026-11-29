import Foundation
import FirebaseAuth
@testable import WatchTFM

struct MockError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// `AuthServiceProtocol` falso. Las completions se llaman de forma síncrona en el hilo
/// del llamador con los resultados configurados. `currentUser` siempre es `nil`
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
    var tokenResult: (uid: String?, token: String?, error: Error?) = ("uid-123", "token-abc", nil)

    // Llamadas capturadas
    private(set) var signInCalls: [(email: String, password: String)] = []
    private(set) var createUserCalls: [(email: String, password: String)] = []
    private(set) var sendPasswordResetCalls: [String] = []
    private(set) var signOutCallCount = 0
    private(set) var updatePasswordCalls: [String] = []
    private(set) var getIDTokenCallCount = 0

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

    /// Igual que `FirebaseAuthService`: sin usuario no llama a `completion`.
    func getIDToken(completion: @escaping (_ uid: String?, _ idToken: String?, _ error: Error?) -> Void) {
        getIDTokenCallCount += 1
        guard currentUserID != nil else { return }
        completion(tokenResult.uid, tokenResult.token, tokenResult.error)
    }
}
