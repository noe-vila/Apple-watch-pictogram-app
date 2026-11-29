//
//  ContentView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var taskViewModel = TaskViewModel()
    @StateObject private var loginViewModel = LoginViewModel()
    @StateObject private var searchViewModel = SearchViewModel()
    @State private var isEditing = false
    @State private var selectedTab: AppTab = .home
    @State private var isPresentingAddView = false
    @State private var refreshHome: Bool = false
    @State private var pendingPictogram: PictogramResult?
    
    @ObservedObject private var connectivityManager = WatchConnectivityManager.shared
    
    var body: some View {
        NavigationView {
            if loginViewModel.isLoggedIn {
                VStack {
                    if selectedTab == .home || selectedTab == .add {
                        HomeView(taskViewModel: taskViewModel, isEditing: $isEditing, refreshHome: $refreshHome)
                            .animation(.default, value: isEditing)
                    } else if selectedTab == .search {
                        SearchView(viewModel: searchViewModel, onImageSelected: { result in
                            pendingPictogram = result
                            selectedTab = .add
                        })
                    } else if selectedTab == .profile {
                        ProfileView(viewModel: loginViewModel, taskViewModel: taskViewModel)
                            .onAppear {
                                loginViewModel.profileLogout()
                            }
                            .onDisappear {
                                selectedTab = .home
                            }
                    } else {
                        Spacer()
                    }
                    NavigationBarView(selectedTab: $selectedTab)
                        .opacity(isEditing ? 0.5 : 1.0)
                        .animation(.default, value: isEditing)
                        .disabled(isEditing)
                }
                .alert(item: $connectivityManager.notificationMessage) { message in
                    Alert(title: Text(message.text),
                          dismissButton: .default(Text("Dismiss")))
               }
                .environmentObject(taskViewModel)
                .navigationBarHidden(false)
                .sheet(isPresented: $isPresentingAddView, onDismiss: {
                    pendingPictogram = nil
                    selectedTab = .home
                    WatchConnectivityManager.shared.send("Hello from the phone")
                }) {
                    AddView(taskViewModel: taskViewModel,
                            isPresentingAddView: $isPresentingAddView,
                            refreshHome: $refreshHome,
                            initialPictogram: pendingPictogram)
                }
                .onChange(of: selectedTab) { newTab in
                    isPresentingAddView = newTab == .add
                }
                .onAppear(){
                    refreshHome.toggle()
                }
            } else {
                LoginView(viewModel: loginViewModel)
                    .navigationBarHidden(false)
            }
        }
        .task(id: loginViewModel.isLoggedIn) {
            if loginViewModel.isLoggedIn {
                await taskViewModel.loadTasks()
            } else {
                taskViewModel.reset()
            }
        }
        .alert(item: $taskViewModel.error) { error in
            Alert(title: Text("Error"),
                  message: Text(error.message),
                  dismissButton: .default(Text("OK")))
        }
    }
}


struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
