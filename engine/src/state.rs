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
        "overlay": overlay(doc),
    })
}

/// What the editor draws over the slide raster, in slide points: the corners of each selected shape (clockwise from
/// its top-left, rotation and flips applied) and, while text is being edited, the insertion point from top to bottom.
fn overlay(doc: &deckcraft_engine::DocState) -> Value {
    use deckcraft_geom::Point;
    let boxes: Vec<Value> = doc
        .selected_shapes()
        .into_iter()
        .map(|shape| {
            let x = deckcraft_engine::cmd::xfrm_of(&doc.doc, &doc.selection, shape);
            let m = x.affine();
            let corners = [Point::new(0.0, 0.0), Point::new(x.w, 0.0), Point::new(x.w, x.h), Point::new(0.0, x.h)];
            Value::Array(corners.iter().map(|c| { let p = m * *c; json!([p.x, p.y]) }).collect())
        })
        .collect();
    let caret = doc
        .selection
        .text
        .as_ref()
        .and_then(|t| deckcraft_engine::cmd::text::caret_line(doc, t))
        .map(|(a, b)| json!([a.x, a.y, b.x, b.y]));
    json!({ "boxes": boxes, "caret": caret })
}
