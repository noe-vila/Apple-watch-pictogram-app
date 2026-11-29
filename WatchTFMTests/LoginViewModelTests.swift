import XCTest
@testable import WatchTFM

/// Tests de la parte local del login (perfil, UserDefaults). Las llamadas a Firebase
/// con red (signIn, createUser, sendPasswordReset) no se testean aquí.
final class LoginViewModelTests: XCTestCase {

    private let keys = ["password", "isProfileLoggedIn", "isFaceIdEnabled", "hasPassword"]
    private var saved: [String: Any] = [:]
    private let defaults = UserDefaults.standard

    override func setUpWithError() throws {
        try TestHelpers.ensureSignedOut()
        saved = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { saved[key] = value }
            defaults.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in keys {
            if let value = saved[key] { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    // MARK: - init

    func testInitWithoutUser() {
        let vm = LoginViewModel()
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.user)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.email, "")
        XCTAssertEqual(vm.password, "")
    }

    func testInitReadsProfileLoggedInFromDefaults() {
        defaults.set(true, forKey: "isProfileLoggedIn")
        XCTAssertTrue(LoginViewModel().isProfileLoggedIn)
    }

    // MARK: - profileLogin

    func testProfileLoginWithCorrectPassword() {
        defaults.set("1234", forKey: "password")
        let vm = LoginViewModel()
        vm.password = "1234"
        vm.profileLogin()
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.error)
        XCTAssertTrue(defaults.bool(forKey: "isProfileLoggedIn"))
    }

    func testProfileLoginWithWrongPassword() {
        defaults.set("1234", forKey: "password")
        let vm = LoginViewModel()
        vm.password = "0000"
        vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Contraseña incorrecta")
        XCTAssertEqual(vm.password, "0000", "La contraseña escrita no se borra al fallar")
        XCTAssertFalse(defaults.bool(forKey: "isProfileLoggedIn"))
    }

    func testProfileLoginWithoutSavedPasswordDoesNothing() {
        // Comportamiento actual: sin contraseña guardada no hay ni login ni error.
        let vm = LoginViewModel()
        vm.password = "1234"
        vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.password, "1234")
    }

    func testProfileLoginIsCaseSensitive() {
        defaults.set("Abc", forKey: "password")
        let vm = LoginViewModel()
        vm.password = "abc"
        vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
    }

    // MARK: - profileLogout

    func testProfileLogout() {
        defaults.set("1234", forKey: "password")
        let vm = LoginViewModel()
        vm.password = "1234"
        vm.profileLogin()
        vm.password = "algo"
        vm.profileLogout()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertFalse(defaults.bool(forKey: "isProfileLoggedIn"))
        XCTAssertEqual(defaults.string(forKey: "password"), "1234", "No borra la contraseña guardada")
    }

    // MARK: - faceIDProfileLogin

    func testFaceIDProfileLoginSetsFlag() {
        let vm = LoginViewModel()
        vm.faceIDProfileLogin()
        XCTAssertTrue(vm.isProfileLoggedIn)
    }

    func testFaceIDProfileLoginPersistsIsLoggedInInsteadOfProfileFlag() {
        // Comportamiento actual (probable bug): guarda `isLoggedIn` en la clave
        // "isProfileLoggedIn". Sin sesión de Firebase guarda `false`.
        let vm = LoginViewModel()
        vm.faceIDProfileLogin()
        XCTAssertFalse(defaults.bool(forKey: "isProfileLoggedIn"))
        XCTAssertFalse(LoginViewModel().isProfileLoggedIn)

        vm.isLoggedIn = true
        vm.faceIDProfileLogin()
        XCTAssertTrue(defaults.bool(forKey: "isProfileLoggedIn"))
    }

    // MARK: - firebaseLogout

    func testFirebaseLogoutResetsFlags() {
        defaults.set(true, forKey: "isProfileLoggedIn")
        defaults.set(true, forKey: "isFaceIdEnabled")
        defaults.set("1234", forKey: "password")
        let vm = LoginViewModel()
        vm.isLoggedIn = true
        vm.firebaseLogout()
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertFalse(defaults.bool(forKey: "isProfileLoggedIn"))
        XCTAssertFalse(defaults.bool(forKey: "isFaceIdEnabled"))
        XCTAssertEqual(defaults.string(forKey: "password"), "1234", "Comportamiento actual: la contraseña queda guardada")
    }

    // MARK: - changePassword

    func testChangePasswordWithoutUserDoesNothing() {
        let vm = LoginViewModel()
        vm.password = "x"
        vm.changePassword(newPassword: "nueva")
        XCTAssertNil(defaults.string(forKey: "password"))
        XCTAssertFalse(defaults.bool(forKey: "hasPassword"))
        XCTAssertEqual(vm.password, "x")
        XCTAssertNil(vm.error)
    }

    // MARK: - LoginError

    func testLoginErrorIdsAreUnique() {
        XCTAssertNotEqual(LoginError(message: "a").id, LoginError(message: "a").id)
    }
}
