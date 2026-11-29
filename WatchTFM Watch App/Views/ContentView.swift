//
//  ContentView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var loginViewModel = LoginViewModel()
    @EnvironmentObject var taskViewModel: TaskViewModel
    @State private var refreshHome = false
    
    @ObservedObject private var connectivityManager = WatchConnectivityManager.shared
    
    var body: some View {
        if loginViewModel.isLoggedIn {
            if taskViewModel.isLoading {
                ProgressView()
            } else {
                TaskListView()
            }
        } else {
            LoginView(viewModel: loginViewModel, refreshHome: $refreshHome)
        }
    }
}
