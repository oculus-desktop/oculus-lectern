# Lectern

Presentations for Oculus Desktop; sibling of `oculus-quill` and `oculus-cellmere`, whose UI conventions it follows
(elementary HIG, Granite dialogs, no libadwaita sheets). Shared code belongs in `oculus-craft`, not here.

- Build inside the Oculus SDK (it has meson, valac and, through the rust-stable extension, cargo). The host has no toolchain.
- GUI tests only headless (Broadway), never on the live desktop.
- Sandbox: no filesystem or network permission. Everything outside the app goes through a portal.
- Engine changes belong in `oculus-desktop/deckcraft` (downstream only), then bump the pinned rev in `engine/Cargo.toml`.
- Conventional Commits, `git commit -s`.
- Never write a version number: it is the 27.0-N tag CI puts on each release (`oculus-craft/tools/app-version.sh`).
  New release notes go in a `<release version="@VERSION@" date="@DATE@">` entry at the top of the metainfo; give the
  previous one the tag it shipped as.
- `meson test` runs the Vala tests and the engine bridge's cargo tests (`--suite rust` for those alone).
