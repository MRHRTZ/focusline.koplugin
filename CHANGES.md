# Changelog

## 0.5.0

### Edge position

- A new **Edge position** setting chooses where the edge image goes: beside
  every line of the marked text, or only its first or last line, on the
  left, the right or both sides. Until you choose, everything stays as it
  was: the left side of every line (the right side for the Arrow).
- Reachable from the Focusline menu, below **Edge image**, and from the
  marker and persistent-highlight popups, under **Style**. A persistent
  highlight keeps its own position, independent of the live marker.
- The edge image of a persistent highlight that starts or ends in the middle
  of a line no longer covers the words next to it.

### About and updates

- A new **About** entry at the end of the Focusline menu shows the installed
  version. Its **Check for updates** button looks for a newer release and,
  after asking, downloads and installs it. The download is checked before
  anything is replaced, and imported edge images are kept.

### Importing edge images

- A tap now picks a file. It used to take a long press, without saying so.
- An imported picture is used right away, instead of only being added to the
  end of the list.
- Two pictures with the same file name no longer overwrite each other. (Two
  that already did still share one file: delete both and import them again.)
- A file that is not a usable picture, or cannot be copied, now gives a
  message instead of an entry that shows nothing.
- Fixed a crash when long-pressing an imported picture to rename or delete
  it.
- Deleting a picture that is in use puts the marker back to the default one.

## 0.4.1

### Drawing notes

- The drawing canvas gained **Undo** and **Redo** buttons, next to Clear
  and Done. They step back and forward one stroke (or one Clear) at a
  time, a few steps deep, and gray out when there is nothing to undo or
  redo. History is per-session: closing and reopening the canvas starts
  fresh, same as before.

## 0.4.0

### Granularity

- A new **Sentence (until comma)** granularity, alongside the existing
  Sentence and Word: it marks from one stop (sentence end or comma) to the
  next, so a long sentence can be read one clause at a time instead of all
  at once.

### Weight

- A new **Weight** option: **Thin**, **Medium** or **Bold**. It controls how
  thick the marker's lines are - the box/border outline, the pinned handle
  and bar, plain Underline, Strikethrough, every underline variant (including
  the dotted/dashed/wavy/zigzag ornament styles), and the connecting line
  under an ornament underline - independently of style and color. Medium is
  the original thickness and stays the default.
- Reachable from the Focusline menu (a new "Weight" row next to Style and
  Color) and from the marker and persistent-highlight popups, where tapping
  **Style** now offers a third option alongside Style and Edge Image.
- **Invert** draws no line, so it ignores weight; every other style's line
  gets thinner or thicker.
- A persistent highlight keeps its own weight, set at the time it was
  created or last changed, independent of the live marker or other
  persistent highlights.

### Drawing notes

- A highlight's **Note** button can now hold a freehand drawing as well as a
  typed note. The first time, it asks which to add: **Text** or **Drawing**.
  After that it opens straight into the one you last worked on.
- The drawing canvas is a white sheet you sketch on with a finger, a stylus
  or the mouse. **Clear** wipes it, **Done** saves it. Closing with Back or
  a tap outside saves it too.
- **Undo** and **Redo** step back and forward one stroke (or one Clear) at
  a time, a few steps deep. Both gray out when there is nothing to undo or
  redo.
- A small toolbar above the sheet controls the pen: **Color** (Black, Red,
  Blue, Green or a **Custom color** picked with the same hue/saturation
  dialog as the marker's own custom color), **Size** (Thin, Medium or
  Bold, each shown with a live preview dot), and **Eraser**, a toggle that
  paints white instead of ink, at a larger radius than the pen, until
  switched back. Choosing a color or size turns the eraser off again.
- The pen's last-used color and size are remembered and carried over to
  the next drawing, in any book - the same way the marker's own default
  color and style are.
- **Swap Drawing** (in the text editor) and **Swap Text** (on the canvas)
  switch between the two. A highlight keeps both; swapping deletes neither.
- Works the same for the moving marker and for persistent highlights. The
  marker's drawing travels with it as it moves, like its typed note does.
- Drawings are saved as PNG files in a `focusline_drawings` folder inside
  the book's `.sdr` folder, and removed when the highlight is deleted, the
  sheet is cleared, or the drawing is replaced.
- Known limits: no pressure or tilt, and undo/redo history is cleared
  when the canvas is closed and reopened. A drawing is not shown on the
  page, in the bookmark list or in exports. If KOReader moves or copies a
  book, the `focusline_drawings` folder is not taken along. Not tested
  with a real stylus or on an e-ink screen.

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
