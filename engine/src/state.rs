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
        "hiddenSlides": doc.doc.slides.iter().enumerate().filter(|(_, s)| s.hidden).map(|(i, _)| i).collect::<Vec<_>>(),
        "selectedSlides": doc.selection.slides.len(),
        "selectedShapes": doc.selection.shapes,
        // Tables and charts cannot be rotated or flipped, nor groups holding one
        "turnable": !doc.selected_shapes().into_iter().any(holds_table_or_chart),
        "editingText": doc.selection.text.is_some(),
        "canUndo": !doc.history.undo.is_empty(),
        "canRedo": !doc.history.redo.is_empty(),
        "undoLabel": doc.history.undo.last().map(|e| e.label.clone()),
        "redoLabel": doc.history.redo.last().map(|e| e.label.clone()),
        "missingFonts": doc.missing_fonts,
        "overlay": overlay(doc),
    })
}

fn holds_table_or_chart(shape: &deckcraft_model::Shape) -> bool {
    let mut found = false;
    deckcraft_model::walk(std::slice::from_ref(shape), &mut |x, _| {
        found |= matches!(x.kind, deckcraft_model::ShapeKind::Table(_) | deckcraft_model::ShapeKind::Chart(_));
    });
    found
}

/// Every slide's title and body placeholders for the outline view: `[{title: {id, text}|null, body: {id, text,
/// locked}|null}]`. A body's lines are its paragraphs, led by a tab per level; `locked` marks one with line breaks
/// inside a paragraph, which plain lines cannot write back.
pub fn outline(session: &Session) -> Value {
    use deckcraft_model::PhType;
    let Some(doc) = session.active() else {
        return json!([]);
    };
    let slides: Vec<Value> = doc
        .doc
        .slides
        .iter()
        .map(|slide| {
            let placeholder = |kinds: &[PhType]| {
                slide
                    .shapes
                    .iter()
                    .find(|shape| shape.kind == deckcraft_model::ShapeKind::Shape && shape.ph_type().is_some_and(|k| kinds.contains(&k)))
            };
            let title = placeholder(&[PhType::Title, PhType::CtrTitle]).map(|shape| {
                json!({ "id": shape.id, "text": shape.text.as_ref().map(|t| t.text()).unwrap_or_default() })
            });
            let body = placeholder(&[PhType::Body, PhType::Obj, PhType::SubTitle]).map(|shape| {
                let paragraphs = shape.text.as_ref().map(|t| t.paragraphs.as_slice()).unwrap_or_default();
                let lines: Vec<String> =
                    paragraphs.iter().map(|p| format!("{}{}", "\t".repeat(usize::from(p.level)), p.text())).collect();
                let locked = paragraphs.iter().any(|p| p.text().contains(['\n', '\u{b}']));
                json!({ "id": shape.id, "text": lines.join("\n"), "locked": locked })
            });
            json!({ "title": title, "body": body })
        })
        .collect();
    Value::Array(slides)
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
        .unwrap_or_else(|| selected_cells(doc));
    // The rotation handle of a single selected shape, above its top edge in the rotated frame (as the engine hit-tests it).
    let rotate = match doc.selected_shapes().as_slice() {
        [shape] if !holds_table_or_chart(shape) => {
            let x = deckcraft_engine::cmd::xfrm_of(&doc.doc, &doc.selection, shape);
            let up = if x.flip_v { 1.0 } else { -1.0 };
            let d = up * (x.h / 2.0 + 20.0);
            let (sin, cos) = x.rot.to_radians().sin_cos();
            json!([x.x + x.w / 2.0 - sin * d, x.y + x.h / 2.0 + cos * d])
        }
        _ => Value::Null,
    };
    // Empty picture and content placeholders, by their centres: the editor offers "add a picture" there, unless
    // another object lies over that spot and a click there is meant for it.
    let shapes = doc.shapes();
    let frame = |shape: &deckcraft_model::Shape| deckcraft_engine::cmd::xfrm_of(&doc.doc, &doc.selection, shape);
    let pictures: Vec<Value> = shapes
        .iter()
        .enumerate()
        .filter(|(_, shape)| {
            shape.kind == deckcraft_model::ShapeKind::Shape
                && shape.ph_type().is_some_and(|k| matches!(k, deckcraft_model::PhType::Picture | deckcraft_model::PhType::Obj))
                && shape.text.as_ref().is_none_or(|t| t.is_empty())
        })
        .filter_map(|(i, shape)| {
            let x = frame(shape);
            let (cx, cy) = (x.x + x.w / 2.0, x.y + x.h / 2.0);
            let covered = shapes.iter().skip(i + 1).any(|above| {
                let f = frame(above);
                !above.hidden && cx >= f.x && cx <= f.x + f.w && cy >= f.y && cy <= f.y + f.h
            });
            (!covered).then(|| json!([cx, cy]))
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

/// The quads of the table cells selected as a block, drawn like a text selection.
fn selected_cells(doc: &deckcraft_engine::DocState) -> Vec<Value> {
    use deckcraft_engine::cmd::table::{cell_block, table_frame};
    use deckcraft_geom::Point;
    let Some((id, from, to)) = doc.selection.cells else { return Vec::new() };
    let Some(shape) = doc.shape(id) else { return Vec::new() };
    let (Some(frame), deckcraft_model::ShapeKind::Table(table)) = (table_frame(doc, shape), &shape.kind) else { return Vec::new() };
    let (a, b) = cell_block(table, from, to);
    frame
        .cells
        .iter()
        .filter(|(r, c, _)| (a.0.min(b.0)..=a.0.max(b.0)).contains(r) && (a.1.min(b.1)..=a.1.max(b.1)).contains(c))
        .map(|(_, _, r)| {
            let corners = [Point::new(r.x0, r.y0), Point::new(r.x1, r.y0), Point::new(r.x1, r.y1), Point::new(r.x0, r.y1)];
            Value::Array(corners.iter().map(|c| { let p = frame.affine * *c; json!([p.x, p.y]) }).collect())
        })
        .collect()
}
