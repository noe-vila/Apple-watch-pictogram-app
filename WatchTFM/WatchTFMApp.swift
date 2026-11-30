//
//  WatchTFMApp.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI
import Firebase

@main
struct WatchTFMApp: App {
    
    init() {
        FirebaseApp.configure()
        AppAppearance.configure()
        WatchConnectivityManager.shared.activate()
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
