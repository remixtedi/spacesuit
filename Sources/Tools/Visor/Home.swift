import Foundation

/// The user's home folder. The test build (-D TESTS) gets an empty temp folder instead, so no
/// test can touch the real wallpaper settings, approvals list or picture folder.
let userHome: URL = {
    #if TESTS
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spacesuit-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
    #else
    return FileManager.default.homeDirectoryForCurrentUser
    #endif
}()

/// The test build. Calls that change the real system check this and stop the test run.
#if TESTS
let isTestBuild = true
#else
let isTestBuild = false
#endif
