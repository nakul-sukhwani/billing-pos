---
trigger: glob
globs: Frontend/lib/**/*.dart
---
# Shop-Counter UI Rules (Flutter 3.50)
- Use 3-layer ledger tokens from `Frontend/lib/core/theme/app_theme.dart` (`ShopBillColors`) — no ad-hoc hardcoded palettes.
- No violet/purple/neon gradients, no glassmorphism, no emoji UI icons, no marketing hero cards.
- Every rupee amount, qty, GST %, barcode, and invoice number uses `tabularNumberStyle` (`FontFeature.tabularFigures()`).
- Minimum `46` logical px button height on POS actions; visible labels on every input; English + Hindi (`core/i18n/strings.dart`) support.
- Adaptive `LayoutBuilder`: side navigation rail on PC (`>=900px`), bottom `NavigationBar` on Android/narrow screens.
