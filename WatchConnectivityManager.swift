//
//  WatchConnectivityManager.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 29/5/23.
//

import Combine
import Foundation
import WatchConnectivity

protocol TaskSyncNotifying: AnyObject {
    func notifyTasksChanged()
}

final class WatchConnectivityManager: NSObject, TaskSyncNotifying {
    static let shared = WatchConnectivityManager()
    let tasksChanged = PassthroughSubject<Void, Never>()

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate !== self {
            session.delegate = self
        }
        if session.activationState == .notActivated {
            session.activate()
        }
    }

    func notifyTasksChanged() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
#if os(iOS)
        guard session.isWatchAppInstalled else { return }
#else
        guard session.isCompanionAppInstalled else { return }
#endif

        try? session.updateApplicationContext(["tasksChangedAt": Date().timeIntervalSince1970])

        if session.isReachable {
            session.sendMessage(["event": "tasksChanged"], replyHandler: nil) { error in
                print("Cannot send tasksChanged message: \(String(describing: error))")
            }
        }
    }

    static func isTasksChangedEvent(_ payload: [String: Any]) -> Bool {
        payload["event"] as? String == "tasksChanged" || payload["tasksChangedAt"] != nil
    }
}

extension WatchConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if Self.isTasksChangedEvent(message) {
            DispatchQueue.main.async {
                self.tasksChanged.send()
            }
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if Self.isTasksChangedEvent(applicationContext) {
            DispatchQueue.main.async {
                self.tasksChanged.send()
            }
        }
    }

    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {}

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
    #endif
}


