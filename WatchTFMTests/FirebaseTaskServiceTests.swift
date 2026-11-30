import XCTest
@testable import WatchTFM

/// `FirebaseTaskService` (REST de Realtime Database) con `MockAuthService` +
/// `StubURLProtocol`: sin red ni sesión de Firebase.
final class FirebaseTaskServiceTests: XCTestCase {

    private var auth: MockAuthService!
    private var service: FirebaseTaskService!
    private let base = FirebaseTaskService.defaultBaseURL

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        // Por defecto la tarea existe: la comprobación previa de `complete`/`recordHelp` lee su nombre.
        StubURLProtocol.handler = Self.existingTaskHandler()
        auth = MockAuthService(currentUserID: "uid-123")
        auth.tokenResult = .success("token-abc")
        service = FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession())
    }

    override func tearDown() {
        StubURLProtocol.reset()
        service = nil
        auth = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// `GET …/name.json` responde con `name` (o `null`: la tarea no existe); el resto, con `other`.
    private static func existingTaskHandler(name: String? = "Desayuno",
                                            other: StubURLProtocol.Response = .init()) -> (URLRequest) -> StubURLProtocol.Response {
        return { request in
            guard request.httpMethod == "GET", request.url?.path.hasSuffix("/name.json") == true else { return other }
            return .json(name.map { "\"\($0)\"" } ?? "null")
        }
    }

    /// Exactamente dos peticiones: la comprobación de existencia y el `PATCH`, que se devuelve.
    private func existenceCheckThenPatch(taskID: String = "task-1",
                                         file: StaticString = #filePath, line: UInt = #line) throws -> StubURLProtocol.RecordedRequest {
        let requests = StubURLProtocol.recordedRequests
        XCTAssertEqual(requests.map(\.method), ["GET", "PATCH"], file: file, line: line)
        XCTAssertEqual(requests.first?.url.absoluteString,
                       base + "/users/uid-123/taskItems/\(taskID)/name.json?auth=token-abc", file: file, line: line)
        return try XCTUnwrap(requests.last, file: file, line: line)
    }

    private func makeTask(id: String = "task-1") -> PictoTask {
        PictoTask(id: id, imageData: Data([1, 2, 3]), name: "Desayuno",
                  startDate: TestHelpers.timeOfDay(8, 0), endDate: TestHelpers.timeOfDay(9, 0),
                  avgColorData: Data([4, 5]))
    }

    /// La única petición registrada.
    private func singleRequest(file: StaticString = #filePath, line: UInt = #line) throws -> StubURLProtocol.RecordedRequest {
        let requests = StubURLProtocol.recordedRequests
        XCTAssertEqual(requests.count, 1, file: file, line: line)
        return try XCTUnwrap(requests.first, file: file, line: line)
    }

    /// Comprueba que `operation` lanza un error que cumple `matches`.
    private func assertThrows<T>(_ operation: () async throws -> T,
                                 _ message: String = "",
                                 file: StaticString = #filePath, line: UInt = #line,
                                 matches: (Error) -> Bool) async {
        do {
            _ = try await operation()
            XCTFail("Se esperaba un error. \(message)", file: file, line: line)
        } catch {
            XCTAssertTrue(matches(error), "Error inesperado: \(error). \(message)", file: file, line: line)
        }
    }

    private func assertThrows<T>(_ expected: TaskServiceError,
                                 file: StaticString = #filePath, line: UInt = #line,
                                 _ operation: () async throws -> T) async {
        await assertThrows(operation, "\(expected)", file: file, line: line) { ($0 as? TaskServiceError) == expected }
    }

    /// Las seis operaciones del servicio, para comprobar comportamientos comunes.
    private var allOperations: [(name: String, run: () async throws -> Void)] {
        let task = makeTask()
        return [
            ("fetch", { _ = try await self.service.fetchTasks() }),
            ("save", { try await self.service.save(task) }),
            ("update", { try await self.service.update(task) }),
            ("complete", { try await self.service.complete(taskID: task.id, isSuccess: true, progress: 0.5, at: Date()) }),
            ("recordHelp", { try await self.service.recordHelp(taskID: task.id, at: Date()) }),
            ("delete", { try await self.service.delete(taskID: task.id) })
        ]
    }

    private func taskJSON(name: String, start: TimeInterval, end: TimeInterval,
                          lastTimeTaskDone: TimeInterval? = nil, extra: String? = nil) -> String {
        var json = #""imageData":"AQID","name":"\#(name)","startDate":\#(start),"endDate":\#(end),"avgColorData":"BAU=""#
        if let last = lastTimeTaskDone { json += #","lastTimeTaskDone":\#(last)"# }
        if let extra = extra { json += "," + extra }
        return "{\(json)}"
    }

    // MARK: - Sin usuario / token

    func testRequestsWithoutUserThrowNotAuthenticatedAndSendNothing() async {
        auth.currentUserID = nil
        for operation in allOperations {
            await assertThrows(.notAuthenticated, operation.run)
        }
        XCTAssertEqual(auth.idTokenCallCount, 0)
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testAuthNotAuthenticatedWhileGettingTokenIsNotAuthenticated() async {
        auth.tokenResult = .failure(AuthServiceError.notAuthenticated)
        await assertThrows(.notAuthenticated) { try await self.service.fetchTasks() }
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testTokenErrorIsRethrownAndSendsNothing() async {
        auth.tokenResult = .failure(MockError(message: "token"))
        for operation in allOperations {
            await assertThrows(operation.run, operation.name) { ($0 as? MockError)?.message == "token" }
        }
        XCTAssertEqual(auth.idTokenCallCount, allOperations.count)
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    func testEmptyTokenIsMissingTokenAndSendsNothing() async {
        auth.tokenResult = .success("")
        for operation in allOperations {
            await assertThrows(.missingToken, operation.run)
        }
        XCTAssertTrue(StubURLProtocol.recordedRequests.isEmpty)
    }

    // MARK: - Códigos HTTP (Bug 17)

    func testEveryRequestRequires2xx() async {
        for status in [401, 404, 500] {
            StubURLProtocol.handler = { _ in .json(#"{"error":"Permission denied"}"#, status: status) }
            for operation in allOperations {
                await assertThrows(.http(statusCode: status), operation.run)
            }
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, 3 * allOperations.count)
    }

    func testEvery2xxSucceeds() async throws {
        for status in [200, 201] {
            StubURLProtocol.handler = Self.existingTaskHandler(other: .json("null", status: status))
            for operation in allOperations {
                try await operation.run()
            }
        }
    }

    func testTransportErrorIsRethrown() async {
        StubURLProtocol.handler = { _ in .failure() }
        for operation in allOperations {
            await assertThrows(operation.run, operation.name) { ($0 as? URLError)?.code == .notConnectedToInternet }
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, allOperations.count)
    }

    // MARK: - save

    func testSavePutsTaskJSONToItsOwnNode() async throws {
        // Bug 15 corregido: PUT a /taskItems/{id}.json, el id local es la clave en Firebase.
        let task = makeTask()
        try await service.save(task)
        let request = try singleRequest()

        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1.json?auth=token-abc")
        XCTAssertEqual(request.method, "PUT")
        let body = try request.jsonBody()
        XCTAssertEqual(Set(body.keys), ["imageData", "name", "startDate", "endDate", "avgColorData"])
        XCTAssertEqual(body["imageData"] as? String, "AQID")
        XCTAssertEqual(body["avgColorData"] as? String, "BAU=")
        XCTAssertEqual(body["name"] as? String, "Desayuno")
        XCTAssertEqual(body["startDate"] as? Double, task.startDate.timeIntervalSince1970)
        XCTAssertEqual(body["endDate"] as? Double, task.endDate.timeIntervalSince1970)
        XCTAssertNil(body["id"], "El id va en la ruta, no en el cuerpo")
    }

    func testSavedTaskIsReadBackWithTheSameId() async throws {
        try await service.save(makeTask(id: "local-uuid"))
        let saved = try XCTUnwrap(StubURLProtocol.recordedRequests.first?.body)
        let savedJSON = String(decoding: saved, as: UTF8.self)
        StubURLProtocol.handler = { _ in .json(#"{"local-uuid":\#(savedJSON)}"#) }
        let tasks = try await service.fetchTasks()
        XCTAssertEqual(tasks.map(\.id), ["local-uuid"])
        XCTAssertEqual(tasks.first?.name, "Desayuno")
    }

    // MARK: - update

    func testUpdatePatchesOnlyEditableFieldsToTaskNode() async throws {
        let stats = TaskStats(successCount: 3, failedCount: 1, helpCount: 2, progressSamples: [0.5])
        let task = PictoTask(id: "task-1",
                             imageData: Data([1, 2, 3]),
                             name: "Desayuno editado",
                             startDate: TestHelpers.timeOfDay(8, 30),
                             endDate: TestHelpers.timeOfDay(9, 15),
                             avgColorData: Data([4, 5]),
                             taskTodayDone: true,
                             stats: stats)
        try await service.update(task)
        let request = try existenceCheckThenPatch()

        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        let body = try request.jsonBody()
        XCTAssertEqual(Set(body.keys), ["imageData", "name", "startDate", "endDate", "avgColorData"])
        XCTAssertEqual(body["imageData"] as? String, "AQID")
        XCTAssertEqual(body["avgColorData"] as? String, "BAU=")
        XCTAssertEqual(body["name"] as? String, "Desayuno editado")
        XCTAssertEqual(body["startDate"] as? Double, task.startDate.timeIntervalSince1970)
        XCTAssertEqual(body["endDate"] as? Double, task.endDate.timeIntervalSince1970)
        XCTAssertNil(body["lastTimeTaskDone"])
        XCTAssertNil(body["success"])
        XCTAssertNil(body["failed"])
        XCTAssertNil(body["help"])
        XCTAssertNil(body["id"])
    }

    func testUpdateNon2xxThrows() async {
        StubURLProtocol.handler = { _ in .json(#"{"error":"Permission denied"}"#, status: 403) }
        await assertThrows(.http(statusCode: 403)) {
            try await self.service.update(self.makeTask())
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, 1)
    }

    func testUpdateOnADeletedTaskThrowsTaskNotFoundAndSendsNoPatch() async {
        StubURLProtocol.handler = Self.existingTaskHandler(name: nil)
        await assertThrows(.taskNotFound) {
            try await self.service.update(self.makeTask())
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.map(\.method), ["GET"])
        XCTAssertEqual(StubURLProtocol.recordedRequests.first?.url.path, "/users/uid-123/taskItems/task-1/name.json")
    }

    // MARK: - complete

    func testCompleteSuccessIsOneMultiPathPatchOnTheTaskNode() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await service.complete(taskID: "task-1", isSuccess: true, progress: 0.25, at: date)
        let request = try existenceCheckThenPatch()
        // El nodo de la tarea, sin "/.json" final: las rutas van dentro del cuerpo.
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        try assertCompletionBody(request, node: "success", progress: 0.25, date: 1_700_000_000)
    }

    func testCompleteFailurePatchesAnEntryUnderFailed() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_500)
        try await service.complete(taskID: "task-1", isSuccess: false, progress: 1, at: date)
        let request = try existenceCheckThenPatch()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        try assertCompletionBody(request, node: "failed", progress: 1, date: 1_700_000_500)
    }

    func testCompleteUsesANewResultKeyEachTime() async throws {
        try await service.complete(taskID: "task-1", isSuccess: true, progress: 0.5, at: Date())
        try await service.complete(taskID: "task-1", isSuccess: true, progress: 0.5, at: Date())
        let patches = StubURLProtocol.recordedRequests.filter { $0.method == "PATCH" }
        let keys = try patches.map { try XCTUnwrap($0.jsonBody().keys.first { $0.hasPrefix("success/") }) }
        XCTAssertEqual(keys.count, 2)
        XCTAssertNotEqual(keys[0], keys[1])
    }

    func testCompleteNon2xxThrows() async {
        StubURLProtocol.handler = { _ in .json("{}", status: 500) }
        await assertThrows(.http(statusCode: 500)) {
            try await self.service.complete(taskID: "task-1", isSuccess: true, progress: 0.5, at: Date())
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.count, 1, "Falla la comprobación previa: sin reintentos ni escritura")
    }

    func testCompleteOnADeletedTaskThrowsTaskNotFoundAndSendsNoPatch() async {
        // Un PATCH sobre una tarea borrada en el otro dispositivo crearía un nodo huérfano.
        StubURLProtocol.handler = Self.existingTaskHandler(name: nil)
        await assertThrows(.taskNotFound) {
            try await self.service.complete(taskID: "task-1", isSuccess: true, progress: 0.5, at: Date())
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.map(\.method), ["GET"])
    }

    func testCompleteWithUndecodableExistenceResponseIsInvalidResponseAndSendsNoPatch() async {
        StubURLProtocol.handler = { _ in .json("no es json") }
        await assertThrows(.invalidResponse) {
            try await self.service.complete(taskID: "task-1", isSuccess: true, progress: 0.5, at: Date())
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests.map(\.method), ["GET"])
    }

    /// Exactamente dos claves: `lastTimeTaskDone` y `<node>/<UUID nuevo>` con el progreso.
    private func assertCompletionBody(_ request: StubURLProtocol.RecordedRequest, node: String,
                                      progress: Double, date: TimeInterval) throws {
        let body = try request.jsonBody()
        XCTAssertEqual(body.count, 2, "Cuerpo: \(body)")
        XCTAssertEqual(body["lastTimeTaskDone"] as? Double, date)
        let resultKey = try XCTUnwrap(body.keys.first { $0 != "lastTimeTaskDone" })
        let parts = resultKey.split(separator: "/", omittingEmptySubsequences: false)
        XCTAssertEqual(parts.count, 2, "Clave multi-ruta: \(resultKey)")
        XCTAssertEqual(parts.first.map(String.init), node)
        XCTAssertNotNil(UUID(uuidString: String(parts.last ?? "")), "La clave termina en un UUID nuevo: \(resultKey)")
        XCTAssertEqual(body[resultKey] as? Double, progress)
    }

    // MARK: - recordHelp

    func testRecordHelpPatchesOneTimestampEntryUnderHelp() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000.5)
        try await service.recordHelp(taskID: "task-1", at: date)
        let request = try existenceCheckThenPatch()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/task-1/help.json?auth=token-abc")
        XCTAssertEqual(request.method, "PATCH")
        let body = try request.jsonBody()
        XCTAssertEqual(body.count, 1)
        let key = try XCTUnwrap(body.keys.first)
        XCTAssertNotNil(UUID(uuidString: key), "La clave es un UUID nuevo: \(key)")
        XCTAssertEqual(body[key] as? Double, date.timeIntervalSince1970)
    }

    func testRecordHelpUsesANewKeyEachTime() async throws {
        try await service.recordHelp(taskID: "task-1", at: Date())
        try await service.recordHelp(taskID: "task-1", at: Date())
        let patches = StubURLProtocol.recordedRequests.filter { $0.method == "PATCH" }
        let keys = try patches.map { try XCTUnwrap($0.jsonBody().keys.first) }
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(Set(keys).count, 2)
    }

    func testRecordHelpNon2xxThrows() async {
        StubURLProtocol.handler = { _ in .json(#"{"error":"Permission denied"}"#, status: 403) }
        await assertThrows(.http(statusCode: 403)) { try await self.service.recordHelp(taskID: "task-1", at: Date()) }
    }

    func testRecordHelpOnADeletedTaskThrowsTaskNotFoundAndSendsNoPatch() async {
        StubURLProtocol.handler = Self.existingTaskHandler(name: nil)
        await assertThrows(.taskNotFound) { try await self.service.recordHelp(taskID: "task-1", at: Date()) }
        XCTAssertEqual(StubURLProtocol.recordedRequests.map(\.method), ["GET"])
        XCTAssertEqual(StubURLProtocol.recordedRequests.first?.url.path, "/users/uid-123/taskItems/task-1/name.json")
    }

    // MARK: - delete

    func testDeleteSendsDeleteToTaskNode() async throws {
        try await service.delete(taskID: "-Nabc")
        let request = try singleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems/-Nabc.json?auth=token-abc")
        XCTAssertEqual(request.method, "DELETE")
        XCTAssertTrue(request.body?.isEmpty ?? true)
    }

    // MARK: - fetchTasks

    func testFetchSendsGetToTaskItems() async throws {
        StubURLProtocol.handler = { _ in .json("{}") }
        _ = try await service.fetchTasks()
        let request = try singleRequest()
        XCTAssertEqual(request.url.absoluteString, base + "/users/uid-123/taskItems.json?auth=token-abc")
        XCTAssertEqual(request.method, "GET")
    }

    func testFetchNullBodyIsEmptyList() async throws {
        // Bug 17 corregido: un usuario sin tareas (`null`) es una lista vacía.
        StubURLProtocol.handler = { _ in .json("null") }
        let tasks = try await service.fetchTasks()
        XCTAssertTrue(tasks.isEmpty)
    }

    func testFetchNonDictionaryJSONLoadsNothing() async throws {
        for body in ["[]", "{}", "42", #""texto""#] {
            StubURLProtocol.handler = { _ in .json(body) }
            let tasks = try await service.fetchTasks()
            XCTAssertTrue(tasks.isEmpty, body)
        }
    }

    func testFetchUndecodableBodyIsInvalidResponse() async {
        for body in ["", "no es json", "{"] {
            StubURLProtocol.handler = { _ in .json(body) }
            await assertThrows(.invalidResponse) { try await self.service.fetchTasks() }
        }
    }

    func testFetch401IsAnErrorNotAnEmptyList() async {
        // Bug 17 corregido: antes el cuerpo {"error": …} de un 401 llegaba como `.loaded([])`.
        StubURLProtocol.handler = { _ in .json(#"{"error":"Permission denied"}"#, status: 401) }
        await assertThrows(.http(statusCode: 401)) { try await self.service.fetchTasks() }
    }

    func testFetchLoadsSortedTasksSkipsInvalidOnes() async throws {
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
        let tasks = try await service.fetchTasks()
        XCTAssertEqual(tasks.map(\.id), ["-Na", "-Nb"])
        XCTAssertEqual(tasks.map(\.name), ["Levantarse", "Comer"])
        XCTAssertEqual(tasks[0].startDate.timeIntervalSince1970, seven)
        XCTAssertEqual(tasks[0].endDate.timeIntervalSince1970, seven + 1800)
        XCTAssertEqual(tasks[0].imageData, "AQID")
        XCTAssertEqual(tasks[0].avgColorData, "BAU=")
    }

    func testFetchTaskTodayDoneComesFromLastTimeTaskDone() async throws {
        let todayStart = Calendar.current.startOfDay(for: Date())
        let json = """
        {
          "-Ntoday": \(taskJSON(name: "hoy", start: 1, end: 2, lastTimeTaskDone: Date().timeIntervalSince1970)),
          "-Nyesterday": \(taskJSON(name: "ayer", start: 3, end: 4, lastTimeTaskDone: todayStart.timeIntervalSince1970 - 1)),
          "-Nnever": \(taskJSON(name: "nunca", start: 5, end: 6))
        }
        """
        StubURLProtocol.handler = { _ in .json(json) }
        let tasks = try await service.fetchTasks()
        let done = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.taskTodayDone) })
        XCTAssertEqual(done, ["-Ntoday": true, "-Nyesterday": false, "-Nnever": false])
    }

    func testFetchTaskTodayDoneUsesTheInjectedClock() async throws {
        // Una app que sigue viva tras medianoche: lo hecho ayer ya no cuenta como hecho hoy.
        let doneAt = TestHelpers.clock(20, 0)  // 15/3/2026 20:00
        let json = #"{"-N1": \#(taskJSON(name: "A", start: 1, end: 2, lastTimeTaskDone: doneAt.timeIntervalSince1970))}"#
        StubURLProtocol.handler = { _ in .json(json) }

        var now = TestHelpers.clock(23, 59)
        let clockedService = FirebaseTaskService(auth: auth, session: StubURLProtocol.makeSession(), now: { now })
        let sameDay = try await clockedService.fetchTasks()
        XCTAssertEqual(sameDay.map(\.taskTodayDone), [true])

        now = Calendar.current.date(byAdding: .day, value: 1, to: TestHelpers.clock(0, 1))!
        let nextDay = try await clockedService.fetchTasks()
        XCTAssertEqual(nextDay.map(\.taskTodayDone), [false])
    }

    // MARK: - fetchTasks: estadísticas

    private func fetchSingleTaskStats(_ extra: String?) async throws -> TaskStats {
        StubURLProtocol.handler = { _ in .json("{\"-N1\": \(self.taskJSON(name: "A", start: 1, end: 2, extra: extra))}") }
        let tasks = try await service.fetchTasks()
        XCTAssertEqual(tasks.count, 1, "Las estadísticas nunca descartan la tarea")
        return try XCTUnwrap(tasks.first).stats
    }

    func testFetchParsesSuccessFailedAndHelpMaps() async throws {
        let stats = try await fetchSingleTaskStats("""
        "success": {"a": 0.5, "b": 1, "c": 0.25},
        "failed": {"d": 0},
        "help": {"e": 1700000000, "f": 1700000100.5}
        """)
        XCTAssertEqual(stats.successCount, 3)
        XCTAssertEqual(stats.failedCount, 1)
        XCTAssertEqual(stats.helpCount, 2)
        XCTAssertEqual(stats.finishedCount, 4)
        XCTAssertEqual(stats.progressSamples.sorted(), [0, 0.25, 0.5, 1])
        XCTAssertEqual(try XCTUnwrap(stats.averageProgress), 0.4375, accuracy: 1e-9)
    }

    func testFetchWithoutStatsMapsHasZeroStats() async throws {
        let stats = try await fetchSingleTaskStats(nil)
        XCTAssertEqual(stats, TaskStats())
        XCTAssertNil(stats.averageProgress)
    }

    func testFetchStatsMapsThatAreNotDictionariesCountAsEmpty() async throws {
        let stats = try await fetchSingleTaskStats(#""success": 3, "failed": "x", "help": [1, 2]"#)
        XCTAssertEqual(stats, TaskStats())
    }

    func testFetchSkipsInvalidStatsEntriesAndClampsProgress() async throws {
        let stats = try await fetchSingleTaskStats("""
        "success": {"a": 0.5, "b": "texto", "c": true, "d": null, "e": {"x": 1}, "f": 1.5},
        "failed": {"g": -0.2, "h": false},
        "help": {"i": 1700000000, "j": "ayer", "k": true}
        """)
        XCTAssertEqual(stats.successCount, 2)
        XCTAssertEqual(stats.failedCount, 1)
        XCTAssertEqual(stats.helpCount, 1)
        XCTAssertEqual(stats.progressSamples.sorted(), [0, 0.5, 1], "Fuera de 0...1 se recorta")
    }
}
