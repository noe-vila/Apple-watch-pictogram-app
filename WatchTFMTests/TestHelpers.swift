import XCTest
@testable import WatchTFM

/// Helpers compartidos por los tests de caracterización.
enum TestHelpers {

    /// Fecha normalizada al 1 de enero de 2000, igual que hace `AddView.performForm`.
    static func timeOfDay(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        var c = DateComponents()
        c.year = 2000; c.month = 1; c.day = 1
        c.hour = hour; c.minute = minute; c.second = second
        return Calendar.current.date(from: c)!
    }

    /// La hora actual normalizada al 1/1/2000 desplazada `minutes` minutos.
    static func nowTimeOfDay(offsetMinutes minutes: Int) -> Date {
        let calendar = Calendar.current
        var c = calendar.dateComponents([.hour, .minute, .second], from: Date())
        c.year = 2000; c.month = 1; c.day = 1
        return calendar.date(byAdding: .minute, value: minutes, to: calendar.date(from: c)!)!
    }

    /// Los tests que dependen de la hora actual no son fiables cerca de medianoche
    /// (las tareas normalizadas cruzarían de día).
    static func skipIfNearMidnight(margin minutes: Int = 90) throws {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minuteOfDay = c.hour! * 60 + c.minute!
        try XCTSkipIf(minuteOfDay < minutes || minuteOfDay > 24 * 60 - minutes,
                      "Test dependiente de la hora: se omite cerca de medianoche")
    }

    /// Garantiza que no hay usuario de Firebase en el simulador, para que
    /// `TaskViewModel` nunca escriba en la base de datos real durante los tests.
    static func ensureSignedOut() throws {
        // Se usa LoginViewModel para no tener que enlazar Firebase en el bundle de tests.
        let login = LoginViewModel()
        if login.isLoggedIn { login.firebaseLogout() }
        try XCTSkipIf(LoginViewModel().isLoggedIn, "Hay un usuario de Firebase en el simulador y no se pudo cerrar sesión")
    }

    /// Fecha real fija (15/3/2026) a la hora indicada, para el reloj inyectado de `TaskViewModel`.
    static func clock(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: hour, minute: minute, second: second))!
    }

    /// Cede el `MainActor` hasta que `condition` se cumpla (máx. ~2 s).
    @MainActor
    static func waitUntil(_ description: String = "condición",
                          file: StaticString = #filePath, line: UInt = #line,
                          _ condition: () -> Bool) async {
        for _ in 0..<2000 {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("No se cumplió: \(description)", file: file, line: line)
    }

    static func makeTask(_ name: String, from start: Date, to end: Date, id: String = UUID().uuidString) -> PictoTask {
        PictoTask(id: id, name: name, startDate: start, endDate: end)
    }
}
