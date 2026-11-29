import XCTest
@testable import WatchTFM

/// Tests de la lógica local de `TaskViewModel`, con `MockTaskService` (sin Firebase ni red)
/// y un reloj inyectado para la tarea actual / siguiente.
@MainActor
final class TaskViewModelTests: XCTestCase {

    private var service: MockTaskService!
    private var vm: TaskViewModel!
    /// Hora que devuelve el reloj inyectado.
    private var now = TestHelpers.clock(12, 0)

    private func t(_ h: Int, _ m: Int, _ s: Int = 0) -> Date { TestHelpers.timeOfDay(h, m, s) }
    private func make(_ name: String, _ start: Date, _ end: Date) -> PictoTask {
        TestHelpers.makeTask(name, from: start, to: end)
    }

    override func setUp() {
        super.setUp()
        now = TestHelpers.clock(12, 0)
        service = MockTaskService()
        vm = TaskViewModel(taskService: service, now: { [unowned self] in self.now })
    }

    override func tearDown() {
        vm = nil
        service = nil
        super.tearDown()
    }

    // MARK: - Estado inicial

    func testInitHasNoTasksIsNotLoadingAndDoesNotFetch() {
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(vm.getTotalTasks(), 0)
        XCTAssertFalse(vm.isLoading)
        XCTAssertNil(vm.error)
        XCTAssertEqual(service.fetchCallCount, 0, "init no carga")
    }

    // MARK: - addTask: orden

    func testAddTaskKeepsTasksSortedByStartDate() {
        XCTAssertEqual(vm.addTask(make("C", t(12, 0), t(13, 0))), .added)
        XCTAssertEqual(vm.addTask(make("A", t(8, 0), t(9, 0))), .added)
        XCTAssertEqual(vm.addTask(make("B", t(10, 0), t(11, 0))), .added)
        XCTAssertEqual(vm.addTask(make("D", t(20, 0), t(21, 0))), .added)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["A", "B", "C", "D"])
        XCTAssertEqual(vm.getTotalTasks(), 4)
    }

    // MARK: - addTask: solapamientos

    func testOverlapReturnsExistingTaskNameAndDoesNotAdd() {
        vm.addTask(make("Desayuno", t(8, 0), t(9, 0)))
        XCTAssertEqual(vm.addTask(make("Ducha", t(8, 30), t(9, 30))), .overlaps(taskName: "Desayuno"))
        XCTAssertEqual(vm.getTotalTasks(), 1)
    }

    func testOverlapWhenNewTaskContainsExisting() {
        vm.addTask(make("Corta", t(10, 0), t(10, 15)))
        XCTAssertEqual(vm.addTask(make("Larga", t(9, 0), t(12, 0))), .overlaps(taskName: "Corta"))
    }

    func testOverlapWhenNewTaskIsInsideExisting() {
        vm.addTask(make("Larga", t(9, 0), t(12, 0)))
        XCTAssertEqual(vm.addTask(make("Corta", t(10, 0), t(10, 15))), .overlaps(taskName: "Larga"))
    }

    func testTouchingBoundariesAreAllowed() {
        // Bug 2 corregido: comparación estricta, las tareas contiguas no se solapan.
        vm.addTask(make("Primera", t(8, 0), t(9, 0)))
        XCTAssertEqual(vm.addTask(make("Segunda", t(9, 0), t(10, 0))), .added)
        XCTAssertEqual(vm.addTask(make("Anterior", t(7, 0), t(8, 0))), .added)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Anterior", "Primera", "Segunda"])
    }

    func testOverlapByOneSecondIsRejected() {
        vm.addTask(make("Primera", t(8, 0), t(9, 0)))
        XCTAssertEqual(vm.addTask(make("Segunda", t(8, 59, 59), t(10, 0))), .overlaps(taskName: "Primera"))
    }

    func testAdjacentByOneSecondIsNotOverlap() {
        vm.addTask(make("Primera", t(8, 0), t(9, 0)))
        XCTAssertEqual(vm.addTask(make("Segunda", t(9, 0, 1), t(10, 0))), .added)
        XCTAssertEqual(vm.getTotalTasks(), 2)
    }

    func testOverlapReportsFirstConflictInListOrder() {
        vm.addTask(make("A", t(8, 0), t(9, 0)))
        vm.addTask(make("B", t(10, 0), t(11, 0)))
        XCTAssertEqual(vm.addTask(make("X", t(8, 30), t(10, 30))), .overlaps(taskName: "A"))
    }

    func testIdenticalTaskIsRejectedAsOverlap() {
        let task = make("A", t(8, 0), t(9, 0))
        vm.addTask(task)
        XCTAssertEqual(vm.addTask(task), .overlaps(taskName: "A"))
    }

    func testOverlapComparesTimeOfDayIgnoringTheDate() {
        // Una tarea con fecha real se compara por hora del día con las normalizadas.
        vm.addTask(make("Normalizada", t(8, 0), t(9, 0)))
        let real = make("Real", TestHelpers.clock(8, 30), TestHelpers.clock(9, 30))
        XCTAssertEqual(vm.addTask(real), .overlaps(taskName: "Normalizada"))
    }

    func testTaskWithEndBeforeOrEqualToStartIsRejected() {
        // Bug 2 corregido: el ViewModel valida el intervalo.
        XCTAssertEqual(vm.addTask(make("Al revés", t(10, 0), t(9, 0))), .invalidTimeRange)
        XCTAssertEqual(vm.addTask(make("Vacía", t(10, 0), t(10, 0))), .invalidTimeRange)
        XCTAssertEqual(vm.getTotalTasks(), 0)
        XCTAssertTrue(service.savedTasks.isEmpty)
    }

    // MARK: - updateTask: validación y reemplazo optimista

    func testUpdateTaskUnknownIdReturnsNotFound() {
        vm.addTask(make("Existente", t(8, 0), t(9, 0)))
        let unknown = PictoTask(id: "desconocido", name: "Nueva", startDate: t(10, 0), endDate: t(11, 0))
        XCTAssertEqual(vm.updateTask(unknown), .notFound)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Existente"])
        XCTAssertTrue(service.updatedTasks.isEmpty)
    }

    func testUpdateTaskWithInvalidRangeIsRejected() {
        let original = make("Desayuno", t(8, 0), t(9, 0))
        vm.addTask(original)
        let reversed = PictoTask(id: original.id, name: "Desayuno", startDate: t(10, 0), endDate: t(9, 0))
        let empty = PictoTask(id: original.id, name: "Desayuno", startDate: t(9, 0), endDate: t(9, 0))

        XCTAssertEqual(vm.updateTask(reversed), .invalidTimeRange)
        XCTAssertEqual(vm.updateTask(empty), .invalidTimeRange)
        XCTAssertEqual(vm.getTaskItems(), [original])
        XCTAssertTrue(service.updatedTasks.isEmpty)
    }

    func testUpdateTaskOverlappingAnotherTaskReturnsOverlaps() {
        let first = make("Desayuno", t(8, 0), t(9, 0))
        let second = make("Comida", t(13, 0), t(14, 0))
        vm.addTask(first)
        vm.addTask(second)

        let overlapping = PictoTask(id: first.id, name: "Desayuno", startDate: t(12, 30), endDate: t(13, 30))
        XCTAssertEqual(vm.updateTask(overlapping), .overlaps(taskName: "Comida"))
        XCTAssertEqual(vm.getTaskItems(), [first, second])
        XCTAssertTrue(service.updatedTasks.isEmpty)
    }

    func testUpdateTaskOverlappingOnlyWithItselfIsAccepted() {
        let task = make("Desayuno", t(8, 0), t(9, 0))
        vm.addTask(task)

        let shifted = PictoTask(id: task.id, name: "Desayuno largo", startDate: t(8, 15), endDate: t(9, 30))
        XCTAssertEqual(vm.updateTask(shifted), .added)
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["Desayuno largo"])
        XCTAssertEqual(vm.getTaskItems().first?.startDate, t(8, 15))
        XCTAssertEqual(vm.getTaskItems().first?.endDate, t(9, 30))
    }

    func testUpdateTaskOptimisticReplaceKeepsDoneAndStatsAndResorts() {
        let stats = TaskStats(successCount: 3, failedCount: 1, helpCount: 2, progressSamples: [0.25, 0.75])
        let first = PictoTask(id: "id-1", imageData: Data([1]), name: "Desayuno",
                              startDate: t(8, 0), endDate: t(9, 0), avgColorData: Data([2]),
                              taskTodayDone: true, stats: stats)
        let second = make("Comida", t(13, 0), t(14, 0))
        vm.addTask(first)
        vm.addTask(second)

        let edited = PictoTask(id: "id-1", imageData: Data([9]), name: "Merienda",
                               startDate: t(17, 0), endDate: t(18, 0), avgColorData: Data([8]),
                               taskTodayDone: false, stats: TaskStats())
        XCTAssertEqual(vm.updateTask(edited), .added)

        XCTAssertEqual(vm.getTaskItems().map(\.id), [second.id, "id-1"])
        let updated = vm.getTaskItems()[1]
        XCTAssertEqual(updated.name, "Merienda")
        XCTAssertEqual(updated.imageData, Data([9]).base64EncodedString())
        XCTAssertTrue(updated.taskTodayDone)
        XCTAssertEqual(updated.stats, stats)
    }

    // MARK: - Consultas

    func testAlphabeticalOrderIsCaseInsensitiveAndDoesNotMutate() {
        vm.addTask(make("cepillarse", t(8, 0), t(8, 10)))
        vm.addTask(make("Bañarse", t(9, 0), t(9, 10)))
        vm.addTask(make("almorzar", t(10, 0), t(10, 10)))
        XCTAssertEqual(vm.getAlphabeticalTaskItems().map(\.name), ["almorzar", "Bañarse", "cepillarse"])
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["cepillarse", "Bañarse", "almorzar"])
    }

    func testGetTaskIndex() {
        let a = make("A", t(8, 0), t(9, 0))
        let b = make("B", t(10, 0), t(11, 0))
        vm.addTask(b); vm.addTask(a)
        XCTAssertEqual(vm.getTaskIndex(task: a), 0)
        XCTAssertEqual(vm.getTaskIndex(task: b), 1)
        XCTAssertNil(vm.getTaskIndex(task: make("Z", t(1, 0), t(2, 0))))
    }

    func testGetTaskIndexFindsCopyWithDifferentTaskTodayDone() {
        // Bug 3 corregido: la búsqueda es por id, no por igualdad completa.
        let a = make("A", t(8, 0), t(9, 0))
        vm.addTask(a)
        var done = a
        done.taskTodayDone = true
        XCTAssertEqual(vm.getTaskIndex(task: done), 0)
    }

    // MARK: - Tarea actual / siguiente (reloj inyectado)

    func testCurrentAndNextTask() {
        let past = make("Pasada", t(11, 0), t(11, 30))
        let current = make("Actual", t(11, 50), t(12, 10))
        let next = make("Siguiente", t(12, 30), t(12, 40))
        let later = make("Después", t(12, 50), t(13, 0))
        [later, past, next, current].forEach { vm.addTask($0) }

        XCTAssertEqual(vm.getCurrentTask(), current)
        XCTAssertEqual(vm.getNextTask(), next)
        XCTAssertEqual(vm.getCurrentTaskIndex(), 1)
        XCTAssertEqual(vm.getNextTaskIndex(), 2)
    }

    func testNoCurrentTaskInGap() {
        vm.addTask(make("Antes", t(11, 30), t(11, 40)))
        vm.addTask(make("Luego", t(12, 20), t(12, 30)))
        XCTAssertNil(vm.getCurrentTask())
        XCTAssertNil(vm.getCurrentTaskIndex())
        XCTAssertEqual(vm.getNextTask()?.name, "Luego")
    }

    func testNoNextTaskWhenAllInPast() {
        vm.addTask(make("Antes", t(11, 30), t(11, 40)))
        XCTAssertNil(vm.getNextTask())
        XCTAssertNil(vm.getNextTaskIndex())
    }

    func testCurrentTaskIsNotNextTask() {
        vm.addTask(make("Actual", t(11, 55), t(12, 5)))
        XCTAssertNotNil(vm.getCurrentTask())
        XCTAssertNil(vm.getNextTask())
    }

    func testCurrentTaskIntervalIsHalfOpen() {
        // Bug 12: [inicio, fin). En el instante en que una acaba y empieza la siguiente, la actual es la nueva.
        vm.addTask(make("Primera", t(8, 0), t(9, 0)))
        vm.addTask(make("Segunda", t(9, 0), t(10, 0)))

        now = TestHelpers.clock(8, 0)
        XCTAssertEqual(vm.getCurrentTask()?.name, "Primera", "El inicio está incluido")
        XCTAssertEqual(vm.getNextTask()?.name, "Segunda")

        now = TestHelpers.clock(8, 59, 59)
        XCTAssertEqual(vm.getCurrentTask()?.name, "Primera")

        now = TestHelpers.clock(9, 0)
        XCTAssertEqual(vm.getCurrentTask()?.name, "Segunda", "El fin está excluido")
        XCTAssertNil(vm.getNextTask())

        now = TestHelpers.clock(10, 0)
        XCTAssertNil(vm.getCurrentTask())
    }

    func testNextTaskStartingInOneSecondIsFound() {
        // Bug 12: sin el "+1 segundo", una tarea que empieza en el segundo siguiente es la siguiente.
        vm.addTask(make("Ya", t(9, 0), t(10, 0)))
        now = TestHelpers.clock(8, 59, 59)
        XCTAssertNil(vm.getCurrentTask())
        XCTAssertEqual(vm.getNextTask()?.name, "Ya")
        XCTAssertEqual(vm.getNextTaskIndex(), 0)
    }

    func testTaskWithRealDateIsComparedByTimeOfDay() {
        // Bug 12 corregido: las fechas reales también se normalizan a hora del día.
        let task = make("Hoy", TestHelpers.clock(11, 50), TestHelpers.clock(12, 10))
        vm.addTask(task)
        XCTAssertEqual(vm.getCurrentTask(), task)
        XCTAssertNil(vm.getNextTask())

        now = TestHelpers.clock(11, 0)
        XCTAssertNil(vm.getCurrentTask())
        XCTAssertEqual(vm.getNextTask(), task)
    }

    func testEmptyListHasNoCurrentOrNext() {
        XCTAssertNil(vm.getCurrentTask())
        XCTAssertNil(vm.getNextTask())
        XCTAssertNil(vm.getCurrentTaskIndex())
        XCTAssertNil(vm.getNextTaskIndex())
    }

    // MARK: - isInToday

    func testIsInToday() {
        let calendar = Calendar.current
        let ref = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12))!
        let startOfDay = calendar.startOfDay(for: ref)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay)!

        XCTAssertTrue(vm.isInToday(date: ref, timeIntervalSince1970: ref.timeIntervalSince1970))
        XCTAssertTrue(vm.isInToday(date: ref, timeIntervalSince1970: startOfDay.timeIntervalSince1970))
        XCTAssertTrue(vm.isInToday(date: ref, timeIntervalSince1970: startOfTomorrow.timeIntervalSince1970 - 1))
        XCTAssertFalse(vm.isInToday(date: ref, timeIntervalSince1970: startOfTomorrow.timeIntervalSince1970))
        XCTAssertFalse(vm.isInToday(date: ref, timeIntervalSince1970: startOfDay.timeIntervalSince1970 - 1))
        XCTAssertFalse(vm.isInToday(date: ref, timeIntervalSince1970: 0), "0 = nunca hecha")
    }

    // MARK: - Operaciones remotas sin usuario

    func testRemoteOperationsWithoutUserKeepStateAndReportError() async {
        let a = make("A", t(8, 0), t(9, 0))
        vm.addTask(a)
        await vm.pendingSave?.value
        XCTAssertEqual(vm.getTaskItems(), [a])

        service.completeError = TaskServiceError.notAuthenticated
        service.deleteError = TaskServiceError.notAuthenticated
        await vm.completeTask(a, isSuccess: true)
        await vm.completeTask(a, isSuccess: false)
        await vm.removeTask(a)
        XCTAssertEqual(vm.getTaskItems(), [a])
        XCTAssertFalse(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertNotNil(vm.error)
        XCTAssertFalse(vm.isLoading)
    }

    func testLoadWithoutUserClearsTasksSilently() async {
        vm.addTask(make("A", t(8, 0), t(9, 0)))
        service.fetchResult = .failure(TaskServiceError.notAuthenticated)
        await vm.loadTasks()
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertNil(vm.error)
        XCTAssertFalse(vm.isLoading)
    }

    func testDefaultBaseURL() {
        XCTAssertEqual(FirebaseTaskService.defaultBaseURL, "https://pictowatch-95035-default-rtdb.europe-west1.firebasedatabase.app")
        XCTAssertEqual(FirebaseTaskService().baseURL, FirebaseTaskService.defaultBaseURL)
    }
}
