import XCTest
@testable import WatchTFM

/// Caracterización de `TaskViewModel` con `MockTaskService`: efectos de cada
/// `TaskFetchOutcome` y de los callbacks de éxito de las operaciones de red.
final class TaskViewModelServiceTests: XCTestCase {

    private var service: MockTaskService!

    override func setUp() {
        super.setUp()
        service = MockTaskService()
        StubURLProtocol.reset()
    }

    override func tearDown() {
        StubURLProtocol.reset()
        service = nil
        super.tearDown()
    }

    private func task(_ name: String, _ startHour: Int, _ endHour: Int, id: String = UUID().uuidString) -> PictoTask {
        TestHelpers.makeTask(name, from: TestHelpers.timeOfDay(startHour, 0), to: TestHelpers.timeOfDay(endHour, 0), id: id)
    }

    /// View model con `tasks` ya cargadas a través del mock.
    private func loadedViewModel(_ tasks: [PictoTask]) -> TaskViewModel {
        let vm = TaskViewModel(taskService: service)
        service.completeFetch(.loaded(tasks))
        return vm
    }

    // MARK: - init / loadTasks

    func testInitTriggersOneFetchAndSetsLoading() {
        let vm = TaskViewModel(taskService: service)
        XCTAssertEqual(service.fetchCompletions.count, 1)
        XCTAssertTrue(vm.isLoading)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    func testLoadTasksCallsFetchAgain() {
        let vm = loadedViewModel([])
        XCTAssertFalse(vm.isLoading)
        vm.loadTasks()
        XCTAssertTrue(vm.isLoading)
        XCTAssertEqual(service.fetchCompletions.count, 2)
    }

    func testFailureOutcomesClearLoadingAndKeepItems() {
        let outcomes: [TaskFetchOutcome] = [.notAuthenticated, .tokenError, .requestFailed, .parseFailed(MockError(message: "json"))]
        for outcome in outcomes {
            let existing = task("A", 8, 9)
            let vm = loadedViewModel([existing])
            vm.loadTasks()
            service.completeFetch(outcome)
            XCTAssertFalse(vm.isLoading, "\(outcome)")
            XCTAssertEqual(vm.getTaskItems(), [existing], "\(outcome)")
        }
    }

    func testMissingTokenKnownBug5LeavesLoadingTrue() {
        // REFACTOR_PLAN Bug 5: con idToken nil, isLoading se queda a true para siempre.
        let vm = TaskViewModel(taskService: service)
        service.completeFetch(.missingToken)
        XCTAssertTrue(vm.isLoading)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    func testLoadedReplacesItemsAsDelivered() {
        let a = task("A", 10, 11), b = task("B", 8, 9)
        let vm = loadedViewModel([b])
        vm.loadTasks()
        // El view model no reordena: confía en el orden que da el servicio.
        service.completeFetch(.loaded([a, b]))
        XCTAssertFalse(vm.isLoading)
        XCTAssertEqual(vm.getTaskItems(), [a, b])
    }

    // MARK: - addTask

    func testAddTaskSavesOnce() {
        let vm = loadedViewModel([])
        let new = task("Nueva", 8, 9)
        XCTAssertNil(vm.addTask(new))
        XCTAssertEqual(service.savedTasks, [new])
    }

    func testAddTaskWithOverlapDoesNotSave() {
        let vm = loadedViewModel([task("Existente", 8, 10)])
        XCTAssertEqual(vm.addTask(task("Solapada", 9, 11)), "Existente")
        XCTAssertTrue(service.savedTasks.isEmpty)
        XCTAssertEqual(vm.getTotalTasks(), 1)
    }

    func testAddTaskKnownBug15KeepsLocalIdAfterSave() {
        // REFACTOR_PLAN Bug 15: el id local (UUID) no se sustituye por la clave del POST,
        // así que las operaciones siguientes apuntan a un nodo inexistente.
        let vm = loadedViewModel([])
        let new = task("Nueva", 8, 9, id: "local-uuid")
        _ = vm.addTask(new)
        XCTAssertEqual(service.savedTasks.map(\.id), ["local-uuid"])
        XCTAssertEqual(vm.getTaskItems().map(\.id), ["local-uuid"])
        vm.setTaskDone(task: new)
        vm.removeTask(index: 0)
        XCTAssertEqual(service.markDoneCalls.map(\.task.id), ["local-uuid"])
        XCTAssertEqual(service.deleteCalls.map(\.task.id), ["local-uuid"])
    }

    func testAddTaskKnownBug15WithRealServiceDeletesLocalIdPath() throws {
        // Bug 15 extremo a extremo: Firebase responde {"name": "-Nkey"} al POST, pero el
        // DELETE posterior va a /taskItems/<uuid local>.json.
        let auth = MockAuthService(currentUserID: nil) // init → .notAuthenticated síncrono, sin red
        let vm = TaskViewModel(taskService: FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession()))
        XCTAssertFalse(vm.isLoading)
        auth.currentUserID = "uid-123"

        let posted = XCTestExpectation(description: "POST")
        let deleted = XCTestExpectation(description: "DELETE")
        StubURLProtocol.handler = { request in
            request.httpMethod == "POST" ? .json(#"{"name":"-Nkey"}"#) : .json("null")
        }
        StubURLProtocol.onRequest = { $0.method == "POST" ? posted.fulfill() : deleted.fulfill() }

        _ = vm.addTask(task("Nueva", 8, 9, id: "local-uuid"))
        wait(for: [posted], timeout: 2)
        XCTAssertEqual(vm.getTaskItems().map(\.id), ["local-uuid"])

        let removed = expectation(for: NSPredicate { _, _ in vm.getTotalTasks() == 0 }, evaluatedWith: nil)
        vm.removeTask(index: 0)
        wait(for: [deleted, removed], timeout: 3)
        let delete = try XCTUnwrap(StubURLProtocol.recordedRequests.last)
        XCTAssertEqual(delete.method, "DELETE")
        XCTAssertEqual(delete.url.path, "/users/uid-123/taskItems/local-uuid.json")
    }

    // MARK: - setTaskDone / finishTask

    func testSetTaskDoneMutatesOnlyOnSuccess() {
        let t = task("A", 8, 9)
        let vm = loadedViewModel([t])
        vm.setTaskDone(task: t)
        XCTAssertEqual(service.markDoneCalls.map(\.task), [t])
        XCTAssertFalse(vm.getTaskItems()[0].taskTodayDone, "Sin éxito no cambia")
        service.markDoneCalls[0].onSuccess()
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone)
    }

    func testFinishTaskMutatesOnlyOnSuccessAndForwardsFlag() {
        let t = task("A", 8, 9), u = task("B", 10, 11)
        let vm = loadedViewModel([t, u])
        vm.finishTask(task: t, isSuccess: true)
        vm.finishTask(task: u, isSuccess: false)
        XCTAssertEqual(service.finishCalls.map(\.isSuccess), [true, false])
        XCTAssertEqual(vm.getTaskItems().map(\.taskTodayDone), [false, false])
        service.finishCalls[1].onSuccess()
        // También con isSuccess == false se marca como hecha hoy.
        XCTAssertEqual(vm.getTaskItems().map(\.taskTodayDone), [false, true])
    }

    func testSetTaskDoneKnownBug4MutatesOnCallbackThread() {
        // REFACTOR_PLAN Bug 4: la mutación de @Published ocurre en el hilo del callback (no se despacha a main).
        let t = task("A", 8, 9)
        let vm = loadedViewModel([t])
        vm.setTaskDone(task: t)
        let done = expectation(description: "callback")
        DispatchQueue.global().async {
            self.service.markDoneCalls[0].onSuccess()
            XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone, "Ya mutado antes de volver a main")
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    // MARK: - removeTask

    func testRemoveTaskDeletesAndRemovesOnMainAfterSuccess() {
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = loadedViewModel([a, b])
        vm.removeTask(index: 0)
        XCTAssertEqual(service.deleteCalls.map(\.task), [a])
        XCTAssertEqual(vm.getTaskItems(), [a, b], "Sin éxito no se borra")

        let removed = expectation(description: "borrada")
        DispatchQueue.global().async {
            self.service.deleteCalls[0].onSuccess()
            // removeTask encola el borrado en main antes que este bloque.
            DispatchQueue.main.async {
                XCTAssertEqual(vm.getTaskItems(), [b])
                removed.fulfill()
            }
        }
        wait(for: [removed], timeout: 2)
    }
}
