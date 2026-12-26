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
    check(updates.installing && updates.error == nil, "installing")
    let limit = Date().addingTimeInterval(5)
    while updates.installing, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    let place = Bundle.main.bundleURL.deletingLastPathComponent().path
    check(updates.error == "not installed in \(place)", "the script's last line, and the folder this copy is in, got \(updates.error ?? "nil")")
}

@MainActor func test_update_is_off_in_a_build_without_the_installer() {
    let updates = Updates(script: nil)
    updates.start() // would stop the test run if it asked GitHub
    updates.install()
    check(!updates.supported && !updates.installing && updates.available == nil, "nothing to check or install")
}
