import Foundation
import FirebaseAuth
@testable import WatchTFM

struct MockError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// `AuthServiceProtocol` falso. Cada método registra la llamada y lanza el error configurado
/// (sin suspenderse de verdad). `currentUser` siempre es `nil` (no se puede construir un
/// `FirebaseAuth.User`); la sesión se simula con `currentUserID`.
final class MockAuthService: AuthServiceProtocol {
    var currentUserID: String?
    var currentUser: User? { nil }

    // Resultados configurables
    var signInError: Error?
    var createUserError: Error?
    var sendPasswordResetError: Error?
    var signOutError: Error?
    var updatePasswordError: Error?
    var reauthenticateError: Error?
    var tokenResult: Result<String, Error> = .success("token-abc")

    // Llamadas capturadas
    private(set) var signInCalls: [(email: String, password: String)] = []
    private(set) var createUserCalls: [(email: String, password: String)] = []
    private(set) var sendPasswordResetCalls: [String] = []
    private(set) var signOutCallCount = 0
    private(set) var updatePasswordCalls: [String] = []
    private(set) var reauthenticateCalls: [String] = []
    private(set) var idTokenCallCount = 0

    init(currentUserID: String? = nil) {
        self.currentUserID = currentUserID
    }

    func signIn(email: String, password: String) async throws {
        signInCalls.append((email, password))
        if let signInError = signInError { throw signInError }
    }

    func createUser(email: String, password: String) async throws {
        createUserCalls.append((email, password))
        if let createUserError = createUserError { throw createUserError }
    }

    func sendPasswordReset(email: String) async throws {
        sendPasswordResetCalls.append(email)
        if let sendPasswordResetError = sendPasswordResetError { throw sendPasswordResetError }
    }

    func signOut() throws {
        signOutCallCount += 1
        if let signOutError = signOutError { throw signOutError }
    }

    /// Igual que `FirebaseAuthService`: sin usuario lanza `AuthServiceError.notAuthenticated`.
    func updatePassword(to newPassword: String) async throws {
        updatePasswordCalls.append(newPassword)
        guard currentUserID != nil else { throw AuthServiceError.notAuthenticated }
        if let updatePasswordError = updatePasswordError { throw updatePasswordError }
    }

    /// Igual que `FirebaseAuthService`: sin usuario lanza `AuthServiceError.notAuthenticated`.
    func reauthenticate(password: String) async throws {
        reauthenticateCalls.append(password)
        guard currentUserID != nil else { throw AuthServiceError.notAuthenticated }
        if let reauthenticateError = reauthenticateError { throw reauthenticateError }
    }

    /// Igual que `FirebaseAuthService`: sin usuario lanza `AuthServiceError.notAuthenticated`.
    func idToken() async throws -> String {
        idTokenCallCount += 1
        guard currentUserID != nil else { throw AuthServiceError.notAuthenticated }
        return try tokenResult.get()
    }
}
