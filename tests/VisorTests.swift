import Foundation

// Visor tests use an empty folder, so next() never reaches WallpaperStore.set
// and the real wallpaper is never touched.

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
