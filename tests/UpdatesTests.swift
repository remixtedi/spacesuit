import Foundation

func test_update_offers_only_a_newer_release() {
    func newer(_ tag: String, than current: String) -> String? {
        Updates.newer(in: Data(#"{"tag_name": "\#(tag)", "name": "x"}"#.utf8), than: current)
    }
    check(newer("v0.2.0", than: "0.1.0") == "0.2.0", "a newer release")
    check(newer("v0.10.0", than: "0.9.1") == "0.10.0", "numbers, not text: 10 comes after 9")
    check(newer("v0.1.0", than: "0.1.0") == nil, "the same version")
    check(newer("v0.1.0", than: "0.2.0") == nil, "an older release")
    check(newer("nightly", than: "0.1.0") == nil && newer("v9.0.0-beta", than: "0.1.0") == nil, "tags that aren't a version")
    check(Updates.newer(in: Data("<html>".utf8), than: "0.1.0") == nil, "an answer that isn't JSON")
}

@MainActor func test_update_shows_why_the_installer_stopped() {
    let folder = emptyFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let script = folder.appendingPathComponent("install.sh")
    try! Data("echo Downloading\necho \"not installed in $INSTALL_DIR\" >&2\nexit 1\n".utf8).write(to: script)
    let updates = Updates(script: script)
    updates.install()
    check(updates.installing && updates.message == nil, "installing")
    let limit = Date().addingTimeInterval(5)
    while updates.installing, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    let place = Bundle.main.bundleURL.deletingLastPathComponent().path
    check(updates.message == "not installed in \(place)", "the script's last line, and the folder this copy is in, got \(updates.message ?? "nil")")
}

@MainActor func test_update_is_off_in_a_build_without_the_installer() {
    let updates = Updates(script: nil)
    updates.start() // would stop the test run if it asked GitHub
    updates.checkNow()
    updates.install()
    check(!updates.supported && !updates.checking && !updates.installing && updates.available == nil, "nothing to check or install")
}

private func release(_ version: String) -> Data { Data(#"{"tag_name": "v\#(version)"}"#.utf8) }

/// Runs the main loop until `done`, for 5 seconds at most.
@MainActor private func wait(until done: () -> Bool) {
    let limit = Date().addingTimeInterval(5)
    while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

@MainActor func test_update_notifies_once_per_version_and_asks_only_later() {
    defer { UserDefaults.standard.removeObject(forKey: Updates.notifiedKey) }
    var notified: [String] = [], allowed = false, asked = 0
    // Each one is a new launch, which checks at once.
    func launch(_ newest: String) -> Updates {
        let updates = Updates(script: URL(fileURLWithPath: "/unused"), current: "0.1.0", fetch: { release(newest) },
                              mayNotify: { ask in await MainActor.run { if ask { asked += 1; allowed = true }; return allowed } },
                              notify: { notified.append($0) })
        updates.checkIfDue()
        wait { updates.available != nil }
        settle()
        check(updates.available == newest, "\(newest) is offered")
        return updates
    }
    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let first = launch("0.2.0")
    check(asked == 0 && notified.isEmpty, "a launch never asks for the permission")
    first.announce(ask: true)
    settle()
    check(asked == 1 && notified == ["0.2.0"], "once allowed, the version found before is announced, got \(notified)")
    _ = launch("0.2.0")
    check(notified == ["0.2.0"], "one notification for one version, got \(notified)")
    _ = launch("0.3.0")
    check(notified == ["0.2.0", "0.3.0"], "and another for the next, got \(notified)")
}

@MainActor func test_update_check_by_hand_always_answers() {
    UserDefaults.standard.set(false, forKey: Updates.enabledKey) // the daily check is off
    defer { for key in [Updates.enabledKey, Updates.notifiedKey] { UserDefaults.standard.removeObject(forKey: key) } }
    func answer(_ data: Data?) -> Updates {
        let updates = Updates(script: URL(fileURLWithPath: "/unused"), current: "0.1.0", fetch: { data },
                              mayNotify: { _ in true },
                              notify: { _ in check(false, "no notification for a check by hand") })
        updates.checkNow()
        check(updates.checking, "checking")
        wait { !updates.checking }
        return updates
    }
    check(answer(release("0.1.0")).message == "You have the newest version.", "up to date")
    check(answer(nil).message?.hasPrefix("Couldn't check GitHub") == true, "GitHub didn't answer")
    let found = answer(release("0.2.0"))
    check(found.available == "0.2.0" && found.message == nil, "a newer version")
    UserDefaults.standard.removeObject(forKey: Updates.enabledKey) // the daily check is on again
    found.announce(ask: false)
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
}

func test_release_notes_parse_the_changelog() {
    let notes = ReleaseNotes.parse("# Notes\n\nIntro\n- not a change\n\n## 0.2.0\n\n- One **bold**\n- Two\n\n## 0.1.0\n- Three\n")
    check(notes == [ReleaseNotes(version: "0.2.0", changes: ["One **bold**", "Two"]), ReleaseNotes(version: "0.1.0", changes: ["Three"])],
          "versions in order, with their changes, got \(notes)")
    check(ReleaseNotes.parse("").isEmpty, "an empty file")
}

func test_release_notes_show_once_after_an_update() {
    let suite = "spacesuit-release-notes-test", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    func launch(_ version: String) -> Bool { ReleaseNotes.isFirstLaunchAfterUpdate(to: version, defaults: defaults) }
    check(!launch("0.2.0"), "not on a new install")
    check(!launch("0.2.0") && launch("0.3.0") && !launch("0.3.0"), "once, on the first launch of a new version")
    defaults.removePersistentDomain(forName: suite)
    defaults.set("2026-12-26", forKey: Usage.lastSentKey)
    check(launch("0.2.0"), "after 0.1.0, which didn't keep its version")
}
