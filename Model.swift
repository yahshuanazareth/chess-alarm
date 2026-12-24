import Foundation

// Pure scheduling logic. No UI or AlarmKit here, so the build can test it on its own.

enum PuzzleLevel: String, Codable, CaseIterable, Identifiable {
    case easy, medium, hard
    var id: String { rawValue }
    var title: String {
        switch self {
        case .easy: return "Easy (mate in 1)"
        case .medium: return "Medium (mate in 2)"
        case .hard: return "Hard (mate in 3)"
        }
    }
}

struct AlarmItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var hour = 7
    var minute = 0
    /// Calendar weekdays, 1 = Sunday ... 7 = Saturday. Empty means the alarm rings once.
    var weekdays: Set<Int> = []
    var enabled = true
    var label = ""
    var soundID = "Siren"
    var level: PuzzleLevel = .easy
    var puzzleCount = 1
    /// When the alarm was last saved or switched on. Earlier times never count as missed.
    var armedAt = Date()
    /// Exact ring time for an alarm that rings once.
    var onceDate: Date?
    var isTest = false

    var repeats: Bool { !weekdays.isEmpty }

    mutating func arm(now: Date, calendar: Calendar = .current) {
        armedAt = now
        enabled = true
        onceDate = nil
        if !repeats {
            onceDate = calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                                         matchingPolicy: .nextTime)
        }
    }

    /// Ring times after `start` and up to `end`, earliest first.
    func occurrences(after start: Date, through end: Date, calendar: Calendar = .current) -> [Date] {
        guard enabled else { return [] }
        if !repeats {
            guard let d = onceDate, d > start, d <= end else { return [] }
            return [d]
        }
        var found: [Date] = []
        for day in weekdays {
            var cursor = start
            while let next = calendar.nextDate(after: cursor,
                                               matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: day),
                                               matchingPolicy: .nextTime), next <= end {
                found.append(next)
                cursor = next
            }
        }
        return found.sorted()
    }
}

struct Session: Equatable {
    var alarm: AlarmItem
    var date: Date
}

struct Ring: Equatable {
    var alarm: AlarmItem
    var date: Date
    var isBackup: Bool
}

enum WakeLogic {
    /// How long an unsolved alarm keeps the lock on.
    static let window: TimeInterval = 60 * 60
    /// Alarms closer together than this risk silencing each other on some iOS versions.
    static let backupGap: TimeInterval = 5 * 60
    static let backupsPerAlarm = 3

    /// The alarm that has gone off and not been solved yet, if any.
    static func activeSession(alarms: [AlarmItem], now: Date, lastSolved: Date) -> Session? {
        var best: Session?
        for alarm in alarms {
            let from = max(now.addingTimeInterval(-window), alarm.armedAt, lastSolved)
            guard from < now else { continue }
            if let d = alarm.occurrences(after: from, through: now).last, best == nil || d > best!.date {
                best = Session(alarm: alarm, date: d)
            }
        }
        return best
    }

    /// Everything to hand to iOS, most important first, in case it limits how many we can set.
    static func ringPlan(alarms: [AlarmItem], now: Date, lastSolved: Date, nextRingIn delay: TimeInterval) -> [Ring] {
        var urgent: [Ring] = []
        if let s = activeSession(alarms: alarms, now: now, lastSolved: lastSolved) {
            let end = s.date.addingTimeInterval(window)
            for i in 0...backupsPerAlarm {
                let d = now.addingTimeInterval(delay + Double(i) * backupGap)
                if d < end { urgent.append(Ring(alarm: s.alarm, date: d, isBackup: true)) }
            }
        }
        var mains: [Ring] = []
        var backups: [Ring] = []
        for alarm in alarms {
            let dates = alarm.occurrences(after: now, through: now.addingTimeInterval(7 * 86400))
            mains += dates.map { Ring(alarm: alarm, date: $0, isBackup: false) }
            if let first = dates.first {
                for i in 1...backupsPerAlarm {
                    backups.append(Ring(alarm: alarm, date: first.addingTimeInterval(Double(i) * backupGap), isBackup: true))
                }
            }
        }
        mains.sort { $0.date < $1.date }
        backups.sort { $0.date < $1.date }
        return urgent + mains.prefix(3) + backups + mains.dropFirst(3)
    }

    /// Switches off one-time alarms that are finished and removes finished test alarms.
    static func tidy(_ alarms: [AlarmItem], now: Date, solved: Bool) -> [AlarmItem] {
        alarms.compactMap { item in
            var a = item
            guard !a.repeats, a.enabled, let d = a.onceDate else { return a }
            let finished = solved ? d <= now : d.addingTimeInterval(window) < now
            guard finished else { return a }
            if a.isTest { return nil }
            a.enabled = false
            return a
        }
    }
}
