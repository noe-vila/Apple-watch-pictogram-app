import XCTest
@testable import WatchTFM

/// Tests de la parte local del login (perfil, defaults, verificador). Usan `MockAuthService`,
/// un `UserDefaults` aislado y `InMemoryCredentialStore`: nada de Firebase real ni Keychain.
@MainActor
final class LoginViewModelTests: XCTestCase {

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

    private func makeViewModel() -> LoginViewModel {
        LoginViewModel(auth: auth, defaults: defaults, credentials: credentials)
    }

    /// Verificador rápido (pocas iteraciones) para los tests.
    private func storeVerifier(_ password: String) {
        credentials.verifier = PasswordVerifier.make(password: password, iterations: 1_000)
    }

    // MARK: - init

    func testInitWithoutUser() {
        let vm = makeViewModel()
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertNil(vm.user)
        XCTAssertNil(vm.error)
        XCTAssertEqual(vm.email, "")
        XCTAssertEqual(vm.password, "")
    }

    func testInitReadsProfileLoggedInFromDefaults() {
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        XCTAssertTrue(makeViewModel().isProfileLoggedIn)
    }

    // MARK: - profileLogin

    func testProfileLoginWithCorrectPassword() async {
        storeVerifier("1234")
        let vm = makeViewModel()
        vm.password = "1234"
        await vm.profileLogin()
        XCTAssertTrue(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.error)
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginWithWrongPassword() async {
        storeVerifier("1234")
        let vm = makeViewModel()
        vm.password = "0000"
        await vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Contraseña incorrecta")
        XCTAssertEqual(vm.password, "0000", "La contraseña escrita no se borra al fallar")
        XCTAssertFalse(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
    }

    func testProfileLoginWithoutVerifierShowsErrorFixedBug7() async {
        // Bug 7 corregido: antes no hacía nada ni mostraba error. Ahora recurre a Firebase
        // (sin sesión, `reauthenticate` falla) y muestra el error.
        let vm = makeViewModel()
        vm.password = "1234"
        await vm.profileLogin()
        XCTAssertEqual(auth.reauthenticateCalls, ["1234"])
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.error?.message, "Contraseña incorrecta")
        XCTAssertEqual(vm.password, "1234")
        XCTAssertNil(credentials.verifier)
    }

    func testProfileLoginIsCaseSensitive() async {
        storeVerifier("Abc")
        let vm = makeViewModel()
        vm.password = "abc"
        await vm.profileLogin()
        XCTAssertFalse(vm.isProfileLoggedIn)
    }

    // MARK: - profileLogout

    func testProfileLogout() async {
        storeVerifier("1234")
        let stored = credentials.verifier
        let vm = makeViewModel()
        vm.password = "1234"
        await vm.profileLogin()
        vm.password = "algo"
        vm.profileLogout()
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertEqual(vm.password, "")
        XCTAssertFalse(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
        XCTAssertEqual(credentials.verifier, stored, "No borra el verificador guardado")
    }

    // MARK: - faceIDProfileLogin

    func testFaceIDProfileLoginSetsFlag() {
        let vm = makeViewModel()
        vm.faceIDProfileLogin()
        XCTAssertTrue(vm.isProfileLoggedIn)
    }

    func testFaceIDProfileLoginPersistsProfileFlagFixedBug1() {
        // Bug 1 corregido: persiste `isProfileLoggedIn` (true), no `isLoggedIn`.
        let vm = makeViewModel()
        XCTAssertFalse(vm.isLoggedIn)
        vm.faceIDProfileLogin()
        XCTAssertEqual(defaults.object(forKey: DefaultsKey.isProfileLoggedIn) as? Bool, true)
        XCTAssertTrue(makeViewModel().isProfileLoggedIn)
    }

    // MARK: - firebaseLogout

    func testFirebaseLogoutResetsFlagsAndDeletesCredentialFixedBug7() {
        // Bug 7 corregido: el verificador local se borra al cerrar sesión.
        defaults.set(true, forKey: DefaultsKey.isProfileLoggedIn)
        defaults.set(true, forKey: DefaultsKey.isFaceIdEnabled)
        storeVerifier("1234")
        let vm = makeViewModel()
        vm.isLoggedIn = true
        vm.firebaseLogout()
        XCTAssertFalse(vm.isLoggedIn)
        XCTAssertFalse(vm.isProfileLoggedIn)
        XCTAssertFalse(defaults.bool(forKey: DefaultsKey.isProfileLoggedIn))
        XCTAssertFalse(defaults.bool(forKey: DefaultsKey.isFaceIdEnabled))
        XCTAssertNil(credentials.verifier)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.legacyPassword))
    }

    // MARK: - changePassword

    func testChangePasswordWithoutUserSetsError() async {
        // Antes no hacía nada (la completion nunca llegaba); ahora falla con error visible.
        let vm = makeViewModel()
        vm.password = "x"
        let changed = await vm.changePassword(currentPassword: "actual", newPassword: "nueva")
        XCTAssertFalse(changed)
        XCTAssertNotNil(vm.error)
        XCTAssertTrue(auth.updatePasswordCalls.isEmpty, "Sin reautenticación no se intenta el cambio")
        XCTAssertNil(credentials.verifier)
        XCTAssertEqual(vm.password, "x")
    }

    // MARK: - LoginError

    func testLoginErrorIdsAreUnique() {
        XCTAssertNotEqual(LoginError(message: "a").id, LoginError(message: "a").id)
    }
}
