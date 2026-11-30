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
    static let tasksChangedKey = "tasksChangedAt"
    /// Último token de cambio atendido. Solo se lee y escribe en la cola principal.
    private var lastHandledToken: TimeInterval?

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

        // El mismo token en los dos canales: el receptor recarga una sola vez por cambio.
        let payload: [String: Any] = [Self.tasksChangedKey: Date().timeIntervalSince1970]
        try? session.updateApplicationContext(payload)

        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { error in
                print("Cannot send tasksChanged message: \(String(describing: error))")
            }
        }
    }

    /// Con token, o el mensaje `event: tasksChanged` sin token de versiones anteriores.
    static func isTasksChangedEvent(_ payload: [String: Any]) -> Bool {
        tasksChangedToken(in: payload) != nil || payload["event"] as? String == "tasksChanged"
    }

    /// Token del cambio (`tasksChangedAt`), o `nil` si el mensaje no es de este tipo.
    static func tasksChangedToken(in payload: [String: Any]) -> TimeInterval? {
        (payload[tasksChangedKey] as? NSNumber)?.doubleValue
    }

    /// Un token ya atendido (o anterior) es un duplicado: llega por el otro canal o con retraso.
    static func shouldHandle(token: TimeInterval, lastHandled: TimeInterval?) -> Bool {
        guard let lastHandled = lastHandled else { return true }
        return token > lastHandled
    }

    private func handleTasksChangedPayload(_ payload: [String: Any]) {
        guard Self.isTasksChangedEvent(payload) else { return }
        let token = Self.tasksChangedToken(in: payload)
        DispatchQueue.main.async {
            if let token = token {
                guard Self.shouldHandle(token: token, lastHandled: self.lastHandledToken) else { return }
                self.lastHandledToken = token
            }
            self.tasksChanged.send()
        }
    }
}

extension WatchConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleTasksChangedPayload(message)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handleTasksChangedPayload(applicationContext)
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


