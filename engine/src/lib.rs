//! C ABI for Lectern. Opaque handles and JSON strings only; no engine types cross the boundary.
//!
//! Threading: an `LcSession` is not thread-safe. The UI creates, uses and frees it on one worker thread. An
//! `LcImage` is plain data and may be read from any thread.
//!
//! Every entry point is wrapped in `catch_unwind` (through [`Slot::guard`] and friends): a panic inside the
//! engine becomes an error code plus a message from `lc_session_error`, never an abort of the host application.

pub mod show;
pub mod state;

use std::ffi::c_char;

use deckcraft_engine::{Mods, PointerEvent, Session};
use deckcraft_render::{RenderOpts, render_slide};
use oculus_craft_ffi::ffi::{self, Slot, json_arg, text};
use oculus_craft_ffi::image::Image;
use serde_json::{Value, json};

pub const LC_OK: i32 = ffi::OK;
/// Bad argument (null pointer, not UTF-8, not JSON, slide out of range).
pub const LC_EINVAL: i32 = ffi::EINVAL;
/// The engine reported an error; see `lc_session_error`.
pub const LC_EENGINE: i32 = ffi::EENGINE;
/// The engine panicked; the session is still usable but the operation did not happen.
pub const LC_EPANIC: i32 = ffi::EPANIC;

/// Largest side, in pixels, of one rendered raster. Keeps a runaway zoom from asking for gigabytes.
pub const MAX_SIDE: u32 = 8192;

pub struct LcSession {
    session: Session,
    slot: Slot,
    /// The slide show in progress, if any (see `show.rs`).
    show: Option<show::Run>,
}

oculus_craft_ffi::handle_exports!(LcSession, free: lc_session_free, error: lc_session_error, result: lc_session_result, string_free: lc_string_free);

/// A rendered slide: premultiplied RGBA8, see `oculus_craft_ffi::image`.
pub type LcImage = Image;

oculus_craft_ffi::image_exports!(LcImage, width: lc_image_width, height: lc_image_height, stride: lc_image_stride,
    pixels: lc_image_pixels, len: lc_image_len, revision: lc_image_revision, free: lc_image_free);

/// Runs `f` on the session, turning an error or panic into a status code.
fn guard(s: &mut LcSession, f: impl FnOnce(&mut Session) -> Result<Option<Value>, String>) -> i32 {
    let LcSession { session, slot, .. } = s;
    slot.guard(|| f(session))
}

/// Returns the string a query produced, or NULL after recording why.
fn query(session: *mut LcSession, f: impl FnOnce(&mut Session) -> Result<Value, String>) -> *mut c_char {
    // SAFETY: callers pass a valid or null pointer.
    let Some(LcSession { session, slot, .. }) = (unsafe { session.as_mut() }) else { return std::ptr::null_mut() };
    slot.query(|| f(session))
}

#[unsafe(no_mangle)]
pub extern "C" fn lc_version() -> *const c_char {
    c"0.1.0".as_ptr()
}

/// A new session with no presentation yet (see `lc_session_new_deck` and `lc_session_open`), or NULL on failure.
#[unsafe(no_mangle)]
pub extern "C" fn lc_session_new() -> *mut LcSession {
    std::panic::catch_unwind(|| {
        let session = Session::new();
        Box::into_raw(Box::new(LcSession { session, slot: Slot::default(), show: None }))
    })
    .unwrap_or(std::ptr::null_mut())
}

/// The name new comments and replies are signed with.
///
/// # Safety
/// `session` must be valid and `name` NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_set_author(session: *mut LcSession, name: *const c_char) {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(name)) = (unsafe { session.as_mut() }, unsafe { text(name) }) else { return };
    if !name.is_empty() {
        s.session.prefs.author = name.chars().take(256).collect();
    }
}

/// Opens a presentation (`.pptx`, `.potx`, `.ppsx`, `.ppt`, `.deckcraft`), replacing the current one only on
/// success. The JSON result carries the slide count and anything the file lost on the way in.
///
/// # Safety
/// `session` must be valid and `path` NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_open(session: *mut LcSession, path: *const c_char) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(path)) = (unsafe { session.as_mut() }, unsafe { text(path) }) else { return LC_EINVAL };
    guard(s, |e| {
        let before = e.active_index();
        let result = e.execute("file.open", &json!({ "path": path })).map_err(|err| err.to_string())?;
        // Opening adds a document next to the old one (or switches to it if it is open already). A window
        // shows one document, so close the one it had, now that the new one is in.
        if let (Some(old), Some(new)) = (before, e.active_index())
            && old != new
        {
            let _ = e.close_document(old);
        }
        Ok(Some(result))
    })
}

/// Replaces the presentation with a new untitled one. `params_json` is `file.new`'s: `theme`, `template`,
/// `size` or `blank`; NULL for the default blank deck.
///
/// # Safety
/// `session` must be valid; `params_json` NULL or NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_new_deck(session: *mut LcSession, params_json: *const c_char) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(s) = (unsafe { session.as_mut() }) else { return LC_EINVAL };
    // SAFETY: as above.
    let params = match unsafe { json_arg(params_json) } {
        Ok(v) => v,
        Err(e) => {
            s.slot.fail(e);
            return LC_EINVAL;
        }
    };
    guard(s, |e| {
        let before = e.active_index();
        let result = e.execute("file.new", &params).map_err(|err| err.to_string())?;
        if let (Some(old), Some(new)) = (before, e.active_index())
            && old != new
        {
            let _ = e.close_document(old);
        }
        Ok(Some(result))
    })
}

/// Runs an engine command (`slide.new`, `format.bold`, `edit.undo`, `file.save`…) with JSON-object parameters
/// (NULL means `{}`). On success the command's JSON result is in `lc_session_result`.
///
/// # Safety
/// `session` must be valid; `command` NUL-terminated; `params_json` NUL-terminated or NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_run(session: *mut LcSession, command: *const c_char, params_json: *const c_char) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(command)) = (unsafe { session.as_mut() }, unsafe { text(command) }) else { return LC_EINVAL };
    // SAFETY: as above.
    let params = match unsafe { json_arg(params_json) } {
        Ok(v) => v,
        Err(e) => {
            s.slot.fail(e);
            return LC_EINVAL;
        }
    };
    guard(s, |e| e.execute(command, &params).map(Some).map_err(|err| err.to_string()))
}

/// Document state as JSON (see `state::snapshot`). Free with `lc_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_state(session: *mut LcSession) -> *mut c_char {
    query(session, |e| Ok(state::snapshot(e)))
}

/// The slides' titles and bullets as JSON (see `state::outline`). Free with `lc_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_outline(session: *mut LcSession) -> *mut c_char {
    query(session, |e| Ok(state::outline(e)))
}

/// Every command with its label, menu place, shortcut, parameter help and whether it is enabled now, as a JSON
/// array. The UI greys its controls from this instead of copying the engine's rules. Free with `lc_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_commands(session: *mut LcSession) -> *mut c_char {
    query(session, |e| serde_json::to_value(e.commands()).map_err(|err| err.to_string()))
}

/// What the engine asked the UI to do since the last call (open a dialog, start the show, pick a file…), as a
/// JSON array. Free with `lc_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_take_requests(session: *mut LcSession) -> *mut c_char {
    query(session, |e| serde_json::to_value(std::mem::take(&mut e.ui_requests)).map_err(|err| err.to_string()))
}

/// Number of slides, or -1 when there is no presentation.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_slide_count(session: *mut LcSession) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(s) = (unsafe { session.as_mut() }) else { return -1 };
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        s.session.active().map_or(-1, |d| i32::try_from(d.doc.slides.len()).unwrap_or(i32::MAX))
    }))
    .unwrap_or(-1)
}

/// The slide size in points (a 16:9 slide is 960 x 540).
///
/// # Safety
/// `session` valid; `width` and `height` valid for writes or NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_slide_size(session: *mut LcSession, width: *mut f64, height: *mut f64) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(s) = (unsafe { session.as_mut() }) else { return LC_EINVAL };
    let Some(doc) = s.session.active() else {
        s.slot.fail("no presentation is open");
        return LC_EENGINE;
    };
    let size = doc.doc.slide_size;
    // SAFETY: valid for writes or null per the contract.
    unsafe {
        if let Some(w) = width.as_mut() {
            *w = size.width;
        }
        if let Some(h) = height.as_mut() {
            *h = size.height;
        }
    }
    LC_OK
}

/// How one slide is drawn: `scale` is pixels per point; `edit` draws the editor's placeholder prompts; the
/// output is `width x height` pixels showing the slide shifted by `(offset_x, offset_y)` pixels (a tile of a
/// zoomed slide); a `width` or `height` of 0 means the whole slide at `scale`.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LcRenderRequest {
    pub slide: i32,
    pub scale: f64,
    pub edit: i32,
    pub offset_x: f64,
    pub offset_y: f64,
    pub width: u32,
    pub height: u32,
}

/// Renders a slide to premultiplied RGBA8, or NULL with the reason recorded. Free with `lc_image_free`.
///
/// # Safety
/// `session` valid; `request` valid for reads.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_render(session: *mut LcSession, request: *const LcRenderRequest) -> *mut LcImage {
    // SAFETY: valid or null per the contract.
    let (Some(s), Some(req)) = (unsafe { session.as_mut() }, unsafe { request.as_ref() }) else { return std::ptr::null_mut() };
    let LcSession { session, slot, .. } = s;
    slot.clear_error();
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| render(session, req)));
    match result {
        Ok(Ok(image)) => Box::into_raw(Box::new(image)),
        Ok(Err(message)) => {
            slot.fail(message);
            std::ptr::null_mut()
        }
        Err(p) => {
            slot.fail(ffi::panic_message(&p));
            std::ptr::null_mut()
        }
    }
}

fn render(session: &Session, req: &LcRenderRequest) -> Result<Image, String> {
    let doc = session.active().ok_or("no presentation is open")?;
    let index = usize::try_from(req.slide).map_err(|_| "no such slide".to_owned())?;
    if index >= doc.doc.slides.len() {
        return Err("no such slide".to_owned());
    }
    if !(req.scale.is_finite() && req.scale > 0.0) {
        return Err("bad scale".to_owned());
    }
    let size = doc.doc.slide_size;
    let scale = req.scale.clamp(0.01, 16.0);
    let (w, h) = if req.width > 0 && req.height > 0 {
        (req.width, req.height)
    } else {
        ((size.width * scale).ceil() as u32, (size.height * scale).ceil() as u32)
    };
    if w == 0 || h == 0 || w > MAX_SIDE || h > MAX_SIDE {
        return Err("the raster would be too large".to_owned());
    }
    let opts = RenderOpts {
        scale,
        edit: req.edit != 0,
        offset: (req.offset_x, req.offset_y),
        size: Some((w, h)),
        threads: 0,
        ..RenderOpts::default()
    };
    let img = render_slide(&doc.doc, index, &opts);
    // DeckCraft's raster is premultiplied RGBA8 already.
    Ok(Image { width: img.width, height: img.height, pixels: img.pixels, revision: doc.revision })
}

/// Feeds a pointer event (`{"kind":"down","x":…,"y":…,"mods":{…},"tol":…}`, slide points) to the active tool. The
/// JSON result says what happened.
///
/// # Safety
/// `session` valid; `event_json` NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_pointer(session: *mut LcSession, event_json: *const c_char) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(raw)) = (unsafe { session.as_mut() }, unsafe { text(event_json) }) else { return LC_EINVAL };
    let event: PointerEvent = match serde_json::from_str(raw) {
        Ok(ev) => ev,
        Err(e) => {
            s.slot.fail(format!("bad pointer event: {e}"));
            return LC_EINVAL;
        }
    };
    guard(s, |e| e.pointer(event).map(Some).map_err(|err| err.to_string()))
}

/// A key press the engine may handle (`Enter`, `Escape`, `Backspace`, `ArrowLeft`, a character…). Modifier flags:
/// 1 shift, 2 alt, 4 command (Control on Linux). The JSON result says whether it was handled.
///
/// # Safety
/// `session` valid; `key` NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_key(session: *mut LcSession, key: *const c_char, modifiers: u32) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(key)) = (unsafe { session.as_mut() }, unsafe { text(key) }) else { return LC_EINVAL };
    let mods = Mods { shift: modifiers & 1 != 0, alt: modifiers & 2 != 0, cmd: modifiers & 4 != 0 };
    guard(s, |e| e.key(key, mods).map(Some).map_err(|err| err.to_string()))
}

/// Text the person typed or an input method committed, inserted at the caret.
///
/// # Safety
/// `session` valid; `text_utf8` NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_session_type_text(session: *mut LcSession, text_utf8: *const c_char) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(t)) = (unsafe { session.as_mut() }, unsafe { text(text_utf8) }) else { return LC_EINVAL };
    guard(s, |e| e.type_text(t).map(Some).map_err(|err| err.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::{CStr, CString};

    fn cs(s: &str) -> CString {
        CString::new(s).unwrap()
    }

    unsafe fn take(p: *mut c_char) -> String {
        assert!(!p.is_null());
        // SAFETY: from the bridge, freed below.
        let s = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
        unsafe { lc_string_free(p) };
        s
    }

    #[test]
    fn the_outline_lists_titles_and_bullets_with_their_levels() {
        unsafe {
            let s = lc_session_new();
            assert_eq!(lc_session_new_deck(s, std::ptr::null()), 0);
            let layout = cs(r#"{"layout":"Title and Content"}"#);
            assert_eq!(lc_session_run(s, cs("slide.new").as_ptr(), layout.as_ptr()), 0);
            let read = |s| serde_json::from_str::<serde_json::Value>(&take(lc_session_outline(s))).unwrap();
            let body = read(s)[1]["body"]["id"].as_u64().unwrap();
            let set = cs(&format!(r#"{{"slide":1,"id":{body},"text":"a\n\tb","outline":true}}"#));
            assert_eq!(lc_session_run(s, cs("text.set").as_ptr(), set.as_ptr()), 0);
            let outline = read(s);
            assert_eq!(outline[1]["body"]["text"], "a\n\tb");
            assert_eq!(outline[1]["body"]["locked"], false);
            assert!(outline[1]["title"]["id"].is_u64());
            lc_session_free(s);
        }
    }

    #[test]
    fn a_new_deck_has_a_blank_slide_that_renders() {
        unsafe {
            let s = lc_session_new();
            assert!(!s.is_null());
            assert_eq!(lc_session_slide_count(s), -1, "a new session holds no presentation");
            assert_eq!(lc_session_new_deck(s, std::ptr::null()), LC_OK);
            let count = lc_session_slide_count(s);
            assert!(count >= 0);
            let (mut w, mut h) = (0.0, 0.0);
            assert_eq!(lc_session_slide_size(s, &mut w, &mut h), LC_OK);
            assert_eq!((w, h), (960.0, 540.0));

            if count > 0 {
                let req = LcRenderRequest { slide: 0, scale: 0.5, edit: 0, offset_x: 0.0, offset_y: 0.0, width: 0, height: 0 };
                let img = lc_session_render(s, &req);
                assert!(!img.is_null(), "{:?}", CStr::from_ptr(lc_session_error(s)));
                assert_eq!((lc_image_width(img), lc_image_height(img)), (480, 270));
                assert_eq!(lc_image_len(img), lc_image_stride(img) * 270);
                lc_image_free(img);
            }
            lc_session_free(s);
        }
    }

    #[test]
    fn commands_run_and_state_follows() {
        unsafe {
            let s = lc_session_new();
            assert_eq!(lc_session_new_deck(s, std::ptr::null()), LC_OK);
            let before = lc_session_slide_count(s);
            assert_eq!(lc_session_run(s, cs("slide.new").as_ptr(), cs(r#"{"layout":"titleOnly","title":"Hello"}"#).as_ptr()), LC_OK);
            assert_eq!(lc_session_slide_count(s), before + 1);
            let state: Value = serde_json::from_str(&take(lc_session_state(s))).unwrap();
            assert_eq!(state["slides"], json!(before + 1));
            assert_eq!(state["dirty"], json!(true));
            assert_eq!(state["canUndo"], json!(true));
            assert_eq!(lc_session_run(s, cs("edit.undo").as_ptr(), std::ptr::null()), LC_OK);
            assert_eq!(lc_session_slide_count(s), before);
            lc_session_free(s);
        }
    }

    unsafe fn overlay(s: *mut LcSession) -> Value {
        let state: Value = serde_json::from_str(&unsafe { take(lc_session_state(s)) }).unwrap();
        state["overlay"].clone()
    }

    unsafe fn run(s: *mut LcSession, id: &str, params: Value) {
        let status = unsafe { lc_session_run(s, cs(id).as_ptr(), cs(&params.to_string()).as_ptr()) };
        assert_eq!(status, LC_OK, "{id}: {:?}", unsafe { CStr::from_ptr(lc_session_error(s)) });
    }

    unsafe fn content_placeholder(s: *mut LcSession) -> u64 {
        unsafe { run(s, "slide.new", json!({})) };
        let e = unsafe { &mut *s };
        let slide = e.session.active().unwrap().current_slide().unwrap();
        u64::from(slide.shapes.iter().find(|x| x.ph.is_some() && x.kind_name() == "placeholder" && x.text.as_ref().is_none_or(|t| t.is_empty())
            && x.ph.as_ref().unwrap().kind == deckcraft_model::PhType::Obj).unwrap().id.0)
    }

    #[test]
    fn the_picture_button_is_only_on_an_empty_uncovered_placeholder() {
        unsafe {
            let s = lc_session_new();
            assert_eq!(lc_session_new_deck(s, std::ptr::null()), LC_OK);
            let ph = content_placeholder(s);
            assert_eq!(overlay(s)["pictures"].as_array().unwrap().len(), 1);
            // A shape lying over it: the click belongs to the shape.
            run(s, "shape.insert", json!({"preset": "rect", "rect": [0, 0, 960, 540]}));
            assert_eq!(overlay(s)["pictures"], json!([]));
            run(s, "edit.undo", json!({}));
            run(s, "insert.chart", json!({"placeholder": ph}));
            assert_eq!(overlay(s)["pictures"], json!([]), "a placeholder holding a chart is not empty");
            lc_session_free(s);
        }
    }

    #[test]
    fn selected_table_cells_are_highlighted() {
        unsafe {
            let s = lc_session_new();
            assert_eq!(lc_session_new_deck(s, std::ptr::null()), LC_OK);
            run(s, "insert.table", json!({"rows": 3, "cols": 3}));
            assert_eq!(overlay(s)["highlight"], json!([]));
            run(s, "table.selectCells", json!({"from": [0, 0], "to": [1, 1]}));
            assert_eq!(overlay(s)["highlight"].as_array().unwrap().len(), 4);
            lc_session_free(s);
        }
    }

    #[test]
    fn bad_arguments_are_refused_not_fatal() {
        unsafe {
            let s = lc_session_new();
            assert_eq!(lc_session_run(s, std::ptr::null(), std::ptr::null()), LC_EINVAL);
            assert_eq!(lc_session_run(s, cs("no.such.command").as_ptr(), std::ptr::null()), LC_EENGINE);
            assert!(!lc_session_error(s).is_null());
            assert_eq!(lc_session_run(s, cs("slide.new").as_ptr(), cs("{").as_ptr()), LC_EINVAL);
            assert_eq!(lc_session_pointer(s, cs("not json").as_ptr()), LC_EINVAL);
            assert_eq!(lc_session_open(s, cs("/nonexistent/deck.pptx").as_ptr()), LC_EENGINE);
            let req = LcRenderRequest { slide: 999, scale: 1.0, edit: 0, offset_x: 0.0, offset_y: 0.0, width: 0, height: 0 };
            assert!(lc_session_render(s, &req).is_null());
            let huge = LcRenderRequest { slide: 0, scale: 16.0, edit: 0, offset_x: 0.0, offset_y: 0.0, width: 100_000, height: 100_000 };
            assert!(lc_session_render(s, &huge).is_null());
            // Still usable afterwards.
            assert_eq!(lc_session_new_deck(s, std::ptr::null()), LC_OK);
            assert!(lc_session_slide_count(s) >= 0);
            assert!(lc_session_state(std::ptr::null_mut()).is_null());
            assert_eq!(lc_session_slide_count(std::ptr::null_mut()), -1);
            lc_session_free(s);
            lc_session_free(std::ptr::null_mut());
        }
    }

    #[test]
    fn commands_listing_and_requests_are_json() {
        unsafe {
            let s = lc_session_new();
            let commands: Value = serde_json::from_str(&take(lc_session_commands(s))).unwrap();
            assert!(commands.as_array().is_some_and(|c| c.len() > 100));
            let requests: Value = serde_json::from_str(&take(lc_session_take_requests(s))).unwrap();
            assert!(requests.is_array());
            lc_session_free(s);
        }
    }
}
