// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import UIKit

/// Stores a user-selected wallpaper inside Husk's sandbox. No private SpringBoard
/// APIs or system wallpaper permissions are used.
enum SpringboardWallpaperStore {
    static let customEnabledKey = "husk.springboard.wallpaper.custom"
    private static let fileName = "husk-home-wallpaper.jpg"

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName, isDirectory: false)
    }

    static func save(_ jpeg: Data) throws {
        try jpeg.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    static func load() -> UIImage? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return UIImage(contentsOfFile: fileURL.path)
    }

    static func clear() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        UserDefaults.standard.set(false, forKey: customEnabledKey)
        NotificationCenter.default.post(name: .springboardWallpaperChanged, object: nil)
    }
}

extension Notification.Name {
    static let springboardWallpaperChanged = Notification.Name("HuskSpringboardWallpaperChanged")
}
