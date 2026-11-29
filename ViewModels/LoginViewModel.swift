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
    /// Cálculo del verificador de la migración, en segundo plano. Gancho para tests.
    private(set) var pendingMigration: Task<Void, Never>?

    static let wrongPasswordMessage = "Contraseña incorrecta"
    static let logoutFailedMessage = "No se pudo cerrar sesión."
    static let wrongCurrentPasswordMessage = "La contraseña actual no es correcta"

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
    /// En `init` solo se leen y borran las claves antiguas; el PBKDF2 (lento) se calcula después,
    /// fuera del hilo principal, para no retrasar el primer fotograma. En watchOS (sin puerta de
    /// perfil) solo se borran las claves.
    private func migrateLegacyPassword() {
        #if !os(watchOS)
        if let legacy = defaults.string(forKey: DefaultsKey.legacyPassword) {
            let epoch = credentialEpoch
            // Si el Keychain falla, la contraseña se descarta igualmente: `profileLogin`
            // recurrirá a la reautenticación con Firebase.
            pendingMigration = Task { await storeVerifier(for: legacy, epoch: epoch, onlyIfMissing: true) }
        }
        #endif
        defaults.removeObject(forKey: DefaultsKey.legacyPassword)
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

    /// Firebase exige un inicio de sesión reciente para cambiar la contraseña (y la puerta del
    /// perfil no lo renueva), así que primero se reautentica con la contraseña actual.
    @discardableResult
    func changePassword(currentPassword: String, newPassword: String) async -> Bool {
        let epoch = credentialEpoch
        do {
            try await auth.reauthenticate(password: currentPassword)
        } catch {
            self.error = LoginError(message: Self.isConnectivityError(error)
                                    ? error.localizedDescription
                                    : Self.wrongCurrentPasswordMessage)
            return false
        }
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

    /// Con verificador guardado compara en local. Si no coincide (la contraseña pudo cambiarse
    /// en otro dispositivo o con el correo de restablecimiento) o no hay verificador (el Keychain
    /// falló o la sesión es anterior a la migración), decide Firebase: se reautentica y, si
    /// acierta, se guarda el verificador de la contraseña escrita.
    func profileLogin() async {
        let typed = password
        let epoch = credentialEpoch
        if let verifier = credentials.loadVerifier(), await Self.verify(typed, with: verifier) {
            unlockProfile()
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
    /// Con `onlyIfMissing` (migración) no sustituye un verificador guardado entretanto.
    /// En watchOS no se hace nada: el reloj no tiene puerta de perfil.
    private func storeVerifier(for password: String, epoch: Int, onlyIfMissing: Bool = false) async {
        #if os(watchOS)
        return
        #else
        let verifier = await Task.detached(priority: .userInitiated) {
            PasswordVerifier.make(password: password)
        }.value
        guard epoch == credentialEpoch else { return }
        if onlyIfMissing && credentials.loadVerifier() != nil { return }
        do {
            try credentials.save(verifier)
        } catch {
            print("No se pudo guardar el verificador de contraseña: \(error)")
        }
        #endif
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
