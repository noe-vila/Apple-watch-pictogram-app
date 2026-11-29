# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

PictoWatch (WatchTFM): a SwiftUI app for iOS + watchOS that shows daily routines as pictograms (sourced from the ARASAAC API) on an Apple Watch. UI text is in Spanish. Dependencies (Firebase iOS SDK: Auth + Analytics only) are resolved by Xcode via Swift Package Manager. The default branch for PRs is `develop`.

## Commands

No linter or Makefile; everything goes through `xcodebuild`. Schemes: `WatchTFM` (iOS app + tests), `WatchTFM Watch App`.

```sh
# Build the iOS app
xcodebuild -scheme WatchTFM -destination "platform=iOS Simulator,name=iPhone 17" build

# Build the watch app (no watch simulator is installed on this machine; use the generic destination)
xcodebuild -scheme "WatchTFM Watch App" -destination "generic/platform=watchOS Simulator" build

# Run all tests (XCTest, hosted in the iOS app) — 123 tests
xcodebuild test -scheme WatchTFM -destination "platform=iOS Simulator,name=iPhone 17"

# Single test
xcodebuild test -scheme WatchTFM -destination "platform=iOS Simulator,name=iPhone 17" \
  -only-testing:WatchTFMTests/TaskViewModelTests/testTouchingBoundariesCountAsOverlap
```

After any change, build **both** schemes: shared files compile into the watch target too.

## Tests are characterization tests

`WatchTFMTests/` pins the *current* behavior, including known bugs (tests named `…KnownBug<N>…`, numbered as in `REFACTOR_PLAN.md` section 3). Don't "fix" behavior a test asserts; fixing a listed bug is a deliberate change that updates its test.
- The original 59 (`TaskModelTests`, `TaskViewModelTests`, `TimePercentageTests`, `LoginViewModelTests`, `SearchViewModelTests`) use default-constructed view models, real `UserDefaults.standard`, and `TestHelpers.ensureSignedOut()` (which signs the simulator out of Firebase).
- The service-level suites (`FirebaseTaskServiceTests`, `TaskViewModelServiceTests`, `LoginViewModelAuthTests`, `SearchViewModelServiceTests`) use `WatchTFMTests/Mocks/` (`MockAuthService`, `MockTaskService`, `MockPictogramService`, `StubURLProtocol`) and `UserDefaults(suiteName:)` — no network, no Firebase session. Write new tests this way.
- New test files must be added to the `WatchTFMTests` target in `project.pbxproj` by hand.

CI: `.github/workflows/ci.yml` runs the tests and the watch build on push/PR to `develop`/`main`.

## Architecture

Two app targets share code by dual target membership (no shared framework): `Model/`, `ViewModels/` and `WatchConnectivityManager.swift` are compiled into **both** targets — no `UIApplication`, `LocalAuthentication`, `UINavigationBar` there. Each target has its own `Views/` folder with same-named files (`ContentView.swift`, `LoginView.swift` exist once per target — check the path). `WatchTFM/ViewModel/` (singular) is iOS-only.

`project.pbxproj` is the classic format (no synchronized folders): adding/removing/renaming a file means editing PBXFileReference, PBXBuildFile (one per target), PBXGroup and the Sources phase by hand.

**MVVM with injected services.** View models are plain `ObservableObject` classes (**not** `@MainActor`, no async/await) that take a service in `init` with a production default, so `TaskViewModel()` etc. work unchanged. Services take `URLSession`/base URL/image loader seams for tests:
- `ViewModels/AuthService.swift` — `AuthServiceProtocol` / `FirebaseAuthService`: 1:1 wrappers over `Auth.auth()`; completions on Firebase's queue.
- `ViewModels/TaskService.swift` — `TaskServiceProtocol` / `FirebaseTaskService`: Firebase Realtime Database via **raw REST** (`URLSession` against `…firebasedatabase.app/users/{uid}/taskItems…?auth={idToken}`), JSON via `JSONSerialization`. One private helper does user check → `getIDTokenForcingRefresh(true)` → URL. Success callbacks run **on the URLSession queue** (only `fetchTasks` results are dispatched to main); `TaskViewModel` mutates state there exactly as the original code did. `TaskFetchOutcome` distinguishes each failure branch because they affect `isLoading` differently (`.missingToken` leaves it `true` — preserved quirk).
- `WatchTFM/ViewModel/PictogramService.swift` (iOS) — `ArasaacPictogramService`: search + sequential `Data(contentsOf:)` image downloads on a global queue; completion on main.
- `LoginViewModel(auth:defaults:)` — `UserDefaults` keys in `DefaultsKey` (`isProfileLoggedIn`, `isFaceIdEnabled`, `password`, `hasPassword`). The profile password is stored in `UserDefaults` in plain text (known issue, not Keychain).
- `BiometricAuthenticator` (in iOS `Views/LoginView.swift`) wraps `LAContext`.

**Domain model.** `PictoTask` (`Model/PictoTask.swift`; renamed from `Task`, so `Task {}` is Swift Concurrency again). It stores `imageData` and `avgColorData` as base64 **strings** (the init takes `Data`); use `task.uiImage` / `task.uiAvgColor` to decode. `UIColor` round-trips via `NSKeyedArchiver` (`encodeToData` / `decodeFromData`). Tasks represent times of day: dates are normalized to 2000-01-01 keeping h/m/s via `Date.timeOfDay()` (used by `AddView.performForm`, `getCurrentTask`, `getNextTask`); overlap checks, current-task lookup and progress rings rely on it. `calculateTimePercentage` (free function in `TaskViewModel.swift`) uses a different normalization — leave it as is. Shared `DateFormatter.hourMinute` for `"HH:mm"`.

**Two-level login.** `isLoggedIn` = Firebase session; `isProfileLoggedIn` = local profile gate (saved password or Face ID). The watch app only uses the Firebase level; iOS `ProfileView` is behind the profile level.

**Navigation (iOS).** `AppTab` enum (in `NavigationBarView.swift`) drives `ContentView`'s tab switch; `Add` opens `AddView` as a sheet.

**Phone↔watch.** `WatchConnectivityManager.shared` (WCSession singleton, publishes received messages as alerts). iOS `AppDelegate` also sets itself as WCSession delegate (known issue, REFACTOR_PLAN Bug 14). No data sync over WCSession — both apps load tasks from Firebase independently.
