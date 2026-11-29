//
//  SettingsView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 25/5/23.
//

import SwiftUI

struct SettingsView: View {
    /// Mínimo de Firebase Auth.
    static let minimumPasswordLength = 6

    @State private var currentPassword: String = ""
    @State private var newPassword: String = ""
    @State private var isPasswordHidden: Bool = true
    @State private var isIconRotated: Bool = false
    @Binding var showSettings: Bool
    @State private var changedPassword = false
    @State private var showCheckmark = false
    @State private var isSaving = false
    @ObservedObject var viewModel: LoginViewModel
    
    static func canSave(currentPassword: String, newPassword: String) -> Bool {
        !currentPassword.isEmpty && newPassword.count >= minimumPasswordLength
    }

    private var canSave: Bool {
        Self.canSave(currentPassword: currentPassword, newPassword: newPassword)
    }

    var body: some View {
        VStack {
            // Firebase exige un inicio de sesión reciente: se reautentica con la contraseña actual.
            Group {
                if isPasswordHidden {
                    SecureField("Contraseña actual".uppercased(), text: $currentPassword)
                } else {
                    TextField("Contraseña actual".uppercased(), text: $currentPassword)
                }
            }
            .font(.headline)
            .padding()
            .cornerRadius(8)
            .padding(.horizontal)
            .accessibilityLabel("Contraseña actual")

            HStack (spacing: 20) {
                if isPasswordHidden {
                    SecureField("Nueva contraseña".uppercased(), text: $newPassword)
                        .font(.headline)
                        .padding()
                        .cornerRadius(8)
                } else {
                    TextField("Nueva contraseña".uppercased(), text: $newPassword)
                        .font(.headline)
                        .padding()
                        .cornerRadius(8)
                }
                Button(action: {
                    withAnimation {
                        isPasswordHidden.toggle()
                        isIconRotated.toggle()
                    }
                }) {
                    Image(systemName: isPasswordHidden ? "eye.slash" : "eye")
                        .foregroundColor(.gray)
                        .rotationEffect(.degrees(isIconRotated ? 180 : 0))
                        .animation(.easeInOut, value: isPasswordHidden)
                }
                .accessibilityLabel(isPasswordHidden ? "Mostrar contraseña" : "Ocultar contraseña")
                if canSave {
                    Button(action: {
                        isSaving = true
                        Task {
                            // El check solo aparece si Firebase confirma el cambio.
                            if await viewModel.changePassword(currentPassword: currentPassword,
                                                              newPassword: newPassword) {
                                changedPassword = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                    changedPassword = false
                                    currentPassword = ""
                                    newPassword = ""
                                }
                            }
                            isSaving = false
                        }
                    }) {
                        Image(systemName: changedPassword ? "checkmark" : "square.and.arrow.down")
                            .accentColor(changedPassword ? .green : .gray)
                            .rotationEffect(.degrees(changedPassword ? 360 : 0))
                            .animation(.easeInOut, value: changedPassword)

                    }
                    .disabled(isSaving || changedPassword)
                    .accessibilityLabel("Guardar contraseña")
                }
                
                
            }
            .animation(.default, value: canSave)
            .padding()
            
            Spacer()
            
            
            Button(action: {
                showCheckmark = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    showCheckmark = false
                    viewModel.firebaseLogout()
                    // Si `signOut` falla, la hoja sigue abierta para que se vea su alerta.
                    if !viewModel.isLoggedIn {
                        showSettings = false
                    }
                }
            }) {
                ZStack {
                    // 40x40 con el check; si no, todo el ancho disponible (`.infinity` no es un `width` válido).
                    RoundedRectangle(cornerRadius: showCheckmark ? 100 : 3)
                        .foregroundColor(showCheckmark ? Color.green : Color.gray)
                        .frame(maxWidth: showCheckmark ? 40 : .infinity)
                        .frame(height: 40)
                        if !showCheckmark {
                            Text("Cerrar sesión".uppercased())
                                .foregroundColor(.white)
                                .font(.system(size: 20))
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 20))
                                .foregroundColor(.white)
                        }
                }
                .padding(.all)
                .animation(.default, value: showCheckmark)
            }
            .padding(.bottom)
        }
        .alert(item: $viewModel.error) { error in
            Alert(title: Text("Error"), message: Text(error.message), dismissButton: .default(Text("OK")))
        }
    }
}
