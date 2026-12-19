/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The slide show: a full-screen window that draws the engine's slide textures and fades between them. Both
// pictures are GPU textures composited by GTK (opacity per frame), so a transition costs no rasterising; the
// next slide is rendered while the current one is up, so advancing is instant.
public class Lectern.SlideShow : Gtk.Window {
    private const uint DEFAULT_MS = 500;

    /** What the pointer does during the show. */
    public enum Tool {
        POINTER,
        LASER,
        PEN,
        HIGHLIGHTER
    }

    // One ink stroke, its points as fractions of the slide so it survives a change of window size.
    private class Stroke : Object {
        public Tool tool;
        public Array<float?> xs = new Array<float?> ();
        public Array<float?> ys = new Array<float?> ();
    }

    private class Canvas : Gtk.Widget {
        public Tool tool = Tool.POINTER;
        public Gdk.RGBA pen_color = { 0.85f, 0.1f, 0.1f, 1 };
        /** Ink per slide, kept until the show ends. */
        public GenericArray<Stroke>[] ink;
        public int slide = 0;
        public Stroke? drawing = null;
        public double laser_x = -1;
        public double laser_y = -1;

        public Gdk.Texture? from = null;
        public Gdk.Texture? to = null;
        public double progress = 1.0;
        /** The clips of the slide on screen. */
        public GenericArray<MediaPlayer> players = new GenericArray<MediaPlayer> ();
        /** 0 slide, 1 black screen, 2 white screen, 3 the black screen after the last slide. */
        public int cover = 0;
        /** A message shown over the foot of the slide, or "". */
        public string notice = "";
        public double slide_width = 960;
        public double slide_height = 540;

        /** The effect and its option (a direction `l`, `r`, `u` or `d`, or `in` / `out`) for the change in progress. */
        public string kind = "fade";
        public string option = "";

        // White text on a dark band, centred across the screen at height `y`.
        private void draw_message (Gtk.Snapshot snapshot, string text, float y) {
            var layout = create_pango_layout (text);
            layout.set_width ((get_width () - 48) * Pango.SCALE);
            layout.set_alignment (Pango.Alignment.CENTER);
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            int width, height;
            layout.get_pixel_size (out width, out height);
            snapshot.append_color (Gdk.RGBA () { alpha = 0.8f }, Graphene.Rect ().init (0, y - 8, get_width (), height + 16));
            snapshot.save ();
            snapshot.translate (Graphene.Point () { x = 24, y = y });
            snapshot.append_layout (layout, Gdk.RGBA () { red = 1, green = 1, blue = 1, alpha = 1 });
            snapshot.restore ();
        }

        // The direction the new slide moves, as a unit step in x and y.
        private void direction (out float dx, out float dy) {
            dx = 0;
            dy = 0;
            switch (option) {
                case "l": dx = -1; break;
                case "r": dx = 1; break;
                case "u": dy = -1; break;
                case "d": dy = 1; break;
                default: dx = -1; break;
            }
        }

        public override void snapshot (Gtk.Snapshot snapshot) {
            var w = (float) get_width ();
            var h = (float) get_height ();
            var all = Graphene.Rect ().init (0, 0, w, h);
            snapshot.append_color (cover == 2 ? Gdk.RGBA () { red = 1, green = 1, blue = 1, alpha = 1 } : Gdk.RGBA () { alpha = 1 }, all);
            if (cover == 3) {
                draw_message (snapshot, _("End of slide show, click to exit."), 24);
            }
            if (cover != 0) {
                return;
            }
            var scale = double.min (w / slide_width, h / slide_height);
            var sw = (float) (slide_width * scale);
            var sh = (float) (slide_height * scale);
            var area = Graphene.Rect ().init ((w - sw) / 2, (h - sh) / 2, sw, sh);
            if (progress >= 1.0 || from == null) {
                if (to != null) {
                    snapshot.append_scaled_texture (to, Gsk.ScalingFilter.TRILINEAR, area);
                }
                draw_media (snapshot, area);
                draw_ink (snapshot, area);
                if (notice != "") {
                    draw_message (snapshot, notice, h - 56);
                }
                return;
            }
            var p = (float) progress;
            float dx, dy;
            direction (out dx, out dy);
            snapshot.push_clip (area);
            switch (kind) {
                case "push":
                    draw_at (snapshot, from, area, dx * p * sw, dy * p * sh);
                    draw_at (snapshot, to, area, dx * (p - 1) * sw, dy * (p - 1) * sh);
                    break;
                case "cover":
                    draw_at (snapshot, from, area, 0, 0);
                    draw_at (snapshot, to, area, dx * (p - 1) * sw, dy * (p - 1) * sh);
                    break;
                case "uncover":
                    draw_at (snapshot, to, area, 0, 0);
                    draw_at (snapshot, from, area, dx * p * sw, dy * p * sh);
                    break;
                case "wipe": {
                    draw_at (snapshot, from, area, 0, 0);
                    // The edge of the new slide travels in the direction of the option.
                    var cx = dx > 0 ? area.origin.x : dx < 0 ? area.origin.x + (1 - p) * sw : area.origin.x;
                    var cy = dy > 0 ? area.origin.y : dy < 0 ? area.origin.y + (1 - p) * sh : area.origin.y;
                    var cw = dx != 0 ? p * sw : sw;
                    var ch = dy != 0 ? p * sh : sh;
                    snapshot.push_clip (Graphene.Rect ().init (cx, cy, cw, ch));
                    draw_at (snapshot, to, area, 0, 0);
                    snapshot.pop ();
                    break;
                }
                case "zoom": {
                    draw_at (snapshot, from, area, 0, 0);
                    snapshot.push_opacity (p);
                    var s = option == "out" ? 1.5f - 0.5f * p : 0.5f + 0.5f * p;
                    snapshot.translate ({ area.origin.x + sw / 2, area.origin.y + sh / 2 });
                    snapshot.scale (s, s);
                    snapshot.translate ({ -(area.origin.x + sw / 2), -(area.origin.y + sh / 2) });
                    draw_at (snapshot, to, area, 0, 0);
                    snapshot.pop ();
                    break;
                }
                case "split":
                case "doors": {
                    draw_at (snapshot, from, area, 0, 0);
                    var vertical = option.has_prefix ("vert");
                    var inward = option.has_suffix ("In") || kind == "doors";
                    reveal_rects (snapshot, to, area, split_rects (area, vertical, inward, p));
                    break;
                }
                case "blinds":
                case "randomBar":
                case "comb": {
                    draw_at (snapshot, from, area, 0, 0);
                    var vertical = option == "vert";
                    var strips = new Graphene.Rect[16];
                    for (int i = 0; i < 16; i++) {
                        // Random Bars reveal strips in a shuffled order; the others all grow together.
                        var local = kind == "randomBar" ? ((float) ((i * 7 + 3) % 16) / 16f < p ? 1f : 0f) : p;
                        if (vertical) {
                            strips[i] = Graphene.Rect ().init (area.origin.x + i * sw / 16, area.origin.y, sw / 16 * local, sh);
                        } else {
                            strips[i] = Graphene.Rect ().init (area.origin.x, area.origin.y + i * sh / 16, sw, sh / 16 * local);
                        }
                    }
                    reveal_rects (snapshot, to, area, strips);
                    break;
                }
                case "checker":
                case "dissolve":
                case "honeycomb":
                case "glitter":
                case "shred":
                case "random": {
                    draw_at (snapshot, from, area, 0, 0);
                    var cells = new Graphene.Rect[0];
                    int cols = kind == "dissolve" ? 32 : 16;
                    int rows = kind == "dissolve" ? 18 : 9;
                    for (int r = 0; r < rows; r++) {
                        for (int c = 0; c < cols; c++) {
                            var order = kind == "checker" ? ((r + c) % 2 == 0 ? 0f : 0.5f) + 0.5f * (float) ((r * cols + c) % 7) / 14f
                                                          : (float) ((r * cols + c) * 73 % 101) / 101f;
                            var local = ((p * 1.15f) - order * 0.85f).clamp (0f, 1f);
                            if (local > 0 && kind == "checker") {
                                cells += Graphene.Rect ().init (area.origin.x + c * sw / cols, area.origin.y + r * sh / rows, sw / cols * local, sh / rows * local);
                            } else if (local > 0) {
                                cells += Graphene.Rect ().init (area.origin.x + c * sw / cols, area.origin.y + r * sh / rows, sw / cols, sh / rows);
                            }
                        }
                    }
                    reveal_rects (snapshot, to, area, cells);
                    break;
                }
                case "flash": {
                    draw_at (snapshot, p < 0.5f ? from : to, area, 0, 0);
                    snapshot.append_color ({ 1, 1, 1, (float) Math.sin (p * Math.PI) }, area);
                    break;
                }
                case "shape":
                case "clock": {
                    draw_at (snapshot, from, area, 0, 0);
                    var builder = new Gsk.PathBuilder ();
                    var cx = area.origin.x + sw / 2;
                    var cy = area.origin.y + sh / 2;
                    var reach = (float) Math.sqrt (sw * sw + sh * sh) / 2;
                    if (kind == "clock") {
                        // A wedge sweeping clockwise from the top.
                        builder.move_to (cx, cy);
                        var sweep = p * 2 * (float) Math.PI;
                        var steps = int.max (2, (int) (p * 64));
                        for (int i = 0; i <= steps; i++) {
                            var a = -(float) Math.PI / 2 + sweep * i / steps * (option == "counterClockwise" ? -1 : 1);
                            builder.line_to (cx + reach * 1.5f * (float) Math.cos (a), cy + reach * 1.5f * (float) Math.sin (a));
                        }
                        builder.close ();
                    } else if (option == "diamond") {
                        var d = reach * 1.2f * p;
                        builder.move_to (cx, cy - d);
                        builder.line_to (cx + d, cy);
                        builder.line_to (cx, cy + d);
                        builder.line_to (cx - d, cy);
                        builder.close ();
                    } else if (option == "plus") {
                        var d = reach * p;
                        builder.add_rect (Graphene.Rect ().init (cx - d, cy - d / 3, d * 2, d * 2 / 3));
                        builder.add_rect (Graphene.Rect ().init (cx - d / 3, cy - d, d * 2 / 3, d * 2));
                    } else {
                        builder.add_circle (Graphene.Point ().init (cx, cy), reach * (option == "out" ? 1 - p * 0.0f : 1f) * p);
                    }
                    snapshot.push_fill (builder.to_path (), Gsk.FillRule.WINDING);
                    draw_at (snapshot, to, area, 0, 0);
                    snapshot.pop ();
                    break;
                }
                default:
                    // Fade, and every effect without a GPU form here.
                    draw_at (snapshot, from, area, 0, 0);
                    snapshot.push_opacity (p);
                    draw_at (snapshot, to, area, 0, 0);
                    snapshot.pop ();
                    break;
            }
            snapshot.pop ();
        }

        // The new slide, drawn only inside `rects`.
        private void reveal_rects (Gtk.Snapshot snapshot, Gdk.Texture? texture, Graphene.Rect area, Graphene.Rect[] rects) {
            foreach (var rect in rects) {
                snapshot.push_clip (rect);
                draw_at (snapshot, texture, area, 0, 0);
                snapshot.pop ();
            }
        }

        // Two halves of the slide opening from the middle (outward) or closing in from the sides (inward).
        private Graphene.Rect[] split_rects (Graphene.Rect area, bool vertical, bool inward, float p) {
            var sw = area.size.width;
            var sh = area.size.height;
            if (vertical) {
                var half = sw / 2 * p;
                return inward ? new Graphene.Rect[] { Graphene.Rect ().init (area.origin.x, area.origin.y, half, sh),
                                                       Graphene.Rect ().init (area.origin.x + sw - half, area.origin.y, half, sh) }
                              : new Graphene.Rect[] { Graphene.Rect ().init (area.origin.x + sw / 2 - half, area.origin.y, half * 2, sh) };
            }
            var half_h = sh / 2 * p;
            return inward ? new Graphene.Rect[] { Graphene.Rect ().init (area.origin.x, area.origin.y, sw, half_h),
                                                   Graphene.Rect ().init (area.origin.x, area.origin.y + sh - half_h, sw, half_h) }
                          : new Graphene.Rect[] { Graphene.Rect ().init (area.origin.x, area.origin.y + sh / 2 - half_h, sw, half_h * 2) };
        }

        /** The slide point (points) under a widget point. */
        public void to_slide (double x, double y, out double px, out double py) {
            var scale = double.min (get_width () / slide_width, get_height () / slide_height);
            px = (x - (get_width () - slide_width * scale) / 2) / scale;
            py = (y - (get_height () - slide_height * scale) / 2) / scale;
        }

        /** The clip under a widget point, if any. */
        public MediaPlayer? player_at (double x, double y) {
            var scale = double.min (get_width () / slide_width, get_height () / slide_height);
            var ox = (get_width () - slide_width * scale) / 2;
            var oy = (get_height () - slide_height * scale) / 2;
            var px = (x - ox) / scale;
            var py = (y - oy) / scale;
            for (int i = 0; i < players.length; i++) {
                var info = players[i].info;
                if (px >= info.x && px <= info.x + info.width && py >= info.y && py <= info.y + info.height) {
                    return players[i];
                }
            }
            return null;
        }

        private void draw_media (Gtk.Snapshot snapshot, Graphene.Rect area) {
            var scale = (float) (area.size.width / slide_width);
            for (int i = 0; i < players.length; i++) {
                var player = players[i];
                if (player.paintable == null || !player.started) {
                    continue;
                }
                var info = player.info;
                snapshot.save ();
                snapshot.translate ({ area.origin.x + (float) info.x * scale, area.origin.y + (float) info.y * scale });
                player.paintable.snapshot (snapshot, info.width * scale, info.height * scale);
                snapshot.restore ();
            }
        }

        private void draw_ink (Gtk.Snapshot snapshot, Graphene.Rect area) {
            if (slide >= 0 && slide < ink.length && ink[slide] != null) {
                var strokes = ink[slide];
                for (int i = 0; i < strokes.length; i++) {
                    draw_stroke (snapshot, area, strokes[i]);
                }
            }
            if (tool == Tool.LASER && laser_x >= 0) {
                dot (snapshot, 15, { 1, 0.15f, 0.1f, 0.3f });
                dot (snapshot, 8, { 1, 0.1f, 0.05f, 1 });
            }
        }

        private void dot (Gtk.Snapshot snapshot, float radius, Gdk.RGBA color) {
            var box = Graphene.Rect ().init ((float) laser_x - radius, (float) laser_y - radius, radius * 2, radius * 2);
            snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (box, radius));
            snapshot.append_color (color, box);
            snapshot.pop ();
        }

        private void draw_stroke (Gtk.Snapshot snapshot, Graphene.Rect area, Stroke stroke) {
            if (stroke.xs.length < 1) {
                return;
            }
            var builder = new Gsk.PathBuilder ();
            builder.move_to (area.origin.x + stroke.xs.index (0) * area.size.width, area.origin.y + stroke.ys.index (0) * area.size.height);
            if (stroke.xs.length == 1) {
                builder.line_to (area.origin.x + stroke.xs.index (0) * area.size.width + 0.1f, area.origin.y + stroke.ys.index (0) * area.size.height);
            }
            for (uint i = 1; i < stroke.xs.length; i++) {
                builder.line_to (area.origin.x + stroke.xs.index (i) * area.size.width, area.origin.y + stroke.ys.index (i) * area.size.height);
            }
            var highlighter = stroke.tool == Tool.HIGHLIGHTER;
            var line = new Gsk.Stroke (highlighter ? area.size.height * 0.035f : area.size.height * 0.006f);
            line.set_line_cap (Gsk.LineCap.ROUND);
            line.set_line_join (Gsk.LineJoin.ROUND);
            snapshot.append_stroke (builder.to_path (), line,
                                    highlighter ? Gdk.RGBA () { red = 1, green = 0.9f, blue = 0.1f, alpha = 0.45f }
                                                : pen_color);
        }

        private void draw_at (Gtk.Snapshot snapshot, Gdk.Texture? texture, Graphene.Rect area, float x, float y) {
            if (texture == null) {
                return;
            }
            snapshot.save ();
            snapshot.translate ({ x, y });
            snapshot.append_scaled_texture (texture, Gsk.ScalingFilter.TRILINEAR, area);
            snapshot.restore ();
        }
    }

    private Engine.Session session;
    private Canvas canvas = new Canvas ();
    private Gtk.Application? host;
    private uint inhibit_cookie = 0;
    private Gdk.Texture?[] textures;
    private uint animation_id = 0;
    private int64 started = 0;
    private bool busy = false;
    private Engine.Session.SlideTransition[] transitions = {};
    private uint auto_id = 0;
    private uint duration = DEFAULT_MS;

    public int count { get; private set; }
    /** The slide on screen, from 0. */
    public int current { get; private set; }
    /** True once the first slide is drawn. */
    public bool ready { get; private set; default = false; }

    public signal void ended (int last_slide);
    /** The slide on screen changed (the fade may still be running). */
    public signal void changed (int index);
    /** Click steps the slide on screen has, and how many have been played (or are playing). */
    public int steps { get; private set; default = 0; }
    public int step { get; private set; default = 0; }
    /** The animation step changed (a click played one, or a new slide came up). */
    public signal void step_changed ();

    /** The picture of slide `index` at the show's resolution, for the presenter view's previews. */
    public async Gdk.Texture? texture_at (int index) {
        return yield texture_for (index);
    }

    public SlideShow (Gtk.Application application, Engine.Session session, int count, int start,
                      double slide_width, double slide_height) {
        Object (application: application, title: _("Slide Show"), decorated: false);
        this.host = application;
        this.session = session;
        this.count = count;
        this.current = start.clamp (0, count - 1);
        textures = new Gdk.Texture?[count];
        canvas.ink = new GenericArray<Stroke>[count];
        canvas.slide = current;
        var pen = Gdk.RGBA ();
        if (pen.parse (Application.settings.get_string ("pen-color"))) {
            canvas.pen_color = pen;
        }
        canvas.slide_width = slide_width;
        canvas.slide_height = slide_height;
        canvas.hexpand = canvas.vexpand = true;
        canvas.cursor = new Gdk.Cursor.from_name ("none", null);
        canvas.focusable = true;
        child = canvas;
        add_css_class ("lectern-show");

        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect (on_key);
        ((Gtk.Widget) this).add_controller (keys);

        var click = new Gtk.GestureClick () { button = Gdk.BUTTON_PRIMARY };
        click.pressed.connect ((n, x, y) => {
            if (canvas.tool == Tool.PEN || canvas.tool == Tool.HIGHLIGHTER) {
                begin_stroke (x, y);
            } else if (canvas.tool == Tool.POINTER) {
                var clip = canvas.player_at (x, y);
                if (clip != null && clip.info.link != "") {
                    open_link (clip.info.link);
                } else if (clip != null) {
                    clip.toggle ();
                } else {
                    double px, py;
                    canvas.to_slide (x, y, out px, out py);
                    click_slide.begin (px, py);
                }
            }
        });
        click.released.connect (() => canvas.drawing = null);
        var motion = new Gtk.EventControllerMotion ();
        motion.motion.connect ((x, y) => {
            if (canvas.tool == Tool.LASER) {
                canvas.laser_x = x;
                canvas.laser_y = y;
                canvas.queue_draw ();
            } else if (canvas.drawing != null) {
                extend_stroke (x, y);
            }
        });
        motion.leave.connect (() => {
            canvas.laser_x = -1;
            canvas.queue_draw ();
        });
        canvas.add_controller (motion);
        canvas.add_controller (click);
        var back = new Gtk.GestureClick () { button = Gdk.BUTTON_SECONDARY };
        back.pressed.connect (() => {
            if (canvas.tool == Tool.POINTER) {
                previous ();
            } else {
                set_tool (Tool.POINTER);
            }
        });
        canvas.add_controller (back);

        close_request.connect (() => {
            finish ();
            return false;
        });
    }

    public void start (Gdk.Monitor? monitor = null) {
        if (host != null) {
            inhibit_cookie = host.inhibit (this, Gtk.ApplicationInhibitFlags.IDLE | Gtk.ApplicationInhibitFlags.SUSPEND,
                                           _("Presenting"));
        }
        if (monitor != null) {
            fullscreen_on_monitor (monitor);
        } else {
            fullscreen ();
        }
        present ();
        canvas.grab_focus ();
        show_first.begin ();
    }

    private bool finished = false;

    private void finish () {
        if (finished) {
            return;
        }
        finished = true;
        stop_media ();
        remove_media_files ();
        session.show_command.begin ("end");
        if (auto_id != 0) {
            Source.remove (auto_id);
            auto_id = 0;
        }
        if (notice_id != 0) {
            Source.remove (notice_id);
            notice_id = 0;
        }
        if (animation_id != 0) {
            canvas.remove_tick_callback (animation_id);
            animation_id = 0;
        }
        if (inhibit_cookie != 0 && host != null) {
            host.uninhibit (inhibit_cookie);
            inhibit_cookie = 0;
        }
        ended (current);
    }

    private async void show_first () {
        // Wait for the window to have its full-screen size, so slides are drawn at the real resolution.
        for (int i = 0; i < 40 && canvas.get_width () < 32; i++) {
            yield wait (50);
        }
        transitions = yield session.slide_transitions ();
        var step = yield session.show_command ("begin", current);
        if (step != null && step.steps > 0) {
            yield draw_state ();
            ready = canvas.to != null;
        } else {
            var texture = yield texture_for (current);
            canvas.from = null;
            canvas.to = texture;
            canvas.progress = 1.0;
            ready = texture != null;
            canvas.queue_draw ();
        }
        prefetch (current + 1);
        schedule_advance ();
        start_media.begin (current);
        if (step != null && step.playing) {
            yield play_step (step.duration, step.n);
        }
    }

    private async void wait (uint ms) {
        Timeout.add (ms, () => {
            wait.callback ();
            return Source.REMOVE;
        });
        yield;
    }

    private async Gdk.Texture? texture_for (int index) {
        if (index < 0 || index >= count) {
            return null;
        }
        if (textures[index] != null) {
            return textures[index];
        }
        var scale = double.min (canvas.get_width () / canvas.slide_width, canvas.get_height () / canvas.slide_height)
            * scale_factor;
        var rendered = yield session.render (index, double.max (scale, 0.1));
        if (rendered != null) {
            textures[index] = rendered.texture;
        }
        return textures[index];
    }

    private void prefetch (int index) {
        texture_for.begin (index);
    }

    public void next () {
        navigate.begin ("next");
    }

    public void previous () {
        navigate.begin ("prev");
    }

    /** Jumps to slide `index`, fading from the one on screen. */
    public void go_to (int index) {
        navigate.begin ("goto", index);
    }

    // Each step that plays, and each move, bumps this, so a frame loop that is no longer wanted stops.
    private int serial = 0;

    // Asks DeckCraft's show state what the key or click does, and does it.
    private async void navigate (string which, int argument = 0) {
        // On the screen after the last slide, a step forward leaves the show and a step back returns to it.
        if (at_end) {
            if (which == "next") {
                close ();
                return;
            }
            canvas.cover = 0;
            canvas.queue_draw ();
        }
        if (busy) {
            return;
        }
        var step = yield session.show_command (which, argument);
        if (step != null) {
            yield apply (step);
        }
    }

    /** True on the black screen that follows the last slide. */
    public bool at_end { get { return canvas.cover == 3; } }

    /** The message over the slide (test access). */
    public string notice { get { return canvas.notice; } }

    private uint notice_id = 0;

    private void show_notice (string text) {
        canvas.notice = text;
        canvas.queue_draw ();
        if (notice_id != 0) {
            Source.remove (notice_id);
        }
        notice_id = Timeout.add (5000, () => {
            notice_id = 0;
            canvas.notice = "";
            canvas.queue_draw ();
            return Source.REMOVE;
        });
    }

    /** The clips of the slide on screen (test access). */
    public GenericArray<MediaPlayer> clips { get { return canvas.players; } }

    private string? media_folder = null;

    private int64 show_started = GLib.get_monotonic_time ();

    private double show_clock () {
        return (GLib.get_monotonic_time () - show_started) / 1000000.0;
    }

    /** A click at slide point `(px, py)`: a link or animation trigger acts, anything else advances. */
    public async void click_slide (double px, double py) {
        if (at_end) {
            close ();
            return;
        }
        if (busy) {
            return;
        }
        var step = yield session.show_click (px, py, show_clock ());
        if (step == null) {
            return;
        }
        switch (step.click) {
            case "show":
                yield apply (step);
                break;
            case "animated":
                yield play_triggers ();
                break;
            case "open":
                open_link (step.url);
                break;
            case "exit":
                close ();
                break;
            default:
                break;
        }
    }

    // Opens a linked page or video through the portal, and says so on screen when that can't be done.
    public void open_link (string url) {
        new Gtk.UriLauncher (url).launch.begin (this, null, (object, result) => {
            try {
                ((Gtk.UriLauncher) object).launch.end (result);
            } catch (Error e) {
                warning ("Could not open %s: %s", url, e.message);
                show_notice (_("Could not open the link: %s").printf (url));
            }
        });
    }

    // Frames of the slide while a click-triggered animation runs.
    private async void play_triggers () {
        var mine = ++serial;
        var running = true;
        while (running && mine == serial && !finished) {
            running = yield session.show_tick (show_clock ());
            var frame = yield session.show_render (render_scale (), 0);
            if (mine != serial) {
                return;
            }
            if (frame != null) {
                canvas.from = null;
                canvas.to = frame.texture;
                canvas.progress = 1.0;
                canvas.queue_draw ();
            }
        }
    }

    private string media_dir () {
        if (media_folder == null) {
            media_folder = Path.build_filename (Environment.get_user_cache_dir (), "lectern-show-" + Uuid.string_random ());
        }
        return media_folder;
    }

    // Deletes the clip files this show wrote.
    private void remove_media_files () {
        if (media_folder == null) {
            return;
        }
        try {
            var dir = Dir.open (media_folder);
            string? name;
            while ((name = dir.read_name ()) != null) {
                FileUtils.unlink (Path.build_filename (media_folder, name));
            }
            DirUtils.remove (media_folder);
        } catch (FileError e) {
            // Nothing was written.
        }
        media_folder = null;
    }

    // Stops the clips of the slide on screen.
    private void stop_media () {
        for (int i = 0; i < canvas.players.length; i++) {
            canvas.players[i].stop ();
        }
        canvas.players = new GenericArray<MediaPlayer> ();
    }

    // Loads the clips of slide `index` and starts those set to play by themselves.
    private async void start_media (int index) {
        var clips = yield session.slide_media (index, media_dir ());
        if (finished || index != current) {
            return;
        }
        foreach (var info in clips) {
            var player = new MediaPlayer (info);
            player.redraw.connect (() => canvas.queue_draw ());
            canvas.players.add (player);
            if (info.autoplay) {
                player.play ();
            }
        }
    }

    // Plays, pauses or stops the clip in the cue's shape.
    private void run_cue (Engine.Session.MediaCue cue) {
        for (int i = 0; i < canvas.players.length; i++) {
            var player = canvas.players[i];
            if (player.info.shape != cue.shape) {
                continue;
            }
            switch (cue.action) {
                case "play":
                    player.play ();
                    break;
                case "pause":
                    player.pause ();
                    break;
                case "stop":
                    player.stop ();
                    break;
                default:
                    break;
            }
        }
    }

    private async void apply (Engine.Session.ShowStep step) {
        serial++;
        if (step.action == "slide" || step.action == "playStep" || step.action == "finishStep" || step.action == "stepBack") {
            this.steps = step.steps;
            // `step.step` is the step being played; before any click nothing has played.
            this.step = step.action == "slide" ? 0 : (step.action == "stepBack" ? step.step : step.step + 1);
            step_changed ();
        }
        switch (step.action) {
            case "slide":
                yield enter (step);
                break;
            case "playStep":
                yield play_step (step.duration, step.n);
                break;
            case "finishStep":
            case "stepBack":
                yield draw_state ();
                break;
            case "end":
                // As in PowerPoint, the show ends on a black screen that says so.
                stop_media ();
                canvas.cover = 3;
                canvas.queue_draw ();
                break;
            case "exit":
                close ();
                break;
            default:
                break;
        }
    }

    private double render_scale () {
        return double.max (double.min (canvas.get_width () / canvas.slide_width, canvas.get_height () / canvas.slide_height)
                           * scale_factor, 0.1);
    }

    // The slide as the show state has it now (animated shapes hidden or placed for the step).
    private async void draw_state () {
        var frame = yield session.show_render (render_scale (), 0);
        if (frame != null) {
            canvas.from = null;
            canvas.to = frame.texture;
            canvas.progress = 1.0;
            canvas.queue_draw ();
        }
    }

    // Plays one animation step: frames of the slide at the steps's clock, until its time is up, then tells the
    // show state it is done (which may start an automatic step after it).
    private async void play_step (double seconds, int step_index) {
        var mine = serial;
        var started = GLib.get_monotonic_time ();
        var cued = -1.0;
        while (mine == serial) {
            var t = (GLib.get_monotonic_time () - started) / 1000000.0;
            var done = t >= seconds;
            // Play, Pause and Stop effects of the step act on the slide's clips as their time comes.
            var cues = yield session.show_cues (step_index, cued, double.min (t, seconds));
            cued = double.min (t, seconds);
            if (mine != serial) {
                return;
            }
            foreach (var cue in cues) {
                run_cue (cue);
            }
            var frame = yield session.show_render (render_scale (), double.min (t, seconds));
            if (mine != serial) {
                return;
            }
            if (frame != null) {
                canvas.from = null;
                canvas.to = frame.texture;
                canvas.progress = 1.0;
                canvas.queue_draw ();
            }
            if (done) {
                break;
            }
        }
        if (mine != serial) {
            return;
        }
        var step = yield session.show_command ("step-done");
        if (step != null && mine == serial) {
            yield apply (step);
        }
    }

    // Moves to the slide the show state is on, playing its transition.
    private async void enter (Engine.Session.ShowStep step) {
        var index = step.slide;
        if (index < 0 || index >= count) {
            return;
        }
        busy = true;
        stop_media ();
        var forward = index > current;
        Gdk.Texture? target;
        if (step.steps > 0) {
            var frame = yield session.show_render (render_scale (), 0);
            target = frame != null ? frame.texture : null;
        } else {
            target = yield texture_for (index);
        }
        if (target != null) {
            canvas.from = canvas.to;
            canvas.to = target;
            current = index;
            canvas.slide = index;
            canvas.drawing = null;
            changed (index);
            canvas.cover = 0;
            // Going forward plays the entered slide's own transition; stepping back just fades.
            var t = forward && index < transitions.length ? transitions[index] : null;
            canvas.kind = t != null ? t.kind : "fade";
            canvas.option = t != null ? t.option : "";
            duration = t != null && t.duration_ms > 0 ? t.duration_ms : forward ? DEFAULT_MS : 250;
            if (t != null && (t.kind == "none" || t.kind == "cut")) {
                duration = 1;
            }
            yield fade ();
            schedule_advance ();
            prefetch (index + 1);
            prefetch (index - 1);
        }
        busy = false;
        start_media.begin (current);
        // A first step set to start by itself runs as the slide arrives.
        if (target != null && step.playing) {
            yield play_step (step.duration, step.n);
        }
    }

    // A slide set to move on by itself does so after its time.
    private void schedule_advance () {
        if (auto_id != 0) {
            Source.remove (auto_id);
            auto_id = 0;
        }
        var next_index = current + 1;
        if (next_index < transitions.length && transitions[next_index].advance_after_ms > 0) {
            auto_id = Timeout.add (transitions[next_index].advance_after_ms, () => {
                auto_id = 0;
                next ();
                return Source.REMOVE;
            });
        }
    }

    private async void fade () {
        started = 0;
        canvas.progress = 0.0;
        SourceFunc resume = fade.callback;
        animation_id = canvas.add_tick_callback ((widget, clock) => {
            if (started == 0) {
                started = clock.get_frame_time ();
            }
            var t = (clock.get_frame_time () - started) / 1000.0 / duration;
            canvas.progress = t >= 1.0 ? 1.0 : t * t * (3 - 2 * t);
            canvas.queue_draw ();
            if (t >= 1.0) {
                animation_id = 0;
                Idle.add ((owned) resume);
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });
        yield;
    }

    // The digits of a slide number being typed, until Enter.
    private int typed_number = 0;

    /** Takes the digits of a slide number and the Enter that jumps to it; false for other keys. */
    public bool number_key (uint keyval) {
        var digit = -1;
        if (keyval >= Gdk.Key.@0 && keyval <= Gdk.Key.@9) {
            digit = (int) (keyval - Gdk.Key.@0);
        } else if (keyval >= Gdk.Key.KP_0 && keyval <= Gdk.Key.KP_9) {
            digit = (int) (keyval - Gdk.Key.KP_0);
        }
        if (digit >= 0) {
            typed_number = int.min (typed_number * 10 + digit, 100000);
            return true;
        }
        var number = typed_number;
        typed_number = 0;
        if (number > 0 && (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter)) {
            go_to (number.clamp (1, count) - 1);
            return true;
        }
        return false;
    }

    private bool on_key (uint keyval, uint keycode, Gdk.ModifierType state) {
        if ((state & Gdk.ModifierType.CONTROL_MASK) == 0 && number_key (keyval)) {
            return true;
        }
        if ((state & Gdk.ModifierType.CONTROL_MASK) != 0) {
            switch (keyval) {
                case Gdk.Key.l: set_tool (Tool.LASER); return true;
                case Gdk.Key.p: set_tool (Tool.PEN); return true;
                case Gdk.Key.h: set_tool (Tool.HIGHLIGHTER); return true;
                case Gdk.Key.a: set_tool (Tool.POINTER); return true;
                default: break;
            }
        }
        switch (keyval) {
            case Gdk.Key.e:
                clear_ink ();
                return true;
            case Gdk.Key.Escape:
                if (canvas.tool != Tool.POINTER) {
                    set_tool (Tool.POINTER);
                    return true;
                }
                close ();
                return true;
            case Gdk.Key.Right: case Gdk.Key.Down: case Gdk.Key.Page_Down: case Gdk.Key.space:
            case Gdk.Key.Return: case Gdk.Key.KP_Enter: case Gdk.Key.n:
                next ();
                return true;
            case Gdk.Key.Left: case Gdk.Key.Up: case Gdk.Key.Page_Up: case Gdk.Key.BackSpace: case Gdk.Key.p:
                previous ();
                return true;
            case Gdk.Key.Home:
                go_to (0);
                return true;
            case Gdk.Key.End:
                go_to (count - 1);
                return true;
            case Gdk.Key.b: case Gdk.Key.period:
                toggle_cover (1);
                return true;
            case Gdk.Key.w: case Gdk.Key.comma:
                toggle_cover (2);
                return true;
            case Gdk.Key.q:
                close ();
                return true;
            default:
                return false;
        }
    }

    private void toggle_cover (int kind) {
        canvas.cover = canvas.cover == kind ? 0 : kind;
        canvas.queue_draw ();
    }

    /** What the pointer does now. The laser and pen replace the cursor; Escape goes back to the pointer. */
    public Tool tool { get { return canvas.tool; } }

    public void set_tool (Tool tool) {
        canvas.tool = tool;
        canvas.drawing = null;
        canvas.laser_x = -1;
        canvas.cursor = new Gdk.Cursor.from_name (tool == Tool.PEN || tool == Tool.HIGHLIGHTER ? "crosshair" : "none", null);
        canvas.queue_draw ();
    }

    /** Wipes the ink from the slide on screen. */
    public void clear_ink () {
        if (current < canvas.ink.length) {
            canvas.ink[current] = null;
        }
        canvas.queue_draw ();
    }

    /** How many strokes the slide on screen has. */
    public uint stroke_count {
        get { return current < canvas.ink.length && canvas.ink[current] != null ? canvas.ink[current].length : 0; }
    }

    // Slide coordinates as fractions, so ink keeps its place when the window changes size.
    private bool to_fraction (double x, double y, out float fx, out float fy) {
        var w = (double) canvas.get_width ();
        var h = (double) canvas.get_height ();
        var scale = double.min (w / canvas.slide_width, h / canvas.slide_height);
        var sw = canvas.slide_width * scale;
        var sh = canvas.slide_height * scale;
        fx = (float) ((x - (w - sw) / 2) / sw);
        fy = (float) ((y - (h - sh) / 2) / sh);
        return fx >= 0 && fx <= 1 && fy >= 0 && fy <= 1;
    }

    /** Starts a stroke at a window position; used by the pointer and by tests. */
    public void begin_stroke (double x, double y) {
        float fx, fy;
        to_fraction (x, y, out fx, out fy);
        var stroke = new Stroke () { tool = canvas.tool };
        stroke.xs.append_val (fx);
        stroke.ys.append_val (fy);
        if (canvas.ink[current] == null) {
            canvas.ink[current] = new GenericArray<Stroke> ();
        }
        canvas.ink[current].add (stroke);
        canvas.drawing = stroke;
        canvas.queue_draw ();
    }

    public void extend_stroke (double x, double y) {
        if (canvas.drawing == null) {
            return;
        }
        float fx, fy;
        to_fraction (x, y, out fx, out fy);
        canvas.drawing.xs.append_val (fx);
        canvas.drawing.ys.append_val (fy);
        canvas.queue_draw ();
    }

    public void end_stroke () {
        canvas.drawing = null;
    }

    /** True while a black or white screen hides the slide. */
    public bool covered { get { return canvas.cover != 0; } }
}
