import XCTest
import UserNotifications
@testable import WatchTFM

// MARK: - ReminderPlan

/// Qué avisos de inicio se programan para una lista de tareas.
final class ReminderPlanTests: XCTestCase {

    private func task(_ name: String, _ h: Int, _ m: Int, to eh: Int, _ em: Int, id: String = UUID().uuidString) -> PictoTask {
        TestHelpers.makeTask(name, from: TestHelpers.timeOfDay(h, m), to: TestHelpers.timeOfDay(eh, em), id: id)
    }

    func testEmptyListHasNoRequests() {
        XCTAssertTrue(ReminderPlan.requests(for: []).isEmpty)
    }

    func testIdentifierIsPrefixPlusTaskID() {
        let requests = ReminderPlan.requests(for: [task("Desayuno", 8, 0, to: 8, 30, id: "abc")])
        XCTAssertEqual(requests.map(\.identifier), ["pictowatch.task-start.abc"])
        XCTAssertTrue(ReminderPlan.isReminderIdentifier("pictowatch.task-start.abc"))
        XCTAssertFalse(ReminderPlan.isReminderIdentifier("otro.abc"))
    }

    func testTriggerRepeatsDailyAtStartHourAndMinute() throws {
        let request = try XCTUnwrap(ReminderPlan.requests(for: [task("Comida", 13, 45, to: 14, 15)]).first)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.hour, 13)
        XCTAssertEqual(trigger.dateComponents.minute, 45)
        XCTAssertNil(trigger.dateComponents.day, "Diario: sin día, mes ni año")
        XCTAssertNil(trigger.dateComponents.year)
        XCTAssertNil(trigger.dateComponents.second)
    }

    func testContentHasNameTimesThreadAndTaskID() throws {
        let request = try XCTUnwrap(ReminderPlan.requests(for: [task("Lavarse los dientes", 8, 5, to: 8, 20, id: "t1")]).first)
        XCTAssertEqual(request.content.title, "Lavarse los dientes")
        XCTAssertEqual(request.content.body, "Es la hora de Lavarse los dientes (08:05 – 08:20)")
        XCTAssertNotNil(request.content.sound)
        XCTAssertEqual(request.content.threadIdentifier, "pictowatch.tasks")
        XCTAssertEqual(request.content.userInfo["taskID"] as? String, "t1")
    }

    func testRequestsAreSortedByStartTimeOfDay() {
        // La cena se guarda con otra fecha: solo cuenta la hora del día.
        let dinner = TestHelpers.makeTask("Cena", from: TestHelpers.clock(20, 0), to: TestHelpers.clock(20, 30), id: "c")
        let tasks = [dinner, task("Comida", 13, 0, to: 14, 0, id: "b"), task("Desayuno", 8, 0, to: 8, 30, id: "a")]
        XCTAssertEqual(ReminderPlan.requests(for: tasks).map(\.content.title), ["Desayuno", "Comida", "Cena"])
    }

    func testRequestsAreCappedAtSystemLimitKeepingTheEarliest() {
        XCTAssertEqual(ReminderPlan.maxRequests, 64)
        // 70 tareas de 10 minutos desde las 06:00, en orden inverso.
        let tasks = (0..<70).reversed().map { i -> PictoTask in
            let start = 6 * 60 + i * 10
            return task("T\(i)", start / 60, start % 60, to: (start + 10) / 60, (start + 10) % 60, id: "\(i)")
        }
        let requests = ReminderPlan.requests(for: tasks)
        XCTAssertEqual(requests.count, 64)
        XCTAssertEqual(requests.first?.identifier, ReminderPlan.identifier(forTaskID: "0"))
        XCTAssertEqual(requests.last?.identifier, ReminderPlan.identifier(forTaskID: "63"))
    }

    func testDuplicateIDsProduceOneRequest() {
        let tasks = [task("A", 8, 0, to: 9, 0, id: "x"), task("A bis", 10, 0, to: 11, 0, id: "x")]
        XCTAssertEqual(ReminderPlan.requests(for: tasks).map(\.content.title), ["A"])
    }
}

// MARK: - TaskReminderScheduler

@MainActor
final class TaskReminderSchedulerTests: XCTestCase {

    private var center: MockNotificationScheduler!
    private var scheduler: TaskReminderScheduler!

    override func setUp() {
        super.setUp()
        center = MockNotificationScheduler()
        scheduler = TaskReminderScheduler(center: center)
    }

    override func tearDown() {
        scheduler = nil
        center = nil
        super.tearDown()
    }

    private func task(_ name: String, _ h: Int, id: String) -> PictoTask {
        TestHelpers.makeTask(name, from: TestHelpers.timeOfDay(h, 0), to: TestHelpers.timeOfDay(h, 30), id: id)
    }

    private func ours(_ ids: String...) -> Set<String> {
        Set(ids.map(ReminderPlan.identifier(forTaskID:)))
    }

    func testDeniedAuthorizationAddsNothing() async {
        center.grantsAuthorization = false
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertTrue(center.addedRequests.isEmpty)
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testSyncAddsOneRequestPerTask() async {
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b"), task("C", 10, id: "c")])
        XCTAssertEqual(center.addedRequests.count, 3)
        XCTAssertEqual(center.pendingIdentifiers, ours("a", "b", "c"))
    }

    func testResyncRemovesDeletedTask() async {
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.pendingIdentifiers, ours("a"))
        XCTAssertEqual(center.removedIdentifiers.flatMap { $0 }, [ReminderPlan.identifier(forTaskID: "b")])
    }

    func testResyncReplacesChangedTask() async throws {
        await scheduler.sync(with: [task("A", 8, id: "a")])
        await scheduler.sync(with: [task("Nuevo nombre", 11, id: "a")])
        let request = try XCTUnwrap(center.pending[ReminderPlan.identifier(forTaskID: "a")])
        XCTAssertEqual(request.content.title, "Nuevo nombre")
        XCTAssertEqual((request.trigger as? UNCalendarNotificationTrigger)?.dateComponents.hour, 11)
        XCTAssertEqual(center.pending.count, 1)
    }

    func testSyncWithEmptyListRemovesAllOurs() async {
        await scheduler.sync(with: [task("A", 8, id: "a")])
        await scheduler.sync(with: [])
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testForeignIdentifiersAreNeverRemoved() async {
        center.addForeignRequest(identifier: "otra.cosa")
        await scheduler.sync(with: [task("A", 8, id: "a")])
        await scheduler.sync(with: [])
        await scheduler.clearAll()
        XCTAssertEqual(center.pendingIdentifiers, ["otra.cosa"])
        XCTAssertFalse(center.removedIdentifiers.flatMap { $0 }.contains("otra.cosa"))
    }

    func testClearAllRemovesOnlyOurs() async {
        center.addForeignRequest(identifier: "ajena")
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        await scheduler.clearAll()
        XCTAssertEqual(center.pendingIdentifiers, ["ajena"])
    }

    func testClearAllDoesNotAskForAuthorization() async {
        await scheduler.clearAll()
        XCTAssertEqual(center.authorizationRequestCount, 0)
    }

    func testAuthorizationIsRequestedOnceAcrossSyncs() async {
        await scheduler.sync(with: [task("A", 8, id: "a")])
        await scheduler.sync(with: [task("B", 9, id: "b")])
        await scheduler.sync(with: [])
        XCTAssertEqual(center.authorizationRequestCount, 1)
    }

    func testDeniedAuthorizationIsCheckedAgainOnNextSync() async {
        center.grantsAuthorization = false
        await scheduler.sync(with: [task("A", 8, id: "a")])
        center.grantsAuthorization = true  // activado después en Ajustes
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 2)
        XCTAssertEqual(center.pendingIdentifiers, ours("a"))
    }

    func testFailedAddDoesNotStopTheOthers() async {
        center.addError = NSError(domain: "test", code: 1)
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        XCTAssertTrue(center.pending.isEmpty)
        center.addError = nil
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        XCTAssertEqual(center.pendingIdentifiers, ours("a", "b"))
    }

    /// Logout mientras un `sync` espera el permiso: el `clearAll` posterior se ejecuta después
    /// y no quedan avisos de la sesión cerrada.
    func testClearAllRunsAfterAnEarlierSyncInFlight() async {
        center.suspendAuthorization = true
        let sync = Task { await scheduler.sync(with: [task("A", 8, id: "a")]) }
        await TestHelpers.waitUntil("sync esperando el permiso") { center.pendingAuthorizationCount == 1 }
        let clear = Task { await scheduler.clearAll() }
        for _ in 0..<10 { await Task.yield() }
        center.resumeAuthorization()
        await sync.value
        await clear.value
        XCTAssertTrue(center.pending.isEmpty)
    }
}

// MARK: - TaskTransition

final class TaskTransitionTests: XCTestCase {

    private let breakfast = TestHelpers.makeTask("Desayuno", from: TestHelpers.timeOfDay(8, 0),
                                                 to: TestHelpers.timeOfDay(8, 30), id: "b")

    func testNoCurrentTaskIsNotATransition() {
        XCTAssertFalse(TaskTransition.didStartNewTask(previousID: "a", current: nil, at: TestHelpers.clock(8, 0)))
    }

    func testSameTaskIsNotATransition() {
        XCTAssertFalse(TaskTransition.didStartNewTask(previousID: "b", current: breakfast, at: TestHelpers.clock(8, 0)))
    }

    func testNewTaskJustStartedIsATransition() {
        XCTAssertTrue(TaskTransition.didStartNewTask(previousID: "a", current: breakfast, at: TestHelpers.clock(8, 0)))
        XCTAssertTrue(TaskTransition.didStartNewTask(previousID: nil, current: breakfast, at: TestHelpers.clock(8, 1)),
                      "Tras un hueco sin tarea también avisa")
        XCTAssertTrue(TaskTransition.didStartNewTask(previousID: nil, current: breakfast, at: TestHelpers.clock(8, 1, 29)))
    }

    func testTaskThatStartedLongAgoIsNotATransition() {
        // P. ej. se añade desde el iPhone una tarea que ya estaba en curso, o se vuelve a la app tarde.
        XCTAssertFalse(TaskTransition.didStartNewTask(previousID: nil, current: breakfast, at: TestHelpers.clock(8, 1, 30)))
        XCTAssertFalse(TaskTransition.didStartNewTask(previousID: "a", current: breakfast, at: TestHelpers.clock(8, 20)))
    }

    func testDateBeforeStartIsNotATransition() {
        XCTAssertFalse(TaskTransition.didStartNewTask(previousID: nil, current: breakfast, at: TestHelpers.clock(7, 59)))
    }
}

// MARK: - TaskViewModel: apoyo a los avisos

@MainActor
final class TaskViewModelReminderSupportTests: XCTestCase {

    private var service: MockTaskService!

    override func setUp() {
        super.setUp()
        service = MockTaskService()
    }

    override func tearDown() {
        service = nil
        super.tearDown()
    }

    private func makeViewModel() -> TaskViewModel {
        TaskViewModel(taskService: service, now: { TestHelpers.clock(8, 15) })
    }

    func testCurrentTaskAtUsesTheGivenDate() async {
        let a = TestHelpers.makeTask("A", from: TestHelpers.timeOfDay(8, 0), to: TestHelpers.timeOfDay(9, 0))
        let b = TestHelpers.makeTask("B", from: TestHelpers.timeOfDay(9, 0), to: TestHelpers.timeOfDay(10, 0))
        service.fetchResult = .success([a, b])
        let vm = makeViewModel()
        await vm.loadTasks()
        XCTAssertEqual(vm.getCurrentTask()?.id, a.id)
        XCTAssertEqual(vm.getCurrentTask(at: TestHelpers.clock(9, 0))?.id, b.id)
        XCTAssertNil(vm.getCurrentTask(at: TestHelpers.clock(10, 0)))
    }

    func testHasLoadedTasksAfterSuccessfulLoadEvenIfEmpty() async {
        let vm = makeViewModel()
        XCTAssertFalse(vm.hasLoadedTasks)
        await vm.loadTasks()
        XCTAssertTrue(vm.hasLoadedTasks)
    }

    func testFailedFirstLoadIsNotLoaded() async {
        service.fetchResult = .failure(URLError(.notConnectedToInternet))
        let vm = makeViewModel()
        await vm.loadTasks()
        XCTAssertFalse(vm.hasLoadedTasks, "Sin conexión no se borran los avisos ya programados")
    }

    func testFailedReloadKeepsLoaded() async {
        let vm = makeViewModel()
        await vm.loadTasks()
        service.fetchResult = .failure(URLError(.timedOut))
        await vm.loadTasks()
        XCTAssertTrue(vm.hasLoadedTasks)
    }

    func testNotAuthenticatedAndResetAreNotLoaded() async {
        let vm = makeViewModel()
        await vm.loadTasks()
        vm.reset()
        XCTAssertFalse(vm.hasLoadedTasks)

        await vm.loadTasks()
        service.fetchResult = .failure(TaskServiceError.notAuthenticated)
        await vm.loadTasks()
        XCTAssertFalse(vm.hasLoadedTasks)
    }
}
