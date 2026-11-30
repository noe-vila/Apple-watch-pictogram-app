//
//  LoginView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 28/5/23.
//

import SwiftUI

struct LoginView: View {
    @ObservedObject var viewModel: LoginViewModel
    @State private var isLoggingIn = false

    private var hasCredentials: Bool {
        !viewModel.email.isEmpty && !viewModel.password.isEmpty
    }

    var body: some View {
        VStack (spacing: 10) {
            Spacer()
            TextField("Email".uppercased(), text: $viewModel.email)
                .foregroundColor(.white)

            SecureField("Password".uppercased(), text: $viewModel.password)
                .foregroundColor(.white)

            if isLoggingIn {
                ProgressView()
            } else if hasCredentials {
                Button(action: {
                    // ContentView carga las tareas cuando `isLoggedIn` pasa a true.
                    isLoggingIn = true
                    Task {
                        _ = await viewModel.firebaseLogin()
                        isLoggingIn = false
                    }
                }) {
                    Text("Login".uppercased())
                        .foregroundColor(Color.black)
                }
                .background(Color.primary)
                .cornerRadius(10)
                .disabled(isLoggingIn || !hasCredentials)
            }
            Spacer()
        }
        .animation(.default, value: hasCredentials)
        .animation(.default, value: isLoggingIn)
        .padding(.horizontal)
        .edgesIgnoringSafeArea(.all)
        .navigationBarHidden(true)
        .alert(item: $viewModel.error) { error in
            Alert(title: Text("Error"), message: Text(error.message), dismissButton: .default(Text("OK")))
        }
    }
}
