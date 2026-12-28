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
