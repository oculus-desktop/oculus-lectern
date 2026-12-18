//! The JSON snapshot the UI reads after every command: what it needs to draw its controls and decide what to
//! re-render, and nothing the engine's own commands (`engine.commands`, `document.inspect`) can already answer.

use deckcraft_engine::Session;
use serde_json::{Value, json};

/// Document state: title, path, whether it has unsaved changes, the revision (changes with every edit, so the
/// UI can tell a stale raster from a current one), the slide count and size, the current slide, the selection,
/// and what Undo and Redo would do.
pub fn snapshot(session: &Session) -> Value {
    let Some(doc) = session.active() else {
        return json!({ "open": false });
    };
    let size = doc.doc.slide_size;
    json!({
        "open": true,
        "title": doc.title(),
        "path": doc.path,
        "dirty": doc.is_dirty(),
        "revision": doc.revision,
        "slides": doc.doc.slides.len(),
        "slideWidth": size.width,
        "slideHeight": size.height,
        "currentSlide": doc.selection.slide,
        "selectedSlides": doc.selection.slides.len(),
        "selectedShapes": doc.selection.shapes,
        "editingText": doc.selection.text.is_some(),
        "canUndo": !doc.history.undo.is_empty(),
        "canRedo": !doc.history.redo.is_empty(),
        "undoLabel": doc.history.undo.last().map(|e| e.label.clone()),
        "redoLabel": doc.history.redo.last().map(|e| e.label.clone()),
        "missingFonts": doc.missing_fonts,
    })
}
