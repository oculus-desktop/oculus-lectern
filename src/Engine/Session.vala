/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Async facade over the Rust engine (vapi/lectern-engine.vapi).
//
// The engine session is not thread-safe, and laying out and rasterising a slide can take long enough to freeze
// the UI. So one dedicated worker thread creates, uses and frees the engine session; every other thread talks
// to it through a job queue and gets results back on the main loop.
public class Lectern.Engine.Session : OculusCraft.EngineSession {
    /** The outcome of opening, creating or running something. */
    public class Result : Object {
        public bool ok { get; set; }
        public string? error { get; set; }
        /** The command's JSON result, or null. */
        public string? result { get; set; }
        /** State after the call, whether it worked or not. */
        public Json.Object? state { get; set; }
    }

    /** The slide size in points (a 16:9 slide is 960 x 540). */
    public struct SlideSize {
        public double width;
        public double height;
    }

    private delegate void JobFunc (LecternEngine.Session handle);

    /** The engine handle, wrapped so the worker can own and free it on its own thread. */
    private class Handle : Object {
        public LecternEngine.Session engine = new LecternEngine.Session ();
    }

    public Session () {
        base ("lectern-engine", create_handle);
    }

    // Static, so it holds no reference to the session: a lambda here would capture `this` before it exists.
    private static Object create_handle () {
        var handle = new Handle ();
        // Comments are signed with the user's name, as in other office apps.
        var name = Environment.get_real_name ();
        handle.engine.set_author (name != "Unknown" ? name : Environment.get_user_name ());
        return handle;
    }

    private async void on_engine (owned JobFunc func) {
        yield run_on_worker ((handle) => func (((Handle) handle).engine));
    }

    private static Json.Object? read_state (LecternEngine.Session handle) {
        var node = parse (handle.get_state ());
        return node != null && node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
    }

    private static Result collect (LecternEngine.Session handle, int status) {
        var result = new Result () { ok = status == LecternEngine.Status.OK };
        if (result.ok) {
            result.result = handle.result ();
        } else {
            result.error = handle.error () ?? "unknown error";
        }
        result.state = read_state (handle);
        return result;
    }

    /** Opens a presentation, replacing the current one. On failure the previous one is kept. */
    public async Result open (string path) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.open (path));
        });
        return result;
    }

    /** Replaces the presentation with a new untitled one; `params_json` is `file.new`'s, or null for a blank deck. */
    public async Result new_deck (string? params_json = null) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.new_deck (params_json));
        });
        return result;
    }

    /** Runs an engine command, e.g. execute ("slide.new", "{\"layout\":\"titleOnly\"}"). Commands run in order. */
    public async Result execute (string command, string? params_json = null) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.run (command, params_json));
        });
        return result;
    }

    /** Feeds a pointer event, in slide points: `kind` is down, drag, up, move, doubleClick, tripleClick or contextClick. */
    public async Result pointer (string kind, double x, double y, bool shift, bool alt, bool cmd, double tolerance) {
        Result? result = null;
        var event = "{\"kind\":\"%s\",\"x\":%s,\"y\":%s,\"mods\":{\"shift\":%s,\"alt\":%s,\"cmd\":%s},\"tol\":%s}".printf (
            kind, number (x), number (y), shift ? "true" : "false", alt ? "true" : "false", cmd ? "true" : "false", number (tolerance));
        yield on_engine ((handle) => {
            result = collect (handle, handle.pointer (event));
        });
        return result;
    }

    /** A key the engine may handle (`Enter`, `Escape`, `Backspace`, `Delete`, `ArrowLeft`, a character…). */
    public async Result key (string name, bool shift, bool alt, bool cmd) {
        Result? result = null;
        var modifiers = (shift ? 1 : 0) | (alt ? 2 : 0) | (cmd ? 4 : 0);
        yield on_engine ((handle) => {
            result = collect (handle, handle.key (name, modifiers));
        });
        return result;
    }

    /** Text typed or committed by an input method, inserted at the caret. */
    public async Result type_text (string text) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.type_text (text));
        });
        return result;
    }

    // Locale-independent: JSON needs a dot, whatever the language.
    private static string number (double value) {
        var buffer = new char[40];
        return value.to_str (buffer);
    }

    /** Every slide's title and bullets, for the outline view (see the bridge's `state::outline`). */
    public async Json.Array? outline () {
        Json.Array? slides = null;
        yield on_engine ((handle) => {
            var node = parse (handle.outline ());
            if (node != null && node.get_node_type () == Json.NodeType.ARRAY) {
                slides = node.get_array ();
            }
        });
        return slides;
    }

    /** What a slide says, for the notes pane and for finding text. */
    public class SlideText : Object {
        public string title { get; set; default = ""; }
        /** The text of every shape on the slide, one per line. */
        public string body { get; set; default = ""; }
        public string notes { get; set; default = ""; }
    }

    /** How a slide is entered in the show, and when it moves on by itself. */
    public class SlideTransition : Object {
        public string kind { get; set; default = "none"; }
        public string option { get; set; default = ""; }
        public uint duration_ms { get; set; default = 0; }
        public bool advance_on_click { get; set; default = true; }
        /** Milliseconds after which the show moves on by itself; 0 for never. */
        public uint advance_after_ms { get; set; default = 0; }
    }

    /** The transition of every slide (`slide.inspect` per slide). */
    public async SlideTransition[] slide_transitions () {
        SlideTransition[] list = {};
        yield on_engine ((handle) => {
            var count = int.max (0, handle.slide_count ());
            for (int i = 0; i < count; i++) {
                var t = new SlideTransition ();
                if (handle.run ("slide.inspect", "{\"index\":%d}".printf (i)) == LecternEngine.Status.OK) {
                    var node = parse (handle.result ());
                    if (node != null && node.get_node_type () == Json.NodeType.OBJECT && node.get_object ().has_member ("transition")) {
                        var raw = node.get_object ().get_member ("transition");
                        if (raw.get_node_type () == Json.NodeType.OBJECT) {
                            var o = raw.get_object ();
                            t.kind = o.has_member ("kind") ? o.get_string_member ("kind") : "none";
                            t.option = o.has_member ("option") ? o.get_string_member ("option") : "";
                            t.duration_ms = o.has_member ("durationMs") ? (uint) o.get_int_member ("durationMs") : 0;
                            t.advance_on_click = !o.has_member ("advanceOnClick") || o.get_boolean_member ("advanceOnClick");
                            t.advance_after_ms = o.has_member ("advanceAfterMs") && !o.get_null_member ("advanceAfterMs")
                                ? (uint) o.get_int_member ("advanceAfterMs") : 0;
                        }
                    }
                }
                list += t;
            }
        });
        return list;
    }

    /** An audio or video clip on a slide, written to a file a media pipeline can open. */
    public class MediaInfo : Object {
        /** The shape the clip sits in. */
        public int64 shape { get; set; }
        public bool video { get; set; }
        public string path { get; set; default = ""; }
        /** The address of a video that is only linked (an online one); empty for an embedded clip. */
        public string link { get; set; default = ""; }
        /** x, y, width, height in slide points. */
        public double x { get; set; }
        public double y { get; set; }
        public double width { get; set; }
        public double height { get; set; }
        public bool autoplay { get; set; }
        public bool loop { get; set; }
        public bool rewind { get; set; }
        public double volume { get; set; }
        public uint trim_start { get; set; }
        public uint trim_end { get; set; }
    }

    /** The clips of slide `index`, their bytes written under `dir`. */
    public async MediaInfo[] slide_media (int index, string dir) {
        MediaInfo[] clips = {};
        yield on_engine ((handle) => {
            if (handle.show_media (index, dir) != LecternEngine.Status.OK) {
                return;
            }
            var node = parse (handle.result ());
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                return;
            }
            node.get_array ().foreach_element ((a, i, e) => {
                var o = e.get_object ();
                var box = o.get_array_member ("box");
                clips += new MediaInfo () {
                    shape = o.get_int_member ("shape"),
                    video = o.get_boolean_member ("video"), path = o.get_string_member ("path"),
                    link = o.get_string_member ("link"),
                    x = box.get_double_element (0), y = box.get_double_element (1),
                    width = box.get_double_element (2), height = box.get_double_element (3),
                    autoplay = o.get_boolean_member ("autoplay"), loop = o.get_boolean_member ("loop"),
                    rewind = o.get_boolean_member ("rewind"), volume = o.get_double_member ("volume"),
                    trim_start = (uint) o.get_int_member ("trimStart"), trim_end = (uint) o.get_int_member ("trimEnd")
                };
            });
        });
        return clips;
    }

    /** What the show should do after a click, key or the end of a step. */
    public class ShowStep : Object {
        /** none, playStep, finishStep, stepBack, slide, end or exit. */
        public string action { get; set; default = "none"; }
        /** The step or slide the action is about. */
        public int n { get; set; }
        public int slide { get; set; }
        public int step { get; set; }
        /** Click steps the slide has. */
        public int steps { get; set; }
        public bool playing { get; set; }
        /** Seconds the playing step lasts. */
        public double duration { get; set; }
        /** For a click: none, animated, show, open or exit. */
        public string click { get; set; default = "show"; }
        public string url { get; set; default = ""; }
        /** A triggered animation is running. */
        public bool triggers { get; set; }
    }

    private static ShowStep read_step (string? json) {
        var step = new ShowStep ();
        var node = parse (json);
        if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
            var o = node.get_object ();
            if (o.has_member ("click")) {
                step.click = o.get_string_member ("click");
            }
            if (o.has_member ("url")) {
                step.url = o.get_string_member ("url");
            }
            step.triggers = o.has_member ("playing") && o.get_boolean_member ("playing") && !o.has_member ("duration");
            if (o.has_member ("action")) {
                step.action = o.get_string_member ("action");
                step.n = (int) o.get_int_member ("n");
                step.slide = (int) o.get_int_member ("slide");
                step.step = (int) o.get_int_member ("step");
                step.steps = (int) o.get_int_member ("steps");
                step.playing = o.get_boolean_member ("playing");
                step.duration = o.get_double_member ("duration");
                step.triggers = false;
            }
        }
        return step;
    }

    /** A click at a slide point `now` seconds into the show. Null when the engine refused. */
    public async ShowStep? show_click (double x, double y, double now) {
        ShowStep? step = null;
        yield on_engine ((handle) => {
            if (handle.show_click (x, y, now) == LecternEngine.Status.OK) {
                step = read_step (handle.result ());
            }
        });
        return step;
    }

    /** A media effect an animation step sets off: `shape` plays, pauses or stops its clip. */
    public class MediaCue : Object {
        public int64 shape { get; set; }
        /** play, pause or stop. */
        public string action { get; set; default = ""; }
    }

    /** The media effects of click step `step` that start after `from` and by `to` seconds into it. */
    public async MediaCue[] show_cues (int step, double from, double to) {
        MediaCue[] cues = {};
        yield on_engine ((handle) => {
            if (handle.show_cues (step, from, to) != LecternEngine.Status.OK) {
                return;
            }
            var node = parse (handle.result ());
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT || !node.get_object ().has_member ("cues")) {
                return;
            }
            var array = node.get_object ().get_array_member ("cues");
            for (int i = 0; i < array.get_length (); i++) {
                var o = array.get_object_element (i);
                cues += new MediaCue () { shape = o.get_int_member ("shape"), action = o.get_string_member ("action") };
            }
        });
        return cues;
    }

    /** Advances triggered animations; true while one still runs. */
    public async bool show_tick (double now) {
        var running = false;
        yield on_engine ((handle) => {
            if (handle.show_tick (now) == LecternEngine.Status.OK) {
                running = read_step (handle.result ()).triggers;
            }
        });
        return running;
    }

    /** Runs a show command: begin, next, prev, step-done, goto (with `argument`) or end. Null when it failed. */
    public async ShowStep? show_command (string which, int argument = 0) {
        ShowStep? step = null;
        yield on_engine ((handle) => {
            int status;
            switch (which) {
                case "begin": status = handle.show_begin (argument); break;
                case "next": status = handle.show_next (); break;
                case "prev": status = handle.show_prev (); break;
                case "step-done": status = handle.show_step_done (); break;
                case "goto": status = handle.show_goto (argument); break;
                default: status = handle.show_end (); break;
            }
            if (status != LecternEngine.Status.OK) {
                return;
            }
            step = new ShowStep ();
            if (which == "end") {
                step.action = "end";
                return;
            }
            var node = parse (handle.result ());
            if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
                var o = node.get_object ();
                step.action = o.get_string_member ("action");
                step.n = (int) o.get_int_member ("n");
                step.slide = (int) o.get_int_member ("slide");
                step.step = (int) o.get_int_member ("step");
                step.steps = (int) o.get_int_member ("steps");
                step.playing = o.get_boolean_member ("playing");
                step.duration = o.get_double_member ("duration");
            }
        });
        return step;
    }

    /** The show's current slide as it looks `time` seconds into the step that plays. Null on error. */
    public async OculusCraft.Rendered? show_render (double scale, double time) {
        OculusCraft.Rendered? rendered = null;
        yield on_engine ((handle) => {
            var image = handle.show_render (LecternEngine.ShowRequest () { scale = scale, time = time });
            if (image == null) {
                return;
            }
            unowned uint8[] pixels = (uint8[]) image.pixels ();
            pixels.length = (int) image.len ();
            rendered = new OculusCraft.Rendered () {
                texture = OculusCraft.Raster.texture (pixels, (int) image.width (), (int) image.height (), image.stride ()),
                revision = image.revision ()
            };
        });
        return rendered;
    }

    /** The text of every slide. Runs `slide.inspect` for each; the engine answers from its own model. */
    public async SlideText[] slide_texts () {
        SlideText[] texts = {};
        yield on_engine ((handle) => {
            var count = int.max (0, handle.slide_count ());
            for (int i = 0; i < count; i++) {
                var info = new SlideText ();
                if (handle.run ("slide.inspect", "{\"index\":%d}".printf (i)) == LecternEngine.Status.OK) {
                    var node = parse (handle.result ());
                    if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
                        var o = node.get_object ();
                        info.notes = o.has_member ("notes") && !o.get_null_member ("notes") ? o.get_string_member ("notes") : "";
                        var lines = new StringBuilder ();
                        gather_text (o.get_member ("shapes"), lines);
                        info.body = lines.str;
                        info.title = first_line (info.body);
                    }
                }
                texts += info;
            }
        });
        return texts;
    }

    private static string first_line (string text) {
        var lines = text.split ("\n");
        return lines.length > 0 ? lines[0] : "";
    }

    // Walks the shapes' JSON for the strings under "text", wherever they sit (groups, tables, cells).
    private static void gather_text (Json.Node? node, StringBuilder into) {
        if (node == null) {
            return;
        }
        if (node.get_node_type () == Json.NodeType.ARRAY) {
            node.get_array ().foreach_element ((array, index, element) => gather_text (element, into));
        } else if (node.get_node_type () == Json.NodeType.OBJECT) {
            var o = node.get_object ();
            o.foreach_member ((object, name, member) => {
                if (name == "text" && member.get_node_type () == Json.NodeType.VALUE && member.get_value_type () == typeof (string)) {
                    var text = member.get_string ().strip ();
                    if (text != "") {
                        into.append (text);
                        into.append_c ('\n');
                    }
                } else {
                    gather_text (member, into);
                }
            });
        }
    }

    /** The slide size in points. */
    public async SlideSize slide_size () {
        var size = SlideSize () { width = 960, height = 540 };
        yield on_engine ((handle) => {
            double w, h;
            if (handle.slide_size (out w, out h) == LecternEngine.Status.OK) {
                size.width = w;
                size.height = h;
            }
        });
        return size;
    }

    /**
     * Renders a slide. `scale` is device pixels per point (zoom times display scale). Returns null if cancelled
     * before the worker reached it, or on error. A `width` and `height` above 0 render that many pixels of the
     * slide shifted by (`offset_x`, `offset_y`), a tile of a zoomed slide.
     */
    public async OculusCraft.Rendered? render (int slide, double scale, bool edit = false, Cancellable? cancellable = null,
                                               double offset_x = 0, double offset_y = 0, uint width = 0, uint height = 0) {
        OculusCraft.Rendered? rendered = null;
        yield on_engine ((handle) => {
            if (cancellable == null || !cancellable.is_cancelled ()) {
                rendered = rasterise (handle, slide, scale, edit, offset_x, offset_y, width, height);
            }
        });
        return rendered;
    }

    // Runs on the worker thread. GdkTexture is immutable and thread-safe, so it is built here and the main
    // thread only has to hand it to a widget.
    private static OculusCraft.Rendered? rasterise (LecternEngine.Session handle, int slide, double scale, bool edit,
                                                    double offset_x, double offset_y, uint width, uint height) {
        var request = LecternEngine.RenderRequest () {
            slide = slide, scale = scale, edit = edit ? 1 : 0,
            offset_x = offset_x, offset_y = offset_y, width = width, height = height
        };
        var image = handle.render (request);
        if (image == null) {
            return null;
        }
        unowned uint8[] pixels = (uint8[]) image.pixels ();
        pixels.length = (int) image.len ();
        var texture = OculusCraft.Raster.texture (pixels, (int) image.width (), (int) image.height (), image.stride ());
        return new OculusCraft.Rendered () { texture = texture, revision = image.revision () };
    }
}
