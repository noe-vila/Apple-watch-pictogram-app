//
//  LoginViewModel.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 25/5/23.
//

import Foundation
import SwiftUI
import Firebase

enum DefaultsKey {
    static let isProfileLoggedIn = "isProfileLoggedIn"
    static let isFaceIdEnabled = "isFaceIdEnabled"
    static let password = "password"
    static let hasPassword = "hasPassword"
}

struct LoginError: Identifiable {
    let id = UUID()
    let message: String
}

class LoginViewModel: ObservableObject {
    @Published var isLoggedIn: Bool = false
    @Published var isProfileLoggedIn: Bool
    @Published var email: String = ""
    @Published var password: String = ""
    @Published var error: LoginError? = nil
    var user: User?
    private let auth: AuthServiceProtocol
    private let defaults: UserDefaults


    init(auth: AuthServiceProtocol = FirebaseAuthService(), defaults: UserDefaults = .standard) {
        self.auth = auth
        self.defaults = defaults
        _isProfileLoggedIn = Published(initialValue: defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
        if auth.currentUserID != nil {
            isLoggedIn = true
            isProfileLoggedIn = false
            user = auth.currentUser
        }
    }

    func firebaseLogin(completion: @escaping (Bool) -> Void) {
        auth.signIn(email: email, password: password) { [weak self] error in
            guard let self = self else { return }

            if let error = error {
                self.error = LoginError(message: error.localizedDescription)
                completion(false) // Call completion with false to indicate failure
            } else {
                self.handleSuccessfulLogin()
                completion(true) // Call completion with true to indicate success
            }
        }
    }

    func firebaseSignup() {
        auth.createUser(email: email, password: password) { [weak self] error in
            guard let self = self else { return }

            if let error = error {
                self.error = LoginError(message: error.localizedDescription)
            } else {
                self.handleSuccessfulLogin()
            }
        }
    }

    func firebaseResetPasswordEmail(completion: @escaping (Error?) -> Void) {
        auth.sendPasswordReset(email: email) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.error = LoginError(message: error.localizedDescription)
            }
            completion(error)
        }
    }

    private func handleSuccessfulLogin() {
        isLoggedIn = true
        isProfileLoggedIn = false
        defaults.set(password, forKey: DefaultsKey.password)
        password = ""
        user = auth.currentUser
    }

    func firebaseLogout() {
        do {
            try auth.signOut()
            isLoggedIn = false
            isProfileLoggedIn = false
            defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
            defaults.set(false, forKey: DefaultsKey.isFaceIdEnabled)
        } catch let signOutError as NSError {
            print("Error signing out: %@", signOutError)
        }
    }

    func changePassword(newPassword: String) {
        auth.updatePassword(to: newPassword) { [weak self] error in
            guard let self = self else { return }

            if let error = error {
                self.error = LoginError(message: error.localizedDescription)
            } else {
                self.defaults.set(true, forKey: DefaultsKey.hasPassword)
                self.defaults.set(newPassword, forKey: DefaultsKey.password)
                self.password = ""
                self.error = nil
            }
        }
    }

    func faceIDProfileLogin() {
        isProfileLoggedIn = true
        defaults.set(isLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
    }

    func profileLogin() {
        if let savedPassword = defaults.string(forKey: DefaultsKey.password) {
            if password == savedPassword {
                isProfileLoggedIn = true
                password = ""
                defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
            } else {
                error = LoginError(message: "Contraseña incorrecta")
            }
        }
    }

    func profileLogout() {
        isProfileLoggedIn = false
        password = ""
        defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)

    }
}
