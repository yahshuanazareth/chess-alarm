import Foundation

// Run by the GitHub build: checks the scheduling logic before the app is built.
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok    \(name)" : "FAIL  \(name)")
    if !ok { failures += 1 }
}

let cal = Calendar.current
func at(_ day: Int, _ h: Int, _ m: Int, _ s: Int = 0) -> Date {   // Mon 4 Jan 2027 is day 4
    cal.date(from: DateComponents(year: 2027, month: 1, day: day, hour: h, minute: m, second: s))!
}
let never = Date.distantPast

var once = AlarmItem(); once.hour = 7; once.arm(now: at(4, 22, 0))
check(once.onceDate == at(5, 7, 0), "one-time alarm rings the next morning")
check(WakeLogic.activeSession(alarms: [once], now: at(5, 6, 59), lastSolved: never) == nil, "no lock before it rings")
check(WakeLogic.activeSession(alarms: [once], now: at(5, 7, 0), lastSolved: never)?.date == at(5, 7, 0), "lock starts on time")
check(WakeLogic.activeSession(alarms: [once], now: at(5, 7, 5), lastSolved: at(5, 7, 4)) == nil, "solving ends the lock")
check(WakeLogic.activeSession(alarms: [once], now: at(5, 8, 1), lastSolved: never) == nil, "lock expires after an hour")
check(WakeLogic.tidy([once], now: at(5, 7, 4), solved: true)[0].enabled == false, "one-time alarm switches off when solved")
check(WakeLogic.tidy([once], now: at(5, 7, 4), solved: false)[0].enabled, "one-time alarm stays on while unsolved")

var daily = AlarmItem(); daily.hour = 7; daily.weekdays = [2, 3, 4, 5, 6]; daily.arm(now: at(4, 7, 10))
check(WakeLogic.activeSession(alarms: [daily], now: at(4, 7, 11), lastSolved: never) == nil, "new alarm doesn't count today's earlier time")
check(WakeLogic.activeSession(alarms: [daily], now: at(5, 7, 1), lastSolved: never)?.date == at(5, 7, 0), "repeating alarm locks the next day")

let night = WakeLogic.ringPlan(alarms: [daily], now: at(4, 22, 0), lastSolved: never, nextRingIn: 60)
check(night.first?.date == at(5, 7, 0), "next morning is scheduled first")
check(night.filter { $0.isBackup }.map(\.date) == [at(5, 7, 5), at(5, 7, 10), at(5, 7, 15)], "backups at 5, 10 and 15 minutes")
check(night.filter { !$0.isBackup }.count == 5, "five weekday rings in the next week")

let stopped = WakeLogic.ringPlan(alarms: [daily], now: at(5, 7, 1), lastSolved: never, nextRingIn: 60)
check(stopped.first?.date == at(5, 7, 2), "pressing Stop brings it back a minute later")
let solved = WakeLogic.ringPlan(alarms: [daily], now: at(5, 7, 3), lastSolved: at(5, 7, 3), nextRingIn: 60)
check(solved.first?.date == at(6, 7, 0), "after solving, nothing more rings today")
daily.enabled = false
check(WakeLogic.ringPlan(alarms: [daily], now: at(4, 22, 0), lastSolved: never, nextRingIn: 60).isEmpty, "switched-off alarm schedules nothing")

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
