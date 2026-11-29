import XCTest
import Combine
@testable import WatchTFM

/// `TaskViewModel` con `MockTaskService`: carga, errores publicados, guardado optimista con
/// deshacer, borrado por id y marcado como hecha. Más un par de pruebas extremo a extremo
/// con `FirebaseTaskService` + `StubURLProtocol`.
@MainActor
final class TaskViewModelServiceTests: XCTestCase {

    private var service: MockTaskService!
    private var now = TestHelpers.clock(8, 30)

    override func setUp() {
        super.setUp()
        now = TestHelpers.clock(8, 30)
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

    private func makeViewModel() -> TaskViewModel {
        TaskViewModel(taskService: service, now: { [unowned self] in self.now })
    }

    /// View model con `tasks` ya cargadas a través del mock.
    private func loadedViewModel(_ tasks: [PictoTask]) async -> TaskViewModel {
        let vm = makeViewModel()
        service.fetchResult = .success(tasks)
        await vm.loadTasks()
        return vm
    }

    // MARK: - init / loadTasks

    func testInitDoesNotFetch() {
        let vm = makeViewModel()
        XCTAssertEqual(service.fetchCallCount, 0)
        XCTAssertFalse(vm.isLoading)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    func testLoadTasksIsLoadingWhileFetching() async {
        let vm = makeViewModel()
        service.suspendFetches = true
        service.fetchResult = .success([task("A", 8, 9)])
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }
        XCTAssertTrue(vm.isLoading)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        service.resumeFetches()
        await load.value
        XCTAssertFalse(vm.isLoading)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["A"])
        XCTAssertEqual(service.fetchCallCount, 1)
    }

    func testLoadedReplacesItemsAsDelivered() async {
        let a = task("A", 10, 11), b = task("B", 8, 9)
        let vm = await loadedViewModel([b])
        service.fetchResult = .success([a, b])
        await vm.loadTasks()
        // El view model no reordena: confía en el orden que da el servicio.
        XCTAssertEqual(vm.getTaskItems(), [a, b])
        XCTAssertEqual(service.fetchCallCount, 2)
        XCTAssertNil(vm.error)
    }

    func testLoadFailuresKeepItemsSetErrorAndClearLoading() async {
        // Bug 5 corregido: ninguna rama (tampoco .missingToken) deja isLoading a true.
        // Bug 17 (parte VM): un 401 es un error, no una lista vacía.
        let errors: [Error] = [TaskServiceError.missingToken, TaskServiceError.http(statusCode: 401),
                               TaskServiceError.invalidResponse, URLError(.notConnectedToInternet),
                               MockError(message: "token")]
        for failure in errors {
            let existing = task("A", 8, 9)
            let vm = await loadedViewModel([existing])
            service.fetchResult = .failure(failure)
            await vm.loadTasks()
            XCTAssertFalse(vm.isLoading, "\(failure)")
            XCTAssertEqual(vm.getTaskItems(), [existing], "\(failure)")
            XCTAssertEqual(vm.error?.message, "No se pudieron cargar las tareas. Comprueba tu conexión.", "\(failure)")
        }
    }

    func testLoadNotAuthenticatedClearsItemsWithoutError() async {
        let vm = await loadedViewModel([task("A", 8, 9)])
        service.fetchResult = .failure(TaskServiceError.notAuthenticated)
        await vm.loadTasks()
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
        XCTAssertFalse(vm.isLoading)
    }

    func testCancelledLoadDoesNotTouchItems() async {
        // Al cerrar sesión, `.task(id:)` cancela la carga: su resultado no debe repoblar la lista.
        let vm = makeViewModel()
        service.suspendFetches = true
        service.fetchResult = .success([task("Del usuario anterior", 8, 9)])
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }
        load.cancel()
        vm.reset()
        service.resumeFetches()
        await load.value
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
        XCTAssertFalse(vm.isLoading)
    }

    func testNewerLoadWinsAndOlderLoadDoesNotClearLoading() async {
        // Logout + login rápidos: la carga antigua termina tarde y no debe pisar a la nueva.
        let vm = makeViewModel()
        service.suspendFetches = true
        service.fetchResult = .success([task("Viejo", 8, 9)])
        let first = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("primer fetch en curso") { self.service.pendingFetchCount == 1 }
        let second = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("segundo fetch en curso") { self.service.pendingFetchCount == 2 }

        service.resumeFirstFetch()
        await first.value
        XCTAssertTrue(vm.getTaskItems().isEmpty, "el resultado de la carga antigua se descarta")
        XCTAssertTrue(vm.isLoading, "la carga nueva sigue en curso")

        service.fetchResult = .success([task("Nuevo", 10, 11)])
        service.resumeFetches()
        await second.value
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Nuevo"])
        XCTAssertFalse(vm.isLoading)
    }

    // MARK: - reset

    func testResetClearsItemsAndError() async {
        let vm = await loadedViewModel([task("A", 8, 9), task("B", 10, 11)])
        service.fetchResult = .failure(TaskServiceError.http(statusCode: 500))
        await vm.loadTasks()
        XCTAssertNotNil(vm.error)
        vm.reset()
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
    }

    // MARK: - addTask

    func testAddTaskSavesOnce() async {
        let vm = await loadedViewModel([])
        let new = task("Nueva", 8, 9)
        XCTAssertEqual(vm.addTask(new), .added)
        await vm.pendingSave?.value
        XCTAssertEqual(service.savedTasks, [new])
        XCTAssertEqual(vm.getTaskItems(), [new])
        XCTAssertNil(vm.error)
    }

    func testAddTaskIsVisibleBeforeSaveCompletes() async {
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        let new = task("Nueva", 8, 9)
        vm.addTask(new)
        XCTAssertEqual(vm.getTaskItems(), [new], "Inserción optimista")
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }
        service.resumeSaves()
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems(), [new])
    }

    func testFailedSaveRollsBackAndSetsError() async {
        // N1: si el guardado falla, la tarea desaparece de la lista y se avisa.
        let existing = task("Existente", 10, 11)
        let vm = await loadedViewModel([existing])
        service.saveError = TaskServiceError.http(statusCode: 401)
        let new = task("Nueva", 8, 9)
        XCTAssertEqual(vm.addTask(new), .added)
        XCTAssertEqual(vm.getTaskItems(), [new, existing])
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems(), [existing])
        XCTAssertEqual(vm.error?.message, "No se pudo guardar la tarea. Se ha deshecho el cambio.")
    }

    func testFailedSaveRollsBackOnlyThatTaskAfterOtherChanges() async {
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        let failing = task("Falla", 8, 9)
        vm.addTask(failing)
        let failingSave = vm.pendingSave
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }
        // Mientras tanto se añade (y se guarda) otra tarea antes en la lista: cambian los índices.
        service.suspendSaves = false
        let other = task("Otra", 6, 7)
        vm.addTask(other)
        await vm.pendingSave?.value
        service.saveError = MockError(message: "red")
        service.resumeSaves()
        await failingSave?.value
        XCTAssertEqual(vm.getTaskItems(), [other])
        XCTAssertNotNil(vm.error)
    }

    func testAddTaskWithOverlapOrInvalidRangeDoesNotSave() async {
        let vm = await loadedViewModel([task("Existente", 8, 10)])
        XCTAssertEqual(vm.addTask(task("Solapada", 9, 11)), .overlaps(taskName: "Existente"))
        XCTAssertEqual(vm.addTask(task("Al revés", 12, 11)), .invalidTimeRange)
        XCTAssertNil(vm.pendingSave)
        XCTAssertTrue(service.savedTasks.isEmpty)
        XCTAssertEqual(vm.getTotalTasks(), 1)
    }

    func testAddTaskUsesLocalIdForSaveAndLaterOperations() async {
        // Bug 15 corregido: el id local es la clave de Firebase, así que las operaciones
        // posteriores apuntan al mismo nodo que el guardado.
        let vm = await loadedViewModel([])
        let new = task("Nueva", 8, 9, id: "local-uuid")
        vm.addTask(new)
        await vm.pendingSave?.value
        await vm.setTaskDone(task: new)
        await vm.removeTask(new)
        XCTAssertEqual(service.savedTasks.map(\.id), ["local-uuid"])
        XCTAssertEqual(service.markDoneCalls.map(\.taskID), ["local-uuid"])
        XCTAssertEqual(service.deletedIDs, ["local-uuid"])
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    func testAddThenDeleteWithRealServiceHitsTheSameNode() async throws {
        // Bug 15 extremo a extremo: PUT y DELETE van a /taskItems/<id local>.json.
        let auth = MockAuthService(currentUserID: "uid-123")
        let vm = TaskViewModel(taskService: FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession()))
        StubURLProtocol.handler = { _ in .json("null") }

        let new = task("Nueva", 8, 9, id: "local-uuid")
        XCTAssertEqual(vm.addTask(new), .added)
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().map(\.id), ["local-uuid"])

        await vm.removeTask(new)
        XCTAssertEqual(vm.getTotalTasks(), 0)
        XCTAssertNil(vm.error)
        let requests = StubURLProtocol.recordedRequests
        XCTAssertEqual(requests.map(\.method), ["PUT", "DELETE"])
        XCTAssertEqual(requests.map(\.url.path), ["/users/uid-123/taskItems/local-uuid.json",
                                                  "/users/uid-123/taskItems/local-uuid.json"])
    }

    // MARK: - setTaskDone / finishTask

    func testSetTaskDoneMarksOnSuccessWithInjectedDate() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        await vm.setTaskDone(task: t)
        XCTAssertEqual(service.markDoneCalls.map(\.taskID), [t.id])
        XCTAssertEqual(service.markDoneCalls.first?.date, now)
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertNil(vm.error)
    }

    func testSetTaskDoneFailureDoesNotMarkAndSetsError() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        service.markDoneError = TaskServiceError.http(statusCode: 500)
        await vm.setTaskDone(task: t)
        XCTAssertFalse(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertEqual(vm.error?.message, "No se pudo marcar la tarea como hecha.")
    }

    func testFinishTaskMarksOnSuccessAndForwardsFlagAndProgress() async {
        let t = task("A", 8, 9), u = task("B", 10, 11)
        let vm = await loadedViewModel([t, u])
        await vm.finishTask(task: u, isSuccess: false)
        XCTAssertEqual(service.finishCalls.map(\.taskID), [u.id])
        XCTAssertEqual(service.finishCalls.map(\.isSuccess), [false])
        // También con isSuccess == false se marca como hecha hoy.
        XCTAssertEqual(vm.getTaskItems().map(\.taskTodayDone), [false, true])
        await vm.finishTask(task: t, isSuccess: true)
        XCTAssertEqual(service.finishCalls.map(\.isSuccess), [false, true])
        XCTAssertEqual(vm.getTaskItems().map(\.taskTodayDone), [true, true])
        for call in service.finishCalls {
            XCTAssertGreaterThanOrEqual(call.progress, 0)
            XCTAssertLessThanOrEqual(call.progress, 1)
        }
    }

    func testFinishTaskUpdatesStatsLocally() async throws {
        let t = task("A", 8, 9), u = task("B", 10, 11)
        let vm = await loadedViewModel([t, u])
        await vm.finishTask(task: t, isSuccess: true)
        await vm.finishTask(task: t, isSuccess: false)
        await vm.finishTask(task: t, isSuccess: true)
        let stats = try XCTUnwrap(vm.getTaskItems().first { $0.id == t.id }).stats
        XCTAssertEqual(stats.successCount, 2)
        XCTAssertEqual(stats.failedCount, 1)
        XCTAssertEqual(stats.helpCount, 0)
        XCTAssertEqual(stats.progressSamples, service.finishCalls.map(\.progress), "Las mismas muestras que se envían")
        XCTAssertEqual(vm.getTaskItems().first { $0.id == u.id }?.stats, TaskStats(), "Las demás tareas no cambian")
    }

    func testFinishTaskFailureDoesNotChangeStats() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        service.finishError = URLError(.timedOut)
        await vm.finishTask(task: t, isSuccess: true)
        XCTAssertEqual(vm.getTaskItems()[0].stats, TaskStats())
    }

    // MARK: - requestHelp

    func testRequestHelpRecordsWithInjectedDateIncrementsCountAndNotifiesOnce() async {
        let spy = SyncSpy()
        let t = task("A", 8, 9), u = task("B", 10, 11)
        service.fetchResult = .success([t, u])
        let vm = TaskViewModel(taskService: service, now: { [unowned self] in self.now }, syncNotifier: spy)
        await vm.loadTasks()

        await vm.requestHelp(task: u)
        XCTAssertEqual(service.recordHelpCalls.map(\.taskID), [u.id])
        XCTAssertEqual(service.recordHelpCalls.map(\.date), [now])
        XCTAssertEqual(vm.getTaskItems().map(\.stats.helpCount), [0, 1])
        XCTAssertEqual(spy.count, 1)
        XCTAssertNil(vm.error)

        await vm.requestHelp(task: u)
        XCTAssertEqual(vm.getTaskItems().map(\.stats.helpCount), [0, 2])
        XCTAssertEqual(spy.count, 2)
        XCTAssertFalse(vm.getTaskItems()[1].taskTodayDone, "Consultar la ayuda no marca la tarea como hecha")
    }

    func testRequestHelpFindsTaskByIdEvenIfCopyDiffers() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        var copy = t
        copy.taskTodayDone = true
        copy.stats.helpCount = 40
        await vm.requestHelp(task: copy)
        XCTAssertEqual(vm.getTaskItems()[0].stats.helpCount, 1, "Se incrementa el valor de la lista, no el de la copia")
    }

    func testRequestHelpFailureSetsErrorWithoutChangesOrNotify() async {
        let spy = SyncSpy()
        let t = task("A", 8, 9)
        service.fetchResult = .success([t])
        let vm = TaskViewModel(taskService: service, now: { [unowned self] in self.now }, syncNotifier: spy)
        await vm.loadTasks()

        service.recordHelpError = URLError(.notConnectedToInternet)
        await vm.requestHelp(task: t)
        XCTAssertEqual(service.recordHelpCalls.count, 1)
        XCTAssertEqual(vm.getTaskItems()[0].stats, TaskStats())
        XCTAssertEqual(vm.error?.message, "No se pudo registrar la ayuda.")
        XCTAssertEqual(spy.count, 0)
    }

    func testFinishTaskFailureDoesNotMarkAndSetsError() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        service.finishError = URLError(.timedOut)
        await vm.finishTask(task: t, isSuccess: true)
        XCTAssertFalse(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertEqual(vm.error?.message, "No se pudo registrar el resultado de la tarea.")
    }

    func testSetTaskDoneFindsTaskByIdEvenIfCopyDiffers() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        var copy = t
        copy.taskTodayDone = true
        await vm.setTaskDone(task: copy)
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone)
    }

    // MARK: - removeTask

    func testRemoveWaitsForThatTasksOwnPendingSave() async {
        // Dos altas seguidas y borrado de la PRIMERA: aunque el guardado de la segunda ya
        // terminó, el DELETE de la primera debe esperar a su propio PUT.
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        let first = task("Primera", 8, 9)
        let second = task("Segunda", 10, 11)
        XCTAssertEqual(vm.addTask(first), .added)
        XCTAssertEqual(vm.addTask(second), .added)
        await TestHelpers.waitUntil("dos saves en curso") { self.service.pendingSaveCount == 2 }
        service.resumeLatestSave()
        await vm.pendingSave?.value

        let removal = Task { await vm.removeTask(first) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(service.deletedIDs.isEmpty, "no hay DELETE mientras el PUT de esa tarea sigue en curso")

        service.resumeSaves()
        await removal.value
        XCTAssertEqual(service.deletedIDs, [first.id])
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Segunda"])
    }

    func testRemoveTaskDeletesByIdOnlyAfterSuccess() async {
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = await loadedViewModel([a, b])
        service.suspendDeletes = true
        let remove = Task { await vm.removeTask(a) }
        await TestHelpers.waitUntil("delete en curso") { self.service.pendingDeleteCount == 1 }
        XCTAssertEqual(service.deletedIDs, [a.id])
        XCTAssertEqual(vm.getTaskItems(), [a, b], "Sin éxito no se borra")
        service.resumeDeletes()
        await remove.value
        XCTAssertEqual(vm.getTaskItems(), [b])
        XCTAssertNil(vm.error)
    }

    func testRemoveTaskFailureKeepsItemAndSetsError() async {
        let a = task("A", 8, 9)
        let vm = await loadedViewModel([a])
        service.deleteError = TaskServiceError.http(statusCode: 404)
        await vm.removeTask(a)
        XCTAssertEqual(vm.getTaskItems(), [a])
        XCTAssertEqual(vm.error?.message, "No se pudo eliminar la tarea.")
    }

    func testConcurrentRemovesAndInsertRemoveTheRightTasks() async {
        // Bug 6 corregido: con dos borrados en vuelo y una inserción que desplaza índices,
        // se eliminan exactamente las tareas pedidas (antes se usaba un índice obsoleto).
        let a = task("A", 8, 9), b = task("B", 10, 11), c = task("C", 12, 13)
        let vm = await loadedViewModel([a, b, c])
        service.suspendDeletes = true
        let removeB = Task { await vm.removeTask(b) }
        let removeA = Task { await vm.removeTask(a) }
        await TestHelpers.waitUntil("dos deletes en curso") { self.service.pendingDeleteCount == 2 }

        let early = task("Temprana", 6, 7)
        vm.addTask(early)
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Temprana", "A", "B", "C"])

        service.resumeDeletes()
        await removeB.value
        await removeA.value
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Temprana", "C"])
        XCTAssertEqual(Set(service.deletedIDs), [a.id, b.id])
    }

    func testRemovingTheSameTaskTwiceIsHarmless() async {
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = await loadedViewModel([a, b])
        await vm.removeTask(a)
        await vm.removeTask(a)
        XCTAssertEqual(vm.getTaskItems(), [b])
    }

    func testRemoveWaitsForPendingSave() async {
        // Un DELETE no debe adelantarse al PUT de una tarea recién creada.
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        let new = task("Nueva", 8, 9)
        vm.addTask(new)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }
        let remove = Task { await vm.removeTask(new) }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(service.deletedIDs.isEmpty)
        service.resumeSaves()
        await remove.value
        XCTAssertEqual(service.deletedIDs, [new.id])
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    // MARK: - Hilo principal (Bug 4)

    func testPublishedChangesHappenOnMainThreadWithRealService() async throws {
        // Bug 4 corregido: aunque URLSession responde en su cola, el estado se publica en main.
        let auth = MockAuthService(currentUserID: "uid-123")
        let vm = TaskViewModel(taskService: FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession()))
        let nine = TestHelpers.timeOfDay(9, 0).timeIntervalSince1970
        StubURLProtocol.handler = { request in
            request.httpMethod == "GET"
                ? .json(#"{"-Na":{"imageData":"AQID","name":"A","startDate":\#(nine),"endDate":\#(nine + 1800),"avgColorData":"BAU="}}"#)
                : .json("null")
        }
        var offMain = 0
        var changes = 0
        let cancellable = vm.objectWillChange.sink { _ in
            changes += 1
            if !Thread.isMainThread { offMain += 1 }
        }
        await vm.loadTasks()
        let loaded = try XCTUnwrap(vm.getTaskItems().first)
        await vm.setTaskDone(task: loaded)
        await vm.finishTask(task: loaded, isSuccess: true)
        await vm.removeTask(loaded)
        cancellable.cancel()
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertGreaterThan(changes, 0)
        XCTAssertEqual(offMain, 0)
    }

    // MARK: - Sincronización Phone <-> Watch (LOT 5)

    func testIsTasksChangedEventMatchesExpectedPayloads() {
        XCTAssertTrue(WatchConnectivityManager.isTasksChangedEvent(["event": "tasksChanged"]))
        XCTAssertTrue(WatchConnectivityManager.isTasksChangedEvent(["tasksChangedAt": 1234.5]))
        XCTAssertFalse(WatchConnectivityManager.isTasksChangedEvent([:]))
        XCTAssertFalse(WatchConnectivityManager.isTasksChangedEvent(["event": "other"]))
        XCTAssertFalse(WatchConnectivityManager.isTasksChangedEvent(["message": "Hello from the phone"]))
    }

    func testSyncNotifierCalledOncePerSuccessfulMutation() async {
        let spy = SyncSpy()
        let existing = task("Existente", 8, 9)
        service.fetchResult = .success([existing])
        let vm = TaskViewModel(taskService: service, now: { [unowned self] in self.now }, syncNotifier: spy)

        await vm.loadTasks()
        XCTAssertEqual(spy.count, 0)

        let new = task("Nueva", 10, 11)
        XCTAssertEqual(vm.addTask(new), .added)
        await vm.pendingSave?.value
        XCTAssertEqual(spy.count, 1)

        await vm.setTaskDone(task: new)
        XCTAssertEqual(spy.count, 2)

        await vm.finishTask(task: existing, isSuccess: true)
        XCTAssertEqual(spy.count, 3)

        await vm.removeTask(new)
        XCTAssertEqual(spy.count, 4)
    }

    func testSyncNotifierNotCalledOnFailuresOrLoad() async {
        let spy = SyncSpy()
        let existing = task("Existente", 8, 9)
        service.fetchResult = .success([existing])
        let vm = TaskViewModel(taskService: service, now: { [unowned self] in self.now }, syncNotifier: spy)

        await vm.loadTasks()
        XCTAssertEqual(spy.count, 0)

        service.fetchResult = .failure(MockError(message: "fetch"))
        await vm.loadTasks()
        XCTAssertEqual(spy.count, 0)

        service.saveError = MockError(message: "save")
        XCTAssertEqual(vm.addTask(task("Falla", 10, 11)), .added)
        await vm.pendingSave?.value
        XCTAssertEqual(spy.count, 0)

        service.markDoneError = MockError(message: "done")
        await vm.setTaskDone(task: existing)
        XCTAssertEqual(spy.count, 0)

        service.finishError = MockError(message: "finish")
        await vm.finishTask(task: existing, isSuccess: false)
        XCTAssertEqual(spy.count, 0)

        service.deleteError = MockError(message: "delete")
        await vm.removeTask(existing)
        XCTAssertEqual(spy.count, 0)
    }
}

@MainActor
private final class SyncSpy: TaskSyncNotifying {
    var count = 0

    func notifyTasksChanged() {
        count += 1
    }
}
