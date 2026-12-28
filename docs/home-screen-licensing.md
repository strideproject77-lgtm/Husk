# Home Screen UI licensing and attribution

Husk is distributed under GPL-2.0-or-later. The second Home Screen implementation
in `src/app/Husk/LiquidSpringboardView.swift` is original Husk code and does not
copy source files from the reference projects below.

Reference research:
- Apple SwiftUI Liquid Glass documentation:
  https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views
  Apple's platform API is used directly when available (iOS 26 and later).
- metneo/LiquidGlass:
  https://github.com/metneo/LiquidGlass
  MIT-licensed fallback implementation; studied as a compatibility reference only.
  No source code from this repository is included in Husk.
- dambertmunoz/dm-swift-swiftui-liquid-glass:
  https://github.com/dambertmunoz/dm-swift-swiftui-liquid-glass
  MIT-licensed component examples; studied for native glass composition only.
  No source code from this repository is included in Husk.
- JotaMelo/jSpringBoard:
  https://github.com/JotaMelo/jSpringBoard
  Historical SpringBoard interaction reference. No license file was identified
  during this review, so no source code from it is copied or adapted.

The pre-existing Husk Springboard implementation and its GPL notices are retained.

- rookasrudzianskas/liquid-glass-mac-windows-ios-android (Liquid Glass Engineering): https://github.com/rookasrudzianskas/liquid-glass-mac-windows-ios-android
  MIT-licensed SwiftUI + Metal reference targeting iOS 17+; reviewed for material, refraction and interaction guidance. No source is copied.
- pchelnikov/Liquid-Glass-Examples: https://github.com/pchelnikov/Liquid-Glass-Examples
  MIT-licensed SwiftUI examples; reviewed for container blending, contrast and light/dark behavior. No source is copied.
- rguillen-dev/LiquidGlass: https://github.com/rguillen-dev/LiquidGlass
  MIT-licensed iOS 17+ modifier reference; reviewed for older-system glass fallback patterns. No source is copied.
- seunghan91/ios27-design-system: https://github.com/seunghan91/ios27-design-system
  MIT-licensed web design-token reference, not a SwiftUI package; used only as a visual specification reference.
- GetStream/awesome-liquid-glass: https://github.com/GetStream/awesome-liquid-glass
  Inspiration only. No repository license declaration was identified, so no code is copied or adapted.
