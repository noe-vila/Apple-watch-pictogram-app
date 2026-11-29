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

## 3. Fase B — Bugs: estado

Todos los bugs están arreglados en la rama `bugfix-refactor-plan-bugs`, que sale de `develop` y tiene un PR abierto sin mergear. Los tests de caracterización que fijaban un bug ahora comprueban el comportamiento corregido, y ninguno lleva ya `KnownBug` en el nombre. El detalle original de los bugs 1–17 sigue más abajo, sin cambios.

| # | Bug | Commit | Cómo se arregló |
|---|---|---|---|
| 1 | `faceIDProfileLogin` guarda `isLoggedIn` en `isProfileLoggedIn` | `b675a24` | Guarda `isProfileLoggedIn`. |
| 2 | Solapamiento inclusivo; intervalos invertidos aceptados | `ff04485` | Solapamiento estricto sobre la hora del día; `addTask` devuelve `AddTaskResult` (`.overlaps`, `.invalidTimeRange`). |
| 3 | `taskTodayDone` no se persiste; clave `avgColor`; identidad por `==` | `ff04485` | `PictoTask` es `Identifiable` y codifica todas sus propiedades; las búsquedas van por `id`. |
| 4 | `@Published` mutado desde hilos de fondo; `isLoading` sin publicar | `ff04485`, `b675a24`, `ba95d28` | ViewModels `@MainActor` con `async`/`await`; `isLoading` publicado. |
| 5 | `isLoading` se queda en `true`; `isInToday` opcional | `ff04485` | `defer` + contador de generación (solo la carga más reciente publica); `Bool` no opcional. |
| 6 | `removeTask(index:)` con índice obsoleto | `ff04485` | `removeTask(_:)` borra por `id` y espera el PUT pendiente de esa tarea. |
| 7 | Contraseña en claro en `UserDefaults`; se mantiene tras el logout; `profileLogin` callado | `b675a24` | Verificador PBKDF2-SHA256 en el Keychain (`ThisDeviceOnly`), migrado desde `UserDefaults` y borrado al cerrar sesión; sin verificador se reautentica con Firebase. |
| 8 | Property wrappers incorrectos | `b675a24`, `ba95d28`, `6cfe503`, `6aef71c` | `@ObservedObject` para los view models inyectados; el reloj usa la tarea del view model; progreso derivado con `TimelineView`. |
| 9 | Carrusel del reloj vacío o con índice −1; `id: \.self` | `6cfe503` | Estado vacío "No hay tareas", identidad por `id`, índice recalculado (`TaskListIndex`). |
| 10 | Hoja dentro de `ForEach`; dos alertas a la vez; doble `toggle`; `onDisappear` del perfil | `b675a24`, `6cfe503`, `6aef71c` | Una sola alerta, registro sin doble `toggle`, fuera el `onDisappear`, `.sheet(item:)` en Perfil. |
| 11 | El reloj no carga tras el login; Buscar no conecta con Añadir; mensaje de prueba | `ff04485`, `ba95d28`, `028b149` | Carga con `.task(id: isLoggedIn)`; el pictograma de Buscar abre Añadir ya elegido; señal `tasksChanged` entre apps. |
| 12 | `dominantColor` con NaN; barra blanca en modo oscuro; lógica de "tarea actual" | `ff04485`, `6cfe503` | Intervalo `[inicio, fin)` sin el +1 s y con reloj inyectable; apariencia configurada una vez con colores del sistema; `dominantColor` seguro. |
| 13 | Botón de ayuda sin acción; `StatisticsView` de prueba | `6aef71c` | `HelpView` en el reloj, que registra cada consulta; estadísticas reales con Swift Charts. |
| 14 | Doble delegado de `WCSession` | `028b149`, `34f600a` | `WatchConnectivityManager` es el único delegado y se activa al arrancar; `AppDelegate` eliminado. |
| 15 | Las tareas nuevas usan un id local que no existe en Firebase | `ff04485` | `save` hace `PUT /taskItems/{id}`: el id local es la clave. |
| 16 | Búsqueda con `/` o `?` mal codificada | `ba95d28` | Codificación para el path, sin `/?#`. |
| 17 | `fetchTasks` ignora el código HTTP; `null` falla | `ff04485` | Todas las peticiones exigen 2xx; `null` es una lista vacía. |
| 18 | Fallos de red silenciosos al añadir, borrar o marcar tareas | `ff04485` | Alerta con el error y deshacer del alta optimista. |
| 19 | Las tareas del usuario anterior se quedan en memoria tras el logout | `ff04485` | `reset()` al cambiar la sesión; las cargas canceladas se descartan. |
| 20 | Ajustes muestra el check aunque falle el cambio de contraseña | `b675a24` | Check solo si se confirma; los errores salen en una alerta. |
| 21 | `isAuthenticationSuccessful` sin uso; spinner fijo de 1 s | `b675a24` | Estado eliminado; el spinner dura lo que la petición y el botón se desactiva. |
| 22 | Alertas de Restaurar contraseña y del login sobre el mismo error | `b675a24` | La hoja tiene su propia alerta. |
| 23 | Con Face ID activado y sin sesión de Firebase no se podía iniciar sesión; interruptor activable sin biometría | `b675a24` | Face ID solo para la puerta del perfil; interruptor desactivado sin biometría. |
| 24 | El logout deja `user` y la contraseña en memoria | `b675a24` | Se limpian; el email se conserva a propósito. |
| 25 | Login del reloj sin progreso, con pulsaciones repetidas y la alerta dentro de un `if` | `b675a24` | Spinner, botón desactivado y alerta en la raíz. |
| 26 | Búsquedas que se pisan, resultados viejos al no haber resultados, descargas bloqueantes | `ba95d28` | Cancelación y generación, "Sin resultados" o error, descarga concurrente que conserva el orden. |
| 27 | `sendMessage` sin comprobar si hay alcance; el reloj ignoraba los mensajes | `028b149` | `updateApplicationContext` + `sendMessage` si hay alcance; ambas apps recargan al recibir. |
| 28 | En el reloj se podía registrar dos veces una tarea hecha | `6cfe503` | Las acciones solo se abren para la tarea actual no hecha (por `id`). |
| 29 | Reloj: título de Acciones oculto, giro que se desincroniza, nombres recortados, spinner en cada sincronización | `6cfe503` | `NavigationStack`, giro bloqueado durante la animación, texto adaptable, spinner solo en la primera carga. |
| 30 | `SettingsView`: `.frame(width: .infinity)` no es válido | `6cfe503` | `maxWidth`. |
| 31 | Columna vacía en iPad; botón de login con poco contraste; animación de borrado perdida | `6cfe503` | `.navigationViewStyle(.stack)`, colores con contraste, animación por `id`. |
| 32 | Bloqueos para VoiceOver en las dos apps | `6cfe503`, `ba95d28` | Botones reales con etiquetas en español, moneda como un solo elemento con acción "Acciones". |
| 33 | La rejilla de Perfil desborda (columnas fijas calculadas con `UIScreen.main`) | `6aef71c` | Columnas `.adaptive`. |
| 34 | Concurrencia: una carga vieja pisaba a la nueva; DELETE antes que PUT tras varias altas | `ff04485` | Contador de generación y guardados pendientes por `id`. |
| 35 | Los tests originales cerraban la sesión real de Firebase del simulador y escribían en `UserDefaults.standard` | `ff04485`, `b675a24` | Los tests usan mocks, `UserDefaults(suiteName:)` y un almacén de credenciales en memoria. |
| 36 | Acciones del reloj: dos peticiones independientes (estado a medias, registros duplicados mientras hay red en curso) | `eaf8c67` | Un único PATCH atómico multi-ruta; las acciones se bloquean mientras se registra. |
| 37 | Operaciones que terminaban tras el logout mostraban errores o cambiaban el estado | `eaf8c67` | Época de sesión. |
| 38 | Una carga durante un alta pendiente perdía la tarea recién añadida | `eaf8c67` | Las altas pendientes se mezclan con el resultado de la carga. |
| 39 | DELETE de una tarea cuyo guardado había fallado | `eaf8c67` | Se omite y se conserva el error del guardado. |
| 40 | `isSearching` podía quedarse en `true` | `eaf8c67` | La generación se asigna al lanzar la búsqueda. |
| 41 | Cada cambio provocaba dos recargas (contexto + mensaje) | `eaf8c67` | Token compartido; el receptor descarta duplicados. |
| 42 | Se perdía el error del logout en Ajustes; al volver a entrar se abría el Perfil bloqueado | `eaf8c67` | Primero se cierra sesión y luego la hoja; tras el logout se vuelve a Inicio. |
| 43 | `TimelineView` reiniciado en cada render; acción de VoiceOver sin efecto en tareas no actuales | `eaf8c67` | `.everyMinute`; acción solo cuando aplica. |
| 44 | El verificador se guardaba si se cerraba sesión durante el cambio de contraseña | `eaf8c67` | Época de credenciales. |
| 45 | Con la app viva desde ayer, la tarea seguía hecha: no se podía registrar y el anillo marcaba 100 % | `fd3e235` | Recarga al volver a primer plano y al cambiar de día (`NSCalendarDayChanged`); `now` inyectable en el servicio. |
| 46 | Una respuesta pedida antes de un cambio confirmado lo pisaba (doble registro, tarea borrada que vuelve) | `fd3e235` | `mutationVersion`: la instantánea vieja se descarta y se vuelve a pedir. |
| 47 | Perfil rechazaba la contraseña nueva cambiada fuera de la app | `fd3e235` | Si no coincide con el verificador, se reautentica con Firebase y se renueva. |
| 48 | Registrar un resultado o una ayuda de una tarea borrada en otro dispositivo creaba nodos huérfanos | `fd3e235` | GET de existencia antes del PATCH (`taskNotFound`); la tarea se quita y se avisa. |
| 49 | Cambiar la contraseña fallaba con "requires recent login"; mínimo `> 6` en lugar de `>= 6` | `fd3e235` | Se pide la contraseña actual y se reautentica; mínimo de 6. |
| 50 | La migración PBKDF2 bloqueaba el arranque; el reloj calculaba verificadores que no usa | `fd3e235` | Derivación en segundo plano; en watchOS no se calcula. |
| 51 | El progreso del resultado usaba el reloj real y la fecha el inyectado | `fd3e235` | `calculateTimePercentage(…, now:)`. |
| 52 | Doble pulsación en la papelera enviaba dos DELETE | `fd3e235` | `deletingTaskIDs` y botón desactivado. |

**Limitaciones conocidas (no son bugs):**
- Las tareas no pueden cruzar la medianoche: una rutina es de un solo día, y Añadir y `addTask` rechazan fin ≤ inicio.
- WatchConnectivity solo avisa de que hay que recargar; los datos siempre vienen de Firebase.
- `TimePercentageTests` se salta cerca de medianoche porque depende de la hora real.

### Detalle original de los bugs 1–17 (tal como se detectaron)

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

- **Refactor (sección 2):** se mergeó en `develop` en el PR #43 sin cambios de comportamiento.
- **Fase B (sección 3):** completada en la rama `bugfix-refactor-plan-bugs`, con PR sin mergear. Se migró a `async`/`await` + `@MainActor`, Keychain y señales de WatchConnectivity.
- **Sigue fuera de alcance:** migrar al SDK de RTDB, la sincronización de datos por WatchConnectivity (solo se avisa de recargar), las tareas que cruzan la medianoche y no cambiar la firma, los bundle IDs ni `GoogleService-Info.plist`.
- **Riesgos:** el `project.pbxproj` clásico obliga a dar de alta y de baja los archivos a mano, y siempre se verifica compilando los dos esquemas. La conectividad real entre iPhone y reloj y Face ID solo se pueden comprobar en dispositivos físicos.
