//
//  TaskListIndex.swift
//  WatchTFM
//

import Foundation

/// Índices del carrusel de tareas del reloj.
enum TaskListIndex {
    /// - `initial`: primera tarea no pasada (actual, si no la siguiente; `count` si todas han pasado).
    ///   Las tareas con índice menor se atenúan.
    /// - `current`: página seleccionada; `initial` limitado a `count - 1` y nunca negativo.
    static func initial(current: Int?, next: Int?, count: Int) -> (initial: Int, current: Int) {
        let initial = current ?? next ?? count
        let selected = max(0, min(initial, count - 1))
        return (initial, selected)
    }
}
