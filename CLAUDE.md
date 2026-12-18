# Lectern

Presentations for Oculus Desktop; sibling of `oculus-quill` and `oculus-cellmere`, whose UI conventions it follows
(elementary HIG, Granite dialogs, no libadwaita sheets). Shared code belongs in `oculus-craft`, not here.

- Build inside the Oculus SDK (it has meson, valac and, through the rust-stable extension, cargo). The host has no toolchain.
- GUI tests only headless (Broadway), never on the live desktop.
- Sandbox: no filesystem or network permission. Everything outside the app goes through a portal.
- Engine changes belong in `oculus-desktop/deckcraft` (downstream only), then bump the pinned rev in `engine/Cargo.toml`.
- Conventional Commits, `git commit -s`.
