import XCTest
@testable import WatchTFM

/// Caracterización de `LoginViewModel` con `MockAuthService` y un `UserDefaults`
/// aislado (nunca `UserDefaults.standard`).
final class LoginViewModelAuthTests: XCTestCase {

    private var auth: MockAuthService!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        auth = MockAuthService()
        suiteName = UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        auth = nil
        super.tearDown()
    }

    private func makeViewModel(email: String = "a@b.com", password: String = "secreto") -> LoginViewModel {
        let vm = LoginViewModel(auth: auth, defaults: defaults)
        vm.email = email
        vm.password = password
        return vm
    }

    // MARK: - init

    func testInitWithoutUser() {
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        let vm = LoginViewModel(auth: auth, defaults: defaults)
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertTrue(vm.isProfileLoggedIn, "Lee el flag de perfil de los defaults inyectados")
        XCTAssertNil(vm.user)
    }

    func testInitWithUserLogsInAndResetsProfileFlag() {
        auth.currentUserID = "uid-123"
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        let vm = LoginViewModel(auth: auth, defaults: defaults)
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.user, "El mock no puede construir un User")
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn), "init no escribe en defaults")
    }

    // MARK: - firebaseLogin

    func testFirebaseLoginSuccess() {
        let vm = makeViewModel()
        var result: Bool?
        vm.firebaseLogin { result = $0 }
        XCTAssertEqual(auth.signInCalls.map(\.email), ["a@b.com"])
        XCTAssertEqual(auth.signInCalls.map(\.password), ["secreto"])
        XCTAssertEqual(result, true)
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.password), "secreto", "Bug 7: contraseña en claro")
    }

    func testFirebaseLoginFailure() {
        auth.signInError = MockError(message: "Credenciales inválidas")
        let vm = makeViewModel()
        var result: Bool?
        vm.firebaseLogin { result = $0 }
        XCTAssertEqual(result, false)
        XCTAssertEqual(vm.error?.message, "Credenciales inválidas")
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertEqual(vm.password, "secreto", "No se borra en el fallo")
        XCTAssertNil(defaults.string(forKey: DefaultsKey.password))
    }

    // MARK: - firebaseSignup

    func testFirebaseSignupSuccess() {
        let vm = makeViewModel()
        vm.firebaseSignup()
        XCTAssertEqual(auth.createUserCalls.map(\.email), ["a@b.com"])
        XCTAssertEqual(auth.createUserCalls.map(\.password), ["secreto"])
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.password), "secreto")
    }

    func testFirebaseSignupFailure() {
        auth.createUserError = MockError(message: "Email en uso")
        let vm = makeViewModel()
        vm.firebaseSignup()
        XCTAssertEqual(vm.error?.message, "Email en uso")
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertNil(defaults.string(forKey: DefaultsKey.password))
    }

    // MARK: - firebaseResetPasswordEmail

    func testResetPasswordSuccess() {
        let vm = makeViewModel()
        var called = false
        var received: Error?
        vm.firebaseResetPasswordEmail { called = true; received = $0 }
        XCTAssertEqual(auth.sendPasswordResetCalls, ["a@b.com"])
        XCTAssertTrue(called)
        XCTAssertNil(received)
        XCTAssertNil(vm.error)
    }

    func testResetPasswordFailure() {
        auth.sendPasswordResetError = MockError(message: "Usuario no encontrado")
        let vm = makeViewModel()
        var received: Error?
        vm.firebaseResetPasswordEmail { received = $0 }
        XCTAssertEqual(received as? MockError, MockError(message: "Usuario no encontrado"))
        XCTAssertEqual(vm.error?.message, "Usuario no encontrado")
    }

    // MARK: - firebaseLogout

    func testLogoutResetsFlagsButKeepsPasswordKnownBug7() {
        // REFACTOR_PLAN Bug 7: la contraseña sigue en defaults tras cerrar sesión.
        auth.currentUserID = "uid-123"
        defaults.set(true, forKey: DefaultsKey.isFaceIdEnabled)
        defaults.set("secreto", forKey: DefaultsKey.password)
        let vm = makeViewModel()
        vm.isProfileLoggedIn = true
        vm.firebaseLogout()
        XCTAssertEqual(auth.signOutCallCount, 1)
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, false)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isFaceIdEnabled) as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.password), "secreto")
    }

    func testLogoutWhenSignOutThrowsChangesNothing() {
        auth.currentUserID = "uid-123"
        auth.signOutError = MockError(message: "keychain")
        defaults.set(true, forKey: DefaultsKey.isFaceIdEnabled)
        let vm = makeViewModel()
        vm.isProfileLoggedIn = true
        vm.firebaseLogout()
        XCTAssertEqual(auth.signOutCallCount, 1)
        XCTAssertTrue(vm.isLoggedIn)
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.isProfileLoggedIn))
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isFaceIdEnabled))
    }

    // MARK: - changePassword

    func testChangePasswordSuccess() {
        auth.currentUserID = "uid-123"
        let vm = makeViewModel(password: "escrita")
        vm.error = LoginError(message: "previo")
        vm.changePassword(newPassword: "nueva")
        XCTAssertEqual(auth.updatePasswordCalls, ["nueva"])
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.hasPassword))
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.password), "nueva")
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.error)
    }

    func testChangePasswordFailure() {
        auth.currentUserID = "uid-123"
        auth.updatePasswordError = MockError(message: "Requiere login reciente")
        let vm = makeViewModel(password: "escrita")
        vm.changePassword(newPassword: "nueva")
        XCTAssertEqual(vm.error?.message, "Requiere login reciente")
        XCTAssertNil(defaults.object(forKey: DefaultsKey.hasPassword))
        XCTAssertNil(defaults.string(forKey: DefaultsKey.password))
        XCTAssertEqual(vm.password, "escrita")
    }

    func testChangePasswordWithoutUserDoesNothing() {
        let vm = makeViewModel(password: "escrita")
        vm.changePassword(newPassword: "nueva")
        XCTAssertEqual(auth.updatePasswordCalls, ["nueva"])
        XCTAssertNil(vm.error)
        XCTAssertNil(defaults.string(forKey: DefaultsKey.password))
        XCTAssertEqual(vm.password, "escrita")
    }

    // MARK: - profileLogin / faceID / profileLogout

    func testProfileLoginWithRightPassword() {
        defaults.set("1234", forKey: DefaultsKey.password)
        let vm = makeViewModel(password: "1234")
        vm.profileLogin()
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.error)
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginWithWrongPassword() {
        defaults.set("1234", forKey: DefaultsKey.password)
        let vm = makeViewModel(password: "0000")
        vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Contraseña incorrecta")
        XCTAssertEqual(vm.password, "0000")
        XCTAssertNil(defaults.object(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginWithoutSavedPasswordKnownBug7DoesNothing() {
        // REFACTOR_PLAN Bug 7: sin contraseña guardada no hay login ni error.
        let vm = makeViewModel(password: "1234")
        vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.password, "1234")
    }

    func testFaceIDProfileLoginKnownBug1PersistsIsLoggedIn() {
        // REFACTOR_PLAN Bug 1: guarda isLoggedIn (sesión Firebase) en la clave del perfil.
        let signedOut = makeViewModel()
        signedOut.faceIDProfileLogin()
        XCTAssertTrue(signedOut.isProfileLoggedIn)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, false)

        auth.currentUserID = "uid-123"
        let signedIn = makeViewModel()
        signedIn.faceIDProfileLogin()
        XCTAssertTrue(signedIn.isProfileLoggedIn)
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, true)
    }

    func testProfileLogout() {
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        let vm = makeViewModel(password: "1234")
        vm.profileLogout()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, false)
    }
}
