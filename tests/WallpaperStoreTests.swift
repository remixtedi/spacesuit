import CoreGraphics
import Foundation
import ImageIO

func imageURL(in store: [String: Any], _ key: String) -> String? {
    guard let desktop = (store[key] as? [String: Any])?["Desktop"] as? [String: Any],
          let content = desktop["Content"] as? [String: Any],
          let choice = (content["Choices"] as? [[String: Any]])?.first,
          let data = choice["Configuration"] as? Data,
          let config = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { return nil }
    check(config["type"] as? String == "imageFile", "configuration type is imageFile")
    return (config["url"] as? [String: Any])?["relative"] as? String
}

func test_applying_sets_one_image_everywhere() {
    let image = URL(fileURLWithPath: "/Users/me/Pictures/Wallpapers/my photo.jpg")
    let idle: [String: Any] = ["Content": ["Choices": [Any]()]]
    let store: [String: Any] = [
        "AllSpacesAndDisplays": ["Type": "idle", "Idle": idle],
        "Displays": ["DISPLAY-ID": ["Desktop": [:]]],
        "Spaces": ["SPACE-ID": ["Default": [:]]],
        "Other": 42,
    ]
    let result = try! WallpaperStore.applying(image, to: store)

    for key in ["AllSpacesAndDisplays", "SystemDefault"] {
        check(imageURL(in: result, key) == image.absoluteString, "\(key) points at the image")
        check((result[key] as? [String: Any])?["Type"] as? String == "individual", "\(key) type is individual")
    }
    check(imageURL(in: result, "AllSpacesAndDisplays")?.contains("my%20photo.jpg") == true, "spaces are percent-encoded")
    check(((result["AllSpacesAndDisplays"] as? [String: Any])?["Idle"]) != nil, "screen saver (Idle) entry kept")
    check((result["Displays"] as? [String: Any])?.isEmpty == true, "per-display overrides removed")
    check((result["Spaces"] as? [String: Any])?.isEmpty == true, "per-Space overrides removed")
    check(result["Other"] as? Int == 42, "unrelated keys kept")
    check(PropertyListSerialization.propertyList(result, isValidFor: .binary), "result is a valid plist")
}

// A fresh macOS install stores "linked" with one "Linked" entry. WallpaperAgent rejects an
// "individual" entry without "Idle" and resets to the default wallpaper.
func test_applying_converts_linked_store() {
    let image = URL(fileURLWithPath: "/Users/me/Pictures/Wallpapers/a.jpg")
    let linked: [String: Any] = ["Content": ["Choices": [["Provider": "default"]]]]
    let store: [String: Any] = [
        "AllSpacesAndDisplays": ["Type": "linked", "Linked": linked],
        "SystemDefault": ["Type": "linked", "Linked": linked],
    ]
    for (name, input) in [("linked", store), ("empty", [String: Any]())] {
        let result = try! WallpaperStore.applying(image, to: input)
        for key in ["AllSpacesAndDisplays", "SystemDefault"] {
            let entry = result[key] as? [String: Any] ?? [:]
            check(entry["Idle"] != nil, "\(name) \(key) has a screen saver (Idle) entry")
            check(entry["Linked"] == nil, "\(name) \(key) drops Linked")
            check(imageURL(in: result, key) == image.absoluteString, "\(name) \(key) points at the image")
        }
        check(PropertyListSerialization.propertyList(result, isValidFor: .binary), "\(name) result is a valid plist")
    }
    let result = try! WallpaperStore.applying(image, to: store)
    let idle = (result["AllSpacesAndDisplays"] as? [String: Any])?["Idle"] as? [String: Any]
    let provider = ((idle?["Content"] as? [String: Any])?["Choices"] as? [[String: Any]])?.first?["Provider"] as? String
    check(provider == "default", "linked choice becomes the screen saver")
}

func test_pick_avoids_current() {
    let a = URL(fileURLWithPath: "/a.jpg"), b = URL(fileURLWithPath: "/b.jpg")
    let c = URL(fileURLWithPath: "/c.jpg"), gone = URL(fileURLWithPath: "/gone.jpg")
    for current in [a, b, c] {
        for _ in 0..<50 {
            let order = WallpaperStore.order([a, b, c], after: current, shuffle: true)
            check(order.last == current && Set(order) == [a, b, c], "shuffle tries current last, got \(order)")
        }
    }
    check(Set((0..<200).map { _ in WallpaperStore.order([a, b, c], after: a, shuffle: true)[0] }) == [b, c], "shuffle is random")
    check(Set(WallpaperStore.order([a, b], after: gone, shuffle: true)) == [a, b], "shuffle with current gone tries only what's there")
    for shuffle in [false, true] {
        check(WallpaperStore.order([a], after: a, shuffle: shuffle) == [a], "single image is still picked")
        check(WallpaperStore.order([], after: a, shuffle: shuffle).isEmpty, "empty folder gives nothing")
    }
}

func test_images_filters_extensions() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["b.JPG", "a.png", "c.heic", "notes.txt", ".hidden.jpg", "d.jpeg"] {
        FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: jpegBytes)
    }
    FileManager.default.createFile(atPath: dir.appendingPathComponent("renamed.jpg").path, contents: Data("hello".utf8))
    try! FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.jpg"),
                                                withDestinationURL: dir.appendingPathComponent("b.JPG"))
    try! FileManager.default.createDirectory(at: dir.appendingPathComponent("folder.png"), withIntermediateDirectories: true)
    let names = WallpaperStore.images(in: dir).map(\.lastPathComponent)
    check(names == ["a.png", "b.JPG", "c.heic", "d.jpeg"], "skips renamed files, symlinks and folders, got \(names)")
}

/// A real 1×1 JPEG: Visor.canAdd decodes the header with ImageIO, not just the first bytes.
/// Bytes appended after it (to make files differ) don't stop it decoding.
let jpegBytes: Data = {
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}()

func test_looks_like_image_reads_file_header() {
    let dir = emptyFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    func file(_ name: String, _ bytes: [UInt8]) -> URL {
        let url = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: Data(bytes))
        return url
    }
    let heic: [UInt8] = [0, 0, 0, 0x18] + Array("ftypheic".utf8)
    let mp4: [UInt8] = [0, 0, 0, 0x18] + Array("ftypisom".utf8)
    check(WallpaperStore.looksLikeImage(file("a.jpg", Array(jpegBytes))), "JPEG")
    check(WallpaperStore.looksLikeImage(file("a.png", [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])), "PNG")
    check(WallpaperStore.looksLikeImage(file("a.heic", heic)), "HEIC")
    check(!WallpaperStore.looksLikeImage(file("video.heic", mp4)), "an MP4 named .heic")
    check(!WallpaperStore.looksLikeImage(file("empty.jpg", [])), "an empty file")
}


func test_next_in_order_wraps() {
    let a = URL(fileURLWithPath: "/a.jpg"), b = URL(fileURLWithPath: "/b.jpg"), c = URL(fileURLWithPath: "/c.jpg")
    check(WallpaperStore.order([a, b, c], after: b, shuffle: false) == [c, a, b], "by name, wrapping around")
    check(WallpaperStore.order([a, b, c], after: c, shuffle: false) == [a, b, c], "the last wraps to the first")
    check(WallpaperStore.order([a, b, c], after: URL(fileURLWithPath: "/gone.jpg"), shuffle: false) == [a, b, c], "starts over when current is gone")
    check(WallpaperStore.order([a, b], after: nil, shuffle: false) == [a, b], "starts at the first")
}

func test_current_image_reads_back() {
    let image = URL(fileURLWithPath: "/Users/me/Pictures/Wallpapers/dusk over tbilisi.heic")
    let store = try! WallpaperStore.applying(image, to: [:])
    check(WallpaperStore.currentImage(in: store) == image, "reads back the image it wrote")
    check(WallpaperStore.currentImage(in: [:]) == nil, "empty store has no image")
}

// The backup is the user's own per-display and per-Space setup: taken once, before the
// first write, and put back whole by restore(). Temp files only, never the real store.
func test_set_backs_up_once_and_restore_puts_it_back() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("Index.plist"), backup = dir.appendingPathComponent("backup.plist")
    let original = try! PropertyListSerialization.data(
        fromPropertyList: ["Spaces": ["SPACE-ID": ["Default": "mine"]]], format: .binary, options: 0)
    try! original.write(to: file)

    let a = URL(fileURLWithPath: "/a.jpg"), b = URL(fileURLWithPath: "/b.jpg")
    do {
        try WallpaperStore.set(a, file: file, backup: backup, restart: false)
        try WallpaperStore.set(b, file: file, backup: backup, restart: false)
    } catch { check(false, "set failed: \(error)") }
    check((try? Data(contentsOf: backup)) == original, "backup holds the setup from before the first change")
    check(WallpaperStore.currentImage(in: (try? WallpaperStore.readStore(file)) ?? [:]) == b, "file shows the last image")

    do { try WallpaperStore.restore(file: file, backup: backup, restart: false) }
    catch { check(false, "restore failed: \(error)") }
    check((try? Data(contentsOf: file)) == original, "restore puts the original back")
    check(!FileManager.default.fileExists(atPath: backup.path), "backup used up, so the next set() takes a fresh one")
}
