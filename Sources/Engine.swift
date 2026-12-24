import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI

enum Store {
    static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}

struct WakeMetadata: AlarmMetadata {}

@MainActor
final class Engine: ObservableObject {
    static let shared = Engine()

    @Published private(set) var alarms: [AlarmItem]
    @Published private(set) var session: Session?
    @Published private(set) var puzzles: [Puzzle] = []
    @Published private(set) var solvedCount = 0
    @Published var problem: String?
    @Published private(set) var allowed = true

    private let ringer = Ringer()
    private var timer: Timer?
    private var lastTouch = Date.distantPast
    private var lastSync = Date.distantPast
    private var syncTask: Task<Void, Never>?
    private var lastSolved: Date {
        didSet { Store.save(lastSolved, "lastSolved") }
    }

    private init() {
        alarms = Store.load([AlarmItem].self, "alarms") ?? []
        lastSolved = Store.load(Date.self, "lastSolved") ?? .distantPast
    }

    var isUnsolved: Bool {
        WakeLogic.activeSession(alarms: alarms, now: Date(), lastSolved: lastSolved) != nil
    }

    // MARK: Editing

    func save(_ item: AlarmItem) {
        var item = item
        item.arm(now: Date())
        if let i = alarms.firstIndex(where: { $0.id == item.id }) { alarms[i] = item } else { alarms.append(item) }
        alarms.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        changed()
    }

    func setEnabled(_ item: AlarmItem, _ on: Bool) {
        guard let i = alarms.firstIndex(where: { $0.id == item.id }) else { return }
        if on { alarms[i].arm(now: Date()) } else { alarms[i].enabled = false }
        changed()
    }

    func delete(_ item: AlarmItem) {
        alarms.removeAll { $0.id == item.id }
        changed()
    }

    func scheduleTest() {
        var test = AlarmItem()
        test.label = "Test alarm"
        test.isTest = true
        test.armedAt = Date()
        test.onceDate = Date().addingTimeInterval(20)
        alarms.append(test)
        changed()
    }

    private func changed() {
        Store.save(alarms, "alarms")
        Task { await sync(nextRingIn: 60) }
    }

    // MARK: Running

    func appOpened() async {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                Task { @MainActor in Engine.shared.tick() }
            }
        }
        tick()
        do {
            allowed = try await AlarmManager.shared.requestAuthorization() == .authorized
        } catch {
            allowed = false
        }
        if session == nil { await sync(nextRingIn: 60) }
    }

    private func tick() {
        let now = Date()
        let tidied = WakeLogic.tidy(alarms, now: now, solved: false)
        if tidied != alarms { alarms = tidied; changed() }

        let current = WakeLogic.activeSession(alarms: alarms, now: now, lastSolved: lastSolved)
        guard let current else {
            if session != nil { endSession() }
            return
        }
        if session == nil {
            // Take over from the system alarm only once the app is on screen.
            guard UIApplication.shared.applicationState == .active else { return }
            puzzles = PuzzleBook.shared.pick(current.alarm.level, count: current.alarm.puzzleCount)
            solvedCount = 0
            session = current
            UIApplication.shared.isIdleTimerDisabled = true
            ringer.start(SoundLibrary.find(current.alarm.soundID))
            Task { await sync(nextRingIn: 90) }
        }
        ringer.keepAlive(quiet: now.timeIntervalSince(lastTouch) < 20)
        // Keep pushing the next system alarm back while the app is ringing. If the app is
        // force-closed this stops, and the system alarm goes off within about 90 seconds.
        if now.timeIntervalSince(lastSync) > 45 {
            lastSync = now
            Task { await sync(nextRingIn: 90) }
        }
    }

    func touched() { lastTouch = Date() }

    func puzzleSolved() {
        solvedCount += 1
        if solvedCount >= puzzles.count {
            lastSolved = Date()
            alarms = WakeLogic.tidy(alarms, now: Date(), solved: true)
            endSession()
        }
    }

    func swapPuzzle() {
        guard let s = session, solvedCount < puzzles.count,
              let fresh = PuzzleBook.shared.pick(s.alarm.level, count: 1).first else { return }
        puzzles[solvedCount] = fresh
    }

    private func endSession() {
        session = nil
        ringer.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        changed()
    }

    // MARK: AlarmKit

    /// Replaces everything set with iOS by a fresh plan. Calls run one after another.
    func sync(nextRingIn delay: TimeInterval) async {
        lastSync = Date()
        let previous = syncTask
        let task = Task {
            await previous?.value
            await self.replaceAll(nextRingIn: delay)
        }
        syncTask = task
        await task.value
    }

    private func replaceAll(nextRingIn delay: TimeInterval) async {
        let manager = AlarmManager.shared
        for old in (try? manager.alarms) ?? [] {
            if old.state == .alerting { try? manager.stop(id: old.id) } else { try? manager.cancel(id: old.id) }
        }
        let plan = WakeLogic.ringPlan(alarms: alarms, now: Date(), lastSolved: lastSolved, nextRingIn: delay)
        for (index, ring) in plan.enumerated() {
            do {
                _ = try await manager.schedule(id: UUID(), configuration: configuration(for: ring))
            } catch {
                // Running out of room for later backups is fine. Failing on the first ring is not.
                if index == 0 { problem = "iOS wouldn't set your alarm: \(error.localizedDescription)" }
                return
            }
        }
        problem = nil
    }

    private func configuration(for ring: Ring) -> AlarmManager.AlarmConfiguration<WakeMetadata> {
        let name = ring.alarm.label.isEmpty ? "Wake up" : ring.alarm.label
        let title = LocalizedStringResource(stringLiteral: ring.isBackup ? "\(name): still unsolved" : name)
        let alert = AlarmPresentation.Alert(
            title: title,
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
            secondaryButton: AlarmButton(text: "Solve", textColor: .black, systemImageName: "crown.fill"),
            secondaryButtonBehavior: .custom)
        let attributes = AlarmAttributes<WakeMetadata>(
            presentation: AlarmPresentation(alert: alert), metadata: WakeMetadata(), tintColor: .orange)
        return AlarmManager.AlarmConfiguration<WakeMetadata>(
            countdownDuration: nil,
            schedule: .fixed(ring.date),
            attributes: attributes,
            stopIntent: OpenPuzzleIntent(),
            secondaryIntent: OpenPuzzleIntent(),
            sound: .named(SoundLibrary.find(ring.alarm.soundID).alarmFile))
    }
}

// MARK: Intents

/// Runs when you press Stop or Solve: opens the app, and sets another ring in a minute in case you don't solve it.
struct OpenPuzzleIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open Chess Alarm Puzzle"
    static let openAppWhenRun: Bool = true
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await Engine.shared.sync(nextRingIn: 60)
        return .result()
    }
}

/// Used by the Shortcuts automation that sends you back here from other apps.
struct IsAlarmUnsolvedIntent: AppIntent {
    static let title: LocalizedStringResource = "Is Chess Alarm Unsolved"
    static let description = IntentDescription("True after an alarm has gone off, until you solve its puzzle.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: Engine.shared.isUnsolved)
    }
}
