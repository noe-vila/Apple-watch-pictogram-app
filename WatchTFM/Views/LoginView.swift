import SwiftUI
import LocalAuthentication

struct LoginView: View {
    @ObservedObject var viewModel: LoginViewModel
    @State private var isProfileLogin = false
    @State private var isRegister = false
    @State private var isFaceId = UserDefaults.standard.bool(forKey: DefaultsKey.isFaceIdEnabled)
    @State private var showForgotPassword = false
    
    var body: some View {
        VStack {
            Spacer()
            if !isProfileLogin {
                TitleView(isRegister: isRegister)
            }
            loginFields
            LoginButtonView(isRegister: $isRegister, isFaceId: $isFaceId, viewModel: viewModel)
            forgotPasswordRow
            Spacer()
            if !isProfileLogin {
                NoAccountView(isRegister: isRegister)
            }
            registerFields
            if !viewModel.isLoggedIn {
                SignUpButtonView(isRegister: $isRegister, viewModel: viewModel)
            }
            Spacer()
        }
        .animation(.default, value: isFaceId || isRegister)
        .onAppear {
            isProfileLogin = viewModel.isLoggedIn && !viewModel.isProfileLoggedIn
        }
        .sheet(isPresented: $showForgotPassword, onDismiss: {
            showForgotPassword = false
        }) {
            ForgotPasswordView(viewModel: viewModel, showForgotPassword: $showForgotPassword)
        }
        // Única alerta ligada a `viewModel.error` en el login (login, registro y perfil).
        .alert(item: $viewModel.error) { error in
            Alert(title: Text("Error"), message: Text(error.message), dismissButton: .default(Text("OK")))
        }
    }

    /// Campos de email/contraseña; se muestran arriba (login) o abajo (registro).
    @ViewBuilder private var credentialFields: some View {
        if !viewModel.isLoggedIn {
            EmailView(email: $viewModel.email)
        }
        if !viewModel.isLoggedIn || !viewModel.isProfileLoggedIn && !isFaceId {
            PasswordView(password: $viewModel.password)
        }
    }

    private var loginFields: some View {
        Group {
            if !isRegister {
                credentialFields
            }
            if viewModel.isLoggedIn {
                BiometricToggleView(isFaceId: $isFaceId)
            }
        }
    }

    @ViewBuilder private var forgotPasswordRow: some View {
        if !isRegister && !viewModel.isLoggedIn {
            HStack {
                ForgotPasswordTextView()
                    .onTapGesture {
                        showForgotPassword = true
                    }
                Spacer()
            }
        }
    }

    private var registerFields: some View {
        Group {
            if isRegister {
                credentialFields
            }
        }
    }
}

struct TitleView: View {
    var isRegister: Bool
    var body: some View {
        HStack {
            Text("Accede a tu cuenta")
                .bold()
                .font(isRegister ? .title2 : .title)
            Spacer()
        }
        .padding()
    }
}

struct ForgotPasswordTextView: View {
    var body: some View {
        HStack {
            Text("Restaura tu contraseña")
                .bold()
                .font(.title3)
                .foregroundColor(.secondary)
        }
        .padding()
    }
}

struct EmailView: View {
    @Binding var email: String
    
    var body: some View {
        VStack (spacing: 0) {
            TextField("Correo electrónico".uppercased(), text: $email)
                .padding()
                .keyboardType(.emailAddress)
                .autocapitalization(.none)
            
            Divider()
                .padding(.horizontal)
                .padding(.top, -8)
        }
    }
}

struct PasswordView: View {
    @Binding var password: String
    
    var body: some View {
        VStack (spacing: 0) {
            SecureField("Contraseña".uppercased(), text: $password)
                .textFieldStyle(DefaultTextFieldStyle())
                .padding()
            
            Divider()
                .padding(.horizontal)
                .padding(.top, -8)
        }
    }
}

struct BiometricToggleView: View {
    @Binding var isFaceId: Bool
    private let authenticator = BiometricAuthenticator()

    var body: some View {
        let available = authenticator.isBiometryAvailable()
        Toggle(authenticator.biometryLabel(), isOn: $isFaceId)
            .padding()
            .frame(width: 200)
            // Sin biometría no puede activarse: ocultaría el campo de contraseña.
            .disabled(!available)
            .onAppear {
                if !available && isFaceId {
                    isFaceId = false
                    UserDefaults.standard.set(false, forKey: DefaultsKey.isFaceIdEnabled)
                }
            }
    }
}

struct LoginButtonView: View {
    @Environment(\.colorScheme) var colorScheme: ColorScheme
    @Binding var isRegister: Bool
    @Binding var isFaceId: Bool
    @ObservedObject var viewModel: LoginViewModel
    @State private var pulsed = false

    var body: some View {
        Button(action: {
            if isRegister {
                isRegister.toggle()
            } else if viewModel.isLoggedIn {
                // Puerta del perfil: Face ID o contraseña local.
                UserDefaults.standard.set(isFaceId, forKey: DefaultsKey.isFaceIdEnabled)
                pulsed = true
                if isFaceId {
                    authenticateWithFaceID()
                } else {
                    Task {
                        await viewModel.profileLogin()
                        pulsed = false
                    }
                }
            } else {
                // Login de Firebase: nunca usa Face ID. El cambio de `isLoggedIn`
                // dispara la carga de tareas en ContentView.
                pulsed = true
                Task {
                    _ = await viewModel.firebaseLogin()
                    pulsed = false
                }
            }
        }) {
            if pulsed {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Color.black))
            } else {
                Text(viewModel.isLoggedIn ? "Acceder".uppercased() : "Iniciar sesión".uppercased())
                    .font(.headline)
                    .foregroundColor(isRegister ? .primary : .black)
                    .frame(maxWidth: .infinity)
                    .background(Color.clear)
            }
        }
        .disabled(pulsed)
        .buttonStyle(LoginButtonStyle())
        // Botón inactivo: texto `.primary` sobre gris suave (antes blanco sobre `.secondary`, sin contraste).
        .background(isRegister ? Color.secondary.opacity(0.2) : Color.primary.opacity(colorScheme == .light ? 0.2 : 0.8))
        .cornerRadius(5)
        .padding()
    }
    
    private func authenticateWithFaceID() {
        BiometricAuthenticator().authenticate(reason: "Autenticación requerida") { success in
            if success {
                UserDefaults.standard.set(true, forKey: DefaultsKey.isFaceIdEnabled)
                viewModel.faceIDProfileLogin()
            } else {
                fallbackToPassword()
            }
            pulsed = false
        }
    }

    private func fallbackToPassword() {
        isFaceId = false
        UserDefaults.standard.set(false, forKey: DefaultsKey.isFaceIdEnabled)
    }
}

struct NoAccountView: View {
    var isRegister: Bool
    var body: some View {
        HStack {
            Text("¿No tienes cuenta?")
                .bold()
                .font(isRegister ? .title : .title2)
            Spacer()
        }
        .padding()
    }
}

struct SignUpButtonView: View {
    @Environment(\.colorScheme) var colorScheme: ColorScheme
    @Binding var isRegister: Bool
    @ObservedObject var viewModel: LoginViewModel
    @State private var pulsed = false
    
    var body: some View {
        Button(action: {
            if isRegister {
                // Se queda en modo registro; si sale bien, `isLoggedIn` pasa a true
                // y ContentView muestra la app.
                pulsed = true
                Task {
                    _ = await viewModel.firebaseSignup()
                    pulsed = false
                }
            } else {
                isRegister = true
            }
        }) {
            if pulsed {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: Color.black))
            } else {
                Text("Registrarse".uppercased())
                    .font(.headline)
                    .background(Color.clear)
                    .foregroundColor(isRegister ? .black : .primary)
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(LoginButtonStyle())
        .background(isRegister ? Color.primary.opacity(colorScheme == .light ? 0.2 : 0.8) : Color.secondary.opacity(0.2))
        .cornerRadius(5)
        .padding()
        .disabled(pulsed)
    }
}

/// Encapsula `LAContext`: se crea un contexto nuevo en cada llamada.
struct BiometricAuthenticator {
    func biometryLabel() -> String {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .faceID:
                return "Usar Face ID"
            case .touchID:
                return "Usar Touch ID"
            default:
                return "Usar Biometrics"
            }
        } else {
            return "Dispositivo no soportado"
        }
    }

    func isBiometryAvailable() -> Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }
    
    /// Si la biometría no está disponible, llama a `completion(false)` de forma síncrona.
    /// Si no, evalúa la política y entrega el resultado en la cola principal.
    func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, authenticationError in
                DispatchQueue.main.async {
                    completion(success)
                }
            }
        } else {
            completion(false)
        }
    }
}

struct LoginButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding()
            .frame(maxWidth: .infinity)
    }
}
