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
        await vm.completeTask(new, isSuccess: true)
        await vm.removeTask(new)
        XCTAssertEqual(service.savedTasks.map(\.id), ["local-uuid"])
        XCTAssertEqual(service.completeCalls.map(\.taskID), ["local-uuid"])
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

    // MARK: - completeTask

    private func viewModel(_ tasks: [PictoTask], spy: SyncSpy) async -> TaskViewModel {
        service.fetchResult = .success(tasks)
        let vm = TaskViewModel(taskService: service, now: { [unowned self] in self.now }, syncNotifier: spy)
        await vm.loadTasks()
        return vm
    }

    func testCompleteTaskSuccessMarksDoneUpdatesStatsAndNotifiesOnce() async throws {
        let spy = SyncSpy()
        let t = task("A", 8, 9), u = task("B", 10, 11)
        let vm = await viewModel([t, u], spy: spy)
        await vm.completeTask(t, isSuccess: true)

        XCTAssertEqual(service.completeCalls.count, 1, "Una sola petición atómica")
        let call = try XCTUnwrap(service.completeCalls.first)
        XCTAssertEqual(call.taskID, t.id)
        XCTAssertTrue(call.isSuccess)
        XCTAssertEqual(call.date, now)
        XCTAssertGreaterThanOrEqual(call.progress, 0)
        XCTAssertLessThanOrEqual(call.progress, 1)

        XCTAssertEqual(vm.getTaskItems().map(\.taskTodayDone), [true, false])
        let stats = vm.getTaskItems()[0].stats
        XCTAssertEqual(stats.successCount, 1)
        XCTAssertEqual(stats.failedCount, 0)
        XCTAssertEqual(stats.progressSamples, [call.progress], "La misma muestra que se envía")
        XCTAssertEqual(vm.getTaskItems()[1].stats, TaskStats(), "Las demás tareas no cambian")
        XCTAssertEqual(spy.count, 1)
        XCTAssertNil(vm.error)
        XCTAssertFalse(vm.isCompleting(t))
    }

    func testCompleteTaskNotAchievedCountsAsFailedAndStillMarksDone() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        await vm.completeTask(t, isSuccess: false)
        XCTAssertEqual(service.completeCalls.map(\.isSuccess), [false])
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertEqual(vm.getTaskItems()[0].stats.successCount, 0)
        XCTAssertEqual(vm.getTaskItems()[0].stats.failedCount, 1)
        XCTAssertEqual(vm.getTaskItems()[0].stats.progressSamples.count, 1)
    }

    func testCompleteTaskFailureMarksNothingAndSetsError() async {
        let spy = SyncSpy()
        let t = task("A", 8, 9)
        let vm = await viewModel([t], spy: spy)
        service.completeError = URLError(.timedOut)
        await vm.completeTask(t, isSuccess: true)
        XCTAssertEqual(service.completeCalls.count, 1)
        XCTAssertFalse(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertEqual(vm.getTaskItems()[0].stats, TaskStats())
        XCTAssertEqual(vm.error?.message, "No se pudo registrar el resultado de la tarea.")
        XCTAssertEqual(spy.count, 0)
        XCTAssertFalse(vm.isCompleting(t))
    }

    func testSecondCompleteWhileFirstIsInFlightDoesNothing() async {
        let spy = SyncSpy()
        let t = task("A", 8, 9)
        let vm = await viewModel([t], spy: spy)
        service.suspendCompletes = true
        let first = Task { await vm.completeTask(t, isSuccess: true) }
        await TestHelpers.waitUntil("complete en curso") { self.service.pendingCompleteCount == 1 }
        XCTAssertTrue(vm.isCompleting(t))
        XCTAssertEqual(vm.completingTaskIDs, [t.id])

        await vm.completeTask(t, isSuccess: false)
        XCTAssertEqual(service.completeCalls.count, 1, "El segundo registro no llega al servicio")

        service.resumeCompletes()
        await first.value
        XCTAssertFalse(vm.isCompleting(t))
        XCTAssertEqual(vm.getTaskItems()[0].stats.successCount, 1)
        XCTAssertEqual(vm.getTaskItems()[0].stats.failedCount, 0)
        XCTAssertEqual(spy.count, 1)
    }

    func testCompleteTaskFindsTaskByIdEvenIfCopyDiffers() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        var copy = t
        copy.stats.successCount = 40
        await vm.completeTask(copy, isSuccess: true)
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertEqual(vm.getTaskItems()[0].stats.successCount, 1, "Se incrementa el valor de la lista, no el de la copia")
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

    func testLoadDuringPendingEditKeepsEditedFieldsButServerProgress() async {
        // Mientras el PATCH de una edición está en curso llega una carga (p. ej. por la señal del
        // reloj): se conservan los campos editados, pero "hecha hoy" y las estadísticas vienen del
        // servidor, que puede tener registros más recientes que la copia del editor.
        let original = task("Desayunar", 8, 9, id: "t1")
        let vm = await loadedViewModel([original])
        service.suspendUpdates = true
        XCTAssertEqual(vm.updateTask(task("Desayuno tranquilo", 8, 9, id: "t1")), .added)
        await TestHelpers.waitUntil("update en curso") { self.service.pendingUpdateCount == 1 }

        var fresh = original
        fresh.taskTodayDone = true
        fresh.stats.successCount = 3
        service.fetchResult = .success([fresh])
        await vm.loadTasks()

        let item = vm.getTaskItems().first
        XCTAssertEqual(item?.name, "Desayuno tranquilo")
        XCTAssertEqual(item?.taskTodayDone, true)
        XCTAssertEqual(item?.stats.successCount, 3)
        service.resumeUpdates()
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().first?.name, "Desayuno tranquilo")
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
        await vm.completeTask(loaded, isSuccess: true)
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

        await vm.completeTask(new, isSuccess: true)
        XCTAssertEqual(spy.count, 2)

        await vm.completeTask(existing, isSuccess: false)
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

        service.completeError = MockError(message: "complete")
        await vm.completeTask(existing, isSuccess: false)
        XCTAssertEqual(spy.count, 0)

        service.deleteError = MockError(message: "delete")
        await vm.removeTask(existing)
        XCTAssertEqual(spy.count, 0)
    }

    func testSyncTokenIsReadFromPayload() {
        XCTAssertEqual(WatchConnectivityManager.tasksChangedToken(in: ["tasksChangedAt": 1234.5]), 1234.5)
        XCTAssertEqual(WatchConnectivityManager.tasksChangedToken(in: ["tasksChangedAt": 7]), 7)
        XCTAssertNil(WatchConnectivityManager.tasksChangedToken(in: ["event": "tasksChanged"]))
        XCTAssertNil(WatchConnectivityManager.tasksChangedToken(in: ["tasksChangedAt": "ayer"]))
        XCTAssertNil(WatchConnectivityManager.tasksChangedToken(in: [:]))
    }

    func testSyncTokenIsHandledOnlyIfNewerThanTheLastOne() {
        XCTAssertTrue(WatchConnectivityManager.shouldHandle(token: 100, lastHandled: nil))
        XCTAssertTrue(WatchConnectivityManager.shouldHandle(token: 100.5, lastHandled: 100))
        XCTAssertFalse(WatchConnectivityManager.shouldHandle(token: 100, lastHandled: 100),
                       "El mismo cambio por el otro canal (contexto + mensaje) no recarga dos veces")
        XCTAssertFalse(WatchConnectivityManager.shouldHandle(token: 99, lastHandled: 100),
                       "Un contexto antiguo entregado tarde no recarga")
    }

    // MARK: - Época de sesión (reset durante operaciones en curso)

    func testFailingSaveAfterResetPublishesNothing() async {
        let spy = SyncSpy()
        let vm = await viewModel([], spy: spy)
        service.suspendSaves = true
        service.saveError = MockError(message: "save")
        XCTAssertEqual(vm.addTask(task("Nueva", 8, 9)), .added)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        vm.reset()
        service.resumeSaves()
        await vm.pendingSave?.value
        XCTAssertNil(vm.error, "Sin alerta en la pantalla de login")
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(spy.count, 0)
    }

    func testSuccessfulSaveAfterResetDoesNotNotify() async {
        let spy = SyncSpy()
        let vm = await viewModel([], spy: spy)
        service.suspendSaves = true
        vm.addTask(task("Nueva", 8, 9))
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }
        vm.reset()
        service.resumeSaves()
        await vm.pendingSave?.value
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(spy.count, 0)
    }

    func testResetBeforeTheSaveStartsAlsoDiscardsItsResult() async {
        // La época se captura en `addTask`, no cuando empieza el `Task` del guardado.
        let vm = await loadedViewModel([])
        service.saveError = MockError(message: "save")
        vm.addTask(task("Nueva", 8, 9))
        vm.reset()
        await vm.pendingSave?.value
        XCTAssertNil(vm.error)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    func testCompleteAfterResetPublishesNothing() async {
        let spy = SyncSpy()
        let t = task("A", 8, 9)
        let vm = await viewModel([t], spy: spy)
        service.suspendCompletes = true
        service.completeError = MockError(message: "complete")
        let complete = Task { await vm.completeTask(t, isSuccess: true) }
        await TestHelpers.waitUntil("complete en curso") { self.service.pendingCompleteCount == 1 }
        vm.reset()
        service.resumeCompletes()
        await complete.value
        XCTAssertNil(vm.error)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertFalse(vm.isCompleting(t))
        XCTAssertEqual(spy.count, 0)
    }

    func testRemoveAfterResetPublishesNothing() async {
        let spy = SyncSpy()
        let a = task("A", 8, 9)
        let vm = await viewModel([a], spy: spy)
        service.suspendDeletes = true
        service.deleteError = MockError(message: "delete")
        let remove = Task { await vm.removeTask(a) }
        await TestHelpers.waitUntil("delete en curso") { self.service.pendingDeleteCount == 1 }
        vm.reset()
        service.resumeDeletes()
        await remove.value
        XCTAssertNil(vm.error)
        XCTAssertEqual(spy.count, 0)
    }

    func testRequestHelpAfterResetPublishesNothing() async {
        // `recordHelp` no se suspende en el mock: el reset se hace desde el reloj inyectado,
        // que `requestHelp` consulta después de capturar la época y antes de la llamada.
        let spy = SyncSpy()
        let t = task("A", 8, 9)
        service.fetchResult = .success([t])
        var resetOnNextNow = false
        weak var weakVM: TaskViewModel?
        let vm = TaskViewModel(taskService: service, now: { [unowned self] in
            if resetOnNextNow {
                resetOnNextNow = false
                weakVM?.reset()
            }
            return self.now
        }, syncNotifier: spy)
        weakVM = vm
        await vm.loadTasks()
        service.recordHelpError = MockError(message: "help")
        resetOnNextNow = true
        await vm.requestHelp(task: t)
        XCTAssertEqual(service.recordHelpCalls.count, 1)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
        XCTAssertEqual(spy.count, 0)
    }

    // MARK: - Carga con un alta optimista pendiente

    func testLoadDuringPendingSaveKeepsTheOptimisticTask() async {
        let existing = task("Existente", 10, 11)
        let vm = await loadedViewModel([existing])
        service.suspendSaves = true
        let new = task("Nueva", 8, 9)
        vm.addTask(new)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        service.fetchResult = .success([])
        await vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Nueva"], "La carga no pierde el alta pendiente")

        service.fetchResult = .success([existing])
        await vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Nueva", "Existente"], "Ordenada por hora de inicio")

        service.resumeSaves()
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Nueva", "Existente"])
        XCTAssertNil(vm.error)

        // Con el guardado terminado ya no se añade: manda lo que devuelve el servidor.
        await vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Existente"])
    }

    func testLoadDoesNotDuplicateAPendingTaskTheServerAlreadyReturns() async {
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        let new = task("Nueva", 8, 9)
        vm.addTask(new)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }
        service.fetchResult = .success([new])
        await vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems().map(\.id), [new.id])
        service.resumeSaves()
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().map(\.id), [new.id])
    }

    func testLoadDuringPendingSaveThatFailsRemovesTheTask() async {
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        service.saveError = MockError(message: "save")
        vm.addTask(task("Nueva", 8, 9))
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        service.fetchResult = .success([])
        await vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Nueva"])

        service.resumeSaves()
        await vm.pendingSave?.value
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(vm.error?.message, "No se pudo guardar la tarea. Se ha deshecho el cambio.")

        await vm.loadTasks()
        XCTAssertTrue(vm.getTaskItems().isEmpty, "Una tarea retirada no vuelve en la siguiente carga")
    }

    // MARK: - Carga obsoleta frente a cambios confirmados (LOT 8)

    /// Espera a que la carga haya repetido la petición (la anterior era obsoleta).
    private func waitForRefetch(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        await TestHelpers.waitUntil("nueva petición de la carga", file: file, line: line) {
            self.service.fetchCallCount == count && self.service.pendingFetchCount == 1
        }
    }

    func testCompleteConfirmedDuringALoadIsNotUndoneByTheStaleSnapshot() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        service.suspendFetches = true
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }

        await vm.completeTask(t, isSuccess: true)
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone)

        // La respuesta pedida antes del registro llega después: no se aplica, se pide otra.
        service.resumeFirstFetch()
        await waitForRefetch(3)
        XCTAssertTrue(vm.getTaskItems()[0].taskTodayDone, "La foto obsoleta no desmarca la tarea")
        XCTAssertTrue(vm.isLoading)

        var fresh = t
        fresh.taskTodayDone = true
        fresh.stats.successCount = 1
        service.fetchResult = .success([fresh])
        service.resumeFetches()
        await load.value
        XCTAssertEqual(vm.getTaskItems().map(\.taskTodayDone), [true])
        XCTAssertEqual(vm.getTaskItems()[0].stats.successCount, 1)
        XCTAssertFalse(vm.isLoading)
        XCTAssertEqual(service.fetchCallCount, 3)
    }

    func testRemoveConfirmedDuringALoadDoesNotBringTheTaskBack() async {
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = await loadedViewModel([a, b])
        service.suspendFetches = true
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }

        await vm.removeTask(a)
        XCTAssertEqual(vm.getTaskItems(), [b])

        service.resumeFirstFetch()  // todavía [a, b]
        await waitForRefetch(3)
        XCTAssertEqual(vm.getTaskItems(), [b], "La fila borrada no reaparece")

        service.fetchResult = .success([b])
        service.resumeFetches()
        await load.value
        XCTAssertEqual(vm.getTaskItems(), [b])
        XCTAssertFalse(vm.isLoading)
    }

    func testSaveConfirmedDuringALoadKeepsTheNewTask() async {
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        let new = task("Nueva", 8, 9)
        vm.addTask(new)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        service.suspendFetches = true
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }

        // El guardado termina (ya no es un alta pendiente) antes de que llegue la foto sin ella.
        service.resumeSaves()
        await vm.pendingSave?.value
        service.resumeFirstFetch()  // todavía []
        await waitForRefetch(3)
        XCTAssertEqual(vm.getTaskItems(), [new], "La tarea guardada no desaparece")

        service.fetchResult = .success([new])
        service.resumeFetches()
        await load.value
        XCTAssertEqual(vm.getTaskItems(), [new])
        XCTAssertNil(vm.error)
        XCTAssertFalse(vm.isLoading)
    }

    func testHelpConfirmedDuringALoadIsNotUndoneByTheStaleSnapshot() async {
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        service.suspendFetches = true
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }

        await vm.requestHelp(task: t)
        service.resumeFirstFetch()
        await waitForRefetch(3)
        XCTAssertEqual(vm.getTaskItems()[0].stats.helpCount, 1)

        service.resumeFetches()
        await load.value
        XCTAssertEqual(service.fetchCallCount, 3)
    }

    func testLoadRetriesAreBoundedAndTheLastSnapshotIsAppliedWithPendingTasks() async {
        // Cambios confirmados durante cada intento: tras `maxLoadAttempts` se aplica la última
        // respuesta (con las altas pendientes) y la carga termina.
        let t = task("A", 8, 9)
        let vm = await loadedViewModel([t])
        service.suspendSaves = true
        let pending = task("Pendiente", 12, 13)
        vm.addTask(pending)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        service.suspendFetches = true
        let load = Task { await vm.loadTasks() }
        let attempts = TaskViewModel.maxLoadAttempts
        for attempt in 1...attempts {
            await waitForRefetch(1 + attempt)
            await vm.requestHelp(task: t)
            service.resumeFirstFetch()
        }
        await load.value
        XCTAssertEqual(service.fetchCallCount, 1 + attempts, "Sin más reintentos")
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["A", "Pendiente"])
        XCTAssertFalse(vm.isLoading)

        service.resumeSaves()
        await vm.pendingSave?.value
    }

    func testLoadWithoutConcurrentChangesFetchesOnce() async {
        let vm = await loadedViewModel([task("A", 8, 9)])
        XCTAssertEqual(service.fetchCallCount, 1)
        await vm.completeTask(vm.getTaskItems()[0], isSuccess: true)
        await vm.loadTasks()
        XCTAssertEqual(service.fetchCallCount, 2, "Un cambio anterior a la carga no la repite")
    }

    // MARK: - Tarea borrada en el otro dispositivo (LOT 8)

    func testCompleteOnATaskDeletedElsewhereRemovesItAndDoesNotNotify() async {
        let spy = SyncSpy()
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = await viewModel([a, b], spy: spy)
        service.completeError = TaskServiceError.taskNotFound
        await vm.completeTask(a, isSuccess: true)
        XCTAssertEqual(vm.getTaskItems(), [b])
        XCTAssertEqual(vm.error?.message, "Esta tarea ya no existe (se eliminó en otro dispositivo).")
        XCTAssertEqual(spy.count, 0)
        XCTAssertFalse(vm.isCompleting(a))
    }

    func testRequestHelpOnATaskDeletedElsewhereRemovesItAndDoesNotNotify() async {
        let spy = SyncSpy()
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = await viewModel([a, b], spy: spy)
        service.recordHelpError = TaskServiceError.taskNotFound
        await vm.requestHelp(task: b)
        XCTAssertEqual(vm.getTaskItems(), [a])
        XCTAssertEqual(vm.error?.message, TaskViewModel.taskNotFoundMessage)
        XCTAssertEqual(spy.count, 0)
    }

    func testTaskNotFoundInvalidatesAStaleLoad() async {
        let a = task("A", 8, 9)
        let vm = await loadedViewModel([a])
        service.suspendFetches = true
        let load = Task { await vm.loadTasks() }
        await TestHelpers.waitUntil("fetch en curso") { self.service.pendingFetchCount == 1 }
        service.completeError = TaskServiceError.taskNotFound
        await vm.completeTask(a, isSuccess: true)
        service.resumeFirstFetch()  // todavía [a]
        await waitForRefetch(3)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        service.fetchResult = .success([])
        service.resumeFetches()
        await load.value
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    func testDeletedTaskEndToEndSendsNoPatchAndRemovesTheTask() async throws {
        let auth = MockAuthService(currentUserID: "uid-123")
        let vm = TaskViewModel(taskService: FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession()),
                               now: { [unowned self] in self.now })
        let nine = TestHelpers.timeOfDay(9, 0).timeIntervalSince1970
        StubURLProtocol.handler = { request in
            request.url?.path.hasSuffix("/name.json") == true
                ? .json("null")
                : .json(#"{"-Na":{"imageData":"AQID","name":"A","startDate":\#(nine),"endDate":\#(nine + 1800),"avgColorData":"BAU="}}"#)
        }
        await vm.loadTasks()
        let loaded = try XCTUnwrap(vm.getTaskItems().first)
        await vm.completeTask(loaded, isSuccess: true)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(vm.error?.message, TaskViewModel.taskNotFoundMessage)
        XCTAssertEqual(StubURLProtocol.recordedRequests.map(\.method), ["GET", "GET"], "Ningún PATCH")
    }

    // MARK: - Reloj único en completeTask (LOT 8)

    func testCompleteTaskProgressUsesTheInjectedClock() async throws {
        let t = task("A", 8, 10)
        let vm = await loadedViewModel([t])
        now = TestHelpers.clock(9, 30)
        await vm.completeTask(t, isSuccess: true)
        let call = try XCTUnwrap(service.completeCalls.first)
        XCTAssertEqual(call.progress, 0.75, accuracy: 0.0001)
        XCTAssertEqual(call.date, now)
    }

    func testCalculateTimePercentageWithAnExplicitNow() {
        let start = TestHelpers.timeOfDay(8, 0), end = TestHelpers.timeOfDay(10, 0)
        XCTAssertEqual(calculateTimePercentage(initial: start, end: end, now: TestHelpers.clock(8, 30)), 0.25, accuracy: 0.0001)
        XCTAssertEqual(calculateTimePercentage(initial: start, end: end, now: TestHelpers.clock(7, 0)), 0)
        XCTAssertEqual(calculateTimePercentage(initial: start, end: end, now: TestHelpers.clock(11, 0)), 1)
    }

    // MARK: - Doble borrado (LOT 8)

    func testSecondRemoveWhileTheFirstIsInFlightSendsOneDelete() async {
        let a = task("A", 8, 9), b = task("B", 10, 11)
        let vm = await loadedViewModel([a, b])
        service.suspendDeletes = true
        let first = Task { await vm.removeTask(a) }
        await TestHelpers.waitUntil("delete en curso") { self.service.pendingDeleteCount == 1 }
        XCTAssertTrue(vm.isDeleting(a))
        XCTAssertFalse(vm.isDeleting(b))
        XCTAssertEqual(vm.deletingTaskIDs, [a.id])

        await vm.removeTask(a)
        XCTAssertEqual(service.deletedIDs, [a.id], "El segundo toque no llega al servicio")

        service.resumeDeletes()
        await first.value
        XCTAssertFalse(vm.isDeleting(a))
        XCTAssertEqual(vm.getTaskItems(), [b])
        XCTAssertEqual(service.deletedIDs, [a.id])
    }

    func testFailedRemoveReleasesTheDeletingGuard() async {
        let a = task("A", 8, 9)
        let vm = await loadedViewModel([a])
        service.deleteError = MockError(message: "red")
        await vm.removeTask(a)
        XCTAssertFalse(vm.isDeleting(a))
        service.deleteError = nil
        await vm.removeTask(a)
        XCTAssertEqual(service.deletedIDs, [a.id, a.id], "Se puede reintentar tras un fallo")
        XCTAssertTrue(vm.getTaskItems().isEmpty)
    }

    // MARK: - Borrado tras un guardado fallido

    func testRemoveAfterFailedSaveSendsNoDeleteAndKeepsTheSaveError() async {
        let spy = SyncSpy()
        let vm = await viewModel([], spy: spy)
        service.suspendSaves = true
        service.saveError = MockError(message: "save")
        let new = task("Nueva", 8, 9)
        vm.addTask(new)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        let remove = Task { await vm.removeTask(new) }
        for _ in 0..<20 { await Task.yield() }
        service.resumeSaves()
        await remove.value

        XCTAssertTrue(service.deletedIDs.isEmpty, "No hay nada que borrar en el servidor")
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(vm.error?.message, "No se pudo guardar la tarea. Se ha deshecho el cambio.")
        XCTAssertEqual(spy.count, 0)
    }

    // MARK: - updateTask

    func testUpdateTaskSuccessPersistsAndNotifiesSyncOnce() async {
        let spy = SyncSpy()
        let stats = TaskStats(successCount: 2, failedCount: 0, helpCount: 1, progressSamples: [0.4, 0.8])
        let original = PictoTask(id: "id-1", name: "Original",
                                 startDate: TestHelpers.timeOfDay(8, 0),
                                 endDate: TestHelpers.timeOfDay(9, 0),
                                 taskTodayDone: true, stats: stats)
        let vm = await viewModel([original], spy: spy)

        let edited = PictoTask(id: "id-1", name: "Editada",
                               startDate: TestHelpers.timeOfDay(10, 0),
                               endDate: TestHelpers.timeOfDay(11, 0))
        XCTAssertEqual(vm.updateTask(edited), .added)
        await vm.pendingSave?.value

        XCTAssertEqual(service.updatedTasks.count, 1)
        XCTAssertEqual(service.updatedTasks.first?.name, "Editada")
        XCTAssertEqual(service.updatedTasks.first?.taskTodayDone, true)
        XCTAssertEqual(service.updatedTasks.first?.stats, stats)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Editada"])
        XCTAssertEqual(spy.count, 1)
        XCTAssertNil(vm.error)
    }

    func testUpdateTaskFailureRestoresPreviousVersionAndSetsError() async {
        let spy = SyncSpy()
        let original = task("Original", 8, 9, id: "id-1")
        let other = task("Otra", 10, 11, id: "id-2")
        let vm = await viewModel([original, other], spy: spy)

        service.suspendUpdates = true
        service.updateError = TaskServiceError.http(statusCode: 500)
        let edited = task("Editada", 12, 13, id: "id-1")
        XCTAssertEqual(vm.updateTask(edited), .added)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Otra", "Editada"])
        await TestHelpers.waitUntil("update en curso") { self.service.pendingUpdateCount == 1 }

        service.resumeUpdates()
        await vm.pendingSave?.value

        XCTAssertEqual(vm.getTaskItems(), [original, other])
        XCTAssertEqual(vm.error?.message, "No se pudo guardar el cambio. Se ha deshecho.")
        XCTAssertEqual(spy.count, 0)
    }

    func testLoadDuringPendingUpdateKeepsEditedVersion() async {
        let original = task("Original", 10, 11, id: "id-1")
        let other = task("Otra", 8, 9, id: "id-2")
        let vm = await loadedViewModel([other, original])

        service.suspendUpdates = true
        let edited = task("Editada", 6, 7, id: "id-1")
        XCTAssertEqual(vm.updateTask(edited), .added)
        await TestHelpers.waitUntil("update en curso") { self.service.pendingUpdateCount == 1 }

        service.fetchResult = .success([other, original])
        await vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems().map(\.id), ["id-1", "id-2"])
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Editada", "Otra"])

        service.resumeUpdates()
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Editada", "Otra"])
        XCTAssertNil(vm.error)
    }

    func testRemoveTaskWaitsForPendingUpdate() async {
        let original = task("Original", 8, 9, id: "id-1")
        let vm = await loadedViewModel([original])

        service.suspendUpdates = true
        let edited = task("Editada", 9, 10, id: "id-1")
        XCTAssertEqual(vm.updateTask(edited), .added)
        await TestHelpers.waitUntil("update en curso") { self.service.pendingUpdateCount == 1 }

        let removal = Task { await vm.removeTask(edited) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(service.deletedIDs.isEmpty, "no hay DELETE mientras el PATCH sigue en curso")

        service.resumeUpdates()
        await removal.value
        XCTAssertEqual(service.deletedIDs, ["id-1"])
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
    }

    func testFailingUpdateAfterResetPublishesNothingAndDoesNotNotify() async {
        let spy = SyncSpy()
        let original = task("Original", 8, 9, id: "id-1")
        let vm = await viewModel([original], spy: spy)

        service.suspendUpdates = true
        service.updateError = MockError(message: "update")
        XCTAssertEqual(vm.updateTask(task("Editada", 9, 10, id: "id-1")), .added)
        await TestHelpers.waitUntil("update en curso") { self.service.pendingUpdateCount == 1 }

        vm.reset()
        service.resumeUpdates()
        await vm.pendingSave?.value

        XCTAssertNil(vm.error)
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(spy.count, 0)
    }

    func testConsecutiveUpdatesFirstFailsSecondSucceedsKeepsSecondAndSetsError() async {
        let spy = SyncSpy()
        let t0 = task("T0", 8, 9, id: "id-1")
        let vm = await viewModel([t0], spy: spy)

        service.suspendUpdates = true
        service.updateError = TaskServiceError.http(statusCode: 500)
        let t1 = task("T1", 9, 10, id: "id-1")
        let t2 = task("T2", 10, 11, id: "id-1")
        XCTAssertEqual(vm.updateTask(t1), .added)
        await TestHelpers.waitUntil("primer update en curso") { self.service.pendingUpdateCount == 1 }

        XCTAssertEqual(vm.updateTask(t2), .added)
        let lastSave = vm.pendingSave

        service.resumeFirstUpdate()
        await TestHelpers.waitUntil("segundo update en curso") { self.service.pendingUpdateCount == 1 }
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["T2"], "Un fallo antiguo no pisa una edición más reciente")
        XCTAssertNotNil(vm.error)

        service.updateError = nil
        service.resumeUpdates()
        await lastSave?.value

        XCTAssertEqual(vm.getTaskItems().map(\.name), ["T2"])
        XCTAssertEqual(service.updatedTasks.map(\.name), ["T1", "T2"])
        XCTAssertEqual(spy.count, 1)

        // Comprueba que la versión confirmada final es T2 haciendo fallar una edición posterior.
        service.suspendUpdates = false
        service.updateError = TaskServiceError.http(statusCode: 500)
        XCTAssertEqual(vm.updateTask(task("T3", 11, 12, id: "id-1")), .added)
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["T2"])
        XCTAssertEqual(vm.getTaskItems().first?.startDate, t2.startDate)
        XCTAssertEqual(vm.getTaskItems().first?.endDate, t2.endDate)
    }

    func testConsecutiveUpdatesBothFailRestoresConfirmedVersion() async {
        let t0 = PictoTask(id: "id-1", imageData: Data([1]), name: "T0",
                           startDate: TestHelpers.timeOfDay(8, 0),
                           endDate: TestHelpers.timeOfDay(9, 0),
                           avgColorData: Data([2]))
        let vm = await loadedViewModel([t0])

        service.suspendUpdates = true
        service.updateError = TaskServiceError.http(statusCode: 500)
        let t1 = PictoTask(id: "id-1", imageData: Data([3]), name: "T1",
                           startDate: TestHelpers.timeOfDay(9, 0),
                           endDate: TestHelpers.timeOfDay(10, 0),
                           avgColorData: Data([4]))
        let t2 = PictoTask(id: "id-1", imageData: Data([5]), name: "T2",
                           startDate: TestHelpers.timeOfDay(10, 0),
                           endDate: TestHelpers.timeOfDay(11, 0),
                           avgColorData: Data([6]))

        XCTAssertEqual(vm.updateTask(t1), .added)
        await TestHelpers.waitUntil("primer update en curso") { self.service.pendingUpdateCount == 1 }
        XCTAssertEqual(vm.updateTask(t2), .added)
        let lastSave = vm.pendingSave

        service.resumeFirstUpdate()
        await TestHelpers.waitUntil("segundo update en curso") { self.service.pendingUpdateCount == 1 }
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["T2"])

        service.resumeUpdates()
        await lastSave?.value

        XCTAssertEqual(vm.getTaskItems(), [t0])
        XCTAssertEqual(vm.error?.message, "No se pudo guardar el cambio. Se ha deshecho.")
    }

    func testFailedUpdateAfterServerProgressKeepsDoneAndStats() async throws {
        let t0 = task("T0", 8, 9, id: "id-1")
        let vm = await loadedViewModel([t0])

        service.suspendUpdates = true
        service.updateError = TaskServiceError.http(statusCode: 500)
        XCTAssertEqual(vm.updateTask(task("T1", 10, 11, id: "id-1")), .added)
        await TestHelpers.waitUntil("update en curso") { self.service.pendingUpdateCount == 1 }

        var fresh = t0
        fresh.taskTodayDone = true
        fresh.stats.successCount = 3
        service.fetchResult = .success([fresh])
        await vm.loadTasks()

        service.resumeUpdates()
        await vm.pendingSave?.value

        let item = try XCTUnwrap(vm.getTaskItems().first)
        XCTAssertEqual(item.name, "T0")
        XCTAssertEqual(item.startDate, t0.startDate)
        XCTAssertEqual(item.endDate, t0.endDate)
        XCTAssertTrue(item.taskTodayDone)
        XCTAssertEqual(item.stats.successCount, 3)
        XCTAssertEqual(vm.error?.message, "No se pudo guardar el cambio. Se ha deshecho.")
    }

    func testRemoveTaskWaitsForChainedUpdatesBeforeDelete() async {
        let t0 = task("T0", 8, 9, id: "id-1")
        let vm = await loadedViewModel([t0])

        service.suspendUpdates = true
        XCTAssertEqual(vm.updateTask(task("T1", 9, 10, id: "id-1")), .added)
        await TestHelpers.waitUntil("primer update en curso") { self.service.pendingUpdateCount == 1 }

        XCTAssertEqual(vm.updateTask(task("T2", 10, 11, id: "id-1")), .added)
        let removal = Task { await vm.removeTask(t0) }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(service.deletedIDs.isEmpty)

        service.resumeFirstUpdate()
        await TestHelpers.waitUntil("segundo update en curso") { self.service.pendingUpdateCount == 1 }
        XCTAssertTrue(service.deletedIDs.isEmpty)

        service.resumeUpdates()
        await removal.value

        XCTAssertEqual(service.callLog, ["fetch", "update:id-1:T1", "update:id-1:T2", "delete:id-1"])
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
    }

    func testCompleteTaskWaitsForEditChainedDuringWait() async {
        let t0 = task("T0", 8, 9, id: "id-1")
        let vm = await loadedViewModel([t0])

        service.suspendUpdates = true
        XCTAssertEqual(vm.updateTask(task("T1", 9, 10, id: "id-1")), .added)
        await TestHelpers.waitUntil("primer update en curso") { self.service.pendingUpdateCount == 1 }

        let complete = Task { await vm.completeTask(t0, isSuccess: true) }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(service.completeCalls.isEmpty)

        XCTAssertEqual(vm.updateTask(task("T2", 10, 11, id: "id-1")), .added)
        service.resumeFirstUpdate()
        await TestHelpers.waitUntil("segundo update en curso") { self.service.pendingUpdateCount == 1 }
        XCTAssertTrue(service.completeCalls.isEmpty)

        service.resumeUpdates()
        await complete.value

        XCTAssertEqual(service.callLog, ["fetch", "update:id-1:T1", "update:id-1:T2", "complete:id-1"])
        XCTAssertTrue(vm.getTaskItems().first?.taskTodayDone == true)
    }

    func testUpdateTaskWhileDeletingReturnsNotFoundAndSendsNoPatch() async {
        let t0 = task("T0", 8, 9, id: "id-1")
        let vm = await loadedViewModel([t0])

        service.suspendDeletes = true
        let removal = Task { await vm.removeTask(t0) }
        await TestHelpers.waitUntil("delete en curso") { self.service.pendingDeleteCount == 1 }
        XCTAssertTrue(vm.isDeleting(t0))

        XCTAssertEqual(vm.updateTask(task("Editada", 10, 11, id: "id-1")), .notFound)
        XCTAssertTrue(service.updatedTasks.isEmpty)
        XCTAssertEqual(vm.getTaskItems(), [t0])

        service.resumeDeletes()
        await removal.value
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertTrue(service.updatedTasks.isEmpty)
    }

    func testUpdateTaskOnTaskDeletedElsewhereRemovesTaskAndSetsNotFoundMessage() async {
        let spy = SyncSpy()
        let a = task("A", 8, 9, id: "id-1"), b = task("B", 10, 11, id: "id-2")
        let vm = await viewModel([a, b], spy: spy)

        service.updateError = TaskServiceError.taskNotFound
        XCTAssertEqual(vm.updateTask(task("Editada", 9, 10, id: "id-1")), .added)
        await vm.pendingSave?.value

        XCTAssertEqual(vm.getTaskItems(), [b])
        XCTAssertEqual(vm.error?.message, TaskViewModel.taskNotFoundMessage)
        XCTAssertEqual(spy.count, 0)
    }

    func testFailedAddWithChainedEditRemovesTaskAndSkipsPatch() async {
        let vm = await loadedViewModel([])
        service.suspendSaves = true
        service.saveError = TaskServiceError.http(statusCode: 500)
        let t0 = task("T0", 8, 9, id: "id-1")
        XCTAssertEqual(vm.addTask(t0), .added)
        await TestHelpers.waitUntil("save en curso") { self.service.pendingSaveCount == 1 }

        XCTAssertEqual(vm.updateTask(task("T1", 9, 10, id: "id-1")), .added)
        let lastSave = vm.pendingSave

        service.resumeSaves()
        await lastSave?.value

        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertTrue(service.updatedTasks.isEmpty)
        XCTAssertEqual(vm.error?.message, "No se pudo guardar la tarea. Se ha deshecho el cambio.")
    }
}

@MainActor
private final class SyncSpy: TaskSyncNotifying {
    var count = 0

    func notifyTasksChanged() {
        count += 1
    }
}
