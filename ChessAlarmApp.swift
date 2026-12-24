import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@main
struct ChessAlarmApp: App {
    @StateObject private var engine = Engine.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if engine.session != nil { LockScreen() } else { AlarmList() }
            }
            .environmentObject(engine)
            .tint(.orange)
            .preferredColorScheme(.dark)
            .onChange(of: phase, initial: true) { _, now in
                if now == .active { Task { await engine.appOpened() } }
            }
        }
    }
}

// MARK: Alarm going off

struct LockScreen: View {
    @EnvironmentObject var engine: Engine

    var body: some View {
        VStack(spacing: 20) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(context.date, style: .time).font(.system(size: 56, weight: .bold, design: .rounded))
            }
            if let label = engine.session?.alarm.label, !label.isEmpty { Text(label).font(.title3) }
            if engine.solvedCount < engine.puzzles.count {
                let puzzle = engine.puzzles[engine.solvedCount]
                if engine.puzzles.count > 1 {
                    Text("Puzzle \(engine.solvedCount + 1) of \(engine.puzzles.count)").foregroundStyle(.secondary)
                }
                PuzzleView(puzzle: puzzle, onTouch: { engine.touched() }, onSolved: { engine.puzzleSolved() },
                           onSwap: { engine.swapPuzzle() })
                    .id(puzzle.id)
            } else {
                // Only if the puzzle file is missing: never trap you with an alarm you can't stop.
                Button("Turn off alarm") { engine.puzzleSolved() }.buttonStyle(.borderedProminent)
            }
            if AVAudioSession.sharedInstance().outputVolume < 0.3 {
                Label("Your volume is low", systemImage: "speaker.wave.1").foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

// MARK: Alarm list

struct AlarmList: View {
    @EnvironmentObject var engine: Engine
    @State private var editing: AlarmItem?
    @State private var showSetup = false

    var body: some View {
        NavigationStack {
            List {
                if !engine.allowed {
                    Label("Alarms are off for this app. Turn them on in Settings > Apps > Chess Alarm.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if let problem = engine.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                ForEach(engine.alarms) { alarm in row(alarm) }
                    .onDelete { offsets in for alarm in offsets.map({ engine.alarms[$0] }) { engine.delete(alarm) } }
            }
            .overlay {
                if engine.alarms.isEmpty {
                    ContentUnavailableView("No alarms", systemImage: "alarm", description: Text("Tap + to add one."))
                }
            }
            .navigationTitle("Chess Alarm")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Setup", systemImage: "gearshape") { showSetup = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add alarm", systemImage: "plus") { editing = AlarmItem() }
                }
            }
            .sheet(item: $editing) { EditAlarm(alarm: $0) }
            .sheet(isPresented: $showSetup) { SetupView() }
        }
    }

    private func row(_ alarm: AlarmItem) -> some View {
        HStack {
            Button { editing = alarm } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(alarm.isTest ? "Test" : timeText(alarm)).font(.system(size: 40, weight: .light, design: .rounded))
                    Text(detail(alarm)).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(alarm.isTest)
            Toggle(timeText(alarm), isOn: Binding(get: { alarm.enabled }, set: { engine.setEnabled(alarm, $0) }))
                .labelsHidden()
                .disabled(alarm.isTest)
        }
        .opacity(alarm.enabled ? 1 : 0.5)
    }

    private func timeText(_ a: AlarmItem) -> String {
        let date = Calendar.current.date(bySettingHour: a.hour, minute: a.minute, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func detail(_ a: AlarmItem) -> String {
        if a.isTest { return "Rings in a few seconds. Lock your phone." }
        let symbols = Calendar.current.shortWeekdaySymbols
        let days: String
        switch a.weekdays {
        case []: days = "Once"
        case Set(1...7): days = "Every day"
        case Set(2...6): days = "Weekdays"
        default: days = a.weekdays.sorted().map { symbols[$0 - 1] }.joined(separator: " ")
        }
        return a.label.isEmpty ? days : "\(a.label), \(days)"
    }
}

// MARK: Edit

struct EditAlarm: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss
    @State private var alarm: AlarmItem
    @State private var sounds = SoundLibrary.all
    @State private var importing = false
    @State private var importError: String?
    @State private var preview = Ringer()

    init(alarm: AlarmItem) { _alarm = State(initialValue: alarm) }

    private var time: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: Date()) ?? Date() },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                alarm.hour = c.hour ?? 7
                alarm.minute = c.minute ?? 0
            })
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                Section("Repeat") { dayPicker }
                Section { TextField("Label", text: $alarm.label) }
                Section("Puzzle") {
                    Picker("Difficulty", selection: $alarm.level) {
                        ForEach(PuzzleLevel.allCases) { Text($0.title).tag($0) }
                    }
                    Stepper("Puzzles to solve: \(alarm.puzzleCount)", value: $alarm.puzzleCount, in: 1...5)
                }
                soundSection
            }
            .navigationTitle("Alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { engine.save(alarm); dismiss() }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                do {
                    let item = try SoundLibrary.importSound(from: try result.get())
                    sounds = SoundLibrary.all
                    choose(item)
                } catch {
                    importError = error.localizedDescription
                }
            }
            .alert("Couldn't add that sound", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .onDisappear { if preview.isOn { preview.stop() } }
        }
    }

    private var dayPicker: some View {
        HStack {
            ForEach(1...7, id: \.self) { day in
                let on = alarm.weekdays.contains(day)
                Button {
                    if on { alarm.weekdays.remove(day) } else { alarm.weekdays.insert(day) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                        .font(.headline)
                        .foregroundStyle(on ? Color.black : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? Color.orange : Color.gray.opacity(0.25), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var soundSection: some View {
        Section {
            ForEach(sounds) { sound in
                Button { choose(sound) } label: {
                    HStack {
                        Text(sound.name).foregroundStyle(Color.primary)
                        Spacer()
                        if SoundLibrary.find(alarm.soundID).id == sound.id { Image(systemName: "checkmark") }
                    }
                }
                .deleteDisabled(sound.fullFile == nil)
            }
            .onDelete { offsets in
                if preview.isOn { preview.stop() }
                for sound in offsets.map({ sounds[$0] }) { SoundLibrary.delete(sound) }
                sounds = SoundLibrary.all
            }
            Button("Add your own sound", systemImage: "plus") { importing = true }
        } header: {
            Text("Sound")
        } footer: {
            Text("Tap to hear one. Add MP3, M4A or WAV files from the Files app. Swipe left to delete one you added.")
        }
    }

    private func choose(_ sound: SoundItem) {
        alarm.soundID = sound.id
        preview.start(sound, loop: false)
    }
}

// MARK: Setup

struct SetupView: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss

    private let steps = [
        "Open Shortcuts, then Automation, then New Automation, and pick App.",
        "Choose the apps to block, tick Is Opened, and pick Run Immediately.",
        "Create a new blank automation and add the action Is Chess Alarm Unsolved.",
        "Add an If action: if the result is true.",
        "Inside the If, add Open App and choose Chess Alarm."
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Ring a test alarm in 20 seconds", systemImage: "bell.badge") {
                        engine.scheduleTest()
                        dismiss()
                    }
                } footer: {
                    Text("Tap this, then lock your phone and wait.")
                }
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, text in
                        Label(text, systemImage: "\(i + 1).circle.fill")
                    }
                } header: {
                    Text("Block your other apps")
                } footer: {
                    Text("Do this once. Opening those apps before you solve the puzzle then sends you back here.")
                }
            }
            .navigationTitle("Setup")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
