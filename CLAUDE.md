# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

PictoWatch (WatchTFM): a SwiftUI app for iOS + watchOS. Caregivers build a daily routine on the iPhone (each task = time-of-day slot + ARASAAC pictogram + name); the person follows it on the Apple Watch (carousel of "coins" with a progress ring; long-press the current task to record success/failure; a calm "help" screen). The iPhone shows per-task statistics. UI text is in Spanish. Dependencies (Firebase iOS SDK: Auth + Analytics only) come from Swift Package Manager. PRs target `develop`.

## Commands

No linter or Makefile; everything goes through `xcodebuild`. Schemes: `WatchTFM` (iOS app + tests), `WatchTFM Watch App`.

```sh
# Build the iOS app
xcodebuild -scheme WatchTFM -destination "platform=iOS Simulator,name=iPhone 17" build

# Build the watch app (no watch simulator is installed on this machine; use the generic destination)
xcodebuild -scheme "WatchTFM Watch App" -destination "generic/platform=watchOS Simulator" build

# Run all tests (XCTest, hosted in the iOS app) — ~200 tests
xcodebuild test -scheme WatchTFM -destination "platform=iOS Simulator,name=iPhone 17"

# Single test
xcodebuild test -scheme WatchTFM -destination "platform=iOS Simulator,name=iPhone 17" \
  -only-testing:WatchTFMTests/TaskViewModelTests/testTouchingBoundariesAreAllowed
```

After any change, build **both** schemes, because the shared files compile into the watch target too. Two parallel `xcodebuild` runs on the same simulator or DerivedData collide, so use another simulator (e.g. "iPhone 18 Pro") or a git worktree. `TimePercentageTests` skip themselves within 90 minutes of midnight, because they depend on the wall clock. CI (`.github/workflows/ci.yml`) runs the tests and the watch build on push/PR to `develop`/`main` with the newest stable Xcode on the runner; the pinned packages need Swift tools 6.2+.

## Architecture

**Targets and sharing.** There is no shared framework; code is shared by dual target membership. `Model/`, `ViewModels/` and `WatchConnectivityManager.swift` compile into **both** app targets, so `UIApplication`, `LocalAuthentication` and `UINavigationBar` must not appear there. `WatchTFM/ViewModel/` (singular) is iOS-only: search. Each target has its own `Views/` folder with same-named files (`ContentView.swift`, `LoginView.swift` exist once per target, so check the path). `project.pbxproj` is the classic format, with no synchronized folders: adding, removing or renaming a file means editing PBXFileReference, PBXBuildFile (one per target), PBXGroup and the Sources phase by hand.

**Concurrency.** The view models (`TaskViewModel`, `LoginViewModel`, `SearchViewModel`) are `@MainActor final class … : ObservableObject` with `async` methods. Views call them with `Task { await … }` or `.task(id:)`. Services are `async throws`. `PictoTask` is the domain type: the old model struct `Task` was renamed, so `Task {}` is Swift Concurrency.

**Services (protocols, injected through `init` with production defaults):**
- `ViewModels/AuthService.swift`: `AuthServiceProtocol` / `FirebaseAuthService`, thin async wrappers over `Auth.auth()`. Provides `idToken()` (forced refresh), `reauthenticate(password:)`, `currentUserID`, and `AuthServiceError.notAuthenticated`.
- `ViewModels/TaskService.swift`: `TaskServiceProtocol` / `FirebaseTaskService`, Firebase Realtime Database over **raw REST** (`URLSession`, `…/users/{uid}/taskItems/{id}….json?auth={idToken}`, `JSONSerialization`). Every request requires a 2xx response, otherwise `TaskServiceError.http`. Its methods:
  - `fetchTasks`: a `null` body means no tasks; invalid entries are skipped; `success`/`failed`/`help` become `PictoTask.stats`.
  - `save`: **PUT** to `/taskItems/{id}`; the local UUID is the Firebase key.
  - `complete`: a single atomic multi-path **PATCH** of `lastTimeTaskDone` and `success|failed/<uuid>: progress`.
  - `recordHelp`: PATCH to `help/<uuid>: timestamp`.
  - `update`: **PATCH** of the five editable fields only (name, pictogram, color, times), so `lastTimeTaskDone`/`success`/`failed`/`help` survive an edit.
  - `delete`.

  Never PUT an existing task: that wipes its history.
- `ViewModels/CredentialStore.swift`: the profile password is **never stored**. A PBKDF2-SHA256 `PasswordVerifier` (salt + hash) lives in the Keychain (`KeychainCredentialStore`, `…ThisDeviceOnly`). `LoginViewModel` migrates the legacy plaintext `UserDefaults["password"]` once and deletes the verifier on logout.
- `WatchTFM/ViewModel/PictogramService.swift` (iOS): `ArasaacPictogramService`. The search term is path-encoded; 404 means no results; images download concurrently in a `TaskGroup`, keeping the response order.
- `WatchConnectivityManager.swift`: the only `WCSession` delegate, activated in both apps' `App.init`. `TaskSyncNotifying.notifyTasksChanged()` sends a token through `updateApplicationContext` and also through `sendMessage` when the counterpart is reachable. The receiver deduplicates the token and publishes `tasksChanged`; both `ContentView`s reload on it. This is a reload signal only: data always comes from Firebase.

**TaskViewModel invariants.** Keep these when changing it, and add tests:
- Tasks are times of day. Every comparison uses `Date.timeOfDay()`, which normalizes to 2000-01-01 and keeps h/m/s.
- Overlap is strict (adjacent tasks are allowed). The current task is in `[start, end)`. `now` is injectable.
- `addTask` and `updateTask` validate (`AddTaskResult`; an edit only overlaps-checks against *other* tasks), apply optimistically and persist in the background (`pendingSaves`/`pendingTasks`/`pendingTokens`; consecutive edits of one task are chained). A pending edit that meets a load keeps its edited fields but takes "done today" and stats from the server. A failed save rolls back and sets `error`. A load that finishes during a pending save keeps the optimistic task. `removeTask` waits for that task's own pending PUT.
- `loadGeneration`: only the newest load publishes or clears `isLoading`. `mutationVersion`: a snapshot requested before a confirmed change is discarded and fetched again. `sessionEpoch`: `reset()` (logout) makes in-flight operations finish silently.
- `completeTask` takes a per-id in-flight guard (`completingTaskIDs`), so the watch cannot record a task twice; `removeTask` has its own guard (`deletingTaskIDs`). `complete` and `recordHelp` first check that the task still exists (`TaskServiceError.taskNotFound`, so a PATCH never creates an orphan node).
- "Done today" comes from `lastTimeTaskDone` at parse time. Both `ContentView`s reload when the scene becomes active and on `NSCalendarDayChanged`. Each confirmed remote change calls `syncNotifier?.notifyTasksChanged()` once.
- User-visible failures go to `@Published error` and show as an alert in both `ContentView`s.

**Login.** There are two levels. `isLoggedIn` is the Firebase session; `isProfileLoggedIn` is a local gate in front of the iOS Profile tab, opened with the profile password (checked against the verifier; on a mismatch or with no verifier it falls back to Firebase reauthentication) or Face ID (`BiometricAuthenticator` in iOS `LoginView.swift`). Face ID only applies to the profile gate, never to the Firebase login. `changePassword(currentPassword:newPassword:)` reauthenticates first, because Firebase requires a recent login. The watch only uses the Firebase level. UserDefaults keys live in `DefaultsKey`. The tasks load when the session changes (`.task(id: loginViewModel.isLoggedIn)` in both `ContentView`s) and are `reset()` on logout.

**Views worth knowing:**
- **iOS:**
  - `AppTab` drives the tab switch in `ContentView`. Tapping a task in Home (outside edit mode) opens `AddView(editingTask:)`. Tapping a pictogram in Search opens `AddView` with it preselected.
  - `ProfileView` opens a single `.sheet(item:)` showing `StatisticsView`, built with Swift Charts.
  - `AppAppearance.configure()` runs once in `App.init`.
- **Watch:**
  - `TaskListView` builds a carousel whose index comes from `TaskListIndex`; it shows an empty state when there are no tasks.
  - `TaskRoundedView` derives progress with `TimelineView(.everyMinute)`.
  - `TaskView` opens `ActionsView` only for the current, not-yet-done task.
  - `HelpView` is the calm screen; it records a help consultation.
  - **Reminders** (`ViewModels/TaskReminders.swift`): only the watch schedules them, one daily repeating local notification at each task's start (`ReminderPlan`, max 64, identifiers `pictowatch.task-start.<id>`). `TaskReminderScheduler.requestSync`/`requestClearAll` enqueue synchronously at call time and run in that order (the watch `ContentView` calls them directly from `onChange`, never inside a `Task {}`, so a logout clear cannot be overtaken); it only touches its own identifiers, re-checks the authorization status on every sync (prompts only with tasks and `.notDetermined`; `.denied` removes ours), caps ours at 64 minus foreign pending, and `clearAll` also removes our delivered ones. It re-syncs when ids, names or times change (after a successful load, `hasLoadedTasks`) and clears on logout. `TaskListView` vibrates only from a `TimelineView` tick (`TickDecision`: new task started < 90 s ago and seen live), repositions on every tick where the current task changes, and observes silently on appear, list change, scene active and luminance restored; it uses the tick date for every lookup (`getCurrentTaskIndex(at:)`). `ReminderNotificationDelegate` only lists the notification (no banner/sound) while the app is active.
- Every interactive element has a Spanish VoiceOver label; keep that when adding UI.

## Tests

`WatchTFMTests/` (XCTest, `@testable import WatchTFM`, `@MainActor` test classes for the view models) uses no network, no Firebase session and no `UserDefaults.standard`:
- Mocks in `WatchTFMTests/Mocks/`: `MockTaskService`, which can suspend and resume calls to test interleavings; `MockAuthService`; `MockPictogramService`; `InMemoryCredentialStore`; and `StubURLProtocol`, which intercepts real `FirebaseTaskService`/`ArasaacPictogramService` requests.
- `UserDefaults(suiteName:)` per test; `TestHelpers.waitUntil` for async conditions; `TestHelpers.clock(h, m)` for the injectable clock.
- Tests that used to pin bugs now assert the fixed behavior. `REFACTOR_PLAN.md` section 3 maps each bug to its fix commit.
- New test files must be added to the `WatchTFMTests` target in `project.pbxproj` by hand.
