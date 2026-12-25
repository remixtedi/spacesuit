import Foundation

// The test build points WallpaperStore.file into a temp folder (see Home.swift), so next()
// can run for real without touching the real wallpaper.

/// next() works on a background queue and reports back on the main queue.
func settle(_ visor: Visor) {
    while visor.changing { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

func emptyFolder() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func rotatingVisor(in folder: URL) -> Visor {
    let visor = Visor()
    visor.folder = folder
    visor.rotating = true
    settle(visor)
    return visor
}

func test_empty_folder_keeps_rotating() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let visor = rotatingVisor(in: dir)
    visor.next()
    settle(visor)
    check(visor.error != nil, "empty folder reports an error")
    check((visor.nextChange ?? .distantPast) > Date(), "countdown restarts after a failed change")
}

func test_resume_keeps_saved_countdown() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let visor = rotatingVisor(in: dir)
    let due = Date().addingTimeInterval(600).timeIntervalSinceReferenceDate.rounded()
    UserDefaults.standard.set(Date(timeIntervalSinceReferenceDate: due), forKey: "visor.nextChange")
    visor.resume()
    check(visor.nextChange?.timeIntervalSinceReferenceDate == due, "a relaunch continues the saved countdown")
}

func test_resume_changes_when_overdue() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let visor = rotatingVisor(in: dir)
    UserDefaults.standard.set(Date().addingTimeInterval(-60), forKey: "visor.nextChange")
    visor.resume()
    check(visor.changing, "an overdue countdown changes the picture right away")
    settle(visor)
    check(visor.error != nil, "the change ran (empty folder: error)")
    check((visor.nextChange ?? .distantPast) > Date(), "then starts a new countdown")
}

func test_rotation_off_clears_countdown() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let visor = rotatingVisor(in: dir)
    visor.rotating = false
    check(visor.nextChange == nil, "no countdown while off")
    check(UserDefaults.standard.object(forKey: "visor.nextChange") == nil, "saved countdown cleared")
}

func test_rotation_is_off_until_turned_on() {
    UserDefaults.standard.removeObject(forKey: "visor.rotating")
    check(!Visor().rotating, "a fresh install doesn't touch the wallpaper")
}

/// Waits for Visor's work queue, then delivers what it posted back to the main queue.
func drain() {
    Visor.work.sync {}
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}

func picture(_ name: String, in dir: URL, extra: String = "") -> URL {
    let url = dir.appendingPathComponent(name)
    FileManager.default.createFile(atPath: url.path, contents: jpegBytes + Data((name + extra).utf8))
    return url
}

func test_approvals_follow_file_contents() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let list = dir.appendingPathComponent("approved.json")
    let a = picture("a.jpg", in: dir), b = picture("b.jpg", in: dir)
    let approvals = Approvals(file: list)
    try! approvals.approve([a])
    check(approvals.isApproved(a), "approved picture")
    check(!approvals.isApproved(b), "picture nobody approved")
    check(Approvals(file: list).isApproved(a), "approvals survive a relaunch")
    _ = picture("a.jpg", in: dir, extra: " swapped")
    check(!approvals.isApproved(a), "a different file under an approved name")
}

func test_saved_hashes_only_shorten_the_waiting_list() {
    let dir = emptyFolder(), folder = dir.appendingPathComponent("pictures"), other = dir.appendingPathComponent("other")
    defer { try? FileManager.default.removeItem(at: dir) }
    for sub in [folder, other] { try! FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true) }
    let list = dir.appendingPathComponent("approved.json"), saved = dir.appendingPathComponent("Picture hashes.json")
    let a = picture("a.jpg", in: folder), b = picture("b.jpg", in: folder), evil = picture("e.jpg", in: other)
    // A launch that lists the folder: what Visor does when its page opens.
    func launch(_ pictures: [URL]) -> Approvals {
        let approvals = Approvals(file: list)
        pictures.forEach { _ = approvals.isApproved($0) }
        approvals.saveHashes(of: pictures)
        return approvals
    }
    func entries() -> [String: [String: Any]] {
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: saved))) as? [String: [String: Any]] ?? [:]
    }
    func edit(_ change: (inout [String: [String: Any]]) -> Void) {
        var all = entries()
        change(&all)
        try! JSONSerialization.data(withJSONObject: all).write(to: saved)
    }
    try! Approvals(file: list).approve([a])
    _ = launch([a, b, evil])
    let hashA = entries()[a.path]!["hash"]!, hashEvil = entries()[evil.path]!["hash"]!
    check(entries().count == 3, "every picture's hash is saved")

    // Wrong hashes in the file: b's says it is the approved a.
    edit { $0[b.path]!["hash"] = hashA }
    check(Approvals(file: list).isApproved(b), "the list trusts the saved hash (so it didn't read b)")
    check(!Approvals(file: list).isApproved(b, reread: true), "a picture about to be shown is read, whatever was saved")
    edit { $0[b.path]!["hash"] = hashEvil }
    let approving = Approvals(file: list)
    try! approving.approve([b])
    check(approving.isApproved(b) && approving.isApproved(b, reread: true), "approving reads b and forgets the wrong hash")
    let after = launch([a, evil])
    check(!after.isApproved(evil) && !after.isApproved(evil, reread: true), "approving b approved b's contents, not the saved hash")
    check(Set(entries().keys) == [a.path, evil.path], "hashes of pictures no longer listed are dropped")

    // Swapped between launches, with the same size and modification date.
    let modified = [FileAttributeKey.modificationDate: Date(timeIntervalSinceReferenceDate: 700_000_000)]
    try! FileManager.default.setAttributes(modified, ofItemAtPath: a.path)
    check(launch([a]).isApproved(a), "approved before the swap")
    let handle = try! FileHandle(forWritingTo: a) // in place, so the inode stays too
    try! handle.write(contentsOf: jpegBytes + Data("X.jpg".utf8))
    try! handle.close()
    try! FileManager.default.setAttributes(modified, ofItemAtPath: a.path)
    check(!Approvals(file: list).isApproved(a), "a swap between launches is noticed")

    _ = launch([])
    check(entries().count == 1, "an empty list (a disk that is away) keeps the hashes")
    for broken in ["", "{", "[]", "{\"\(b.path)\":{\"size\":1}}", "{\"\(b.path)\":{\"stamp\":[],\"hash\":\"\"}}"] {
        try! Data(broken.utf8).write(to: saved)
        check(launch([b]).isApproved(b) && entries()[b.path] != nil, "a broken file is replaced: \(broken)")
    }
    try! FileManager.default.removeItem(at: saved)
    try! FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true) // can't be read or written
    check(launch([b]).isApproved(b), "no usable file: pictures are read again")
}

func test_copy_into_folder_never_overwrites() {
    let source = emptyFolder(), folder = emptyFolder()
    defer { try? FileManager.default.removeItem(at: source); try? FileManager.default.removeItem(at: folder) }
    let mine = picture("dusk.jpg", in: source), existing = picture("dusk.jpg", in: folder, extra: " old")
    let text = source.appendingPathComponent("notes.jpg")
    FileManager.default.createFile(atPath: text.path, contents: Data("hello".utf8))
    let copied = try! Visor.copy([mine, text, existing], into: folder)
    check(copied.map(\.lastPathComponent) == ["dusk 2.jpg", "dusk.jpg"], "renames, skips non-images, got \(copied)")
    check(FileManager.default.contents(atPath: existing.path) == jpegBytes + Data("dusk.jpg old".utf8),
          "the existing picture is untouched")
}

func test_approved_only_holds_back_new_pictures() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    UserDefaults.standard.removeObject(forKey: "visor.rotating")
    let visor = Visor(approvals: dir.appendingPathComponent("approved.json"))
    let folder = dir.appendingPathComponent("pictures")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    _ = picture("old.jpg", in: folder)
    visor.folder = folder
    visor.setApprovedOnly(true)
    drain()
    check(visor.pending.isEmpty, "turning approval on approves what's already there")
    let new = picture("new.jpg", in: folder)
    visor.refreshPending()
    drain()
    check(visor.pending.map(\.lastPathComponent) == [new.lastPathComponent], "a file added outside Spacesuit waits, got \(visor.pending)")
    visor.approve(visor.pending)
    drain()
    check(visor.pending.isEmpty, "approved pictures stop waiting")
    visor.approvedOnly = false
    UserDefaults.standard.removeObject(forKey: "visor.approvedOnly")
}

// Visor.next() end to end: a picture in the folder lands in the (temp) wallpaper store.
func test_rotation_sets_the_picture_in_the_test_store() {
    check(!WallpaperStore.file.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path),
          "test build keeps the wallpaper store out of the real home")
    try! FileManager.default.createDirectory(at: WallpaperStore.file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .binary, options: 0).write(to: WallpaperStore.file)
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let png = dir.appendingPathComponent("a.png")
    FileManager.default.createFile(atPath: png.path, contents: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]))
    let visor = rotatingVisor(in: dir)
    defer { visor.rotating = false }
    check(visor.current?.lastPathComponent == "a.png" && visor.error == nil, "shows the folder's picture, got \(String(describing: visor.current)) \(visor.error ?? "")")
    check(WallpaperStore.currentImage(in: (try? WallpaperStore.readStore()) ?? [:])?.lastPathComponent == "a.png", "the store file names it")
}

/// The picture next() moves to, or its error.
func change(_ visor: Visor) -> String {
    visor.next()
    settle(visor)
    return visor.error ?? visor.current?.lastPathComponent ?? "nothing"
}

func test_next_uses_only_approved_pictures_with_unchanged_contents() {
    try! FileManager.default.createDirectory(at: WallpaperStore.file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .binary, options: 0).write(to: WallpaperStore.file)
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let list = dir.appendingPathComponent("approved.json"), folder = dir.appendingPathComponent("pictures")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let visor = Visor(approvals: list)
    defer { for key in ["folder", "approvedOnly", "shuffle"] { UserDefaults.standard.removeObject(forKey: "visor.\(key)") } }
    visor.folder = folder
    visor.approvedOnly = true
    check(change(visor).hasPrefix("No images"), "an empty folder")
    FileManager.default.createFile(atPath: folder.appendingPathComponent("a text.jpg").path, contents: Data("hello".utf8))
    check(change(visor).hasPrefix("No images"), "only a renamed text file")
    let b = picture("b.jpg", in: folder), c = picture("c.jpg", in: folder), d = picture("d.jpg", in: folder)
    let modified = [FileAttributeKey.modificationDate: Date(timeIntervalSinceReferenceDate: 700_000_000)] // whole seconds: set again exactly
    try! FileManager.default.setAttributes(modified, ofItemAtPath: b.path)
    check(change(visor).hasPrefix("No approved pictures"), "pictures, none approved")

    visor.approve([b, d])
    check([change(visor), change(visor), change(visor)] == ["b.jpg", "d.jpg", "b.jpg"], "by name past the unapproved one, wrapping around")
    visor.shuffle = true
    check([change(visor), change(visor), change(visor)] == ["d.jpg", "b.jpg", "d.jpg"], "shuffle never repeats while another is approved")

    // Same size and modification date, so only reading b again shows it isn't the approved picture.
    try! (jpegBytes + Data("X.jpg".utf8)).write(to: b)
    try! FileManager.default.setAttributes(modified, ofItemAtPath: b.path)
    check(change(visor) == "d.jpg", "a file swapped in under an approved name isn't used; the only usable one is kept")
    visor.shuffle = false
    check(change(visor) == "d.jpg", "by name too")

    // The current picture stops being approved, then goes away.
    visor.approve([c])
    _ = picture("d.jpg", in: folder, extra: " swapped")
    check(change(visor) == "c.jpg", "moves on when current is no longer approved")
    try! FileManager.default.removeItem(at: c)
    check(change(visor).hasPrefix("No approved pictures"), "current is gone and nothing else is approved")
    try! FileManager.default.removeItem(at: folder)
    check(change(visor).hasPrefix("No images"), "the folder is gone")
}
