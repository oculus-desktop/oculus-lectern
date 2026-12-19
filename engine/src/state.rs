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
    // The selected range of the text being edited, a quad per line piece (the shape's rotation and flips applied).
    let highlight: Vec<Value> = doc
        .selection
        .text
        .as_ref()
        .filter(|t| t.anchor != t.caret)
        .and_then(|t| {
            let (layout, to_slide) = deckcraft_engine::cmd::text::text_frame(doc, t)?;
            let at = |p: (usize, usize)| deckcraft_text::Pos { para: p.0, ch: p.1 };
            Some(
                layout
                    .selection_rects(at(t.anchor), at(t.caret))
                    .into_iter()
                    .map(|r| {
                        let corners = [Point::new(r.x0, r.y0), Point::new(r.x1, r.y0), Point::new(r.x1, r.y1), Point::new(r.x0, r.y1)];
                        Value::Array(corners.iter().map(|c| { let p = to_slide * *c; json!([p.x, p.y]) }).collect())
                    })
                    .collect(),
            )
        })
        .unwrap_or_default();
    // The rotation handle of a single selected shape, above its top edge in the rotated frame (as the engine hit-tests it).
    let rotate = match doc.selected_shapes().as_slice() {
        [shape] => {
            let x = deckcraft_engine::cmd::xfrm_of(&doc.doc, &doc.selection, shape);
            let up = if x.flip_v { 1.0 } else { -1.0 };
            let d = up * (x.h / 2.0 + 20.0);
            let (sin, cos) = x.rot.to_radians().sin_cos();
            json!([x.x + x.w / 2.0 - sin * d, x.y + x.h / 2.0 + cos * d])
        }
        _ => Value::Null,
    };
    // Empty picture and content placeholders, by their centres: the editor offers "add a picture" there.
    let pictures: Vec<Value> = doc
        .shapes()
        .iter()
        .filter(|shape| {
            shape.ph_type().is_some_and(|k| matches!(k, deckcraft_model::PhType::Picture | deckcraft_model::PhType::Obj))
                && shape.text.as_ref().is_none_or(|t| t.is_empty())
        })
        .map(|shape| {
            let x = deckcraft_engine::cmd::xfrm_of(&doc.doc, &doc.selection, shape);
            json!([x.x + x.w / 2.0, x.y + x.h / 2.0])
        })
        .collect();
    // Tables, by their boxes: a right click there first puts the caret in the cell.
    let tables: Vec<Value> = doc
        .shapes()
        .iter()
        .filter(|shape| matches!(shape.kind, deckcraft_model::ShapeKind::Table(_)))
        .map(|shape| {
            let x = deckcraft_engine::cmd::xfrm_of(&doc.doc, &doc.selection, shape);
            json!([x.x, x.y, x.w, x.h])
        })
        .collect();
    json!({ "boxes": boxes, "caret": caret, "rotate": rotate, "pictures": pictures, "highlight": highlight, "tables": tables })
}
