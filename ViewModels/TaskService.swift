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
}

protocol TaskServiceProtocol {
    func fetchTasks() async throws -> [PictoTask]
    /// Crea o sobrescribe el nodo `/taskItems/{task.id}`: el id local es la clave de Firebase.
    func save(_ task: PictoTask) async throws
    func markDone(taskID: String, at date: Date) async throws
    func finish(taskID: String, isSuccess: Bool, progress: Double) async throws
    func delete(taskID: String) async throws
}

/// Firebase Realtime Database por REST:
/// `{baseURL}/users/{uid}/taskItems….json?auth={idToken}`.
final class FirebaseTaskService: TaskServiceProtocol {
    static let defaultBaseURL = "https://pictowatch-95035-default-rtdb.europe-west1.firebasedatabase.app"
    let baseURL: String
    private let auth: AuthServiceProtocol
    private let session: URLSession

    init(auth: AuthServiceProtocol = FirebaseAuthService(),
         session: URLSession = .shared,
         baseURL: String = FirebaseTaskService.defaultBaseURL) {
        self.auth = auth
        self.session = session
        self.baseURL = baseURL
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
        return Self.parseTasks(taskData)
    }

    func save(_ task: PictoTask) async throws {
        let body: [String: Any] = [
            "imageData": task.imageData,
            "name": task.name,
            "startDate": task.startDate.timeIntervalSince1970,
            "endDate": task.endDate.timeIntervalSince1970,
            "avgColorData": task.avgColorData
        ]
        _ = try await send("PUT", path: { "/users/\($0)/taskItems/\(task.id).json" }, body: body)
    }

    func markDone(taskID: String, at date: Date) async throws {
        let body: [String: Any] = ["lastTimeTaskDone": date.timeIntervalSince1970]
        _ = try await send("PATCH", path: { "/users/\($0)/taskItems/\(taskID).json" }, body: body)
    }

    func finish(taskID: String, isSuccess: Bool, progress: Double) async throws {
        let node = isSuccess ? "success" : "failed"
        let body: [String: Any] = [UUID().uuidString: progress]
        _ = try await send("PATCH", path: { "/users/\($0)/taskItems/\(taskID)/\(node).json" }, body: body)
    }

    func delete(taskID: String) async throws {
        _ = try await send("DELETE", path: { "/users/\($0)/taskItems/\(taskID).json" })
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
    private static func parseTasks(_ taskData: [String: Any]) -> [PictoTask] {
        var loadedTasks: [PictoTask] = []
        let now = Date()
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
                                         taskTodayDone: isTimestampInToday(date: now, timeIntervalSince1970: lastTimeTaskDone)))
        }
        loadedTasks.sort { $0.startDate < $1.startDate }
        return loadedTasks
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
