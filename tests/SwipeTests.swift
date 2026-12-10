import Cocoa

func u32(_ b: [UInt8], at i: Int) -> UInt32 {
    UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
}

func test_fixed1616() {
    check(fixed1616(1.0) == 65536, "1.0 -> 65536")
    check(fixed1616(0.1) == 6553, "0.1 -> 6553")
    check(fixed1616(1e-9) == 1, "tiny positive keeps its sign")
    check(fixed1616(-1e-9) == -1, "tiny negative keeps its sign")
    check(fixed1616(0) == 0, "0 -> 0")
}

func test_payload_layout() {
    // Ended phase with a fling: header + gesture record + velocity record.
    let ended = makeAugmentedDockEvent(.ended, right: true)!
    let p = generateIOHIDPayload(ended)
    check(p.count == 96, "ended payload is 28 + 40 + 28 bytes, got \(p.count)")
    check(u32(p, at: 24) == 2, "event_count 2")
    check(u32(p, at: 28) == 40, "gesture record size 40")
    check(u32(p, at: 32) == 23, "gesture record type 23 (fluid touch)")
    check(p[39] == UInt8(GesturePhase.ended.rawValue), "phase in top byte of options")
    check(u32(p, at: 68) == 28, "velocity record size 28")
    check(u32(p, at: 72) == 9, "velocity record type 9")

    // Began phase, no velocity: no velocity record.
    let began = makeAugmentedDockEvent(.began, right: true)!
    let q = generateIOHIDPayload(began)
    check(q.count == 68, "began payload is 28 + 40 bytes, got \(q.count)")
    check(u32(q, at: 24) == 1, "event_count 1")
}

func test_augment_header() {
    let dock = makeAugmentedDockEvent(.began, right: true)!
    check(augment(dock) != nil, "augment produces an event")
}

func test_postedSign_naturalOff() {
    check(postedSwipeSign(naturalScrolling: true) == 1, "natural scrolling on -> +1")
    check(postedSwipeSign(naturalScrolling: false) == -1, "natural scrolling off -> -1")
}

func test_clamp_and_prediction() {
    check(nextIndex(current: 4, count: 6, right: true) == 5, "second-to-last -> last")
    check(nextIndex(current: 5, count: 6, right: true) == nil, "last + right -> nothing")
    check(nextIndex(current: 0, count: 6, right: false) == nil, "first + left -> nothing")
    check(nextIndex(current: 3, count: 6, right: false) == 2, "middle + left -> previous")
}

func test_speed_map() {
    check(JetpackSpeed.fast.slideVelocity == 40 && JetpackSpeed.faster.slideVelocity == 60
          && JetpackSpeed.fastest.slideVelocity == 80 && JetpackSpeed.instant.slideVelocity == nil, "velocities")
    check(JetpackSpeed.stored(nil) == .instant, "missing -> instant")
    check(JetpackSpeed.stored(7) == .instant && JetpackSpeed.stored(-1) == .instant, "out of range -> instant")
    check(JetpackSpeed.stored("fast") == .instant, "wrong type -> instant")
    check(JetpackSpeed.stored(0) == .fast, "0 -> fast")
}

func test_augmented_end_carries_speed() {
    defer { switchSpeed = .instant }
    switchSpeed = .fast
    let end = makeAugmentedDockEvent(.ended, right: true)!
    check(abs(end.getDoubleValueField(fieldSwipeVelocityX)) == 40, "fast end velocity 40")
    check(abs(abs(end.getDoubleValueField(fieldSwipeProgress)) - 0.1) < 1e-6, "progress unchanged at slide speed")
    switchSpeed = .instant
    let instant = makeAugmentedDockEvent(.ended, right: true)!
    check(abs(instant.getDoubleValueField(fieldSwipeVelocityX)) == 9999, "instant end velocity 9999")
}

func test_jump_plan() {
    let ids: [UInt64] = [10, 11, 12, 13]
    check(jumpPlan(ids: ids, current: 0, target: 13) == 3, "three right")
    check(jumpPlan(ids: ids, current: 3, target: 11) == -2, "two left")
    check(jumpPlan(ids: ids, current: 2, target: 12) == 0, "already there")
}

func test_jump_plan_target_elsewhere_is_nil() {
    check(jumpPlan(ids: [10, 11], current: 0, target: 99) == nil, "target on another display")
}

// A second slide gesture cancels the first, so multi-desktop jumps commit instantly.
func test_jump_speed_is_instant_for_several_steps() {
    check(jumpSpeed(steps: 1, chosen: .fast) == .fast, "one step keeps the slide")
    check(jumpSpeed(steps: -1, chosen: .fastest) == .fastest, "one step left keeps the slide")
    check(jumpSpeed(steps: 3, chosen: .fast) == .instant, "three steps go instant")
    check(jumpSpeed(steps: -2, chosen: .faster) == .instant, "two steps left go instant")
}

// A slide takes longer to settle than an instant switch, so the prediction must outlive it.
func test_start_index_trusts_prediction_through_a_slide() {
    defer { predictedIndex = nil; predictedDisplay = nil; predictionTime = .distantPast; switchSpeed = .instant }
    let now = Date()
    let info = SpaceInfo(ids: [1, 2, 3, 4, 5], currentIndex: 1, display: "A")
    predictedIndex = 3; predictedDisplay = "A"; predictionTime = now - 0.6
    switchSpeed = .fast
    check(startIndex(info, now: now) == 3, "slide still settling: use prediction")
    switchSpeed = .instant
    check(startIndex(info, now: now) == 1, "instant settled long ago: use live index")
    predictionTime = now
    check(startIndex(SpaceInfo(ids: [1, 2], currentIndex: 0, display: "B"), now: now) == 0, "other display")
}
