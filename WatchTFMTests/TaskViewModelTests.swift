import XCTest
@testable import WatchTFM

/// Tests de la lógica local de `TaskViewModel`. Se ejecutan siempre sin usuario de Firebase,
/// así que las llamadas de red (`saveTask`, `setTaskDone`, `finishTask`, `removeTask`,
/// `loadTasks`) salen antes de hacer nada.
final class TaskViewModelTests: XCTestCase {

    private var vm: TaskViewModel!
    private func t(_ h: Int, _ m: Int, _ s: Int = 0) -> Date { TestHelpers.timeOfDay(h, m, s) }
    private func make(_ name: String, _ start: Date, _ end: Date) -> PictoTask {
        TestHelpers.makeTask(name, from: start, to: end)
    }

    override func setUpWithError() throws {
        try TestHelpers.ensureSignedOut()
        vm = TaskViewModel()
    }

    override func tearDown() {
        vm = nil
    }

    // MARK: - Estado inicial

    func testInitWithoutUserHasNoTasksAndIsNotLoading() {
        XCTAssertTrue(vm.getTaskItems().isEmpty)
        XCTAssertEqual(vm.getTotalTasks(), 0)
        XCTAssertFalse(vm.isLoading)
    }

    // MARK: - addTask: orden

    func testAddTaskKeepsTasksSortedByStartDate() {
        XCTAssertNil(vm.addTask(make("C", t(12, 0), t(13, 0))))
        XCTAssertNil(vm.addTask(make("A", t(8, 0), t(9, 0))))
        XCTAssertNil(vm.addTask(make("B", t(10, 0), t(11, 0))))
        XCTAssertNil(vm.addTask(make("D", t(20, 0), t(21, 0))))
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["A", "B", "C", "D"])
        XCTAssertEqual(vm.getTotalTasks(), 4)
    }

    // MARK: - addTask: solapamientos

    func testOverlapReturnsExistingTaskNameAndDoesNotAdd() {
        _ = vm.addTask(make("Desayuno", t(8, 0), t(9, 0)))
        XCTAssertEqual(vm.addTask(make("Ducha", t(8, 30), t(9, 30))), "Desayuno")
        XCTAssertEqual(vm.getTotalTasks(), 1)
    }

    func testOverlapWhenNewTaskContainsExisting() {
        _ = vm.addTask(make("Corta", t(10, 0), t(10, 15)))
        XCTAssertEqual(vm.addTask(make("Larga", t(9, 0), t(12, 0))), "Corta")
    }

    func testOverlapWhenNewTaskIsInsideExisting() {
        _ = vm.addTask(make("Larga", t(9, 0), t(12, 0)))
        XCTAssertEqual(vm.addTask(make("Corta", t(10, 0), t(10, 15))), "Larga")
    }

    func testTouchingBoundariesCountAsOverlap() {
        // Comportamiento actual: comparación inclusiva (<= / >=), una tarea que empieza
        // justo cuando acaba otra se considera solapada.
        _ = vm.addTask(make("Primera", t(8, 0), t(9, 0)))
        XCTAssertEqual(vm.addTask(make("Segunda", t(9, 0), t(10, 0))), "Primera")
        XCTAssertEqual(vm.addTask(make("Anterior", t(7, 0), t(8, 0))), "Primera")
    }

    func testAdjacentByOneSecondIsNotOverlap() {
        _ = vm.addTask(make("Primera", t(8, 0), t(9, 0)))
        XCTAssertNil(vm.addTask(make("Segunda", t(9, 0, 1), t(10, 0))))
        XCTAssertEqual(vm.getTotalTasks(), 2)
    }

    func testOverlapReportsFirstConflictInListOrder() {
        _ = vm.addTask(make("A", t(8, 0), t(9, 0)))
        _ = vm.addTask(make("B", t(10, 0), t(11, 0)))
        XCTAssertEqual(vm.addTask(make("X", t(8, 30), t(10, 30))), "A")
    }

    func testIdenticalTaskIsRejectedAsOverlap() {
        let task = make("A", t(8, 0), t(9, 0))
        _ = vm.addTask(task)
        XCTAssertEqual(vm.addTask(task), "A")
    }

    func testTaskWithEndBeforeStartIsAcceptedOnEmptyList() {
        // Comportamiento actual: el ViewModel no valida; la validación está en la vista.
        XCTAssertNil(vm.addTask(make("Al revés", t(10, 0), t(9, 0))))
        XCTAssertEqual(vm.getTotalTasks(), 1)
    }

    // MARK: - Consultas

    func testAlphabeticalOrderIsCaseInsensitiveAndDoesNotMutate() {
        _ = vm.addTask(make("cepillarse", t(8, 0), t(8, 10)))
        _ = vm.addTask(make("Bañarse", t(9, 0), t(9, 10)))
        _ = vm.addTask(make("almorzar", t(10, 0), t(10, 10)))
        XCTAssertEqual(vm.getAlphabeticalTaskItems().map(\.name), ["almorzar", "Bañarse", "cepillarse"])
        XCTAssertEqual(vm.getTaskItems().map(\.name), ["cepillarse", "Bañarse", "almorzar"])
    }

    func testGetTaskIndex() {
        let a = make("A", t(8, 0), t(9, 0))
        let b = make("B", t(10, 0), t(11, 0))
        _ = vm.addTask(b); _ = vm.addTask(a)
        XCTAssertEqual(vm.getTaskIndex(task: a), 0)
        XCTAssertEqual(vm.getTaskIndex(task: b), 1)
        XCTAssertNil(vm.getTaskIndex(task: make("Z", t(1, 0), t(2, 0))))
    }

    func testGetTaskIndexFailsIfTaskTodayDoneDiffers() {
        let a = make("A", t(8, 0), t(9, 0))
        _ = vm.addTask(a)
        var done = a
        done.taskTodayDone = true
        XCTAssertNil(vm.getTaskIndex(task: done), "Comportamiento actual: la búsqueda usa igualdad completa")
    }

    // MARK: - Tarea actual / siguiente (dependen de la hora)

    func testCurrentAndNextTask() throws {
        try TestHelpers.skipIfNearMidnight()
        let now = TestHelpers.nowTimeOfDay
        let past = make("Pasada", now(-60), now(-30))
        let current = make("Actual", now(-10), now(10))
        let next = make("Siguiente", now(30), now(40))
        let later = make("Después", now(50), now(60))
        [later, past, next, current].forEach { _ = vm.addTask($0) }

        XCTAssertEqual(vm.getCurrentTask(), current)
        XCTAssertEqual(vm.getNextTask(), next)
        XCTAssertEqual(vm.getCurrentTaskIndex(), 1)
        XCTAssertEqual(vm.getNextTaskIndex(), 2)
    }

    func testNoCurrentTaskInGap() throws {
        try TestHelpers.skipIfNearMidnight()
        let now = TestHelpers.nowTimeOfDay
        _ = vm.addTask(make("Antes", now(-30), now(-20)))
        _ = vm.addTask(make("Luego", now(20), now(30)))
        XCTAssertNil(vm.getCurrentTask())
        XCTAssertNil(vm.getCurrentTaskIndex())
        XCTAssertEqual(vm.getNextTask()?.name, "Luego")
    }

    func testNoNextTaskWhenAllInPast() throws {
        try TestHelpers.skipIfNearMidnight()
        let now = TestHelpers.nowTimeOfDay
        _ = vm.addTask(make("Antes", now(-30), now(-20)))
        XCTAssertNil(vm.getNextTask())
        XCTAssertNil(vm.getNextTaskIndex())
    }

    func testCurrentTaskIsNotNextTask() throws {
        try TestHelpers.skipIfNearMidnight()
        let now = TestHelpers.nowTimeOfDay
        _ = vm.addTask(make("Actual", now(-5), now(5)))
        XCTAssertNotNil(vm.getCurrentTask())
        XCTAssertNil(vm.getNextTask())
    }

    func testTaskWithRealDateIsNeverCurrentButAlwaysNext() throws {
        try TestHelpers.skipIfNearMidnight()
        // Comportamiento actual: solo funcionan fechas normalizadas al 1/1/2000.
        // Una fecha real (posterior a 2000) nunca es la actual y siempre cuenta como "siguiente".
        let task = make("Hoy", Date().addingTimeInterval(-600), Date().addingTimeInterval(600))
        _ = vm.addTask(task)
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

        XCTAssertEqual(vm.isInToday(date: ref, timeIntervalSince1970: ref.timeIntervalSince1970), true)
        XCTAssertEqual(vm.isInToday(date: ref, timeIntervalSince1970: startOfDay.timeIntervalSince1970), true)
        XCTAssertEqual(vm.isInToday(date: ref, timeIntervalSince1970: startOfTomorrow.timeIntervalSince1970 - 1), true)
        XCTAssertEqual(vm.isInToday(date: ref, timeIntervalSince1970: startOfTomorrow.timeIntervalSince1970), false)
        XCTAssertEqual(vm.isInToday(date: ref, timeIntervalSince1970: startOfDay.timeIntervalSince1970 - 1), false)
        XCTAssertEqual(vm.isInToday(date: ref, timeIntervalSince1970: 0), false, "0 = nunca hecha")
    }

    // MARK: - Operaciones remotas sin usuario

    func testRemoteOperationsWithoutUserDoNotChangeState() {
        let a = make("A", t(8, 0), t(9, 0))
        _ = vm.addTask(a)
        vm.setTaskDone(task: a)
        vm.finishTask(task: a, isSuccess: true)
        vm.finishTask(task: a, isSuccess: false)
        vm.removeTask(index: 0)
        vm.loadTasks()
        XCTAssertEqual(vm.getTaskItems(), [a])
        XCTAssertFalse(vm.getTaskItems()[0].taskTodayDone)
        XCTAssertFalse(vm.isLoading)
    }

    func testBaseURL() {
        XCTAssertEqual(vm.baseURL, "https://pictowatch-95035-default-rtdb.europe-west1.firebasedatabase.app")
    }
}
