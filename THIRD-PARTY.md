# Third-party software

## DeckCraft

The presentation engine is [DeckCraft](https://github.com/storytold/deckcraft), MIT OR Apache-2.0, Copyright 2026
ArtCraft Team and the DeckCraft contributors. Its licence texts and NOTICE are in `third-party/deckcraft/` and are
installed with the application. Lectern is not an ArtCraft product and does not use the ArtCraft name or logos.

The Rust crates DeckCraft links are listed with their licences by `tools/license-audit.py` (to be copied from Quill).

## Bundled fonts and audio codecs (through DeckCraft)

- `epaint_default_fonts` (MIT OR Apache-2.0 for the crate) embeds fonts under their own licences: the Ubuntu Font
  Licence 1.0 (Ubuntu Light), the SIL Open Font License 1.1 (Noto Emoji), the Hack/DejaVu/Bitstream Vera licences
  (Hack Regular) and the MIT licence (the emoji icon font). They are used unmodified as DeckCraft's fallback text
  fonts. The licence texts, copied from `epaint_default_fonts` 0.37.0, are in `third-party/fonts/` and are installed
  with the application.
- The `symphonia-*` audio decoders are MPL-2.0 and used unmodified. MPL-2.0 section 3.3 allows combining them with
  GPL-3.0-or-later code; their source stays available under MPL-2.0.

## Provided by the Oculus Platform runtime (not bundled in this repository)

- **libmythes** (LGPL-2.1-or-later/MPL, as the runtime package states) reads the thesaurus files. Lectern links it
  dynamically through `src/thesaurus/`.
- **MyThes thesaurus data** (`mythes-en` and the other language packs) is installed by the runtime with its own
  licence files; the English data derives from WordNet and carries the WordNet licence. Lectern reads it at run time
  and does not copy or modify it.
- **GStreamer** and its codec plugins play the video and audio in slide shows, also from the runtime.
- **Hunspell** dictionaries used for spelling come from the runtime.
