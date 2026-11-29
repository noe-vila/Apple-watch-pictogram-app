//
//  WatchTFMApp.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI
import Firebase

@main
struct WatchTFM_Watch_AppApp: App {
    @StateObject private var taskViewModel = TaskViewModel(syncNotifier: WatchConnectivityManager.shared)
    
    init() {
        FirebaseApp.configure()
        WatchConnectivityManager.shared.activate()
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
            .edgesIgnoringSafeArea(.all)
            .environmentObject(taskViewModel)
        }
    }
}
