//! The slide show through the C ABI: DeckCraft's own show state (click steps, hidden slides, animations) kept
//! beside the session, and frames of the current slide drawn with the animation state of the moment.
//!
//! The host asks `lc_show_next` / `lc_show_prev` what a click or key does, runs the answer (switch slide, play
//! an animation step, finish it), and asks `lc_show_render` for a frame while a step plays.

use std::ffi::c_char;

use deckcraft_anim::{ShowAction, ShowState, Timeline};
use deckcraft_model::{Presentation, ShapeId};
use deckcraft_render::{ParaState, RenderOpts, ShapeState, render_slide};
use serde_json::{Value, json};

use crate::{Image, LC_EINVAL, LcImage, LcSession, MAX_SIDE, ffi};

/// A show in progress: where it is and the timeline of the slide it is on.
pub struct Run {
    state: ShowState,
    timeline: Option<(usize, Timeline)>,
}

impl Run {
    fn timeline(&mut self, pres: &Presentation) -> &Timeline {
        let slide = self.state.slide;
        if self.timeline.as_ref().is_none_or(|(i, _)| *i != slide) {
            self.timeline = Some((slide, ShowState::timeline(pres, slide)));
        }
        match &self.timeline {
            Some((_, t)) => t,
            // Unreachable: set just above. A fresh empty timeline keeps this total.
            None => {
                static EMPTY: std::sync::OnceLock<Timeline> = std::sync::OnceLock::new();
                EMPTY.get_or_init(Timeline::default)
            }
        }
    }

    /// Where the show is now, and what the host should do about `action`.
    fn describe(&mut self, pres: &Presentation, action: ShowAction) -> Value {
        let (name, n) = match action {
            ShowAction::None => ("none", 0),
            ShowAction::PlayStep(n) => ("playStep", n),
            ShowAction::FinishStep(n) => ("finishStep", n),
            ShowAction::StepBack(n) => ("stepBack", n),
            ShowAction::Slide(n) => ("slide", n),
            ShowAction::End => ("end", 0),
            ShowAction::Exit => ("exit", 0),
        };
        let step = self.state.step;
        let playing = self.state.playing;
        let duration = if playing { self.timeline(pres).step_duration(step) } else { 0.0 };
        json!({
            "action": name,
            "n": n,
            "slide": self.state.slide,
            "step": step,
            "steps": ShowState::steps(pres, self.state.slide),
            "playing": playing,
            "ended": self.state.ended,
            "duration": duration,
        })
    }
}

/// Runs `f` on the show and the open presentation, recording its JSON result.
fn with_show(session: *mut LcSession, f: impl FnOnce(&mut Option<Run>, &Presentation) -> Result<Value, String>) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(LcSession { session, slot, show }) = (unsafe { session.as_mut() }) else { return LC_EINVAL };
    slot.guard(|| {
        let doc = session.active().ok_or("no presentation is open")?;
        f(show, &doc.doc).map(Some)
    })
}

fn running<'a>(show: &'a mut Option<Run>) -> Result<&'a mut Run, String> {
    show.as_mut().ok_or_else(|| "no slide show is running".to_owned())
}

/// Starts a show at slide `start` (hidden slides are allowed here, as for "from this slide").
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_begin(session: *mut LcSession, start: i32) -> i32 {
    with_show(session, |show, pres| {
        let index = usize::try_from(start).unwrap_or(0);
        let mut run = Run { state: ShowState::start_at(pres, index), timeline: None };
        let info = run.describe(pres, ShowAction::Slide(run.state.slide));
        *show = Some(run);
        Ok(info)
    })
}

/// Ends the show.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_end(session: *mut LcSession) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(s) = (unsafe { session.as_mut() }) else { return LC_EINVAL };
    s.show = None;
    ffi::OK
}

/// What a click, Right or Space does: finish the step that plays, else play the next step, else move to the next
/// slide. The JSON result says which (`action`) and where the show is.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_next(session: *mut LcSession) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        let action = run.state.next(pres);
        Ok(run.describe(pres, action))
    })
}

/// What Left or Backspace does: undo the last step, else go to the previous slide.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_prev(session: *mut LcSession) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        let action = run.state.prev(pres);
        Ok(run.describe(pres, action))
    })
}

/// The playing step reached the end of its time.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_step_done(session: *mut LcSession) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        let action = run.state.step_done(pres);
        Ok(run.describe(pres, action))
    })
}

/// Jumps to slide `index`.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_goto(session: *mut LcSession, index: i32) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        let action = run.state.goto(pres, usize::try_from(index).unwrap_or(0));
        Ok(run.describe(pres, action))
    })
}

/// A click at slide point `(x, y)`, `now` seconds on the host's show clock: a shape's own action or a text
/// link acts, a shape that starts an animation starts it, anything else is "next". The JSON result has
/// `click` (none|animated|show|open|exit), `url` for open, `playing` (a triggered animation runs, so frames
/// must be drawn until `lc_show_tick` says otherwise) and, for show, the fields of `lc_show_next`.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_click(session: *mut LcSession, x: f64, y: f64, now: f64) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        if run.state.ended {
            return Ok(json!({"click": "none"}));
        }
        let slide = run.state.slide;
        let placed = deckcraft_render::place_slide(pres, slide);
        let (step, t) = (run.state.step, 0.0);
        let (plays, stamps) = (run.state.trigger_plays(), run.state.trigger_stamps());
        let tl = run.timeline(pres).clone();
        let inside = |r: &deckcraft_geom::Rect| r.x0 <= x && x <= r.x1 && r.y0 <= y && y <= r.y1;
        let shown = |id: ShapeId| {
            let a = tl.state_ordered(id, None, step, t, &plays, &stamps);
            a.visible && a.opacity > 0.0
        };
        let hits: Vec<deckcraft_anim::HitShape> = placed
            .shapes
            .iter()
            .map(|s| deckcraft_anim::HitShape {
                id: s.id,
                parent: s.parent,
                is_group: s.is_group,
                link: s.link.as_ref().map(|l| l.action.clone()),
                under_pointer: inside(&s.rect),
            })
            .collect();
        // A hyperlink in text acts when its shape is shown.
        let text = placed.links.iter().rev().find(|l| l.text && inside(&l.rect) && shown(l.shape));
        let click = match text {
            Some(l) => run.state.follow(pres, &l.link.action, None).into(),
            None => run.state.click(pres, &tl, &hits, &shown, now, None),
        };
        let mut out = match click {
            deckcraft_anim::Click::None => json!({"click": "none"}),
            deckcraft_anim::Click::Animated => json!({"click": "animated"}),
            deckcraft_anim::Click::Exit => json!({"click": "exit"}),
            deckcraft_anim::Click::Open(url) => json!({"click": "open", "url": url}),
            deckcraft_anim::Click::Show(action) => {
                let mut v = run.describe(pres, action);
                v["click"] = json!("show");
                v
            }
        };
        out["playing"] = json!(run.state.trigger_playing());
        Ok(out)
    })
}

/// Advances the clock of triggered animations to `now` seconds; the JSON result says whether one still runs.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_tick(session: *mut LcSession, now: f64) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        let tl = run.timeline(pres).clone();
        run.state.tick(&tl, now);
        Ok(json!({"playing": run.state.trigger_playing()}))
    })
}

/// Media effects (Play, Pause, Stop) of click step `step` that start after `from` and by `to` seconds into it:
/// `{"cues": [{"shape", "action": play|pause|stop}]}`.
///
/// # Safety
/// `session` valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_cues(session: *mut LcSession, step: i32, from: f64, to: f64) -> i32 {
    with_show(session, |show, pres| {
        let run = running(show)?;
        let slide = run.state.slide;
        let cues = run.timeline(pres).media_cues(step.max(0) as usize, from, to);
        let list: Vec<Value> = cues
            .iter()
            .filter_map(|c| {
                let effect = pres.slides.get(slide)?.animations.get(c.anim)?.effect.clone();
                Some(json!({"shape": c.shape.0, "action": effect}))
            })
            .collect();
        Ok(json!({"cues": list}))
    })
}

/// A frame of the show's current slide: `scale` pixels per point, `time` seconds into the step that plays.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LcShowRequest {
    pub scale: f64,
    pub time: f64,
}

/// Draws the show's current slide as it looks now: animated shapes at their state for the current step and
/// `time`. NULL with the reason recorded on failure. Free with `lc_image_free`.
///
/// # Safety
/// `session` valid; `request` valid for reads.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_render(session: *mut LcSession, request: *const LcShowRequest) -> *mut LcImage {
    // SAFETY: valid or null per the contract.
    let (Some(LcSession { session, slot, show }), Some(req)) = (unsafe { session.as_mut() }, unsafe { request.as_ref() }) else {
        return std::ptr::null_mut();
    };
    slot.clear_error();
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| frame(session, show, req)));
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

fn frame(session: &deckcraft_engine::Session, show: &mut Option<Run>, req: &LcShowRequest) -> Result<Image, String> {
    let doc = session.active().ok_or("no presentation is open")?;
    let pres = &doc.doc;
    let run = running(show)?;
    if !(req.scale.is_finite() && req.scale > 0.0) {
        return Err("bad scale".to_owned());
    }
    let scale = req.scale.clamp(0.01, 16.0);
    let size = pres.slide_size;
    let (w, h) = ((size.width * scale).ceil() as u32, (size.height * scale).ceil() as u32);
    if w == 0 || h == 0 || w > MAX_SIDE || h > MAX_SIDE {
        return Err("the raster would be too large".to_owned());
    }
    let step = run.state.step;
    let slide = run.state.slide;
    let t = if run.state.playing && req.time.is_finite() { req.time.max(0.0) } else { 0.0 };
    let animate = !pres.show.without_animation;
    let (plays, stamps) = (run.state.trigger_plays(), run.state.trigger_stamps());
    let tl = run.timeline(pres);
    let state = |id: ShapeId| -> ShapeState {
        if !animate {
            return ShapeState::default();
        }
        let a = tl.state_ordered(id, None, step, t, &plays, &stamps);
        ShapeState {
            paras: tl.paragraph_targets(id).into_iter().map(|p| (p, ParaState::from(tl.state_ordered(id, Some(p), step, t, &plays, &stamps)))).collect(),
            ..ShapeState::from(a)
        }
    };
    let opts = RenderOpts { scale, size: Some((w, h)), threads: 0, state: Some(&state), ..RenderOpts::default() };
    let img = render_slide(pres, slide, &opts);
    Ok(Image { width: img.width, height: img.height, pixels: img.pixels, revision: doc.revision })
}

/// The audio and video clips of slide `index`, as JSON `[{shape, video, path, box:[x,y,w,h], autoplay, loop,
/// volume, trimStart, trimEnd, rewind, hideUntilPlayed, fullScreen}]`. Each clip's bytes are written under
/// `dir` (created if needed) so a media pipeline can open them; `path` is that file.
///
/// # Safety
/// `session` valid; `dir` a valid NUL-terminated path.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_show_media(session: *mut LcSession, index: i32, dir: *const c_char) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(LcSession { session, slot, .. }) = (unsafe { session.as_mut() }) else { return LC_EINVAL };
    // SAFETY: valid or null per the contract.
    let Some(dir) = (unsafe { dir.as_ref() }).and_then(|_| unsafe { std::ffi::CStr::from_ptr(dir) }.to_str().ok()) else {
        return LC_EINVAL;
    };
    slot.guard(|| {
        let doc = session.active().ok_or("no presentation is open")?;
        let slide = usize::try_from(index).ok().and_then(|i| doc.doc.slides.get(i)).ok_or("no such slide")?;
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
        let mut clips = Vec::new();
        for sh in &slide.shapes {
            let deckcraft_model::ShapeKind::Media(clip) = &sh.kind else { continue };
            let Some(item) = doc.doc.media(clip.media) else { continue };
            let ext = std::path::Path::new(&item.name).extension().and_then(|e| e.to_str()).unwrap_or("bin");
            let ext: String = ext.chars().filter(char::is_ascii_alphanumeric).collect();
            let path = std::path::Path::new(dir).join(format!("clip-{}-{}.{ext}", index, sh.id.0));
            // A linked video (an online one) has no bytes here; the show opens its address instead.
            let link = item.link.clone().filter(|_| item.data.is_empty()).unwrap_or_default();
            if link.is_empty() {
                std::fs::write(&path, item.data.as_slice()).map_err(|e| e.to_string())?;
            }
            let x = sh.xfrm.unwrap_or_default();
            clips.push(json!({
                "shape": sh.id.0, "video": clip.video, "path": path.to_string_lossy(), "link": link,
                "box": [x.x, x.y, x.w, x.h], "autoplay": clip.autoplay, "loop": clip.loop_play,
                "volume": clip.volume, "trimStart": clip.trim_start_ms, "trimEnd": clip.trim_end_ms,
                "rewind": clip.rewind, "hideUntilPlayed": clip.hide_while_not_playing, "fullScreen": clip.full_screen,
            }));
        }
        Ok(Some(Value::Array(clips)))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    unsafe fn text_of(p: *const c_char) -> String {
        // SAFETY: the caller passes a valid NUL-terminated string.
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }

    #[test]
    fn a_show_steps_through_the_slides_of_a_new_deck() {
        unsafe {
            let s = crate::lc_session_new();
            assert!(!s.is_null());
            assert_eq!(crate::lc_session_new_deck(s, std::ptr::null()), crate::LC_OK);
            let cmd = std::ffi::CString::new("slide.new").unwrap();
            assert_eq!(crate::lc_session_run(s, cmd.as_ptr(), std::ptr::null()), crate::LC_OK);
            assert_eq!(lc_show_begin(s, 0), crate::LC_OK);
            assert_eq!(lc_show_next(s), crate::LC_OK);
            let result: Value = serde_json::from_str(&text_of(crate::lc_session_result(s))).unwrap();
            assert_eq!(result["action"], "slide");
            assert_eq!(result["slide"], 1);
            let image = lc_show_render(s, &LcShowRequest { scale: 0.5, time: 0.0 });
            assert!(!image.is_null());
            crate::lc_image_free(image);
            assert_eq!(lc_show_next(s), crate::LC_OK);
            let result: Value = serde_json::from_str(&text_of(crate::lc_session_result(s))).unwrap();
            assert_eq!(result["action"], "end");
            assert_eq!(lc_show_end(s), crate::LC_OK);
            assert_ne!(lc_show_next(s), crate::LC_OK, "no show runs after it ended");
            crate::lc_session_free(s);
        }
    }

    /// Frame cost of an animated slide at 1080p and 4K: `LECTERN_BENCH=1 cargo test --release bench -- --nocapture`.
    #[test]
    fn bench_show_frames() {
        if std::env::var_os("LECTERN_BENCH").is_none() {
            return;
        }
        unsafe {
            let s = crate::lc_session_new();
            let path = std::ffi::CString::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../test/fixtures/deck.deckcraft")).unwrap();
            assert_eq!(crate::lc_session_open(s, path.as_ptr()), crate::LC_OK);
            let cmd = std::ffi::CString::new("animation.add").unwrap();
            let params = std::ffi::CString::new(r#"{"effect":"fly","class":"entrance","ids":[258]}"#).unwrap();
            assert_eq!(crate::lc_session_run(s, cmd.as_ptr(), params.as_ptr()), crate::LC_OK);
            assert_eq!(lc_show_begin(s, 0), crate::LC_OK);
            assert_eq!(lc_show_next(s), crate::LC_OK);
            for (label, scale) in [("1080p", 2.0), ("4K", 4.0)] {
                let start = std::time::Instant::now();
                let n = 20;
                for k in 0..n {
                    let image = lc_show_render(s, &LcShowRequest { scale, time: f64::from(k) * 0.05 });
                    assert!(!image.is_null());
                    crate::lc_image_free(image);
                }
                eprintln!("show frame {label}: {:.1} ms", start.elapsed().as_secs_f64() * 1000.0 / f64::from(n));
            }
            crate::lc_session_free(s);

            // A busy slide: a chart, a diagram and many text boxes.
            let s = crate::lc_session_new();
            assert_eq!(crate::lc_session_new_deck(s, std::ptr::null()), crate::LC_OK);
            let run = |c: &str, p: &str| {
                let c = std::ffi::CString::new(c).unwrap();
                let p = std::ffi::CString::new(p).unwrap();
                assert_eq!(crate::lc_session_run(s, c.as_ptr(), p.as_ptr()), crate::LC_OK, "{c:?}");
            };
            run("insert.chart", r#"{"type":"column","rect":[40,40,420,260]}"#);
            run("insert.smartArt", r#"{"kind":"cycle","items":["A","B","C","D","E","F"],"rect":[500,40,420,260]}"#);
            for i in 0..40 {
                let (x, y) = (40 + (i % 8) * 110, 320 + (i / 8) * 40);
                run("insert.textBox", &format!(r#"{{"text":"Item {i} with some longer text to lay out","rect":[{x},{y},105,36]}}"#));
            }
            assert_eq!(lc_show_begin(s, 0), crate::LC_OK);
            for (label, scale) in [("busy 1080p", 2.0), ("busy 4K", 4.0)] {
                let start = std::time::Instant::now();
                let n = 20;
                for _ in 0..n {
                    let image = lc_show_render(s, &LcShowRequest { scale, time: 0.0 });
                    assert!(!image.is_null());
                    crate::lc_image_free(image);
                }
                eprintln!("show frame {label}: {:.1} ms", start.elapsed().as_secs_f64() * 1000.0 / f64::from(n));
            }
            crate::lc_session_free(s);
        }
    }
}
