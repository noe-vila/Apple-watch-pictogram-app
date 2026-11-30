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

    func testLimitParameterCapsTheRequests() {
        let tasks = [task("A", 8, 0, to: 9, 0, id: "a"), task("B", 9, 0, to: 10, 0, id: "b"), task("C", 10, 0, to: 11, 0, id: "c")]
        XCTAssertEqual(ReminderPlan.requests(for: tasks, limit: 2).map(\.content.title), ["A", "B"])
        XCTAssertTrue(ReminderPlan.requests(for: tasks, limit: 0).isEmpty)
        XCTAssertTrue(ReminderPlan.requests(for: tasks, limit: -3).isEmpty, "Un cupo negativo no programa nada")
    }

    func testForegroundPresentationOnlyListsWhenAppIsActive() {
        // Activa: el reloj ya vibra y salta a la tarea; sin banner ni sonido.
        XCTAssertEqual(ReminderPlan.foregroundPresentation(appIsActive: true), [.list])
        XCTAssertEqual(ReminderPlan.foregroundPresentation(appIsActive: false), [.banner, .list, .sound])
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

    // MARK: Programación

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

    /// Un `add` del medio del lote falla: los anteriores y los posteriores se añaden igual.
    func testOneFailedAddInTheMiddleDoesNotStopTheOthers() async {
        center.failingIdentifiers = [ReminderPlan.identifier(forTaskID: "b")]
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b"), task("C", 10, id: "c")])
        XCTAssertEqual(center.pendingIdentifiers, ours("a", "c"))
        XCTAssertEqual(center.addedRequests.map(\.identifier),
                       [ReminderPlan.identifier(forTaskID: "a"), ReminderPlan.identifier(forTaskID: "c")])

        center.failingIdentifiers = []
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b"), task("C", 10, id: "c")])
        XCTAssertEqual(center.pendingIdentifiers, ours("a", "b", "c"), "El siguiente sync lo recupera")
    }

    // MARK: Cupo

    func testForeignPendingRequestsReduceOurCap() async {
        for i in 0..<60 { center.addForeignRequest(identifier: "ajena.\(i)") }
        let tasks = (0..<10).map { task("T\($0)", 6 + $0, id: "\($0)") }
        await scheduler.sync(with: tasks)
        XCTAssertEqual(center.pending.count, ReminderPlan.maxRequests)
        XCTAssertEqual(center.pendingIdentifiers.filter(ReminderPlan.isReminderIdentifier), ours("0", "1", "2", "3"),
                       "Se quedan las más tempranas")
    }

    func testOursBeyondTheCapAreRemoved() async {
        let tasks = (0..<10).map { task("T\($0)", 6 + $0, id: "\($0)") }
        await scheduler.sync(with: tasks)
        XCTAssertEqual(center.pending.count, 10)
        // Otra parte de la app ocupa casi todo el cupo: sobran las tareas más tardías.
        for i in 0..<62 { center.addForeignRequest(identifier: "ajena.\(i)") }
        await scheduler.sync(with: tasks)
        XCTAssertEqual(center.pendingIdentifiers.filter(ReminderPlan.isReminderIdentifier), ours("0", "1"))
    }

    func testCapIsZeroWhenForeignRequestsFillTheLimit() async {
        for i in 0..<70 { center.addForeignRequest(identifier: "ajena.\(i)") }
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertTrue(center.addedRequests.isEmpty)
    }

    // MARK: Permiso

    func testEmptyListNeverAsksForAuthorization() async {
        center.status = .notDetermined
        await scheduler.sync(with: [])
        await scheduler.sync(with: [])
        XCTAssertEqual(center.authorizationRequestCount, 0)
        XCTAssertEqual(center.status, .notDetermined)
    }

    func testNotDeterminedAsksOnceAndSchedulesWhenGranted() async {
        center.status = .notDetermined
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 1)
        XCTAssertEqual(center.pendingIdentifiers, ours("a"))
        await scheduler.sync(with: [task("B", 9, id: "b")])
        XCTAssertEqual(center.authorizationRequestCount, 1, "Ya decidido: no se vuelve a pedir")
        XCTAssertEqual(center.pendingIdentifiers, ours("b"))
    }

    /// Mientras siga sin decidir (el diálogo se cerró sin responder), cada sync lo pide una vez.
    func testStillNotDeterminedAsksOncePerSync() async {
        center.status = .notDetermined
        center.dismissesPrompt = true
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 1)
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 2)
        XCTAssertTrue(center.addedRequests.isEmpty)
    }

    func testRejectedPromptAddsNothing() async {
        center.status = .notDetermined
        center.grantsAuthorization = false
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 1)
        XCTAssertTrue(center.addedRequests.isEmpty)
        XCTAssertEqual(center.status, .denied)
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 1, "Denegado: no se vuelve a pedir")
    }

    func testDeniedRemovesOursWithoutPrompting() async {
        await scheduler.sync(with: [task("A", 8, id: "a")])
        center.addForeignRequest(identifier: "ajena")
        center.status = .denied
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.authorizationRequestCount, 0)
        XCTAssertEqual(center.pendingIdentifiers, ["ajena"])
    }

    func testRevokedAfterAuthorizedStopsAdding() async {
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.addedRequests.count, 1)
        center.status = .denied  // retirado en Ajustes
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        XCTAssertEqual(center.addedRequests.count, 1, "Sin permiso no se añade nada más")
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testReenabledInSettingsSchedulesAgain() async {
        center.status = .denied
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertTrue(center.pending.isEmpty)
        center.status = .authorized
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.pendingIdentifiers, ours("a"))
        XCTAssertEqual(center.authorizationRequestCount, 0)
    }

    func testProvisionalSchedules() async {
        center.status = .provisional
        await scheduler.sync(with: [task("A", 8, id: "a")])
        XCTAssertEqual(center.pendingIdentifiers, ours("a"))
    }

    // MARK: clearAll

    func testClearAllRemovesOnlyOurs() async {
        center.addForeignRequest(identifier: "ajena")
        await scheduler.sync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        await scheduler.clearAll()
        XCTAssertEqual(center.pendingIdentifiers, ["ajena"])
    }

    func testClearAllRemovesOurDeliveredButNotForeign() async {
        center.delivered = [ReminderPlan.identifier(forTaskID: "a"), ReminderPlan.identifier(forTaskID: "b"),
                            "ajena.entregada"]
        await scheduler.clearAll()
        XCTAssertEqual(center.delivered, ["ajena.entregada"])
        XCTAssertFalse(center.removedDeliveredIdentifiers.flatMap { $0 }.contains("ajena.entregada"))
    }

    func testClearAllDoesNotAskForAuthorization() async {
        center.status = .notDetermined
        await scheduler.clearAll()
        XCTAssertEqual(center.authorizationRequestCount, 0)
    }

    // MARK: Orden

    /// Lo que hace `ContentView`: un sync pedido justo antes del logout y el `clearAll` del logout,
    /// pedidos seguidos sin esperar. Se ejecutan en ese orden: no queda ningún aviso.
    func testSyncThenClearAllRequestedBackToBackEndsEmpty() async {
        let sync = scheduler.requestSync(with: [task("A", 8, id: "a"), task("B", 9, id: "b")])
        let clear = scheduler.requestClearAll()
        await clear.value
        XCTAssertTrue(center.pending.isEmpty)
        await sync.value
        XCTAssertEqual(center.log.last, "remove", "El clearAll fue lo último")
    }

    func testClearAllThenSyncRequestedBackToBackKeepsTheSync() async {
        await scheduler.sync(with: [task("A", 8, id: "a")])
        scheduler.requestClearAll()
        let sync = scheduler.requestSync(with: [task("B", 9, id: "b")])
        await sync.value
        XCTAssertEqual(center.pendingIdentifiers, ours("b"))
    }

    /// El logout llega mientras un sync espera el diálogo de permiso: el `clearAll` no empieza
    /// hasta que el sync acaba, y al final no queda nada.
    func testClearAllWaitsForAnEarlierSyncInFlight() async {
        center.status = .notDetermined
        center.suspendAuthorization = true
        let sync = scheduler.requestSync(with: [task("A", 8, id: "a")])
        let clear = scheduler.requestClearAll()
        await TestHelpers.waitUntil("sync esperando el permiso") { center.pendingAuthorizationCount == 1 }
        XCTAssertTrue(center.log.isEmpty, "El clearAll no se ha adelantado")
        center.resumeAuthorization()
        await clear.value
        XCTAssertEqual(center.log, ["add:" + ReminderPlan.identifier(forTaskID: "a"), "remove"])
        XCTAssertTrue(center.pending.isEmpty)
        await sync.value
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

// MARK: - TickDecision

/// Qué hace el carrusel del reloj en cada tic de la línea de tiempo.
final class TickDecisionTests: XCTestCase {

    private let breakfast = TestHelpers.makeTask("Desayuno", from: TestHelpers.timeOfDay(8, 0),
                                                 to: TestHelpers.timeOfDay(8, 30), id: "b")

    private func seen(_ id: String?, _ h: Int, _ m: Int, _ s: Int = 0) -> TaskObservation {
        TaskObservation(taskID: id, date: TestHelpers.clock(h, m, s))
    }

    private func decide(_ previous: TaskObservation?, _ current: PictoTask?, at date: Date,
                        interactive: Bool = true) -> TickDecision {
        TickDecision.decide(previous: previous, current: current, at: date, isInteractive: interactive)
    }

    func testNewTaskStartingWhileWatchingVibrates() {
        XCTAssertEqual(decide(seen(nil, 7, 59), breakfast, at: TestHelpers.clock(8, 0)), .repositionAndVibrate)
        XCTAssertEqual(decide(seen("a", 7, 59), breakfast, at: TestHelpers.clock(8, 0)), .repositionAndVibrate)
    }

    func testSameTaskDoesNothing() {
        XCTAssertEqual(decide(seen("b", 8, 0), breakfast, at: TestHelpers.clock(8, 1)), .nothing)
        XCTAssertEqual(decide(seen(nil, 8, 30), nil, at: TestHelpers.clock(8, 31)), .nothing)
    }

    func testTaskEndingIntoAGapRepositionsWithoutVibrating() {
        XCTAssertEqual(decide(seen("b", 8, 29), nil, at: TestHelpers.clock(8, 30)), .reposition)
    }

    /// Una tarea que empezó hace rato pasa a ser la actual (p. ej. se editó su hora): solo se recoloca.
    func testTaskThatStartedLongAgoRepositionsWithoutVibrating() {
        XCTAssertEqual(decide(seen(nil, 8, 19), breakfast, at: TestHelpers.clock(8, 20)), .reposition)
    }

    /// Al volver a la app 30 s después del inicio, la observación anterior es vieja (el cambio no
    /// se vio en directo): aunque el tic llegue antes que la observación silenciosa, no vibra.
    func testStaleObservationDoesNotVibrate() {
        XCTAssertEqual(decide(seen(nil, 7, 40), breakfast, at: TestHelpers.clock(8, 0, 30)), .reposition)
        XCTAssertEqual(decide(seen(nil, 7, 58), breakfast, at: TestHelpers.clock(8, 0)), .repositionAndVibrate,
                       "Dos minutos justos aún cuentan como seguido")
        XCTAssertEqual(decide(seen(nil, 7, 57, 59), breakfast, at: TestHelpers.clock(8, 0)), .reposition)
    }

    func testNotInteractiveDoesNothing() {
        XCTAssertEqual(decide(seen(nil, 7, 59), breakfast, at: TestHelpers.clock(8, 0), interactive: false), .nothing)
        XCTAssertEqual(decide(seen("b", 8, 29), nil, at: TestHelpers.clock(8, 30), interactive: false), .nothing)
    }

    func testNoPreviousObservationRepositionsSilently() {
        XCTAssertEqual(decide(nil, breakfast, at: TestHelpers.clock(8, 0)), .reposition)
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

    func testIndexesAtUseTheGivenDate() async {
        let a = TestHelpers.makeTask("A", from: TestHelpers.timeOfDay(8, 0), to: TestHelpers.timeOfDay(9, 0))
        let b = TestHelpers.makeTask("B", from: TestHelpers.timeOfDay(9, 0), to: TestHelpers.timeOfDay(10, 0))
        let c = TestHelpers.makeTask("C", from: TestHelpers.timeOfDay(11, 0), to: TestHelpers.timeOfDay(12, 0))
        service.fetchResult = .success([a, b, c])
        let vm = makeViewModel()  // reloj inyectado: 08:15
        await vm.loadTasks()
        XCTAssertEqual(vm.getCurrentTaskIndex(), 0)
        XCTAssertEqual(vm.getNextTaskIndex(), 1)
        XCTAssertEqual(vm.getCurrentTaskIndex(at: TestHelpers.clock(9, 0)), 1)
        XCTAssertEqual(vm.getNextTaskIndex(at: TestHelpers.clock(9, 0)), 2)
        XCTAssertNil(vm.getCurrentTaskIndex(at: TestHelpers.clock(10, 30)), "Hueco entre tareas")
        XCTAssertEqual(vm.getNextTaskIndex(at: TestHelpers.clock(10, 30)), 2)
        XCTAssertNil(vm.getNextTaskIndex(at: TestHelpers.clock(11, 0)))
        XCTAssertEqual(vm.getNextTask(at: TestHelpers.clock(7, 0))?.id, a.id)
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
