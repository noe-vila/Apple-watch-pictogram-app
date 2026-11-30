//
//  TaskService.swift
//  WatchTFM
//

import Foundation

enum TaskServiceError: Error, Equatable {
    /// No hay usuario de Firebase.
    case notAuthenticated
    /// Firebase no devolvió token.
    case missingToken
    /// Respuesta HTTP fuera de 2xx.
    case http(statusCode: Int)
    /// Respuesta que no es HTTP o cuerpo que no es JSON.
    case invalidResponse
    /// La tarea ya no existe en Firebase (p. ej. se borró desde el otro dispositivo).
    case taskNotFound
}

protocol TaskServiceProtocol {
    func fetchTasks() async throws -> [PictoTask]
    /// Crea o sobrescribe el nodo `/taskItems/{task.id}`: el id local es la clave de Firebase.
    func save(_ task: PictoTask) async throws
    /// Actualiza los campos editables de `/taskItems/{task.id}` sin tocar el historial (`lastTimeTaskDone`, `success`, `failed`, `help`).
    /// Lanza `TaskServiceError.taskNotFound` (sin escribir nada) si la tarea ya no existe.
    func update(_ task: PictoTask) async throws
    /// Registra el resultado de la tarea en una única actualización multi-ruta (atómica):
    /// `lastTimeTaskDone` y una entrada nueva en `success` o `failed` con el progreso.
    /// Lanza `TaskServiceError.taskNotFound` (sin escribir nada) si la tarea ya no existe.
    func complete(taskID: String, isSuccess: Bool, progress: Double, at date: Date) async throws
    /// Registra una consulta de la ayuda en `/taskItems/{taskID}/help`.
    /// Lanza `TaskServiceError.taskNotFound` (sin escribir nada) si la tarea ya no existe.
    func recordHelp(taskID: String, at date: Date) async throws
    func delete(taskID: String) async throws
}

/// Firebase Realtime Database por REST:
/// `{baseURL}/users/{uid}/taskItems….json?auth={idToken}`.
final class FirebaseTaskService: TaskServiceProtocol {
    static let defaultBaseURL = "https://pictowatch-95035-default-rtdb.europe-west1.firebasedatabase.app"
    let baseURL: String
    private let auth: AuthServiceProtocol
    private let session: URLSession
    /// Reloj con el que se decide si `lastTimeTaskDone` es de hoy.
    private let now: () -> Date

    init(auth: AuthServiceProtocol = FirebaseAuthService(),
         session: URLSession = .shared,
         baseURL: String = FirebaseTaskService.defaultBaseURL,
         now: @escaping () -> Date = Date.init) {
        self.auth = auth
        self.session = session
        self.baseURL = baseURL
        self.now = now
    }

    // MARK: - Operaciones

    func fetchTasks() async throws -> [PictoTask] {
        let data = try await send("GET", path: { "/users/\($0)/taskItems.json" })
        let json: Any
        do {
            // `.fragmentsAllowed`: un usuario sin tareas devuelve `null`.
            json = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw TaskServiceError.invalidResponse
        }
        guard let taskData = json as? [String: Any] else { return [] }
        return Self.parseTasks(taskData, now: now())
    }

    func save(_ task: PictoTask) async throws {
        _ = try await send("PUT", path: { "/users/\($0)/taskItems/\(task.id).json" }, body: taskBody(for: task))
    }

    func update(_ task: PictoTask) async throws {
        try await ensureTaskExists(task.id)
        _ = try await send("PATCH", path: { "/users/\($0)/taskItems/\(task.id).json" }, body: taskBody(for: task))
    }

    private func taskBody(for task: PictoTask) -> [String: Any] {
        [
            "imageData": task.imageData,
            "name": task.name,
            "startDate": task.startDate.timeIntervalSince1970,
            "endDate": task.endDate.timeIntervalSince1970,
            "avgColorData": task.avgColorData
        ]
    }

    /// `PATCH` sobre el nodo de la tarea: las claves con "/" son rutas relativas al nodo
    /// (actualización multi-ruta de la API REST), así que o se escriben las dos o ninguna.
    func complete(taskID: String, isSuccess: Bool, progress: Double, at date: Date) async throws {
        try await ensureTaskExists(taskID)
        let node = isSuccess ? "success" : "failed"
        let body: [String: Any] = [
            "lastTimeTaskDone": date.timeIntervalSince1970,
            "\(node)/\(UUID().uuidString)": progress
        ]
        _ = try await send("PATCH", path: { "/users/\($0)/taskItems/\(taskID).json" }, body: body)
    }

    func recordHelp(taskID: String, at date: Date) async throws {
        try await ensureTaskExists(taskID)
        let body: [String: Any] = [UUID().uuidString: date.timeIntervalSince1970]
        _ = try await send("PATCH", path: { "/users/\($0)/taskItems/\(taskID)/help.json" }, body: body)
    }

    func delete(taskID: String) async throws {
        _ = try await send("DELETE", path: { "/users/\($0)/taskItems/\(taskID).json" })
    }

    /// Un `PATCH` crea el nodo si no existe: sobre una tarea borrada en el otro dispositivo
    /// dejaría un nodo sin nombre ni horas que `fetchTasks` descartaría para siempre. Por eso
    /// antes se lee `name` (un campo obligatorio y pequeño): `null` significa que no existe.
    private func ensureTaskExists(_ taskID: String) async throws {
        let data = try await send("GET", path: { "/users/\($0)/taskItems/\(taskID)/name.json" })
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw TaskServiceError.invalidResponse
        }
        if json is NSNull { throw TaskServiceError.taskNotFound }
    }

    // MARK: - Petición común

    /// Comprueba el usuario, refresca el token, envía la petición y exige un 2xx.
    private func send(_ method: String, path: (String) -> String, body: [String: Any]? = nil) async throws -> Data {
        guard let uid = auth.currentUserID else { throw TaskServiceError.notAuthenticated }
        let token: String
        do {
            token = try await auth.idToken()
        } catch AuthServiceError.notAuthenticated {
            throw TaskServiceError.notAuthenticated
        }
        guard !token.isEmpty else { throw TaskServiceError.missingToken }
        guard let url = URL(string: baseURL + path(uid) + "?auth=" + token) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body = body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TaskServiceError.invalidResponse }
        guard (200...299).contains(http.statusCode) else { throw TaskServiceError.http(statusCode: http.statusCode) }
        return data
    }

    /// Igual que antes: se descartan las entradas inválidas y se ordena por `startDate`.
    private static func parseTasks(_ taskData: [String: Any], now: Date) -> [PictoTask] {
        var loadedTasks: [PictoTask] = []
        for (taskId, taskInfo) in taskData {
            guard let taskInfo = taskInfo as? [String: Any],
                  let imageDataString = taskInfo["imageData"] as? String,
                  let imageData = Data(base64Encoded: imageDataString),
                  let name = taskInfo["name"] as? String,
                  let startDateTimestamp = taskInfo["startDate"] as? TimeInterval,
                  let endDateTimestamp = taskInfo["endDate"] as? TimeInterval,
                  let avgColorDataString = taskInfo["avgColorData"] as? String,
                  let avgColorData = Data(base64Encoded: avgColorDataString) else {
                print("Invalid task data for task with ID: \(taskId)")
                continue
            }
            let lastTimeTaskDone = taskInfo["lastTimeTaskDone"] as? TimeInterval ?? 0
            loadedTasks.append(PictoTask(id: taskId,
                                         imageData: imageData,
                                         name: name,
                                         startDate: Date(timeIntervalSince1970: startDateTimestamp),
                                         endDate: Date(timeIntervalSince1970: endDateTimestamp),
                                         avgColorData: avgColorData,
                                         taskTodayDone: isTimestampInToday(date: now, timeIntervalSince1970: lastTimeTaskDone),
                                         stats: parseStats(taskInfo)))
        }
        loadedTasks.sort { $0.startDate < $1.startDate }
        return loadedTasks
    }

    /// `success`/`failed`: `{uuid: progreso}`; `help`: `{uuid: timestamp}`.
    /// Mapas ausentes o que no son diccionarios cuentan como vacíos y las entradas que no son
    /// números finitos se ignoran: las estadísticas nunca hacen descartar una tarea.
    private static func parseStats(_ taskInfo: [String: Any]) -> TaskStats {
        let success = numericValues(taskInfo["success"])
        let failed = numericValues(taskInfo["failed"])
        var stats = TaskStats()
        stats.successCount = success.count
        stats.failedCount = failed.count
        stats.helpCount = numericValues(taskInfo["help"]).count
        stats.progressSamples = (success + failed).map { min(max($0, 0), 1) }
        return stats
    }

    /// Valores numéricos finitos del diccionario (orden por clave para que sea determinista).
    private static func numericValues(_ node: Any?) -> [Double] {
        guard let map = node as? [String: Any] else { return [] }
        return map.sorted { $0.key < $1.key }.compactMap { _, value in
            // `JSONSerialization` da `NSNumber` también para `true`/`false`: no son números válidos.
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let double = number.doubleValue
            return double.isFinite ? double : nil
        }
    }
}

/// Implementación compartida por `TaskViewModel.isInToday` y `FirebaseTaskService.fetchTasks`.
func isTimestampInToday(date: Date, timeIntervalSince1970: TimeInterval) -> Bool {
    let calendar = Calendar.current
    let todayStart = calendar.startOfDay(for: date)
    let todayEnd = calendar.date(byAdding: .day, value: 1, to: todayStart)!
    let taskDate = Date(timeIntervalSince1970: timeIntervalSince1970)
    return taskDate >= todayStart && taskDate < todayEnd
}
