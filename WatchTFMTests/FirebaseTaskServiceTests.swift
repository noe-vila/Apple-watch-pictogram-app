import XCTest
@testable import WatchTFM

/// Caracterización de `FirebaseTaskService` (REST de Realtime Database) con
/// `MockAuthService` + `StubURLProtocol`: sin red ni sesión de Firebase.
final class FirebaseTaskServiceTests: XCTestCase {

    private var auth: MockAuthService!
    private var service: FirebaseTaskService!
    private let base = FirebaseTaskService.defaultBaseURL

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        auth = MockAuthService(currentUserID: "uid-123")
        auth.tokenResult = ("uid-123", "token-abc", nil)
        service = FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession())
    }

    override func tearDown() {
        StubURLProtocol.reset()
        service = nil
        auth = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeTask(id: String = "task-1") -> PictoTask {
        PictoTask(id: id, imageData: Data([1, 2, 3]), name: "Desayuno",
                  startDate: TestHelpers.timeOfDay(8, 0), endDate: TestHelpers.timeOfDay(9, 0),
                  avgColorData: Data([4, 5]))
    }

    /// Espera a que el stub reciba exactamente una petición y la devuelve.
    private func waitForSingleRequest(file: StaticString = #filePath, line: UInt = #line) throws -> StubURLProtocol.RecordedRequest {
        let received = XCTestExpectation(description: "petición recibida")
        received.assertForOverFulfill = false
        StubURLProtocol.onRequest = { _ in received.fulfill() }
        if !StubURLProtocol.recordedRequests.isEmpty { received.fulfill() }
        wait(for: [received], timeout: 2)
        let requests = StubURLProtocol.recordedRequests
        XCTAssertEqual(requests.count, 1, file: file, line: line)
        return try XCTUnwrap(requests.first, file: file, line: line)
    }

    /// Ejecuta `action` pasándole un `onSuccess` y espera a que se llame (o comprueba que no se llama).
    private func runExpectingOnSuccess(_ expected: Bool,
                                       _ action: (@escaping () -> Void) -> Void) -> Bool? {
        let called = expectation(description: "onSuccess")
        called.isInverted = !expected
        var calledOnMain: Bool?
        action {
            calledOnMain = Thread.isMainThread
            called.fulfill()
        }
        wait(for: [called], timeout: expected ? 2 : 0.5)
        return calledOnMain
    }

    private func fetch() -> (outcome: TaskFetchOutcome, onMain: Bool) {
        let done = expectation(description: "fetchTasks")
        var result: (TaskFetchOutcome, Bool)?
        service.fetchTasks { outcome in
            result = (outcome, Thread.isMainThread)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return result!
    }

    private func loadedTasks(_ outcome: TaskFetchOutcome, file: StaticString = #filePath, line: UInt = #line) -> [PictoTask]? {
        if case .loaded(let tasks) = outcome { return tasks }
        XCTFail("Se esperaba .loaded, llegó \(outcome)", file: file, line: line)
        return nil
    }

    private func taskJSON(name: String, start: TimeInterval, end: TimeInterval,
                          lastTimeTaskDone: TimeInterval? = nil) -> String {
        var json = #""imageData":"AQID","name":"\#(name)","startDate":\#(start),"endDate":\#(end),"avgColorData":"BAU=""#
        if let last = lastTimeTaskDone { json += #","lastTimeTaskDone":\#(last)"# }
        return "{\(json)}"
    }

    // MARK: - Sin usuario / token

    func testRequestsWithoutUserSendNothingAndDoNotAskForToken() {
        auth.currentUserID = nil
        let task = makeTask()
        service.save(task)
        service.markDone(task) { XCTFail("onSuccess sin usuario") }
        service.finish(task, isSuccess: true) { XCTFail("onSuccess sin usuario") }
        service.delete(task) { XCTFail("onSuccess sin usuario") }
        XCTAssertEqual(auth.getIDTokenCallCount, 0)
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testTokenErrorOrMissingTokenSendsNothing() {
        let task = makeTask()
        auth.tokenResult = (nil, nil, MockError(message: "token"))
        service.save(task)
        auth.tokenResult = ("uid-123", nil, nil)
        service.delete(task) { XCTFail("onSuccess sin token") }
        auth.tokenResult = (nil, "token-abc", nil)
        service.markDone(task) { XCTFail("onSuccess sin uid") }
        XCTAssertEqual(auth.getIDTokenCallCount, 3)
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    // MARK: - save

    func testSavePostsTaskJSONToTaskItems() throws {
        let task = makeTask()
        service.save(task)
        let request = try waitForSingleRequest()

        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems.json?auth=token-abc")
        XCTAssertEqual(request.method, "POST")
        let body = try request.jsonBody()
        XCTAssertEqual(Set(body.keys), ["imageData", "name", "startDate", "endDate", "avgColorData"])
        XCTAssertEqual(body["imageData"] as? String, "AQID")
        XCTAssertEqual(body["avgColorData"] as? String, "BAU=")
        XCTAssertEqual(body["name"] as? String, "Desayuno")
        XCTAssertEqual(body["startDate"] as? Double, task.startDate.timeIntervalSince1970)
        XCTAssertEqual(body["endDate"] as? Double, task.endDate.timeIntervalSince1970)
        XCTAssertNil(body["id"], "El id local no se envía (Bug 15)")
    }

    // MARK: - markDone

    func testMarkDonePatchesLastTimeTaskDoneAndCallsOnSuccessOffMain() throws {
        let before = Date().timeIntervalSince1970
        let onMain = runExpectingOnSuccess(true) { service.markDone(makeTask(), onSuccess: $0) }
        let after = Date().timeIntervalSince1970
        XCTAssertEqual(onMain, false, "Comportamiento actual: onSuccess en la cola de URLSession")

        let request = try waitForSingleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1/.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        let body = try request.jsonBody()
        XCTAssertEqual(Array(body.keys), ["lastTimeTaskDone"])
        let timestamp = try XCTUnwrap(body["lastTimeTaskDone"] as? Double)
        XCTAssertGreaterThanOrEqual(timestamp, before)
        XCTAssertLessThanOrEqual(timestamp, after)
    }

    func testMarkDoneNon2xxDoesNotCallOnSuccess() throws {
        StubURLProtocol.handler = { _ in .json(#"{"error":"Permission denied"}"#, status: 401) }
        _ = runExpectingOnSuccess(false) { service.markDone(makeTask(), onSuccess: $0) }
        XCTAssertEqual(try waitForSingleRequest().method, "PATCH")
    }

    func testMarkDoneTransportErrorDoesNotCallOnSuccess() throws {
        StubURLProtocol.handler = { _ in .failure() }
        _ = runExpectingOnSuccess(false) { service.markDone(makeTask(), onSuccess: $0) }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, 1)
    }

    // MARK: - finish

    func testFinishSuccessPatchesOneProgressEntryUnderSuccess() throws {
        let onMain = runExpectingOnSuccess(true) { service.finish(makeTask(), isSuccess: true, onSuccess: $0) }
        XCTAssertEqual(onMain, false)

        let request = try waitForSingleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1/success.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        try assertSingleProgressEntry(request)
    }

    func testFinishFailurePatchesUnderFailed() throws {
        let onMain = runExpectingOnSuccess(true) { service.finish(makeTask(), isSuccess: false, onSuccess: $0) }
        XCTAssertEqual(onMain, false)

        let request = try waitForSingleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1/failed.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        try assertSingleProgressEntry(request)
    }

    func testFinishNon2xxDoesNotCallOnSuccess() {
        StubURLProtocol.handler = { _ in Response(statusCode: 500) }
        _ = runExpectingOnSuccess(false) { service.finish(makeTask(), isSuccess: true, onSuccess: $0) }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, 1)
    }

    private func assertSingleProgressEntry(_ request: StubURLProtocol.RecordedRequest) throws {
        let body = try request.jsonBody()
        XCTAssertEqual(body.count, 1)
        let key = try XCTUnwrap(body.keys.first)
        XCTAssertNotNil(UUID(uuidString: key), "La clave es un UUID nuevo: \(key)")
        let progress = try XCTUnwrap(body[key] as? Double)
        XCTAssertGreaterThanOrEqual(progress, 0)
        XCTAssertLessThanOrEqual(progress, 1)
    }

    // MARK: - delete

    func testDeleteSendsDeleteToTaskNodeAndCallsOnSuccessOffMain() throws {
        let onMain = runExpectingOnSuccess(true) { service.delete(makeTask(id: "-Nabc"), onSuccess: $0) }
        XCTAssertEqual(onMain, false)

        let request = try waitForSingleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/-Nabc.json?auth=token-abc")
        XCTAssertEqual(request.method, "DELETE")
        XCTAssertTrue(request.body?.isEmpty ?? true)
    }

    func testDeleteNon2xxOrTransportErrorDoesNotCallOnSuccess() {
        StubURLProtocol.handler = { _ in Response(statusCode: 404) }
        _ = runExpectingOnSuccess(false) { service.delete(makeTask(), onSuccess: $0) }
        StubURLProtocol.handler = { _ in .failure() }
        _ = runExpectingOnSuccess(false) { service.delete(makeTask(), onSuccess: $0) }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, 2)
    }

    // MARK: - fetchTasks: ramas de error

    func testFetchWithoutUserIsNotAuthenticatedSynchronously() {
        auth.currentUserID = nil
        var outcome: TaskFetchOutcome?
        service.fetchTasks { outcome = $0 }
        guard case .notAuthenticated? = outcome else { return XCTFail("Llegó \(String(describing: outcome))") }
        XCTAssertEqual(auth.getIDTokenCallCount, 0)
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testFetchTokenError() {
        auth.tokenResult = (nil, nil, MockError(message: "token"))
        var outcome: TaskFetchOutcome?
        service.fetchTasks { outcome = $0 }
        guard case .tokenError? = outcome else { return XCTFail("Llegó \(String(describing: outcome))") }
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testFetchMissingTokenOrUid() {
        for result: (String?, String?) in [("uid-123", nil), (nil, "token-abc")] {
            auth.tokenResult = (result.0, result.1, nil)
            var outcome: TaskFetchOutcome?
            service.fetchTasks { outcome = $0 }
            guard case .missingToken? = outcome else { return XCTFail("Llegó \(String(describing: outcome))") }
        }
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testFetchTransportErrorIsRequestFailedOffMain() throws {
        StubURLProtocol.handler = { _ in .failure() }
        let result = fetch()
        guard case .requestFailed = result.outcome else { return XCTFail("Llegó \(result.outcome)") }
        XCTAssertFalse(result.onMain, "Comportamiento actual: .requestFailed no se despacha a main")
    }

    func testFetchNullBodyIsParseFailed() {
        // JSONSerialization sin .fragmentsAllowed: el `null` que devuelve Firebase para un
        // usuario sin tareas se trata como error de parseo (no como lista vacía).
        StubURLProtocol.handler = { _ in .json("null") }
        let result = fetch()
        guard case .parseFailed = result.outcome else { return XCTFail("Llegó \(result.outcome)") }
        XCTAssertTrue(result.onMain)
    }

    // MARK: - fetchTasks: carga

    func testFetchSendsGetToTaskItems() throws {
        StubURLProtocol.handler = { _ in .json("{}") }
        _ = fetch()
        let request = try waitForSingleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems.json?auth=token-abc")
        XCTAssertEqual(request.method, "GET")
    }

    func testFetchEmptyArrayBodyLoadsNothing() {
        StubURLProtocol.handler = { _ in .json("[]") }
        let result = fetch()
        XCTAssertEqual(loadedTasks(result.outcome)?.count, 0)
        XCTAssertTrue(result.onMain)
    }

    func testFetchDoesNotCheckHTTPStatus() {
        // Un 401 con cuerpo de error de Firebase se parsea como diccionario: su única
        // entrada no es una tarea válida y se descarta, así que llega `.loaded([])`.
        StubURLProtocol.handler = { _ in .json(#"{"error":"Permission denied"}"#, status: 401) }
        XCTAssertEqual(loadedTasks(fetch().outcome)?.count, 0)
    }

    func testFetchLoadsSortedTasksSkipsInvalidOnesOnMain() throws {
        let nine = TestHelpers.timeOfDay(9, 0).timeIntervalSince1970
        let seven = TestHelpers.timeOfDay(7, 0).timeIntervalSince1970
        let json = """
        {
          "-Nb": \(taskJSON(name: "Comer", start: nine, end: nine + 1800)),
          "-Na": \(taskJSON(name: "Levantarse", start: seven, end: seven + 1800)),
          "-Nbad1": {"imageData":"AQID","startDate":1,"endDate":2,"avgColorData":"BAU="},
          "-Nbad2": {"imageData":"!!!","name":"x","startDate":1,"endDate":2,"avgColorData":"BAU="},
          "-Nbad3": "texto"
        }
        """
        StubURLProtocol.handler = { _ in .json(json) }
        let result = fetch()
        XCTAssertTrue(result.onMain)
        let tasks = try XCTUnwrap(loadedTasks(result.outcome))
        XCTAssertEqual(tasks.map(\.id), ["-Na", "-Nb"])
        XCTAssertEqual(tasks.map(\.name), ["Levantarse", "Comer"])
        XCTAssertEqual(tasks[0].startDate.timeIntervalSince1970, seven)
        XCTAssertEqual(tasks[0].endDate.timeIntervalSince1970, seven + 1800)
        XCTAssertEqual(tasks[0].imageData, "AQID")
        XCTAssertEqual(tasks[0].avgColorData, "BAU=")
    }

    func testFetchTaskTodayDoneComesFromLastTimeTaskDone() throws {
        let todayStart = Calendar.current.startOfDay(for: Date())
        let json = """
        {
          "-Ntoday": \(taskJSON(name: "hoy", start: 1, end: 2, lastTimeTaskDone: Date().timeIntervalSince1970)),
          "-Nyesterday": \(taskJSON(name: "ayer", start: 3, end: 4, lastTimeTaskDone: todayStart.timeIntervalSince1970 - 1)),
          "-Nnever": \(taskJSON(name: "nunca", start: 5, end: 6))
        }
        """
        StubURLProtocol.handler = { _ in .json(json) }
        let tasks = try XCTUnwrap(loadedTasks(fetch().outcome))
        let done = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.taskTodayDone) })
        XCTAssertEqual(done, ["-Ntoday": true, "-Nyesterday": false, "-Nnever": false])
    }
}

private typealias Response = StubURLProtocol.Response
