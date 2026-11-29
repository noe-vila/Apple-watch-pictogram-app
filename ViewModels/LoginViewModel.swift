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
    /// Solo para la migración: versiones anteriores guardaban aquí la contraseña en claro.
    static let legacyPassword = "password"
    /// Solo para la migración: clave escrita y nunca leída por versiones anteriores.
    static let legacyHasPassword = "hasPassword"
}

struct LoginError: Identifiable {
    let id = UUID()
    let message: String
}

@MainActor
final class LoginViewModel: ObservableObject {
    @Published var isLoggedIn: Bool = false
    @Published var isProfileLoggedIn: Bool
    @Published var email: String = ""
    @Published var password: String = ""
    @Published var error: LoginError? = nil
    var user: User?
    private let auth: AuthServiceProtocol
    private let defaults: UserDefaults
    private let credentials: CredentialStoring
    /// Se incrementa al cerrar sesión: un verificador calculado para la sesión anterior no se guarda.
    private var credentialEpoch = 0

    static let wrongPasswordMessage = "Contraseña incorrecta"
    static let logoutFailedMessage = "No se pudo cerrar sesión."

    init(auth: AuthServiceProtocol = FirebaseAuthService(),
         defaults: UserDefaults = .standard,
         credentials: CredentialStoring = KeychainCredentialStore()) {
        self.auth = auth
        self.defaults = defaults
        self.credentials = credentials
        _isProfileLoggedIn = Published(initialValue: defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
        migrateLegacyPassword()
        if auth.currentUserID != nil {
            isLoggedIn = true
            isProfileLoggedIn = false
            user = auth.currentUser
        }
    }

    /// Sustituye la contraseña en claro de `UserDefaults` por su verificador en el Keychain.
    private func migrateLegacyPassword() {
        if let legacy = defaults.string(forKey: DefaultsKey.legacyPassword) {
            do {
                try credentials.save(PasswordVerifier.make(password: legacy))
            } catch {
                // Si el Keychain falla, la contraseña se descarta igualmente: `profileLogin`
                // recurrirá a la reautenticación con Firebase.
                print("No se pudo migrar la contraseña de perfil al Keychain: \(error)")
            }
            defaults.removeObject(forKey: DefaultsKey.legacyPassword)
        }
        defaults.removeObject(forKey: DefaultsKey.legacyHasPassword)
    }

    // MARK: - Firebase

    func firebaseLogin() async -> Bool {
        let typed = password
        let epoch = credentialEpoch
        do {
            try await auth.signIn(email: email, password: typed)
        } catch {
            self.error = LoginError(message: error.localizedDescription)
            return false
        }
        await handleSuccessfulLogin(password: typed, epoch: epoch)
        return true
    }

    func firebaseSignup() async -> Bool {
        let typed = password
        let epoch = credentialEpoch
        do {
            try await auth.createUser(email: email, password: typed)
        } catch {
            self.error = LoginError(message: error.localizedDescription)
            return false
        }
        await handleSuccessfulLogin(password: typed, epoch: epoch)
        return true
    }

    /// No toca `error`: la hoja de "restaurar contraseña" muestra su propia alerta.
    func firebaseResetPasswordEmail() async throws {
        try await auth.sendPasswordReset(email: email)
    }

    private func handleSuccessfulLogin(password typed: String, epoch: Int) async {
        await storeVerifier(for: typed, epoch: epoch)
        password = ""
        isLoggedIn = true
        isProfileLoggedIn = false
        user = auth.currentUser
    }

    func firebaseLogout() {
        do {
            try auth.signOut()
        } catch {
            print("Error signing out: \(error)")
            self.error = LoginError(message: Self.logoutFailedMessage)
            return
        }
        credentialEpoch += 1
        isLoggedIn = false
        isProfileLoggedIn = false
        defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
        defaults.set(false, forKey: DefaultsKey.isFaceIdEnabled)
        credentials.delete()
        user = nil
        password = ""
    }

    @discardableResult
    func changePassword(newPassword: String) async -> Bool {
        let epoch = credentialEpoch
        do {
            try await auth.updatePassword(to: newPassword)
        } catch {
            self.error = LoginError(message: error.localizedDescription)
            return false
        }
        await storeVerifier(for: newPassword, epoch: epoch)
        password = ""
        error = nil
        return true
    }

    // MARK: - Perfil (gate local)

    func faceIDProfileLogin() {
        isProfileLoggedIn = true
        defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
    }

    /// Con verificador guardado compara en local; sin él (p. ej. el Keychain falló o la
    /// sesión es anterior a la migración) reautentica con Firebase y guarda el verificador.
    func profileLogin() async {
        let typed = password
        let epoch = credentialEpoch
        if let verifier = credentials.loadVerifier() {
            if await Self.verify(typed, with: verifier) {
                unlockProfile()
            } else {
                error = LoginError(message: Self.wrongPasswordMessage)
            }
            return
        }

        do {
            try await auth.reauthenticate(password: typed)
        } catch {
            self.error = LoginError(message: Self.isConnectivityError(error)
                                    ? error.localizedDescription
                                    : Self.wrongPasswordMessage)
            return
        }
        await storeVerifier(for: typed, epoch: epoch)
        unlockProfile()
    }

    func profileLogout() {
        isProfileLoggedIn = false
        password = ""
        defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
    }

    private func unlockProfile() {
        isProfileLoggedIn = true
        defaults.set(isProfileLoggedIn, forKey: DefaultsKey.isProfileLoggedIn)
        password = ""
    }

    // MARK: - Verificador

    /// Los errores del Keychain no bloquean el login: sin verificador, `profileLogin` reautentica.
    /// `epoch` es el `credentialEpoch` del inicio de la operación: si entretanto se ha cerrado
    /// sesión (y borrado las credenciales), el verificador se descarta.
    private func storeVerifier(for password: String, epoch: Int) async {
        let verifier = await Task.detached(priority: .userInitiated) {
            PasswordVerifier.make(password: password)
        }.value
        guard epoch == credentialEpoch else { return }
        do {
            try credentials.save(verifier)
        } catch {
            print("No se pudo guardar el verificador de contraseña: \(error)")
        }
    }

    /// PBKDF2 es deliberadamente lento: se calcula fuera del hilo principal.
    private nonisolated static func verify(_ password: String, with verifier: PasswordVerifier) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            verifier.matches(password)
        }.value
    }

    /// Errores de Firebase Auth que no significan "contraseña incorrecta":
    /// sin red (17020) y demasiadas peticiones (17010).
    private nonisolated static func isConnectivityError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == AuthErrorDomain && [17020, 17010].contains(nsError.code)
    }
}
