# Lectern

A native Oculus Desktop presentation app (working name). The UI is Vala, GTK4 and Granite and follows the elementary
HIG. Presentations are laid out, rendered and read and written by the [DeckCraft](https://github.com/storytold/deckcraft)
engine (MIT OR Apache-2.0), reached through a small C-ABI crate in `engine/`.

Lectern is not affiliated with or endorsed by Microsoft. It is not an ArtCraft product, and it does not use ArtCraft's
name or logos.

**Status: milestone 0 (development, not released).** It opens a presentation and shows its slides in a sorter and a
canvas, with zoom. Editing, presenting, saving and export come next (see the plan in the Oculus Desktop repository).

## Building

Needs `meson`, `valac`, `cargo`/`rustc` 1.95 or later, `granite-9`, `gtk4`, `libadwaita-1` and `json-glib-1.0`.

```
meson setup build --prefix=/usr
ninja -C build
```

`subprojects/oculus-craft` is a symlink to the sibling checkout in development, and a git source in the Flatpak manifest.

## Tests

```
cd engine && cargo test                    # engine bridge
meson test -C build                        # async facade against the real engine, desktop and AppStream files
```

## Layout

- `engine/`: Rust `lectern-engine` cdylib (C ABI), `engine/include/lectern-engine.h`
- `vapi/`: Vala bindings for the engine
- `src/`: GTK4/Granite UI
- `data/`: desktop file, AppStream metainfo, GSettings schema, icons

See THIRD-PARTY.md for upstream notices.

## Ask (AI help with speaker notes)

Ctrl+Alt+A, or Ask in the View menu, opens the Ask pane on the right (`Marble.AskPanel`). With a slide on show, press
Write speaker notes or Shorten the notes, or ask your own question. The answer appears in the pane and goes into the
slide's speaker notes only when you press **Put in Notes**; the notes are then saved like anything you type there.
Summarize this slide and Suggest a title are for reading and change nothing.

What the model is told, when you press Ask and not before: the slide's text and its current speaker notes, nothing else
from the deck. The model runs on this computer through `oculus-models`. Putting in is refused if another slide is on
show by then.

Not done: drafting a whole deck from a prompt, tightening the text on a slide, alt text for pictures, and pictures from
Atelier.
