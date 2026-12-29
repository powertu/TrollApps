//
//  QueueProgressStore.swift
//  TrollApps
//
//  High-frequency download progress lives in its own ObservableObject so a
//  progress tick never invalidates RootView, the installed list, the browse
//  list or any other view observing AppState. Only the tiny leaf views that
//  actually display progress (downloading rows, queue footer, mini bar)
//  subscribe to this store.
//
//  Up to three queue items download at the same time, so progress is kept per
//  item in a dictionary. Values are clamped to be monotonic per item: a
//  segmented -> single-stream fallback or out-of-order delegate callback can
//  never move the progress bar backwards.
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

    /// Progress of every item currently downloading (up to three at once).
    @Published private(set) var actives: [UUID: Active] = [:]

    var activeCount: Int { actives.count }

    /// Combined download speed of all concurrent downloads.
    var totalSpeed: Double {
        actives.values.reduce(0) { $0 + $1.speed }
    }

    func begin(id: UUID) {
        actives[id] = Active(id: id)
    }

    func update(id: UUID, _ progress: DownloadProgress) {
        guard var current = actives[id] else { return }
        let incomingFraction = min(1, max(0, progress.fraction))
        let incomingDownloaded = max(0, progress.downloaded)
        let incomingTotal = max(0, progress.total)
        let incomingSpeed = max(0, progress.speed)
        // Never regress: the bar only moves forward for a given download.
        let fraction = max(current.fraction, incomingFraction)
        let downloaded = max(current.downloaded, incomingDownloaded)
        let total = max(current.total, incomingTotal)
        let speed = incomingSpeed
        guard current.fraction != fraction ||
              current.downloaded != downloaded ||
              current.total != total ||
              current.speed != speed else { return }
        current.fraction = fraction
        current.downloaded = downloaded
        current.total = total
        current.speed = speed
        actives[id] = current
    }

    func finish(id: UUID) {
        guard actives[id] != nil else { return }
        actives.removeValue(forKey: id)
    }

    func clear() {
        guard !actives.isEmpty else { return }
        actives.removeAll()
    }

    func progress(for id: UUID) -> Active? {
        actives[id]
    }
}
