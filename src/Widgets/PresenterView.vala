/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The speaker's screen: the slide on show, the next one, the speaker notes, a timer and the time of day. It
// follows a SlideShow and steers it, so it can sit on the laptop while the audience sees the show on a projector.
public class Lectern.PresenterView : Gtk.Window {
    private SlideShow show;
    private Gtk.Picture current_picture = new Gtk.Picture () { content_fit = Gtk.ContentFit.CONTAIN, can_shrink = true };
    private Gtk.Picture next_picture = new Gtk.Picture () { content_fit = Gtk.ContentFit.CONTAIN, can_shrink = true };
    private Gtk.TextView notes_view = new Gtk.TextView () { editable = false, cursor_visible = false, wrap_mode = Gtk.WrapMode.WORD_CHAR,
                                                            left_margin = 12, right_margin = 12, top_margin = 8, bottom_margin = 8 };
    private Gtk.Label position_label = new Gtk.Label ("");
    private Gtk.Label timer_label = new Gtk.Label ("0:00") { halign = Gtk.Align.END };
    private Gtk.Label clock_label = new Gtk.Label ("") { halign = Gtk.Align.END };
    private Gtk.Label next_label = new Gtk.Label (_("Next")) { halign = Gtk.Align.START };
    private string[] notes;
    private int64 started;
    private uint tick_id = 0;

    public PresenterView (SlideShow show, string[] notes) {
        Object (title: _("Presenter View"), default_width: 1100, default_height: 700);
        this.show = show;
        this.notes = notes;
        started = GLib.get_monotonic_time ();

        var header = new Gtk.HeaderBar ();
        set_titlebar (header);

        var previous = new Gtk.Button.from_icon_name ("go-previous-symbolic") { tooltip_text = _("Previous Slide") };
        previous.update_property (Gtk.AccessibleProperty.LABEL, _("Previous Slide"), -1);
        previous.clicked.connect (() => show.previous ());
        var next = new Gtk.Button.from_icon_name ("go-next-symbolic") { tooltip_text = _("Next Slide") };
        next.update_property (Gtk.AccessibleProperty.LABEL, _("Next Slide"), -1);
        next.clicked.connect (() => show.next ());
        var steps = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        steps.add_css_class ("linked");
        steps.append (previous);
        steps.append (next);
        header.pack_start (steps);
        // The pointer tools: the same ones the show's keys give, one of them active at a time.
        var tools = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        tools.add_css_class ("linked");
        Gtk.ToggleButton? first = null;
        var buttons = new GenericArray<Gtk.ToggleButton> ();
        string[] names = { _("Pointer"), _("Laser Pointer"), _("Pen"), _("Highlighter") };
        string[] icons = { "input-mouse-symbolic", "lectern-laser-pointer-symbolic", "document-edit-symbolic", "format-text-highlight-symbolic" };
        SlideShow.Tool[] kinds = { SlideShow.Tool.POINTER, SlideShow.Tool.LASER, SlideShow.Tool.PEN, SlideShow.Tool.HIGHLIGHTER };
        for (int i = 0; i < kinds.length; i++) {
            var kind = kinds[i];
            var button = new Gtk.ToggleButton () { icon_name = icons[i], tooltip_text = names[i], active = i == 0 };
            button.update_property (Gtk.AccessibleProperty.LABEL, names[i], -1);
            if (first == null) {
                first = button;
            } else {
                button.group = first;
            }
            button.toggled.connect (() => {
                if (button.active) {
                    show.set_tool (kind);
                }
            });
            buttons.add (button);
            tools.append (button);
        }
        header.pack_start (tools);
        var clear = new Gtk.Button.from_icon_name ("edit-clear-all-symbolic") { tooltip_text = _("Erase All Ink on This Slide") };
        clear.update_property (Gtk.AccessibleProperty.LABEL, _("Erase All Ink on This Slide"), -1);
        clear.clicked.connect (() => show.clear_ink ());
        header.pack_start (clear);

        var end = new Gtk.Button.with_label (_("End Show"));
        end.add_css_class (Granite.CssClass.DESTRUCTIVE);
        end.clicked.connect (() => show.close ());
        header.pack_end (end);

        timer_label.add_css_class (Granite.CssClass.NUMERIC);
        timer_label.add_css_class ("title-1");
        timer_label.update_property (Gtk.AccessibleProperty.LABEL, _("Time elapsed"), -1);
        clock_label.add_css_class (Granite.CssClass.NUMERIC);
        clock_label.add_css_class (Granite.CssClass.DIM);
        position_label.add_css_class (Granite.CssClass.DIM);
        next_label.add_css_class (Granite.CssClass.DIM);

        current_picture.add_css_class ("lectern-slide");
        next_picture.add_css_class ("lectern-slide");
        current_picture.update_property (Gtk.AccessibleProperty.LABEL, _("Current slide"), -1);
        next_picture.update_property (Gtk.AccessibleProperty.LABEL, _("Next slide"), -1);
        current_picture.hexpand = current_picture.vexpand = true;

        var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { width_request = 300, margin_end = 12, margin_top = 12 };
        right.append (timer_label);
        right.append (clock_label);
        right.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) { margin_top = 6, margin_bottom = 6 });
        right.append (next_label);
        next_picture.height_request = 160;
        right.append (next_picture);
        right.append (position_label);

        var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) { margin_start = 12, margin_top = 12, vexpand = true };
        top.append (current_picture);
        top.append (right);

        notes_view.update_property (Gtk.AccessibleProperty.LABEL, _("Speaker Notes"), -1);
        notes_view.add_css_class ("lectern-presenter-notes");
        var notes_scroller = new Gtk.ScrolledWindow () { child = notes_view, min_content_height = 140 };
        notes_scroller.add_css_class (Granite.STYLE_CLASS_VIEW);

        var layout = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        layout.append (top);
        layout.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) { margin_top = 12 });
        layout.append (notes_scroller);
        child = layout;

        // The same keys steer from here.
        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((keyval) => {
            if (show.number_key (keyval)) {
                return true;
            }
            switch (keyval) {
                case Gdk.Key.Right: case Gdk.Key.Down: case Gdk.Key.Page_Down: case Gdk.Key.space: case Gdk.Key.Return:
                    show.next ();
                    return true;
                case Gdk.Key.Left: case Gdk.Key.Up: case Gdk.Key.Page_Up: case Gdk.Key.BackSpace:
                    show.previous ();
                    return true;
                case Gdk.Key.Escape:
                    show.close ();
                    return true;
                default:
                    return false;
            }
        });
        ((Gtk.Widget) this).add_controller (keys);

        show.changed.connect ((index) => update.begin (index));
        show.step_changed.connect (label_next);
        close_request.connect (() => {
            if (tick_id != 0) {
                Source.remove (tick_id);
                tick_id = 0;
            }
            show.close ();
            return false;
        });
        tick_id = Timeout.add_seconds (1, () => {
            update_clock ();
            return Source.CONTINUE;
        });
        update_clock ();
        update.begin (show.current);
    }

    private void update_clock () {
        var seconds = (GLib.get_monotonic_time () - started) / 1000000;
        timer_label.label = seconds >= 3600
            ? "%d:%02d:%02d".printf ((int) (seconds / 3600), (int) (seconds / 60 % 60), (int) (seconds % 60))
            : "%d:%02d".printf ((int) (seconds / 60), (int) (seconds % 60));
        clock_label.label = new DateTime.now_local ().format ("%H:%M");
    }

    // "Next" names what a click does: another animation on this slide, or the next slide.
    private void label_next () {
        if (show.step < show.steps) {
            next_label.label = _("Next: click %d of %d on this slide").printf (show.step + 1, show.steps);
        } else if (show.current + 1 < show.count) {
            next_label.label = _("Next");
        }
    }

    /** The text above the next-slide preview (test access). */
    public string next_text { get { return next_label.label; } }

    // Shows slide `index`, the one after it, and the notes.
    private async void update (int index) {
        position_label.label = _("Slide %d of %d").printf (index + 1, show.count);
        var text = index >= 0 && index < notes.length ? notes[index] : "";
        notes_view.buffer.text = text != "" ? text : _("No speaker notes for this slide.");
        if (text == "") {
            notes_view.add_css_class (Granite.CssClass.DIM);
        } else {
            notes_view.remove_css_class (Granite.CssClass.DIM);
        }
        current_picture.paintable = yield show.texture_at (index);
        if (index + 1 < show.count) {
            label_next ();
            next_picture.paintable = yield show.texture_at (index + 1);
        } else {
            next_label.label = _("End of show");
            next_picture.paintable = null;
        }
    }

    /** Which slide the presenter view shows, for tests. */
    public string position_text { get { return position_label.label; } }
    public string notes_text { owned get { return notes_view.buffer.text; } }
    public string timer_text { get { return timer_label.label; } }
}
