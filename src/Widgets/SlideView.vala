/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Shows one slide: the engine's raster, composited by GTK's renderer (GPU) as a scaled texture. Fitting the slide
// to the window or zooming re-scales the cached texture at once; a crisp re-render replaces it when it arrives, and
// the old picture stays up until then.
public class Lectern.SlideView : Gtk.Widget, OculusCraft.Zoomable {
    private const double MIN_ZOOM = 0.1;
    private const double MAX_ZOOM = 8.0;

    private Engine.Session session;
    private Gdk.Texture? texture = null;
    private uint64 texture_revision = 0;
    private double texture_scale = 0;
    private Cancellable? pending = null;
    private uint settle_id = 0;

    /** The slide shown, from 0. */
    public int slide { get; private set; default = 0; }
    public double slide_width { get; set; default = 960; }
    public double slide_height { get; set; default = 540; }
    /** 0 means fit the window; otherwise pixels per point, where 1.0 is 96 dpi at 100%. */
    private double zoom = 0;
    public int zoom_percent { get; private set; default = 100; }

    /** Draw selection handles and placeholder prompts (the editor), not just the slide. */
    public bool editing { get; set; default = true; }

    public signal void zoom_changed (int percent);
    /** An edit gesture or key reached the engine; `state` is the document state afterwards. */
    public signal void edited (Json.Object? state);

    private bool pressed = false;
    private Gtk.IMMulticontext input_method = new Gtk.IMMulticontext ();

    construct {
        hexpand = true;
        vexpand = true;
        add_css_class ("lectern-canvas");
        focusable = true;
        overflow = Gtk.Overflow.HIDDEN;

        var click = new Gtk.GestureClick () { button = Gdk.BUTTON_PRIMARY };
        click.pressed.connect ((n, x, y) => {
            grab_focus ();
            pressed = true;
            send_pointer (n >= 3 ? "tripleClick" : n == 2 ? "doubleClick" : "down", x, y, click.get_current_event_state ());
        });
        click.released.connect ((n, x, y) => {
            pressed = false;
            send_pointer ("up", x, y, click.get_current_event_state ());
        });
        add_controller (click);

        var secondary = new Gtk.GestureClick () { button = Gdk.BUTTON_SECONDARY };
        secondary.pressed.connect ((n, x, y) => {
            grab_focus ();
            send_pointer ("contextClick", x, y, secondary.get_current_event_state ());
        });
        add_controller (secondary);

        var motion = new Gtk.EventControllerMotion ();
        motion.motion.connect ((x, y) => {
            if (pressed) {
                send_pointer ("drag", x, y, motion.get_current_event_state ());
            }
        });
        add_controller (motion);

        var keys = new Gtk.EventControllerKey ();
        keys.set_im_context (input_method);
        keys.key_pressed.connect (on_key);
        add_controller (keys);
        input_method.commit.connect ((text) => {
            session.type_text.begin (text, (obj, res) => after_edit (session.type_text.end (res)));
        });
        notify["root"].connect (() => input_method.set_client_widget (this));
        notify["has-focus"].connect (() => {
            if (has_focus) {
                input_method.focus_in ();
            } else {
                input_method.focus_out ();
            }
        });
    }

    // Widget coordinates to slide points; the slide is centred, drawn at `effective_scale`.
    private void send_pointer (string kind, double x, double y, Gdk.ModifierType mods) {
        var scale = effective_scale ();
        var sx = (x - (get_width () - slide_width * scale) / 2) / scale;
        var sy = (y - (get_height () - slide_height * scale) / 2) / scale;
        session.pointer.begin (kind, sx, sy, (mods & Gdk.ModifierType.SHIFT_MASK) != 0, (mods & Gdk.ModifierType.ALT_MASK) != 0,
                               (mods & Gdk.ModifierType.CONTROL_MASK) != 0, 4.0 / scale,
                               (obj, res) => after_edit (session.pointer.end (res)));
    }

    /** Sends a pointer event at a point of the slide (points, not pixels), as the gestures do. For tests. */
    public async void pointer_at (string kind, double x, double y) {
        var result = yield session.pointer (kind, x, y, false, false, false, 4.0 / effective_scale ());
        after_edit (result);
    }

    private bool on_key (uint keyval, uint keycode, Gdk.ModifierType state) {
        string? name = null;
        switch (keyval) {
            case Gdk.Key.Return: case Gdk.Key.KP_Enter: name = "Enter"; break;
            case Gdk.Key.Escape: name = "Escape"; break;
            case Gdk.Key.BackSpace: name = "Backspace"; break;
            case Gdk.Key.Delete: name = "Delete"; break;
            case Gdk.Key.Left: name = "ArrowLeft"; break;
            case Gdk.Key.Right: name = "ArrowRight"; break;
            case Gdk.Key.Up: name = "ArrowUp"; break;
            case Gdk.Key.Down: name = "ArrowDown"; break;
            case Gdk.Key.Tab: name = "Tab"; break;
            default: break;
        }
        var cmd = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
        if (name == null && cmd) {
            var unicode = Gdk.keyval_to_unicode (Gdk.keyval_to_lower (keyval));
            if (unicode != 0) {
                name = ((unichar) unicode).to_string ();
            }
        }
        if (name == null) {
            return false;
        }
        session.key.begin (name, (state & Gdk.ModifierType.SHIFT_MASK) != 0, (state & Gdk.ModifierType.ALT_MASK) != 0, cmd,
                           (obj, res) => after_edit (session.key.end (res)));
        return true;
    }

    private void after_edit (Engine.Session.Result result) {
        edited (result.state);
        request_render ();
    }

    public SlideView (Engine.Session session) {
        this.session = session;
    }

    /** Pixels per point right now. */
    private double effective_scale () {
        if (zoom > 0) {
            return zoom;
        }
        var margin = 24.0;
        var avail_w = double.max (1, get_width () - margin * 2);
        var avail_h = double.max (1, get_height () - margin * 2);
        return double.min (avail_w / slide_width, avail_h / slide_height);
    }

    public void show_slide (int index) {
        slide = index;
        request_render ();
    }

    /** The document changed: draw the current slide again. */
    public void refresh () {
        request_render ();
    }

    public void zoom_in () {
        set_zoom (effective_scale () * 1.25);
    }

    public void zoom_out () {
        set_zoom (effective_scale () / 1.25);
    }

    public void zoom_reset () {
        zoom = 0;
        update_percent ();
        queue_draw ();
        schedule_render ();
    }

    private void set_zoom (double scale) {
        zoom = scale.clamp (MIN_ZOOM, MAX_ZOOM);
        update_percent ();
        queue_draw ();
        schedule_render ();
    }

    private void update_percent () {
        // Fit shows as the fraction of a 96-dpi slide it fills.
        zoom_percent = (int) Math.round (effective_scale () * 100.0 / (96.0 / 72.0));
        zoom_changed (zoom_percent);
    }

    // A pinch or key repeat asks for many zooms; wait for it to settle before rendering again.
    private void schedule_render () {
        if (settle_id != 0) {
            Source.remove (settle_id);
        }
        settle_id = Timeout.add (120, () => {
            settle_id = 0;
            request_render ();
            return Source.REMOVE;
        });
    }

    private void request_render () {
        if (get_width () <= 0) {
            return;
        }
        if (pending != null) {
            pending.cancel ();
        }
        var cancellable = new Cancellable ();
        pending = cancellable;
        var scale = effective_scale () * scale_factor;
        var index = slide;
        render_async.begin (index, scale, cancellable);
    }

    private async void render_async (int index, double scale, Cancellable cancellable) {
        var rendered = yield session.render (index, scale, editing, cancellable);
        if (rendered == null || cancellable.is_cancelled ()) {
            return;
        }
        texture = rendered.texture;
        texture_revision = rendered.revision;
        texture_scale = scale;
        queue_draw ();
    }

    public override void size_allocate (int width, int height, int baseline) {
        base.size_allocate (width, height, baseline);
        update_percent ();
        schedule_render ();
    }

    public override void measure (Gtk.Orientation orientation, int for_size, out int minimum, out int natural,
                                  out int minimum_baseline, out int natural_baseline) {
        minimum = 200;
        natural = 600;
        minimum_baseline = -1;
        natural_baseline = -1;
    }

    public override void snapshot (Gtk.Snapshot snapshot) {
        var scale = effective_scale ();
        var w = (float) (slide_width * scale);
        var h = (float) (slide_height * scale);
        var x = (float) ((get_width () - w) / 2);
        var y = (float) ((get_height () - h) / 2);
        var bounds = Graphene.Rect ().init (Math.floorf (x), Math.floorf (y), Math.ceilf (w), Math.ceilf (h));

        // White paper first, so a slide that is still rendering is not a hole.
        snapshot.append_color ({ 1, 1, 1, 1 }, bounds);
        if (texture != null) {
            snapshot.append_scaled_texture (texture, Gsk.ScalingFilter.TRILINEAR, bounds);
        }
        // The slide's edge: a shadow like Quill's pages.
        var frame = Gsk.RoundedRect ().init_from_rect (bounds, 0);
        float[] widths = { 1, 1, 1, 1 };
        Gdk.RGBA[] colors = { { 0, 0, 0, 0.12f }, { 0, 0, 0, 0.12f }, { 0, 0, 0, 0.12f }, { 0, 0, 0, 0.12f } };
        snapshot.append_border (frame, widths, colors);
    }
}
