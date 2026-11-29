import XCTest
import FirebaseAuth
@testable import WatchTFM

/// `LoginViewModel` con `MockAuthService`, `InMemoryCredentialStore` y un `UserDefaults`
/// aislado (nunca `UserDefaults.standard`): Firebase, migración y verificador de perfil.
@MainActor
final class LoginViewModelAuthTests: XCTestCase {

    private var auth: MockAuthService!
    private var credentials: InMemoryCredentialStore!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        auth = MockAuthService()
        credentials = InMemoryCredentialStore()
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        credentials = nil
        auth = nil
        super.tearDown()
    }

    private func makeViewModel(email: String = "a@b.com", password: String = "secreto") -> LoginViewModel {
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        vm.email = email
        vm.password = password
        return vm
    }

    private func storeVerifier(_ password: String) {
        credentials.verifier = PasswordVerifier.make(password: password, iterations: 1_000)
    }

    // MARK: - init

    func testInitWithoutUser() {
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertTrue(vm.isProfileLoggedIn, "Lee el flag de perfil de los defaults inyectados")
        XCTAssertNil(vm.user)
    }

    func testInitWithUserLogsInAndResetsProfileFlag() {
        auth.currentUserID = "uid-123"
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.user, "El mock no puede construir un User")
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn), "init no escribe el flag en defaults")
    }

    // MARK: - Migración (bug 7)

    func testInitMigratesLegacyPlaintextPassword() async {
        defaults.set("secreto", forKey: DefaultsKey.legacyPassword)
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyPassword), "La contraseña en claro se elimina en init")
        XCTAssertEqual(credentials.saveCallCount, 0, "El PBKDF2 no se calcula en init (hilo principal)")
        await TestHelpers.waitUntil("verificador migrado") { self.credentials.saveCallCount == 1 }
        XCTAssertEqual(credentials.verifier?.matches("secreto"), true)
        XCTAssertEqual(credentials.verifier?.matches("otra"), false)
        withExtendedLifetime(vm) {}
    }

    func testMigrationDoesNotReplaceAVerifierStoredMeanwhile() async {
        defaults.set("antigua", forKey: DefaultsKey.legacyPassword)
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        // Antes de que termine la migración se guarda otro verificador (p. ej. un login).
        storeVerifier("nueva")
        await vm.pendingMigration?.value
        XCTAssertEqual(credentials.verifier?.matches("nueva"), true)
        XCTAssertEqual(credentials.saveCallCount, 0)
    }

    func testLogoutDuringMigrationDiscardsTheMigratedVerifier() async {
        auth.currentUserID = "uid-123"
        defaults.set("secreto", forKey: DefaultsKey.legacyPassword)
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        vm.firebaseLogout()
        await vm.pendingMigration?.value
        XCTAssertNil(credentials.verifier, "La época de credenciales cambió: no se guarda")
        XCTAssertEqual(credentials.saveCallCount, 0)
    }

    func testInitRemovesDeadHasPasswordKey() {
        defaults.set(true, forKey: DefaultsKey.legacyHasPassword)
        _ = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyHasPassword))
        XCTAssertEqual(credentials.saveCallCount, 0, "Sin contraseña antigua no hay nada que migrar")
        XCTAssertNil(LoginViewModel(auth: auth, defaults: defaults, credentials: credentials).pendingMigration)
    }

    func testInitWithoutLegacyPasswordKeepsExistingVerifier() {
        storeVerifier("1234")
        let stored = credentials.verifier
        _ = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        XCTAssertEqual(credentials.verifier, stored)
        XCTAssertEqual(credentials.saveCallCount, 0)
    }

    func testMigrationRemovesPlaintextEvenIfKeychainFails() async {
        credentials.saveError = MockError(message: "keychain")
        defaults.set("secreto", forKey: DefaultsKey.legacyPassword)
        let vm = LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
        await vm.pendingMigration?.value
        XCTAssertEqual(credentials.saveCallCount, 1)
        XCTAssertNil(credentials.verifier)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyPassword))
    }

    // MARK: - firebaseLogin

    func testFirebaseLoginSuccessStoresVerifierNotPlaintext() async {
        let vm = makeViewModel()
        let result = await vm.firebaseLogin()
        XCTAssertTrue(result)
        XCTAssertEqual(auth.signInCalls.map(\.email), ["a@b.com"])
        XCTAssertEqual(auth.signInCalls.map(\.password), ["secreto"])
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(credentials.verifier?.matches("secreto"), true)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyPassword), "Bug 7 corregido: nada en claro")
    }

    func testFirebaseLoginFailure() async {
        auth.signInError = MockError(message: "Credenciales inválidas")
        let vm = makeViewModel()
        let result = await vm.firebaseLogin()
        XCTAssertFalse(result)
        XCTAssertEqual(vm.error?.message, "Credenciales inválidas")
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertEqual(vm.password, "secreto", "No se borra en el fallo")
        XCTAssertNil(credentials.verifier)
    }

    func testFirebaseLoginSucceedsEvenIfKeychainFails() async {
        credentials.saveError = MockError(message: "keychain")
        let vm = makeViewModel()
        let result = await vm.firebaseLogin()
        XCTAssertTrue(result)
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.password, "")
    }

    // MARK: - firebaseSignup

    func testFirebaseSignupSuccess() async {
        let vm = makeViewModel()
        let result = await vm.firebaseSignup()
        XCTAssertTrue(result)
        XCTAssertEqual(auth.createUserCalls.map(\.email), ["a@b.com"])
        XCTAssertEqual(auth.createUserCalls.map(\.password), ["secreto"])
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(credentials.verifier?.matches("secreto"), true)
    }

    func testFirebaseSignupFailure() async {
        auth.createUserError = MockError(message: "Email en uso")
        let vm = makeViewModel()
        let result = await vm.firebaseSignup()
        XCTAssertFalse(result)
        XCTAssertEqual(vm.error?.message, "Email en uso")
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertNil(credentials.verifier)
    }

    // MARK: - firebaseResetPasswordEmail

    func testResetPasswordSuccess() async throws {
        let vm = makeViewModel()
        try await vm.firebaseResetPasswordEmail()
        XCTAssertEqual(auth.sendPasswordResetCalls, ["a@b.com"])
        XCTAssertNil(vm.error)
    }

    func testResetPasswordFailureThrowsWithoutTouchingError() async {
        // N5: la hoja de "restaurar contraseña" muestra su propia alerta.
        auth.sendPasswordResetError = MockError(message: "Usuario no encontrado")
        let vm = makeViewModel()
        do {
            try await vm.firebaseResetPasswordEmail()
            XCTFail("Debería lanzar")
        } catch {
            XCTAssertEqual(error as? MockError, MockError(message: "Usuario no encontrado"))
        }
        XCTAssertNil(vm.error)
    }

    // MARK: - firebaseLogout

    func testLogoutClearsFlagsCredentialAndTypedPassword() {
        // Bug 7 + N7: borra el verificador, el usuario y la contraseña escrita; conserva el email.
        auth.currentUserID = "uid-123"
        defaults.set(true, forKey: DefaultsKey.isFaceIdEnabled)
        storeVerifier("secreto")
        let vm = makeViewModel()
        vm.isProfileLoggedIn = true
        vm.firebaseLogout()
        XCTAssertEqual(auth.signOutCallCount, 1)
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, false)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isFaceIdEnabled) as? Bool, false)
        XCTAssertNil(credentials.verifier)
        XCTAssertEqual(credentials.deleteCallCount, 1)
        XCTAssertNil(vm.user)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(vm.email, "a@b.com", "El email se queda para facilitar el siguiente login")
        XCTAssertNil(vm.error)
    }

    func testLogoutWhenSignOutThrowsSetsErrorAndChangesNothing() {
        auth.currentUserID = "uid-123"
        auth.signOutError = MockError(message: "keychain")
        defaults.set(true, forKey: DefaultsKey.isFaceIdEnabled)
        storeVerifier("secreto")
        let vm = makeViewModel()
        vm.isProfileLoggedIn = true
        vm.firebaseLogout()
        XCTAssertEqual(auth.signOutCallCount, 1)
        XCTAssertEqual(vm.error?.message, "No se pudo cerrar sesión.")
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.isProfileLoggedIn))
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isFaceIdEnabled))
        XCTAssertNotNil(credentials.verifier)
        XCTAssertEqual(credentials.deleteCallCount, 0)
    }

    // MARK: - changePassword

    func testChangePasswordSuccessReplacesVerifier() async {
        auth.currentUserID = "uid-123"
        storeVerifier("antigua")
        let vm = makeViewModel(password: "escrita")
        vm.error = LoginError(message: "previo")
        let changed = await vm.changePassword(currentPassword: "antigua", newPassword: "nueva")
        XCTAssertTrue(changed)
        XCTAssertEqual(auth.reauthenticateCalls, ["antigua"], "Login reciente antes de cambiarla")
        XCTAssertEqual(auth.updatePasswordCalls, ["nueva"])
        XCTAssertEqual(credentials.verifier?.matches("nueva"), true)
        XCTAssertEqual(credentials.verifier?.matches("antigua"), false)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyHasPassword))
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyPassword))
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.error)
    }

    func testChangePasswordFailureKeepsVerifierAndSetsError() async {
        // N3: el error llega a la vista; el verificador no cambia.
        auth.currentUserID = "uid-123"
        auth.updatePasswordError = MockError(message: "Requiere login reciente")
        storeVerifier("antigua")
        let stored = credentials.verifier
        let vm = makeViewModel(password: "escrita")
        let changed = await vm.changePassword(currentPassword: "antigua", newPassword: "nueva")
        XCTAssertFalse(changed)
        XCTAssertEqual(vm.error?.message, "Requiere login reciente")
        XCTAssertEqual(credentials.verifier, stored)
        XCTAssertEqual(vm.password, "escrita")
    }

    func testChangePasswordWithWrongCurrentPasswordDoesNotUpdate() async {
        auth.currentUserID = "uid-123"
        auth.reauthenticateError = MockError(message: "The password is invalid")
        storeVerifier("antigua")
        let stored = credentials.verifier
        let vm = makeViewModel()
        let changed = await vm.changePassword(currentPassword: "mal", newPassword: "nueva-clave")
        XCTAssertFalse(changed)
        XCTAssertEqual(auth.reauthenticateCalls, ["mal"])
        XCTAssertTrue(auth.updatePasswordCalls.isEmpty)
        XCTAssertEqual(vm.error?.message, "La contraseña actual no es correcta")
        XCTAssertEqual(credentials.verifier, stored)
    }

    func testChangePasswordReauthNetworkErrorShowsFirebaseMessage() async {
        auth.currentUserID = "uid-123"
        auth.reauthenticateError = NSError(domain: AuthErrorDomain, code: 17020,
                                           userInfo: [NSLocalizedDescriptionKey: "Sin conexión"])
        let vm = makeViewModel()
        let changed = await vm.changePassword(currentPassword: "antigua", newPassword: "nueva-clave")
        XCTAssertFalse(changed)
        XCTAssertEqual(vm.error?.message, "Sin conexión")
        XCTAssertTrue(auth.updatePasswordCalls.isEmpty)
    }

    func testLogoutDuringChangePasswordDoesNotStoreTheVerifierAfterDeletion() async {
        auth.currentUserID = "uid-123"
        auth.suspendUpdatePassword = true
        let vm = makeViewModel()
        let change = Task { await vm.changePassword(currentPassword: "antigua", newPassword: "nueva-clave") }
        await TestHelpers.waitUntil("updatePassword en curso") { self.auth.pendingUpdatePasswordCount == 1 }

        vm.firebaseLogout()
        XCTAssertEqual(credentials.deleteCallCount, 1)
        auth.resumeUpdatePassword()
        _ = await change.value

        XCTAssertNil(credentials.verifier, "El verificador no se escribe después de borrar las credenciales")
        XCTAssertEqual(credentials.saveCallCount, 0)
        XCTAssertFalse(vm.isLoggedIn)
    }

    func testOperationsAfterALogoutStoreTheirVerifierNormally() async {
        auth.currentUserID = "uid-123"
        let vm = makeViewModel()
        vm.firebaseLogout()
        let changed = await vm.changePassword(currentPassword: "antigua", newPassword: "otra-clave")
        XCTAssertTrue(changed)
        XCTAssertEqual(credentials.verifier?.matches("otra-clave"), true)
    }

    func testFailedLogoutDoesNotDiscardAnInFlightVerifier() async {
        auth.currentUserID = "uid-123"
        auth.suspendUpdatePassword = true
        auth.signOutError = MockError(message: "sin red")
        let vm = makeViewModel()
        let change = Task { await vm.changePassword(currentPassword: "antigua", newPassword: "nueva-clave") }
        await TestHelpers.waitUntil("updatePassword en curso") { self.auth.pendingUpdatePasswordCount == 1 }

        vm.firebaseLogout()
        XCTAssertTrue(vm.isLoggedIn)
        auth.resumeUpdatePassword()
        _ = await change.value
        XCTAssertEqual(credentials.verifier?.matches("nueva-clave"), true)
    }

    // MARK: - profileLogin

    func testProfileLoginWithVerifierDoesNotCallFirebase() async {
        auth.currentUserID = "uid-123"
        storeVerifier("1234")
        let vm = makeViewModel(password: "1234")
        await vm.profileLogin()
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertTrue(auth.reauthenticateCalls.isEmpty)
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginWithWrongPasswordAgainstVerifier() async {
        // No coincide con el verificador: decide Firebase, que también la rechaza.
        auth.currentUserID = "uid-123"
        auth.reauthenticateError = MockError(message: "The password is invalid")
        storeVerifier("1234")
        let stored = credentials.verifier
        let vm = makeViewModel(password: "0000")
        await vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Contraseña incorrecta")
        XCTAssertEqual(auth.reauthenticateCalls, ["0000"])
        XCTAssertEqual(credentials.verifier, stored)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginAfterAnExternalPasswordChangeReauthenticatesAndReplacesVerifier() async {
        // La contraseña se cambió en otro dispositivo o con el correo de restablecimiento.
        auth.currentUserID = "uid-123"
        storeVerifier("antigua")
        let vm = makeViewModel(password: "nueva")
        await vm.profileLogin()
        XCTAssertEqual(auth.reauthenticateCalls, ["nueva"])
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(credentials.verifier?.matches("nueva"), true)
        XCTAssertEqual(credentials.verifier?.matches("antigua"), false)
    }

    func testProfileLoginMismatchWithNetworkErrorShowsFirebaseMessage() async {
        auth.currentUserID = "uid-123"
        auth.reauthenticateError = NSError(domain: AuthErrorDomain, code: 17020,
                                           userInfo: [NSLocalizedDescriptionKey: "Sin conexión"])
        storeVerifier("antigua")
        let stored = credentials.verifier
        let vm = makeViewModel(password: "nueva")
        await vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Sin conexión")
        XCTAssertEqual(credentials.verifier, stored)
    }

    func testProfileLoginWithoutVerifierReauthenticatesAndStoresVerifier() async {
        auth.currentUserID = "uid-123"
        let vm = makeViewModel(password: "1234")
        await vm.profileLogin()
        XCTAssertEqual(auth.reauthenticateCalls, ["1234"])
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.error)
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
        XCTAssertEqual(credentials.verifier?.matches("1234"), true)
    }

    func testProfileLoginWithoutVerifierReauthFailureIsWrongPassword() async {
        auth.currentUserID = "uid-123"
        auth.reauthenticateError = MockError(message: "The password is invalid")
        let vm = makeViewModel(password: "0000")
        await vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Contraseña incorrecta")
        XCTAssertEqual(vm.password, "0000")
        XCTAssertNil(credentials.verifier)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginWithoutVerifierNetworkErrorShowsFirebaseMessage() async {
        auth.currentUserID = "uid-123"
        auth.reauthenticateError = NSError(domain: AuthErrorDomain, code: 17020,
                                           userInfo: [NSLocalizedDescriptionKey: "Sin conexión"])
        let vm = makeViewModel(password: "1234")
        await vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Sin conexión")
        XCTAssertNil(credentials.verifier)
    }

    // MARK: - faceID / profileLogout

    func testFaceIDProfileLoginPersistsProfileFlagFixedBug1() {
        // Bug 1 corregido: con o sin sesión de Firebase persiste `true`.
        let signedOut = makeViewModel()
        signedOut.faceIDProfileLogin()
        XCTAssertTrue(signedOut.isProfileLoggedIn)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, true)

        defaults.removeObject(forKey: DefaultsKey.isProfileLoggedIn)
        auth.currentUserID = "uid-123"
        let signedIn = makeViewModel()
        signedIn.faceIDProfileLogin()
        XCTAssertTrue(signedIn.isProfileLoggedIn)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, true)
    }

    func testProfileLogoutKeepsVerifier() {
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        storeVerifier("1234")
        let vm = makeViewModel(password: "1234")
        vm.profileLogout()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, false)
        XCTAssertNotNil(credentials.verifier)
    }
}
