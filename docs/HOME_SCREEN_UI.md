# Husk Home Screen UI

Husk's optional Home Screen is an in-app launcher surface built from Husk's real app-library entries and existing launch routes. The original tab-based interface remains available through the Home Screen setting. This UI does not replace iOS SpringBoard and does not claim to be the operating system's actual Home Screen.

## Implemented interactions

- Four-column, paged app grid using the existing Husk icon artwork and launch behavior.
- Persistent ordering, with drag-and-drop rearrangement while Edit mode is active.
- User-created folders, folder naming, app removal from folders, and ungrouping.
- Four favourite dock slots, editable from the Home Screen editor; apps can also be dragged into the dock.
- Search across the Home Screen and a separate searchable App Library.
- Live date/calendar tile and device battery tile, driven by the current date and UIKit battery notifications.
- Built-in gradient wallpapers and a user-selected photo wallpaper saved inside Husk's app sandbox.
- Native Liquid Glass on supported iOS versions with a material fallback on earlier versions.

The Home Screen layout is stored in standard UserDefaults JSON/string-array values. Custom wallpaper images are stored as a JPEG in the app's Documents directory. Neither is written to the iOS system Home Screen.

## Platform boundaries

Third-party iOS apps cannot replace SpringBoard, enumerate every installed app through a public API, change the system wallpaper, or render another app's private Home Screen widgets. The App Library therefore contains the apps Husk itself knows how to launch, the date and battery tiles use data available to Husk, and photo wallpaper is selected by the user. No private UIKit icon extraction or hidden SpringBoard hooks are added by this UI work.

## Open-source research and licensing

The implementation was informed by public SwiftUI examples and interaction patterns:

- [AnukarOP/iOS-26-clone](https://github.com/AnukarOP/iOS-26-clone) — Apache-2.0; studied for modern SwiftUI system-surface composition and navigation patterns.
- [hellojoelhuber/swiftui-drag-and-drop](https://github.com/hellojoelhuber/swiftui-drag-and-drop) — MIT; studied for pure-SwiftUI drag/drop interaction patterns. Husk currently uses SwiftUI's built-in `onDrag` / `onDrop` APIs rather than adding this package as a dependency.
- [byJeevan/JDA-SwiftUI-Widgets](https://github.com/byJeevan/JDA-SwiftUI-Widgets) — MIT; reviewed as a catalogue of reusable SwiftUI component patterns.
- [justPoosay/HomeGrid](https://github.com/justPoosay/HomeGrid) and [joshua-figueroa/joshua.os](https://github.com/joshua-figueroa/joshua.os) — used only as visual/behavioral references. Their repositories did not expose a LICENSE file at the inspected revisions, so no source code from them is copied into Husk.

No third-party source files were copied into this feature batch. The new Husk UI code remains under this repository's GPL-2.0-or-later licence. See [the repository licence](../LICENSE).
