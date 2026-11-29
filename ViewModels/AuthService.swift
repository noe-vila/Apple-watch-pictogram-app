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
    func signIn(email: String, password: String) async throws
    func createUser(email: String, password: String) async throws
    func sendPasswordReset(email: String) async throws
    func signOut() throws
    /// Sin usuario lanza `AuthServiceError.notAuthenticated`.
    func updatePassword(to newPassword: String) async throws
    /// Reautentica al usuario actual con su email y `password`. Sin usuario lanza `AuthServiceError.notAuthenticated`.
    func reauthenticate(password: String) async throws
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

    func signIn(email: String, password: String) async throws {
        _ = try await Auth.auth().signIn(withEmail: email, password: password)
    }

    func createUser(email: String, password: String) async throws {
        _ = try await Auth.auth().createUser(withEmail: email, password: password)
    }

    func sendPasswordReset(email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }

    func updatePassword(to newPassword: String) async throws {
        guard let user = Auth.auth().currentUser else { throw AuthServiceError.notAuthenticated }
        try await user.updatePassword(to: newPassword)
    }

    func reauthenticate(password: String) async throws {
        guard let user = Auth.auth().currentUser, let email = user.email else {
            throw AuthServiceError.notAuthenticated
        }
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        _ = try await user.reauthenticate(with: credential)
    }

    func idToken() async throws -> String {
        guard let user = Auth.auth().currentUser else { throw AuthServiceError.notAuthenticated }
        return try await user.idTokenForcingRefresh(true)
    }
}
