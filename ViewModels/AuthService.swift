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
    func getIDToken(completion: @escaping (_ uid: String?, _ idToken: String?, _ error: Error?) -> Void)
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

    /// Los llamadores comprueban `currentUserID != nil` antes; si no hay usuario no se llama a `completion`.
    func getIDToken(completion: @escaping (_ uid: String?, _ idToken: String?, _ error: Error?) -> Void) {
        guard let user = Auth.auth().currentUser else { return }
        user.getIDTokenForcingRefresh(true) { token, error in
            completion(user.uid, token, error)
        }
    }
}
