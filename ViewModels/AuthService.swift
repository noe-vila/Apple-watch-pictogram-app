//
//  AuthService.swift
//  WatchTFM
//

import Foundation
import Firebase

protocol AuthServiceProtocol {
    var currentUser: User? { get }
    /// `uid` del usuario actual; permite comprobar la sesión sin construir un `FirebaseAuth.User` (mocks).
    var currentUserID: String? { get }
    func signIn(email: String, password: String, completion: @escaping (Error?) -> Void)
    func createUser(email: String, password: String, completion: @escaping (Error?) -> Void)
    func sendPasswordReset(email: String, completion: @escaping (Error?) -> Void)
    func signOut() throws
    func updatePassword(to newPassword: String, completion: @escaping (Error?) -> Void)
    /// Token de Firebase refrescado (`forcingRefresh: true`). Sin usuario lanza `AuthServiceError.notAuthenticated`.
    func idToken() async throws -> String
}

enum AuthServiceError: Error, Equatable {
    case notAuthenticated
}

final class FirebaseAuthService: AuthServiceProtocol {
    var currentUser: User? {
        return Auth.auth().currentUser
    }

    var currentUserID: String? {
        return Auth.auth().currentUser?.uid
    }

    func signIn(email: String, password: String, completion: @escaping (Error?) -> Void) {
        Auth.auth().signIn(withEmail: email, password: password) { _, error in
            completion(error)
        }
    }

    func createUser(email: String, password: String, completion: @escaping (Error?) -> Void) {
        Auth.auth().createUser(withEmail: email, password: password) { _, error in
            completion(error)
        }
    }

    func sendPasswordReset(email: String, completion: @escaping (Error?) -> Void) {
        Auth.auth().sendPasswordReset(withEmail: email) { error in
            completion(error)
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }

    /// Si no hay usuario autenticado no hace nada y nunca llama a `completion`.
    func updatePassword(to newPassword: String, completion: @escaping (Error?) -> Void) {
        guard let user = Auth.auth().currentUser else { return }
        user.updatePassword(to: newPassword) { error in
            completion(error)
        }
    }

    func idToken() async throws -> String {
        guard let user = Auth.auth().currentUser else { throw AuthServiceError.notAuthenticated }
        return try await withCheckedThrowingContinuation { continuation in
            user.getIDTokenForcingRefresh(true) { token, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    // Firebase no devuelve token nil sin error; por si acaso, cadena vacía (→ .missingToken).
                    continuation.resume(returning: token ?? "")
                }
            }
        }
    }
}
