//
//  WatchTFMApp.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI
import Firebase
import UserNotifications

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

/// Muestra los avisos de inicio de tarea también con la app en primer plano (por defecto el
/// sistema los ocultaría). Tocar un aviso solo abre la app: el carrusel ya se coloca en la
/// tarea actual, que es la que acaba de empezar.
final class ReminderNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// `UNUserNotificationCenter.delegate` es `weak`: esta instancia lo mantiene vivo.
    static let shared = ReminderNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
