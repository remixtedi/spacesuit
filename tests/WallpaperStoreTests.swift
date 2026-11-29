import Foundation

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

func test_pick_avoids_current() {
    let a = URL(fileURLWithPath: "/a.jpg"), b = URL(fileURLWithPath: "/b.jpg")
    for _ in 0..<50 { check(WallpaperStore.pick(from: [a, b], excluding: a) == b, "never repeats current") }
    check(WallpaperStore.pick(from: [a], excluding: a) == a, "single image is still picked")
    check(WallpaperStore.pick(from: [], excluding: nil) == nil, "empty folder gives nil")
}

func test_images_filters_extensions() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["b.JPG", "a.png", "c.heic", "notes.txt", ".hidden.jpg", "d.jpeg"] {
        FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data())
    }
    let names = WallpaperStore.images(in: dir).map(\.lastPathComponent)
    check(names == ["a.png", "b.JPG", "c.heic", "d.jpeg"], "got \(names)")
}


func test_next_in_order_wraps() {
    let a = URL(fileURLWithPath: "/a.jpg"), b = URL(fileURLWithPath: "/b.jpg"), c = URL(fileURLWithPath: "/c.jpg")
    check(WallpaperStore.next(in: [a, b, c], after: a) == b, "a -> b")
    check(WallpaperStore.next(in: [a, b, c], after: c) == a, "c wraps to a")
    check(WallpaperStore.next(in: [a, b, c], after: nil) == a, "no current -> first")
    check(WallpaperStore.next(in: [a, b], after: URL(fileURLWithPath: "/gone.jpg")) == a, "unknown current -> first")
    check(WallpaperStore.next(in: [], after: a) == nil, "empty folder gives nil")
}

func test_current_image_reads_back() {
    let image = URL(fileURLWithPath: "/Users/me/Pictures/Wallpapers/dusk over tbilisi.heic")
    let store = try! WallpaperStore.applying(image, to: [:])
    check(WallpaperStore.currentImage(in: store) == image, "reads back the image it wrote")
    check(WallpaperStore.currentImage(in: [:]) == nil, "empty store has no image")
}
