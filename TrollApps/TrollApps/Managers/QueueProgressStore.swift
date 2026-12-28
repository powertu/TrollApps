//
//  QueueProgressStore.swift
//  TrollApps
//
//  High-frequency download progress lives in its own ObservableObject so a
//  progress tick never invalidates RootView, the installed list, the browse
//  list or any other view observing AppState. Only the tiny leaf views that
//  actually display progress (downloading row, queue footer, mini bar)
//  subscribe to this store.
//

import Foundation
import Combine

@MainActor
final class QueueProgressStore: ObservableObject {

    struct Active: Equatable {
        let id: UUID
        var fraction: Double = 0      // 0...1
        var downloaded: Int64 = 0
        var total: Int64 = 0
        var speed: Double = 0         // bytes per second
    }

    /// At most one item downloads at a time (processQueue is sequential).
    @Published private(set) var active: Active?

    var activeID: UUID? { active?.id }
    var fraction: Double { active?.fraction ?? 0 }
    var speed: Double { active?.speed ?? 0 }

    func begin(id: UUID) {
        active = Active(id: id)
    }

    func update(id: UUID, _ progress: DownloadProgress) {
        guard var current = active, current.id == id else { return }
        let fraction = min(1, max(0, progress.fraction))
        let downloaded = max(0, progress.downloaded)
        let total = max(0, progress.total)
        let speed = max(0, progress.speed)
        guard current.fraction != fraction ||
              current.downloaded != downloaded ||
              current.total != total ||
              current.speed != speed else { return }
        current.fraction = fraction
        current.downloaded = downloaded
        current.total = total
        current.speed = speed
        active = current
    }

    func finish(id: UUID) {
        guard active?.id == id else { return }
        active = nil
    }

    func clear() {
        if active != nil { active = nil }
    }

    func progress(for id: UUID) -> Active? {
        guard let active = active, active.id == id else { return nil }
        return active
    }
}
