//
//  TaskService.swift
//  WatchTFM
//

import Foundation

enum TaskFetchOutcome {
    case notAuthenticated
    case tokenError
    case missingToken
    case requestFailed
    case loaded([PictoTask])
    case parseFailed(Error)
}

protocol TaskServiceProtocol {
    func save(_ task: PictoTask)
    func markDone(_ task: PictoTask, onSuccess: @escaping () -> Void)
    func finish(_ task: PictoTask, isSuccess: Bool, onSuccess: @escaping () -> Void)
    func delete(_ task: PictoTask, onSuccess: @escaping () -> Void)
    func fetchTasks(completion: @escaping (TaskFetchOutcome) -> Void)
}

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

    /// Reproduce el flujo común: comprobar usuario, refrescar el token y construir la URL
    /// `baseURL + path(uid) + "?auth=" + idToken`.
    private func authorizedURL(path: @escaping (String) -> String,
                               onNotAuthenticated: () -> Void = {},
                               onTokenError: @escaping () -> Void = {},
                               onMissingToken: @escaping () -> Void = {},
                               then: @escaping (URL) -> Void) {
        guard auth.currentUserID != nil else {
            print("User not authenticated.")
            onNotAuthenticated()
            return
        }
        auth.getIDToken { uid, idToken, error in
            if let error = error {
                print("Error with user token: \(error)")
                onTokenError()
                return
            }
            guard let idToken = idToken, let uid = uid else {
                onMissingToken()
                return
            }
            let endpoint = "\(path(uid))?auth=\(idToken)"
            let url = URL(string: self.baseURL + endpoint)!
            then(url)
        }
    }

    func save(_ task: PictoTask) {
        authorizedURL(path: { uid in "/users/\(uid)/taskItems.json" }) { url in
            var request = URLRequest(url: url)
            request.httpMethod = "POST"

            let taskData: [String: Any] = [
                "imageData": task.imageData,
                "name": task.name,
                "startDate": task.startDate.timeIntervalSince1970,
                "endDate": task.endDate.timeIntervalSince1970,
                "avgColorData": task.avgColorData
            ]

            let jsonData = try? JSONSerialization.data(withJSONObject: taskData)
            request.httpBody = jsonData

            let dataTask = self.session.dataTask(with: request) { (data, response, error) in
                if let error = error {
                    print("Error saving task: \(error)")
                    return
                }

                if let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) {
                    print("Task saved successfully.")
                } else {
                    print("Error saving task: \(response!)")
                }
            }

            dataTask.resume()
        }
    }

    func markDone(_ task: PictoTask, onSuccess: @escaping () -> Void) {
        authorizedURL(path: { uid in "/users/\(uid)/taskItems/\(task.id)/.json" }) { url in
            var request = URLRequest(url: url)
            request.httpMethod = "PATCH"

            let currentTimeStamp = Date().timeIntervalSince1970
            let timestampData: [String: Any] = ["lastTimeTaskDone": currentTimeStamp]

            do {
                let jsonData = try JSONSerialization.data(withJSONObject: timestampData)
                request.httpBody = jsonData
            } catch {
                print("Error serializing timestamp data: \(error)")
                return
            }

            let dataTask = self.session.dataTask(with: request) { (data, response, error) in
                if let error = error {
                    print("Error setting task as done: \(error)")
                    return
                }

                if let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) {
                    onSuccess()
                    print("Task set as done successfully.")
                } else {
                    print("Error setting task as done: \(response!)")
                }
            }

            dataTask.resume()
        }
    }

    func finish(_ task: PictoTask, isSuccess: Bool, onSuccess: @escaping () -> Void) {
        let successURL = isSuccess ? "success" : "failed"
        authorizedURL(path: { uid in "/users/\(uid)/taskItems/\(task.id)/\(successURL).json" }) { url in
            var request = URLRequest(url: url)
            request.httpMethod = "PATCH"

            let currentProgress = calculateTimePercentage(initial: task.startDate, end: task.endDate)
            let timestampData: [String: Double] = [UUID().uuidString: currentProgress]

            do {
                let jsonData = try JSONSerialization.data(withJSONObject: timestampData)
                request.httpBody = jsonData
            } catch {
                print("Error serializing timestamp data: \(error)")
                return
            }

            let dataTask = self.session.dataTask(with: request) { (data, response, error) in
                if let error = error {
                    print("Error setting task as done: \(error)")
                    return
                }

                if let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) {
                    onSuccess()
                    print("Task finished successfully.")
                } else {
                    print("Error setting task as done: \(response!)")
                }
            }

            dataTask.resume()
        }
    }

    func delete(_ task: PictoTask, onSuccess: @escaping () -> Void) {
        authorizedURL(path: { uid in "/users/\(uid)/taskItems/\(task.id).json" }) { url in
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"

            let dataTask = self.session.dataTask(with: request) { (data, response, error) in
                if let error = error {
                    print("Error removing task with ID \(task.id): \(error)")
                    return
                }

                if let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) {
                    onSuccess()
                } else {
                    print("Error removing task with ID \(task.id): \(response!)")
                }
            }

            dataTask.resume()
        }
    }

    func fetchTasks(completion: @escaping (TaskFetchOutcome) -> Void) {
        authorizedURL(path: { uid in "/users/\(uid)/taskItems.json" },
                      onNotAuthenticated: { completion(.notAuthenticated) },
                      onTokenError: { completion(.tokenError) },
                      onMissingToken: { completion(.missingToken) }) { url in
            let dataTask = self.session.dataTask(with: url) { (data, response, error) in
                if let error = error {
                    print("Error loading tasks: \(error)")
                    completion(.requestFailed)
                    return
                }

                guard let data = data else {
                    print("No data received.")
                    completion(.requestFailed)
                    return
                }

                do {
                    let taskData = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any]

                    var loadedTasks: [PictoTask] = []

                    taskData?.forEach { taskId, taskInfo in
                        guard let taskInfo = taskInfo as? [String: Any],
                              let imageDataString = taskInfo["imageData"] as? String,
                              let imageData = Data(base64Encoded: imageDataString),
                              let name = taskInfo["name"] as? String,
                              let startDateTimestamp = taskInfo["startDate"] as? TimeInterval,
                              let endDateTimestamp = taskInfo["endDate"] as? TimeInterval,
                              let avgColorDataString = taskInfo["avgColorData"] as? String,
                              let avgColorData = Data(base64Encoded: avgColorDataString),
                              let taskTodayDone = isTimestampInToday(date: Date(), timeIntervalSince1970: taskInfo["lastTimeTaskDone"] as? TimeInterval ?? 0) else {
                            print("Invalid task data for task with ID: \(taskId)")
                            return
                        }

                        let startDate = Date(timeIntervalSince1970: startDateTimestamp)
                        let endDate = Date(timeIntervalSince1970: endDateTimestamp)

                        let loadedTask = PictoTask(id: taskId, imageData: imageData, name: name, startDate: startDate, endDate: endDate, avgColorData: avgColorData, taskTodayDone: taskTodayDone)
                        loadedTasks.append(loadedTask)
                    }
                    loadedTasks.sort { $0.startDate < $1.startDate }
                    DispatchQueue.main.async {
                        completion(.loaded(loadedTasks))
                    }
                } catch {
                    DispatchQueue.main.async {
                        completion(.parseFailed(error))
                    }
                }
            }

            dataTask.resume()
        }
    }
}

/// Implementación compartida por `TaskViewModel.isInToday` y `FirebaseTaskService.fetchTasks`.
func isTimestampInToday(date: Date, timeIntervalSince1970: TimeInterval) -> Bool? {
    let calendar = Calendar.current
    let todayStart = calendar.startOfDay(for: date)
    let todayEnd = calendar.date(byAdding: .day, value: 1, to: todayStart)!
    let taskDate = Date(timeIntervalSince1970: timeIntervalSince1970)
    return taskDate >= todayStart && taskDate < todayEnd
}
