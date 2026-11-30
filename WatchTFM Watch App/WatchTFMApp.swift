//
//  WatchTFMApp.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI
import Firebase
import UserNotifications
import WatchKit

@main
struct WatchTFM_Watch_AppApp: App {
    @StateObject private var taskViewModel = TaskViewModel(syncNotifier: WatchConnectivityManager.shared)
    @StateObject private var reminderScheduler = TaskReminderScheduler()

    init() {
        FirebaseApp.configure()
        WatchConnectivityManager.shared.activate()
        // Antes de terminar el arranque, para recibir también el toque en un aviso que abrió la app.
        UNUserNotificationCenter.current().delegate = ReminderNotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
            .edgesIgnoringSafeArea(.all)
            .environmentObject(taskViewModel)
            .environmentObject(reminderScheduler)
        }
    }
}

/// Avisos de inicio de tarea con la app en primer plano: si está activa, el reloj ya vibra y
/// salta a la tarea, así que el aviso solo queda en el centro de notificaciones (sin banner ni
/// sonido, sin avisar dos veces); si no, se presenta como siempre. Tocar un aviso solo abre la
/// app: el carrusel ya se coloca en la tarea actual, que es la que acaba de empezar.
final class ReminderNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// `UNUserNotificationCenter.delegate` es `weak`: esta instancia lo mantiene vivo.
    static let shared = ReminderNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async {
            let isActive = WKApplication.shared().applicationState == .active
            completionHandler(ReminderPlan.foregroundPresentation(appIsActive: isActive))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
