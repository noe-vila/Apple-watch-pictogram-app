//
//  PictoTask.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 24/5/23.
//

import Foundation
import SwiftUI

/// Estadísticas de una tarea, derivadas de los nodos `success`, `failed` y `help` de Firebase.
struct TaskStats: Codable, Hashable {
    var successCount = 0
    var failedCount = 0
    var helpCount = 0
    /// Progreso (0...1) en el momento de terminar la tarea, de `success` y `failed`.
    var progressSamples: [Double] = []

    var averageProgress: Double? {
        progressSamples.isEmpty ? nil : progressSamples.reduce(0, +) / Double(progressSamples.count)
    }

    var finishedCount: Int { successCount + failedCount }
}

/// `Equatable`/`Hashable` son sintetizados (igualdad de valor, incluye `taskTodayDone`).
/// Para localizar una tarea en una lista usa siempre su `id`, nunca `==`.
struct PictoTask: Identifiable, Equatable, Codable, Hashable {
    let id: String
    let imageData: String
    let name: String
    let startDate: Date
    let endDate: Date
    let avgColorData: String
    var taskTodayDone: Bool
    var stats: TaskStats
    
    init(id: String = UUID().uuidString, imageData: Data = Data(), name: String = "", startDate: Date = Date(), endDate: Date = Date(), avgColorData: Data = Data(), taskTodayDone: Bool = false, stats: TaskStats = TaskStats()) {
        self.id = id
        self.imageData = imageData.base64EncodedString()
        self.name = name
        self.startDate = startDate
        self.endDate = endDate
        self.avgColorData = avgColorData.base64EncodedString()
        self.taskTodayDone = taskTodayDone
        self.stats = stats
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.imageData = try container.decode(String.self, forKey: .imageData)
        self.name = try container.decode(String.self, forKey: .name)
        self.startDate = try container.decode(Date.self, forKey: .startDate)
        self.endDate = try container.decode(Date.self, forKey: .endDate)
        self.avgColorData = try container.decode(String.self, forKey: .avgColorData)
        // Datos codificados antes de persistir `taskTodayDone` no lo incluyen.
        self.taskTodayDone = try container.decodeIfPresent(Bool.self, forKey: .taskTodayDone) ?? false
        self.stats = try container.decodeIfPresent(TaskStats.self, forKey: .stats) ?? TaskStats()
    }
    
    private enum CodingKeys: String, CodingKey {
        case id
        case imageData
        case name
        case startDate
        case endDate
        case avgColorData
        case taskTodayDone
        case stats
    }
}

extension PictoTask {
    var uiImage: UIImage {
        UIImage(data: Data(base64Encoded: imageData) ?? Data()) ?? UIImage()
    }

    var uiAvgColor: UIColor {
        UIColor.decodeFromData(Data(base64Encoded: avgColorData) ?? Data()) ?? UIColor.white
    }
}

extension Date {
    /// Normaliza la fecha a una hora del día: conserva hora/minuto/segundo y fija el 1/1/2000.
    func timeOfDay(calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.hour, .minute, .second], from: self)
        components.year = 2000
        components.month = 1
        components.day = 1
        return calendar.date(from: components)!
    }
}

extension DateFormatter {
    static let hourMinute: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        // Igual que el formateador que se creaba en cada llamada: sigue la zona horaria/locale actuales.
        formatter.timeZone = .autoupdatingCurrent
        formatter.locale = .autoupdatingCurrent
        return formatter
    }()
}

extension UIColor {
    func encodeToData() -> Data {
        var colorData: Data?
        do {
            colorData = try NSKeyedArchiver.archivedData(withRootObject: self, requiringSecureCoding: true)
        } catch {
            print("Failed to encode color data: \(error)")
        }
        return colorData ?? Data()
    }
    
    static func decodeFromData(_ data: Data) -> UIColor? {
        do {
            let color = try NSKeyedUnarchiver.unarchivedObject(ofClass: UIColor.self, from: data)
            return color
        } catch {
            print("Failed to decode color data: \(error)")
        }
        return nil
    }
}
