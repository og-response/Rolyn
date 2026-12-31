# DESIGN.md — iOS (SwiftUI)

Applies to: the Rolyn SwiftUI app in `ios/Rolyn/` and widgets in `ios/RolynWidget/`.
Web libraries (Aceternity, shaders, Tailwind kits) do not apply. Source of truth:
[Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
plus `ios/Rolyn/DesignSystem/` (`Tokens.swift`, `Themes.swift`, `Surface.swift`,
`GlassStyle.swift`, `Components.swift`).

## 0. The look

Quiet neutral ground, white (or near-black) borderless cards, one accent colour, and
glossy category tiles that carry the colour. Home opens with one centred number.

- **Ground and cards:** `background` is `#F2F2F6` / `#000000`, `card` is white /
  `#161618`. No borders and no row separators inside Home cards; a soft shadow in light,
  a lighter fill in dark.
- **Buttons:** the primary button is a black capsule in light and a white one in dark
  (`forest` / `onForest`), 56 pt high, in every theme. The accent is for links, charts
  and selection, not for buttons.
- **Tiles:** category and account icons are `GlossTile`: a top-to-bottom gradient made
  from the stored `colorHex` by `TileGloss`, a white glyph and an inner highlight.
- **One lit tile in a choice:** where tiles are options and not a list, only the chosen one
  is glossy. The rest are `CategoryAvatar(isQuiet: true)`: the fill of a key and a glyph in
  the category colour, at least 3:1 against it. On Add the row is a wheel: the tile in the
  middle is the chosen one, 56 against 44, and the only one with its name.
- **Hero figure:** `DS.Size.heroAmount` (52), bold, centred, one per screen. On Add the
  figure being typed is 64 (`DS.Font.role(.entry)`).
- **Full-bleed hero:** a screen about one figure starts under the status bar.
  `AmbientLight` falls from the top edge in the colour of what the screen is about (the
  chosen category, green for income, blue for a transfer) and is gone before the first
  card. It does not move, only crossfades, and it is off with Increase Contrast. On Home
  it is the accent, `spent` when money will not last until payday, and the colour of the
  account when one account is open.
- **Home, top to bottom:** one figure, one line of text under it, the trend, accounts,
  operations to review, budgets, the next payment, operations by day. Only the figure is
  large. A budget ring is the accent colour up to its limit. Past it the ring turns pale
  `spent` and a second lap in full `spent` shows by how much. Only the glyph has the
  category colour.
- **Onboarding is Home being filled in:** the answers move the figure of Home, at its place
  on Home and counted by the same engine, so the last step and Home show one number. A step
  asks one thing: what you have, the next payday, the bills before it. Each can be skipped.
  The welcome screen counts an example with the same parts. A short screen drops the trend
  before it scrolls. Nothing is saved until the last answer. Settings can show it again,
  and that look keeps its answers to itself.
- **Plan, top to bottom:** what is left in budgets, the bar of the month, the three fullest
  budgets, the payments left this month, the loan. Without budgets the payments lead.
- **Budgets, top to bottom:** the period between two arrows, one ring with what is left
  inside, one line of text, then the budgets in groups: over the limit, faster than the
  month, on pace. An empty group is not shown.
- **One budget, top to bottom:** the period between two arrows with a small switch at the end
  of the row, one figure (what is left, or over by how much in `spent`), one line of text, the
  chart, past months, operations. The light is the category colour. The switch turns the
  chart into a line or a ring, both of the same height, and `AppSettings.budgetChart`
  remembers the choice. It is not in Settings.
- **The line of a budget:** `BudgetTrend` draws the spending to today and the forecast in dots
  against a dashed limit. Only the part above the limit is `spent`. It names the day the
  money runs out and the sum at the end. The forecast is the daily average without paid
  bills plus the payments to come on their day. The first two days have no forecast.
- **Payments to come:** money that is planned but not yet paid is an outline in the accent
  colour after the fill, on `PaceBar` and on the ring. The amount left still contains it,
  the amount for a day does not.
- **`PaceBar`:** the fill is money and the tick is today, so a fill past the tick means
  spending too fast. Past the limit it follows the ring: `spentTrack` and a second lap in
  `spent`, no tick. "Today" is written once, over the bar of the hero.
- **Trend:** `TrendPlot` draws one line from the left edge of the screen: solid up to
  today, dotted after it, no axis. Three labels at most (start, today, end), and the ones
  that would touch are dropped. Hold to read a day.
- **Three layers:** the lit ground; solid cards, keys, fields and the primary button;
  then the glass that floats above them.
- **Glass:** the floating bar (`dsFloatingGlass`) and, on screens with `AmbientLight`, the
  header buttons, the segmented track and the chips (`dsControlGlass`). On Home the
  header is a `safeAreaBar` and content goes under it with the soft scroll edge. With Reduce
  Transparency both turn solid.

## 1. Use the design system, never raw values

- **Colours:** `DS.Colors.*` only (`Tokens.swift`). Surfaces: `background`, `card`,
  `cardElevated`, `pill`, `tray`, `keypadKey`, `keypadOp`. Text: `textPrimary`,
  `textSecondary`, `textTertiary`, `textDisabled`. Brand: `accent`, `forest` /
  `onForest`, `leaf` / `leafSoft`, `badge` / `onBadge`. Money (same in every theme):
  `green` / `greenTint` = in, `spent` / `spentTint` = out, `orange` = warning,
  `blue` = transfer. `tray` is the neutral fill for pills, tracks and secondary buttons;
  `trayThumb` is the selected part of a track.
  Icon tints: `DS.Colors.Icon.*`. Glyph on a category fill: `glyph(onHex:)`.
  Lines: `separator`, `hairline`. No SwiftUI `.purple` / `.blue` literals.
  `Color(hex:)` is for stored user colours (`colorHex` on categories/accounts) and
  DesignSystem internals — not for new chrome.
- **Themes:** `DS.Theme` in `Themes.swift`: Sapphire (default), Lagoon, Meadow,
  Heather, Saffron, Graphite. A theme changes only `accent`, `leaf`, `leafSoft` and
  `badge`; grounds, cards, text and buttons are shared (`ThemePalette.light` / `.dark`).
  Check every theme + appearance, not just the default.
- **Spacing / radius / size:** `DS.Spacing.margin` (16) for screen edges,
  `cardPadding` (20), `chartMargin` (8). Radius: `chip` and `icon` 10, `key` 16,
  `field` 18, `pill` and `tile` 22, `card` and `hero` 26. A `CategoryAvatar` picks its
  own radius (0.32 of its side); pass one only for a circle. Control sizes:
  `iconButton` 44, `iconGlyph` 16, `primaryButton` 56, `secondaryButton` 48, `key` 48
  (`compactKey` 40 on a short screen), `chip` 36 inside a 44 pt target, `rowIcon` 44,
  `childIcon` 32, `wheelTile` 56, `row` 64. A screen under the floating bar ends with
  `floatingBarSpace`.
- **8-point grid:** gaps on new and reworked screens are `DS.Spacing.xs` 4, `s` 8, `m` 16,
  `l` 24, `xl` 32, and nothing between them.
  New value → add a named token. Rolyn code has no comments, so the name says where it is used.
- **Type scale:** new and reworked screens use `DS.Font.role(_:)`: `entry` 64 and `hero`
  52 bold rounded, `question` 28 bold (what a step of the onboarding asks), `key` 24 and `title` 20 semibold, `gauge` 36 bold rounded (the figure inside a ring), `headline` 17 semibold, `amount` 17 semibold rounded, `body` 17,
  `label` 15 semibold, `caption` 13, `tag` 11 medium. A new size is a new role.
- **Type:** elsewhere `DS.Font.system(size:weight:design:)` only. Default design uses the
  in-app `AppFont` (`Core/AppFont.swift`; default SF Pro). `.rounded` for figures;
  `.monospacedDigit()` on amounts. Max two weights per screen. Widgets cannot link
  the app DS — they use matching roles in `ios/RolynWidget/WidgetChrome.swift`.
- **Motion:** `DS.Motion.snappy` / `quick` / `spring` / `appear` only. No ad-hoc
  `.easeInOut(duration:)`. Honour `@Environment(\.accessibilityReduceMotion)`.
- **Speed of typing:** a typed digit appears at once and is never animated; only a figure
  the app works out rolls. Keep a figure that changes with every key in its own small view
  and in an `overlay`, so it neither resizes its parent nor joins the parent's animation.
  Keys act on touch-down. Draw keys of one colour as one shape. No double-tap gesture on
  something that is also tapped once: it delays every tap.
- **Surfaces:** `dsSurface` / `dsSurfaceCard` / `dsSurfaceCircle` /
  `dsSurfaceCapsule`; `dsGlass*` (`GlassStyle.swift`) are solid fills under older
  names. Prefer `DSCard`, `DSPill`,
  `CircleIconButton`, `.dsPrimary` / `.dsPrimaryCompact`, `.dsRow`, `.dsPressable`.
  Do not hand-roll `.background(.ultraThinMaterial)`.

## 2. Anti-slop rules (hard)

- **Liquid Glass sparingly.** HIG: "Use Liquid Glass effects sparingly." Live glass is
  for the floating bar and the controls over `AmbientLight` (section 0), grouped in a
  `GlassEffectContainer`. Cards, keys, fields and the primary button are solid.
  https://developer.apple.com/design/human-interface-guidelines/materials
- **Gradients have four homes.** `GlossTile`, chart fills, the fade under the floating
  bar, a pinned header or at the ends of the category wheel, and `AmbientLight`. No
  gradient text, glow blobs, neon strokes, other coloured screen washes or gradient
  buttons.
- **Icons = SF Symbols** (and `RolynIconArtwork` where the catalog has artwork).
  One rendering mode per context; fill/slash variants for state. No emoji as chrome.
  Brand logos only via `BrandLogoTile` / `BrandLogoImage`. Category emoji from
  `IconCatalog` is user content, not UI chrome.
  https://developer.apple.com/design/human-interface-guidelines/sf-symbols
- **Colour carries meaning, once.** HIG: "Avoid using the same color to mean
  different things." `spent` = money out, `green` = money in; never decorative.
  https://developer.apple.com/design/human-interface-guidelines/color
- **Typography:** every screen must survive `AppSettings.TextSize.large` (1.15×)
  without clipping. Dynamic Type is an open question below — do not switch it.
  https://developer.apple.com/design/human-interface-guidelines/typography
- **Native patterns first:** `NavigationStack`, `List`/`Form` where they fit,
  `.sheet`, `.swipeActions`, `.confirmationDialog`, system toolbar,
  `sheetCloseButton()`. Custom control only if the native one cannot do it.
- **Touch targets ≥ 44×44 pt** (`DS.Size.iconButton`).
  https://developer.apple.com/design/human-interface-guidelines/accessibility
- **Motion with purpose.** Drop springs/morphs when Reduce Motion is on.
  https://developer.apple.com/design/human-interface-guidelines/motion
- **Layout:** respect safe areas, `DS.Spacing.margin` at screen edges, align to a
  leading edge; no centered walls of text.
  https://developer.apple.com/design/human-interface-guidelines/layout
- **Copy:** short, concrete English (`CONTRIBUTING.md`). No "✨ Magic" /
  "Supercharge" wording; empty states say what to do next.
- **Dark mode + every theme** checked, not just Sapphire in light.

## 3. Approved / not allowed

- **Use:** Apple HIG, SF Symbols, existing DesignSystem, bundled `AppFont` files.
- **Inspiration only:** https://styles.refero.design (free browse).
- **Not allowed without owner approval:** new third-party UI libraries, paid
  shader/3D packs, React/web component kits.

## 4. Review checklist (agent runs before saying "done")

- [ ] Build passes; Previews or simulator screenshots: light + dark, Sapphire + one
      other theme, `TextSize.large`.
- [ ] Grep the diff: no `Color.purple` / `Color.blue` / `.ultraThinMaterial` /
      emoji as chrome in feature code (`DesignSystem/` excepted). No new
      `LinearGradient` outside the four homes above.
- [ ] VoiceOver labels on icon-only buttons; amounts read as currency.
- [ ] Reduce Motion on: nothing essential lost.
- [ ] No new third-party UI dependency without owner approval.
- [ ] Looks like an Apple-quality finance app, not a Dribbble shot? If not, simplify.

## Open questions (do not "fix" unless asked)

- Fonts use fixed point sizes through `DS.Font.system`, scaled only by
  `AppSettings.TextSize` (`small` 0.90 / `standard` 1.0 / `large` 1.15) and
  `.custom(..., fixedSize:)` in `AppFont`. They do **not** follow Dynamic Type /
  `UIFontMetrics`. HIG prefers text styles. Keep the in-app control.
- Many screens still inline 8/10/12/16/28 and raw font sizes. Move them to the grid and
  the type scale when a screen is reworked; do not mass-refactor the rest.
- Widgets duplicate colour roles in `WidgetChrome` because the extension cannot
  link the app target. Keep roles in sync; do not import `DS` into the widget.
