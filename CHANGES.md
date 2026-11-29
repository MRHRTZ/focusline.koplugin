# Changelog

## 0.3.1

### Hardening

- Focusline's `lib/` and `ui/` modules now live under their own
  `focusline/` subfolder inside the plugin (e.g. `focusline/lib/settings.lua`
  instead of `lib/settings.lua`), and every internal `require(...)` was
  updated to match. KOReader puts every enabled plugin's folder on one
  shared Lua module search path, so a bare name like `lib/settings` could in
  principle collide with an identically-named file from another installed
  plugin and load the wrong one. This closes that latent risk for Focusline.
- This is a defensive change, not a confirmed fix for a specific bug: it was
  made while investigating a report of Focusline's "Focusline reading
  marker" entry disappearing from the Typeset menu after updating the
  plugin through a community plugin-manager. The investigation did not
  reproduce a module collision, and on the affected device simply
  **restarting KOReader** made the menu entry reappear, which points at
  KOReader (or the plugin-manager) not re-scanning the plugin list until a
  full restart, rather than at Focusline itself.
- **If the "Focusline reading marker" entry is missing from Typeset after
  installing or updating via a plugin manager, try fully restarting
  KOReader first** - that alone has resolved it for at least one reporter.

## 0.3.0

### Persistent highlights

- A new **Lock** button on the marker popup's main row freezes the marker's
  current look into a brand new, independent highlight right where the
  marker is standing. The live marker keeps moving as usual; the persistent
  highlight stays exactly where it was created.
- There can be any number of persistent highlights in a book. Each keeps its
  own note, style and color from that point on, is unaffected by the live
  marker changing or moving, and survives turning Focusline off entirely.
- Tapping a persistent highlight opens its own popup: the same colors /
  Note / Style / More layout as the marker popup, but with **Delete** on the
  main row instead of Lock (its own most-used action), and "Adjust" moved
  into More to make room.

### Colors

- The last color swatch is now **Custom color** instead of a fixed "Dusty
  Pink". Tapping it opens a real visual color picker: a row of hues, then a
  saturation/value grid at that hue, with a live preview showing the hex
  code. Tapping Apply uses the color immediately, no separate confirm step.
- The custom color's swatch and preview label text switch between black and
  white automatically, whichever reads clearly against the picked color.
- Picking a custom color applies it right away and keeps the picker open,
  same as every other swatch.

### Looks

- Ten new pictures for the edge image: two cats, a cat head, a chick, two
  fish, two stars, an onigiri and an autumn leaf, alongside the original
  flower, star, leaf and arrow.
- The marker popup's **Style** button now opens a small chooser first:
  Style or Edge Image, both reachable from one button.
- The edge image picker has a **None** row at the top, so the picture can be
  turned off from the same list instead of needing a separate menu toggle.

## 0.2.0

### Looks

- Three new styles: **Border** (like Box, but outline only, no fill),
  **Pinned** (a pale tinted band with a text-selection-style handle, a
  vertical bar and a round dot, at the very start and very end of the
  marked text), and seven ornamental underlines modeled on decorative page
  dividers: diamonds, flourish, leaves, scroll, flower, bow and quill. Each
  draws its ornament either at the true first and last line of a wrapped
  sentence (diamonds, flourish) or centered on every line (leaves, scroll,
  flower, bow, quill). 17 styles in total.
- "Lighten" was removed: its translucent fill looked the same as Box on
  screen. A book that still has an old "Lighten" marker keeps working; it
  is shown as Box instead.
- The style picker and all style previews, including the new ones, invert
  correctly in night mode.

### Moving the marker

- **Auto-advance** now has two modes: **Manual**, where the marker stays on
  each sentence for a fixed interval you set in milliseconds (as before),
  and **Auto**, where the time is worked out from the sentence itself: its
  word count and a reading speed (words per minute) you set, so long
  sentences get more time than short ones.
- **Persistent marker**, on by default: turning pages yourself (button, tap
  or swipe) no longer moves the marker off its sentence. It stays exactly
  where it was; pressing the button that moves the marker forward or
  backward first brings you back to it, then moves it from there on the
  next press. A new **Move marker to this page** action brings the marker
  to the page you are looking at, when you want that. Turn this off to get
  the old behavior back, where the marker jumps to the top of every page
  you turn to.
- The default quick-style cycle list now includes Border and Pinned
  alongside the older entries; existing custom cycle lists are left
  untouched.

## 0.1.0 - first release

### The marker

- One marker that highlights the word or sentence you are reading and moves
  with you. It is a real KOReader highlight: it is saved with the book, shows
  up in the bookmark list, can carry a note, and can be deleted like any
  other highlight. There is only ever one per book, and it is removed when
  you reach the end of the book.
- Word or sentence steps, switchable at any time without losing your place.
- Headings and paragraphs are kept apart: a chapter title is its own step and
  never runs into the first sentence of the text below it.
- Works in EPUB, FB2, MOBI, TXT and HTML books, and in PDF and DJVU files
  that contain real text. Picture-only files (scans without text, comics,
  CBZ) show a short explanation instead.

### Looks

- Six styles: Box, Lighten, Underline, Strikethrough, Invert and Underline
  (wavy).
- Eight colors: Muted Rose, Sage, Soft Apricot, Dusty Blue, Muted Gold,
  Lavender, Powder Cyan and Dusty Pink. Each swatch shows its name.
- An optional small picture beside the marked line: Flower, Star, Leaf or
  Arrow, or your own PNG or SVG file. It is placed in the free space next to
  the line and never covers the text.
- Colors, pictures and previews look the same in night mode as in day mode.

### Moving the marker

- Page-turn buttons (and Bluetooth page turners) move the marker one step;
  the page turns by itself when the marker reaches the end of it. On by
  default.
- Five actions for KOReader's gesture manager: enable/disable, move forward,
  move backward, cycle style and toggle auto-advance.
- Auto-advance: the marker moves on its own every so many milliseconds, and
  pauses when you turn a page yourself.

### Convenience

- Tap the marker for a popup with the colors, plus Note, Style, Adjust (move
  the start or end of the marked text) and More (delete, details, copy,
  dictionary, translate, search).
- The marker is still on the same words, in the same style and color, when
  you close a book and open it again. If the book opens on another page,
  KOReader jumps to the marker. On by default.
- All settings live in one menu: the page icon in the top menu, then
  "Focusline reading marker".
