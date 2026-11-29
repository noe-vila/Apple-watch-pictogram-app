# Plan de refactor — PictoWatch (`WatchTFM`), rama `tests-base`

## 1. Resumen

- Dos targets (iOS 16.4 / watchOS 9.2) que comparten por doble membresía `Model/Task.swift`, `ViewModels/TaskViewModel.swift`, `ViewModels/LoginViewModel.swift` y `WatchConnectivityManager.swift`. `project.pbxproj` es formato clásico (objectVersion 56, sin grupos sincronizados): cada archivo nuevo exige alta manual (PBXFileReference, PBXBuildFile por target, PBXGroup, fase Sources).
- No hay protocolos ni inyección: `TaskViewModel` llama a `Auth.auth()` + `URLSession.shared` directamente, con el mismo bloque uid/token/URL/request copiado 5 veces. `LoginViewModel` usa `Auth.auth()` y `UserDefaults.standard` (la contraseña se guarda ahí en claro). Las vistas iOS usan `LAContext` y `UserDefaults` directamente.
- Los 59 tests de caracterización solo cubren rutas sin sesión de Firebase (`ensureSignedOut`). Las rutas de red no tienen tests: cualquier cambio ahí se valida por revisión del diff, no por tests.
- Duplicación: normalización a 1/1/2000 (4 sitios), decodificación base64 de imagen (3) y color (4), `DateFormatter "HH:mm"` (2), cierre de teclado (3).
- Código muerto: `HealthKitManager` (se instancia y no se usa), SPM `FirebaseFirestore(Swift)` y `FirebaseDatabase(Swift)` enlazados sin uso, `#available(iOS 12)` con deployment 16.4, `@State` sin leer.

### Sobre la rama `ai-refactor`
No se reutiliza su código. Tiene buena forma (servicios `AuthService`/`TaskService`, mocks), pero **cambia el comportamiento**: pasa a `async`/`@MainActor`, añade alertas de error nuevas, convierte HTTP ≠ 2xx en errores, mueve la contraseña a Keychain (pierde las ya guardadas en `UserDefaults`), y borra `GoogleService-Info.plist` y los entitlements. Sirve como referencia de diseño para la fase de bugs B-4/B-5 (hilos y `isLoading`), que es justo lo que arregla.

## 2. Fases de refactor (por impacto)

Regla común: los 59 tests sin tocar (salvo la Fase 4) y compilando `WatchTFM` y `WatchTFM Watch App`. Mismas URLs, métodos HTTP, cuerpos JSON (`JSONSerialization` se conserva tal cual), claves de `UserDefaults`, textos, hilos de los callbacks y orden de las mutaciones. Las rarezas de comportamiento se conservan a propósito (ver sección 3).

### Fase 1 — Capa de servicios inyectables
- **Nuevos (doble membresía)**: `ViewModels/AuthService.swift` y `ViewModels/TaskService.swift` (carpeta existente, sin grupos nuevos en pbxproj). **Nuevo (solo iOS)**: `WatchTFM/ViewModel/PictogramService.swift`.
- `AuthServiceProtocol` + `FirebaseAuthService`: `currentUser: User?`, `signIn`, `createUser`, `sendPasswordReset`, `signOut() throws`, `updatePassword`, `getIDToken(forcingRefresh:)`. Son envoltorios 1:1 sobre `Auth.auth()`, con completions en el mismo hilo que da Firebase.
- `TaskServiceProtocol` + `FirebaseTaskService`, basado en completions (no `async`): `save`, `markDone`, `finish`, `delete`, `fetchTasks`. Un único helper privado construye la petición autenticada (`currentUser` → `getIDTokenForcingRefresh(true)` → URL → request). Las completions se siguen llamando desde la cola de `URLSession`, como hoy, para que `TaskViewModel` haga exactamente las mismas asignaciones en los mismos hilos. Los resultados distinguen "sin usuario", "error de token", "token nil" y "error de red/parseo", para conservar los efectos sobre `isLoading` de cada rama.
- El parseo de `loadTasks` pasa a `FirebaseTaskService` como función pura `parseTasks(_:)`. Hace lo mismo: descarta las entradas inválidas, pone `isLoading = false` en ese caso, aplica el *fallback* `lastTimeTaskDone ?? 0` y ordena por `startDate`.
- `TaskViewModel(taskService: = FirebaseTaskService())`, `LoginViewModel(auth: = FirebaseAuthService(), defaults: UserDefaults = .standard)`, `SearchViewModel(service: = ArasaacPictogramService())`. El servicio de ARASAAC conserva `URLSession.shared.dataTask` y `Data(contentsOf:)` secuencial en `DispatchQueue.global()`.
- `TaskViewModel` deja de importar `Firebase`/`FirebaseDatabase`/`WatchConnectivity`.
- **pbxproj**: alta de 3 archivos. **Tests**: ninguno cambia; los inits por defecto mantienen las llamadas sin argumentos.

### Fase 2 — Unificar la duplicación
- `Date.timeOfDay(calendar:)` en `Model/` (compartido; se puede poner en `Task.swift` para no tocar el pbxproj). La usan `getCurrentTask`, `getNextTask` (conservando el `+1 s`) y `AddView.performForm`. `calculateTimePercentage` no cambia: usa otra normalización (año 1), y hay que mantenerla.
- `Task.uiImage` / `Task.uiAvgColor` con los mismos *fallbacks* (`UIImage()`, `UIColor.white`), usados en `TaskItemView`, `ProfileView` y `TaskRoundedView`.
- Un `DateFormatter` estático `"HH:mm"`, compartido por las dos vistas.
- iOS: una sola `View.hideKeyboard()` (sustituye `endTextEditing` y las dos `hideKeyboard`). `BiometricAuthenticator` (solo iOS) con `biometryLabel()` y `authenticate(reason:completion:)`, que saca `LAContext` de `LoginView` con los mismos textos y el mismo flujo de *fallback*. `enum DefaultsKey` para `isProfileLoggedIn`/`isFaceIdEnabled`/`password`/`hasPassword`.
- Ver en `TaskRoundedView` si la vista frontal y la trasera pueden compartir el anillo (`ProgressRing`) sin cambiar la jerarquía visual.
- **pbxproj**: como mucho 1 archivo iOS nuevo (o ninguno, si se mete en archivos existentes). **Tests**: ninguno.

### Fase 3 — Limpieza de código muerto y dependencias
- Quitar `HealthKitManager` (el archivo y la propiedad de `ContentView` del reloj; su `init` no pide permisos), el código comentado y los `@State` que nunca se leen (`selectedImage`/`selectedImageURL` solo si de verdad no se leen; `UIImage.averageColor` si no tiene referencias).
- Quitar las ramas `#available(iOS 12/11)` y los imports que sobran.
- Quitar del pbxproj los productos SPM `FirebaseFirestore`, `FirebaseFirestoreSwift`, `FirebaseDatabase` y `FirebaseDatabaseSwift`. **Se mantienen** `FirebaseAnalytics*`, que recogen datos automáticamente, y `FirebaseAuth`.
- Corregir typos internos (`overlapedTask`, `finihed`, cabeceras).
- **No se toca**: `AppDelegate`/`WCSession` (Bug 14) ni el mensaje `"Hello from the phone"`.
- **Tests**: ninguno.

### Fase 4 — Renombrar `struct Task` → `PictoTask` *(opcional, requiere tu OK)*
- Elimina la sombra sobre `Swift.Task`. Cambio solo de nombre en ambos targets, más la sustitución del nombre del tipo en `TestHelpers.swift`, `TaskModelTests.swift` y `TaskViewModelTests.swift`, sin tocar ninguna aserción. El archivo se renombra a `PictoTask.swift` (1 cambio en el pbxproj).

### Fase 5 — Navegación y vistas grandes
- `enum AppTab` en lugar de los strings `"Home"`/`"Search"`/`"Add"`/`"Profile"` (`ContentView` ↔ `NavigationBarView`).
- Partir `LoginView.swift` (309 líneas) y `AddView.swift` (286) en subvistas privadas en el mismo archivo, sin cambiar los modificadores, el orden, las alertas ni el doble `toggle` (Bug 10).
- Sin tests que lo cubran: el diff se revisa a mano y, si quieres, se comprueba en el simulador.
- **Tests**: ninguno.

---

## 3. Fase B — Bugs detectados (NO incluidos en el refactor; decides tú)

1. **`faceIDProfileLogin()` persiste `isLoggedIn` en lugar de `isProfileLoggedIn` en `UserDefaults`**
   - **Ubicación**: `ViewModels/LoginViewModel.swift:107-110`
   - **Detalle**: `UserDefaults.standard.set(isLoggedIn, forKey: "isProfileLoggedIn")` guarda el estado de sesión de Firebase en vez del flag de perfil (`true`). Si se invoca sin sesión de Firebase, guarda `false`.
   - **Test que lo captura**: `WatchTFMTests/LoginViewModelTests.swift:109-120` (`testFaceIDProfileLoginPersistsIsLoggedInInsteadOfProfileFlag`).
   - **Fix propuesto**: Persistir `isProfileLoggedIn` (`storage.set(isProfileLoggedIn, forKey: "isProfileLoggedIn")`).

2. **Comprobación inclusiva (`<=` / `>=`) de solapamientos horarios en `addTask`**
   - **Ubicación**: `ViewModels/TaskViewModel.swift:36-40`
   - **Detalle**: `task.startDate <= existingTask.endDate && task.endDate >= existingTask.startDate` rechaza tareas contiguas que empiezan exactamente a la hora en que termina la anterior (p. ej. 08:00–09:00 y 09:00–10:00). Además, `addTask` no valida `endDate > startDate` (lo delega solo a `AddView`).
   - **Tests que lo capturan**: `WatchTFMTests/TaskViewModelTests.swift:61-67` (`testTouchingBoundariesCountAsOverlap`), `WatchTFMTests/TaskViewModelTests.swift:69-73` (`testAdjacentByOneSecondIsNotOverlap`), `WatchTFMTests/TaskViewModelTests.swift:87-91` (`testTaskWithEndBeforeStartIsAcceptedOnEmptyList`).
   - **Fix propuesto**: Cambiar a comparación estricta `<` y `>`: `task.startDate < existingTask.endDate && task.endDate > existingTask.startDate`, y decidir si `addTask` debe rechazar intervalos invertidos (`endDate <= startDate`).

3. **`taskTodayDone` no se persiste ni se decodifica en `Task` (`Codable`), y rompe `Equatable` / `getTaskIndex`**
   - **Ubicación**: `Model/Task.swift:11, 18, 30-60` y `ViewModels/TaskViewModel.swift:98-100`
   - **Detalle**: `CodingKeys` omite `taskTodayDone` y usa la clave `"avgColor"` mientras la REST API de Firebase escribe `"avgColorData"`; `init(from:)` fija siempre `taskTodayDone = false`. Adicionalmente, `Equatable` sintetizado incluye `taskTodayDone`, por lo que `getTaskIndex(task:)` (`firstIndex { $0 == task }`) falla si se pasa una copia con `taskTodayDone` modificado.
   - **Tests que lo capturan**: `WatchTFMTests/TaskModelTests.swift:47-53` (`testEqualityIncludesTaskTodayDone`), `WatchTFMTests/TaskModelTests.swift:69-95` (`testEncodeUsesAvgColorKeyAndOmitsTaskTodayDone`, `testRoundTripPreservesFieldsButResetsTaskTodayDone`, `testDecodeFailsWithAvgColorDataKey`), `WatchTFMTests/TaskViewModelTests.swift:112-118` (`testGetTaskIndexFailsIfTaskTodayDoneDiffers`).
   - **Fix propuesto**: Codificar/decodificar `taskTodayDone` (`decodeIfPresent ?? false`), alinear la clave `avgColorData` vs `avgColor` y buscar tareas por identidad (`$0.id == task.id`) en `getTaskIndex(task:)`.

4. **Mutación de `@Published` desde hilos en segundo plano y `isLoading` sin `@Published`**
   - **Ubicación**: `ViewModels/TaskViewModel.swift:17, 179-181, 228-230, 290, 300, 306, 326` y `WatchTFM Watch App/HealthKitManager.swift:64`
   - **Detalle**: `setTaskDone` y `finishTask` mutan `self.taskItems[index].taskTodayDone = true` directamente dentro del callback de `URLSession` (hilo secundario). `loadTasks` también apaga `isLoading` en hilos de fondo ante errores. Además `isLoading` en `TaskViewModel` no lleva `@Published`, por lo que `WatchTFM Watch App/Views/ContentView.swift:20` no se entera automáticamente del fin de carga salvo por el cambio colateral de `taskItems`.
   - **Test que lo captura**: Ninguno.
   - **Fix propuesto**: Anotar `TaskViewModel`, `LoginViewModel` y `SearchViewModel` con `@MainActor`, marcar `@Published var isLoading`, y garantizar despacho en `MainActor` tras las operaciones asíncronas.

5. **En `loadTasks()`, `idToken == nil` deja `isLoading = true` indefinidamente y un elemento corrupto apaga `isLoading` dentro del `forEach`**
   - **Ubicación**: `ViewModels/TaskViewModel.swift:293, 315-328`
   - **Detalle**: Si `idToken` es `nil` en la línea 293, hace `return` sin restablecer `isLoading = false`. En el bucle `taskData?.forEach`, un elemento inválido ejecuta `self.isLoading = false` y continúa el bucle mientras siguen procesándose otros elementos. Además `isInToday(...)` devuelve `Bool?` aunque nunca retorna `nil`.
   - **Test que lo captura**: Ninguno.
   - **Fix propuesto**: Garantizar `isLoading = false` en todas las rutas de salida (p. ej. con `defer` en `MainActor`) y hacer `isInToday` no opcional (`Bool`).

6. **Condición de carrera e índice obsoleto en `removeTask(index:)`**
   - **Ubicación**: `ViewModels/TaskViewModel.swift:241-277`
   - **Detalle**: Lee `taskItems[index]` al inicio (sin validar límites) y tras las llamadas asíncronas ejecuta `self.taskItems.remove(at: index)`. Si el usuario borra dos tareas rápido o cambia `taskItems` entretanto, puede borrar otra tarea o crashear con *Index out of range*.
   - **Test que lo captura**: Ninguno.
   - **Fix propuesto**: Recibir la tarea (o su `id`) y eliminar por `taskItems.removeAll { $0.id == myTask.id }` al completarse el `DELETE`.

7. **Contraseña guardada en texto plano en `UserDefaults` y persistente tras `firebaseLogout()`**
   - **Ubicación**: `ViewModels/LoginViewModel.swift:73, 78-88, 98-99, 112-122`
   - **Detalle**: La contraseña se almacena sin cifrar en `UserDefaults` bajo `"password"` y `firebaseLogout()` no la borra (tampoco limpia `taskItems` de `TaskViewModel`). La clave `"hasPassword"` se escribe en `changePassword` pero nunca se lee. Si no hay contraseña guardada, `profileLogin()` no hace nada ni muestra error.
   - **Tests que lo capturan**: `WatchTFMTests/LoginViewModelTests.swift:68-76` (`testProfileLoginWithoutSavedPasswordDoesNothing`) y `WatchTFMTests/LoginViewModelTests.swift:124-136` (`testFirebaseLogoutResetsFlags`).
   - **Fix propuesto**: Almacenar credenciales locales en Keychain (`Security`), limpiarlas al cerrar sesión en Firebase (junto con el estado de `TaskViewModel`), y mostrar un error explícito en `profileLogin()` si no existe contraseña local.

8. **Uso incorrecto de property wrappers SwiftUI (`@State` para `ObservableObject`, `@StateObject` para dependencias inyectadas, `@State var task` en Watch)**
   - **Ubicación**: `WatchTFM/Views/SearchView.swift:11`, `WatchTFM/Views/LoginView.swift:5-6, 165`, `WatchTFM/Views/ForgotPasswordView.swift:12`, `WatchTFM/Views/ProfileView.swift:14-15`, `WatchTFM/Views/AddView.swift:26, 183`, `WatchTFM/Views/SettingsView.swift:18`, `WatchTFM Watch App/Views/LoginView.swift:12`, `WatchTFM Watch App/Views/TaskView.swift:11`, `WatchTFM Watch App/Views/TaskRoundedView.swift:55, 93`
   - **Detalle**:
     - `SearchView` declara `@State var viewModel: SearchViewModel`, por lo que no se suscribe a `@Published` (`searchResults`, `isSearching`).
     - Varias vistas reciben ViewModels padres con `@StateObject` en vez de `@ObservedObject` (arriesgando retención de instancias obsoletas) o sin observación (`AddView`, `SettingsView`).
     - En watchOS, `TaskView` guarda `@State var task: Task` y `frontCoinView`/`backCoinView` usan `@State var progress: Double` actualizado solo en `.onAppear`: al marcar la tarea como hecha en `ActionsView`, el anillo de progreso y el array en `TaskViewModel` no se sincronizan de forma reactiva.
   - **Test que lo captura**: Ninguno.
   - **Fix propuesto**: Usar `@ObservedObject` para todos los ViewModels inyectados, pasar `task` como valor inmutable o binding derivado del `TaskViewModel` en Watch, y calcular `progress` como propiedad derivada (no `@State` fijado solo en `.onAppear`).

9. **Crash potencial en `TaskListView` cuando no hay tareas y uso de `id: \.self` en `ForEach`**
   - **Ubicación**: `WatchTFM Watch App/Views/TaskListView.swift:19, 29-35` y `WatchTFM/Views/HomeView.swift:19`
   - **Detalle**: En `TaskListView.onAppear`, si `taskItems` está vacío (`count == 0`) y `getCurrentTaskIndex()`/`getNextTaskIndex()` son `nil`, `currentIndex` queda en `0 == count` y luego `currentIndex -= 1` lo deja en `-1`. Además, `ForEach(..., id: \.self)` usa `Hashable` completo (que incluye `taskTodayDone`), cambiando la identidad visual de la fila cuando se marca como hecha.
   - **Test que lo captura**: Parcialmente relacionado con `WatchTFMTests/TaskModelTests.swift:47-53` (`testEqualityIncludesTaskTodayDone`).
   - **Fix propuesto**: Conformar `Task` a `Identifiable`, usar `id: \.id` en ambos `ForEach`, y proteger `onAppear` cuando `taskItems.isEmpty` (`guard !items.isEmpty else { currentIndex = 0; return }`).

10. **Errores de presentación de sheets/alerts y cierre de pestaña en iOS (`ProfileView`, `LoginView`, `ContentView`)**
    - **Ubicación**: `WatchTFM/Views/ProfileView.swift:66-68`, `WatchTFM/Views/ContentView.swift:35-40`, `WatchTFM/Views/LoginView.swift:208, 297`, `WatchTFM/Views/LoginView.swift:272-281`
    - **Detalle**:
      - `ProfileView` coloca `.sheet(isPresented: $showStatistics)` dentro del `ForEach` (un presenter por cada tarea de la rejilla).
      - `ContentView` adjunta `.onDisappear { selectedTab = "Home" }` a `ProfileView`, forzando regreso de pestaña al desaparecer.
      - `LoginView` registra dos `.alert(item: $viewModel.error)` simultáneos (`LoginButtonView` y `SignUpButtonView`).
      - `SignUpButtonView` hace `isRegister.toggle()` dentro de `if isRegister` y otra vez fuera del `if` (doble toggle: nunca sale del modo registro tras pulsar registrarse).
    - **Test que lo captura**: Ninguno.
    - **Fix propuesto**: Mover `.sheet(isPresented: $showStatistics)` al contenedor padre de `ProfileView`, unificar `.alert(item: $viewModel.error)` en `LoginView` y corregir el doble `isRegister.toggle()` en `SignUpButtonView`.

11. **El Watch no carga tareas tras hacer login y la búsqueda de pictogramas en iOS no conecta con `AddView`**
    - **Ubicación**: `WatchTFM Watch App/WatchTFMApp.swift:14`, `WatchTFM Watch App/Views/LoginView.swift:26-30` y `WatchTFM/Views/ContentView.swift:17, 30-32, 57`
    - **Detalle**: En watchOS, `TaskViewModel()` se instancia en `WatchTFM_Watch_AppApp` antes de autenticarse (`loadTasks()` falla por no haber usuario) y `LoginView` en Watch solo hace `refreshHome.toggle()` tras `firebaseLogin` sin llamar a `taskViewModel.loadTasks()`. En iOS, la pestaña `"Search"` guarda `selectedImage` en `ContentView` pero nunca lo pasa a `AddView` ni lo muestra, y al cerrar `AddView` se envía el mensaje fijo `"Hello from the phone"` al Watch.
    - **Test que lo captura**: Ninguno.
    - **Fix propuesto**: Invocar `taskViewModel.loadTasks()` al completar el login en watchOS (o observar cambios de estado de auth), decidir qué debe hacer la pestaña `"Search"` en iOS (p. ej. preseleccionar pictograma al abrir `AddView`) y sustituir el mensaje de prueba en `WatchConnectivityManager`.

12. **Posible `NaN`/crash en `UIImage.dominantColor`, navegación fija blanca en modo oscuro y limitaciones de fecha `2000-01-01`**
    - **Ubicación**: `WatchTFM/Views/AddView.swift:246, 279-283`, `WatchTFM/Views/NavigationBarView.swift:48-56`, `ViewModels/TaskViewModel.swift:102-124, 365-385`
    - **Detalle**:
      - `dominantColor` hace `CGContext(...)!` (force-unwrap) y divide entre `CGFloat(count)` sin comprobar `count > 0` (`NaN` si la imagen es totalmente transparente).
      - `NavigationBarStyle` fija `appearance.backgroundColor = .white` rompiendo el modo oscuro.
      - `getCurrentTask()` y `getNextTask()` solo funcionan si `task.startDate`/`endDate` están normalizadas al `1/1/2000` (fechas reales nunca son `current` y siempre son `next`), `getNextTask()` suma 1 segundo al reloj actual perdiendo tareas que empiezan en el segundo siguiente, y ninguna función soporta tareas que cruzan la medianoche.
    - **Test que lo captura**: `WatchTFMTests/TaskViewModelTests.swift:163-171` (`testTaskWithRealDateIsNeverCurrentButAlwaysNext`) y `WatchTFMTests/TimePercentageTests.swift:30-32` (`testEndBeforeStartIsZero`).
    - **Fix propuesto**: Usar `guard let` y comprobar `count > 0` en `dominantColor`; adoptar apariencia adaptativa o `.toolbarBackground`; normalizar también `task.startDate`/`endDate` a hora-del-día en `getCurrentTask`/`getNextTask` (y decidir soporte de medianoche).

13. **Botón de ayuda sin acción en Watch `ActionsView` y `StatisticsView` en iOS es un stub**
    - **Ubicación**: `WatchTFM Watch App/Views/ActionsView.swift:44-47` y `WatchTFM/Views/StatisticsView.swift:10-16`
    - **Detalle**: El botón `questionmark.circle.fill` en `ActionsView` no tiene `onTapGesture` ni acción; `StatisticsView` solo muestra `Text("Statistics View")` sin consumir los nodos `"success"`/`"failed"` guardados por `finishTask`.
    - **Test que lo captura**: Ninguno.
    - **Fix propuesto**: Implementar las pantallas/acciones pendientes o retirar los elementos inactivos antes de publicar.

---

14. **Doble delegado de `WCSession` en iOS** *(añadido en revisión)*
    - **Ubicación**: `WatchTFM/AppDelegate.swift:13-40` y `WatchConnectivityManager.swift:23-25`
    - **Detalle**: `AppDelegate` se asigna como delegado y activa la sesión al arrancar; cuando algo usa por primera vez `WatchConnectivityManager.shared` (inicialización perezosa), este se reasigna como delegado. Hasta ese momento los mensajes del reloj los recibe `AppDelegate` (que los ignora), así que la recepción depende del orden de inicialización.
    - **Test que lo captura**: Ninguno.
    - **Fix propuesto**: Dejar `WatchConnectivityManager.shared` como único delegado, inicializado en el arranque, y quitar `WCSessionDelegate` de `AppDelegate`.

15. **Las tareas añadidas en iOS usan un id local que no existe en Firebase** *(encontrado en /code-review)*
    - **Ubicación**: `ViewModels/TaskViewModel.swift` (`addTask`) y `ViewModels/TaskService.swift` (`save`)
    - **Detalle**: `addTask` guarda la tarea con `UUID()` como id, y `save` hace un POST e ignora la clave que devuelve Firebase (`{"name": key}`). Hasta que se vuelve a cargar la lista, `delete`/`markDone`/`finish` apuntan a `/taskItems/<uuid>`, un nodo que no existe: la tarea "borrada" reaparece y se crean nodos huérfanos.
    - **Test que lo captura**: Ninguno.
    - **Fix propuesto**: que `save` devuelva la clave del POST y sustituya el id local (o recargar después de guardar).

16. **Búsqueda de pictogramas con `/` o `?` mal codificada** *(encontrado en /code-review)*
    - **Ubicación**: `WatchTFM/ViewModel/PictogramService.swift` (`searchURL`)
    - **Detalle**: el término de búsqueda se codifica con `.urlQueryAllowed` pero va en el path, así que `/` y `?` no se escapan ("pan/tostada" da 404 y "¿qué?" busca solo "¿qué").
    - **Test que lo captura**: Ninguno.
    - **Fix propuesto**: codificar con `.urlPathAllowed` quitando `/` y `?`.

17. **`fetchTasks` ignora el código HTTP: un error de auth vacía la lista** *(encontrado por los tests de servicios)*
    - **Ubicación**: `ViewModels/TaskService.swift` (`fetchTasks`)
    - **Detalle**: con token caducado o reglas denegadas, Firebase responde 401 con `{"error": "..."}`. Se parsea como diccionario, la entrada `error` se descarta por inválida y llega `.loaded([])`, que sustituye las tareas que había en local. Además, un usuario sin tareas (body `null`) da `.parseFailed` en lugar de una lista vacía.
    - **Test que lo captura**: `FirebaseTaskServiceTests.testFetchDoesNotCheckHTTPStatus`, `testFetchNullBodyIsParseFailed`.
    - **Fix propuesto**: comprobar 2xx antes de parsear (si no, `.requestFailed`) y tratar `null` como `.loaded([])`.

**Otros avisos de /code-review (no son bugs de la app):**
- `TestHelpers.ensureSignedOut()` cierra la sesión real de Firebase del simulador y desactiva Face ID en `UserDefaults.standard`. Ahora se puede evitar inyectando un `AuthServiceProtocol` falso y `UserDefaults(suiteName:)`.
- El commit de los tests (`4c71e93`) actualizó `Package.resolved`: firebase-ios-sdk 10.10 → 10.29 y formato v3, que requiere Xcode 15.3+.

## 4. Fuera de alcance / riesgos

- Fuera de alcance: los bugs de la sección 3, migrar al SDK de RTDB, `async/await`/`@MainActor` (que cambian los hilos, ver B-4), Keychain (B-7) y funcionalidades nuevas. No se cambia la firma, los bundle IDs ni `GoogleService-Info.plist`.
- Riesgo pbxproj (Fases 1, 3, 4): las altas y bajas se hacen a mano y se verifican compilando los dos esquemas.
- Riesgo de las rutas de red sin tests (Fases 1 y 2): se revisa el diff línea a línea frente al original. Opcional: añadir tests con mocks después de la Fase 1 (no cuentan entre los 59).
- Archivos compartidos: nada de `UIApplication`/`LAContext`/`UINavigationBar` en `Model/`, `ViewModels/` ni `Services/`.
