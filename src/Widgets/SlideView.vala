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
    /** A key, paste or cut may have added or removed slides. */
    public signal void structure_changed (Json.Object? state);

    /** Scrolling of a slide zoomed past the view; the window puts scroll bars on these. */
    public Gtk.Adjustment hadjustment { get; private set; default = new Gtk.Adjustment (0, 0, 0, 40, 100, 0); }
    public Gtk.Adjustment vadjustment { get; private set; default = new Gtk.Adjustment (0, 0, 0, 40, 100, 0); }
    // Offset of the slide from the centre, in widget pixels.
    private double pan_x = 0;
    private double pan_y = 0;
    private bool syncing_adjustments = false;
    private double[] tables = {};

    // Consecutive presses on one spot: 2 selects the word, 3 the paragraph.
    private int clicks = 0;
    private uint32 last_press = 0;
    private double last_press_x = 0;
    private double last_press_y = 0;

    static construct {
        set_accessible_role (Gtk.AccessibleRole.APPLICATION);
    }

    private Gtk.PopoverMenu context_menu;
    // Rows and columns, in the context menu of a table.
    private Menu table_menu = new Menu ();
    // What the last copy put on the system clipboard; pasting it back uses the engine's richer copy (shapes, not text).
    private string? copied_text = null;

    private bool pressed = false;
    private Gtk.IMMulticontext input_method = new Gtk.IMMulticontext ();

    construct {
        hexpand = true;
        vexpand = true;
        add_css_class ("lectern-canvas");
        focusable = true;
        overflow = Gtk.Overflow.HIDDEN;

        // One gesture for press, drag and release. A second or third press on the same spot is a double or triple
        // click and is sent as that alone, so a plain press never collapses the selection it makes.
        var press = new Gtk.GestureDrag () { button = Gdk.BUTTON_PRIMARY };
        press.drag_begin.connect ((x, y) => {
            grab_focus ();
            var spot = picture_spot_at (x, y);
            if (spot >= 0) {
                press.set_state (Gtk.EventSequenceState.CLAIMED);
                request_picture (spot);
                return;
            }
            var count = count_click (x, y, press.get_current_event_time ());
            var mods = press.get_current_event_state ();
            if (count > 1) {
                send_pointer (count == 2 ? "doubleClick" : "tripleClick", x, y, mods);
                return;
            }
            pressed = true;
            send_pointer ("down", x, y, mods);
        });
        press.drag_update.connect ((dx, dy) => {
            double x, y;
            if (pressed && press.get_start_point (out x, out y)) {
                queue_drag (x + dx, y + dy, press.get_current_event_state ());
            }
        });
        press.drag_end.connect ((dx, dy) => {
            double x, y;
            if (pressed && press.get_start_point (out x, out y)) {
                pressed = false;
                waiting_drag = false;
                send_pointer ("up", x + dx, y + dy, press.get_current_event_state ());
            }
        });
        add_controller (press);

        var motion = new Gtk.EventControllerMotion ();
        motion.motion.connect ((x, y) => {
            if (!pressed) {
                update_cursor (x, y);
            }
        });
        add_controller (motion);

        var menu = new Menu ();
        menu.append (_("Cut"), "win.cut");
        menu.append (_("Copy"), "win.copy");
        menu.append (_("Paste"), "win.paste");
        menu.append (_("Select All"), "win.select-all");
        var order = new Menu ();
        order.append (_("Insert Picture…"), "win.insert::picture");
        order.append (_("Insert Link…"), "win.link");
        menu.append_section (null, order);
        menu.append_section (null, table_menu);
        context_menu = new Gtk.PopoverMenu.from_model (menu) { has_arrow = false, halign = Gtk.Align.START };
        context_menu.set_parent (this);

        var secondary = new Gtk.GestureClick () { button = Gdk.BUTTON_SECONDARY };
        secondary.pressed.connect ((n, x, y) => {
            grab_focus ();
            // A right click on selected cells keeps them selected, for the menu to act on.
            if (table_at (x, y) && highlighted_at (x, y)) {
                open_context_menu (x, y);
                return;
            }
            // In a table the menu acts on a cell, so the caret goes to the one clicked first.
            if (table_at (x, y)) {
                send_pointer ("down", x, y, 0);
                send_pointer ("up", x, y, 0);
            }
            send_pointer ("contextClick", x, y, secondary.get_current_event_state ());
            open_context_menu (x, y);
        });
        add_controller (secondary);
        OculusCraft.Style.add_context_menu_keys (this, () => open_context_menu (get_width () / 2.0, get_height () / 2.0));

        var wheel = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.BOTH_AXES);
        wheel.scroll.connect ((dx, dy) => {
            var state = wheel.get_current_event_state ();
            if ((state & Gdk.ModifierType.CONTROL_MASK) == 0) {
                if ((state & Gdk.ModifierType.SHIFT_MASK) != 0 && dx == 0) {
                    return scroll_by (dy * 40, 0);
                }
                return scroll_by (dx * 40, dy * 40);
            }
            if (dy < 0) {
                zoom_in ();
            } else if (dy > 0) {
                zoom_out ();
            }
            return true;
        });
        add_controller (wheel);
        hadjustment.value_changed.connect (on_scrolled);
        vadjustment.value_changed.connect (on_scrolled);

        update_property (Gtk.AccessibleProperty.LABEL, _("Slide"),
                         Gtk.AccessibleProperty.DESCRIPTION, _("Tab selects the next object, Ctrl+Tab leaves the slide."), -1);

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

    // One drag event is in flight at a time; the latest position waits for it, so a fast pointer never queues up.
    private bool drag_busy = false;
    private bool waiting_drag = false;
    private double drag_x = 0;
    private double drag_y = 0;
    private Gdk.ModifierType drag_mods = 0;

    private void queue_drag (double x, double y, Gdk.ModifierType mods) {
        drag_x = x;
        drag_y = y;
        drag_mods = mods;
        if (drag_busy) {
            waiting_drag = true;
            return;
        }
        send_drag.begin ();
    }

    private async void send_drag () {
        drag_busy = true;
        do {
            waiting_drag = false;
            var scale = effective_scale ();
            double sx, sy;
            to_slide (drag_x, drag_y, out sx, out sy);
            var result = yield session.pointer ("drag", sx, sy, (drag_mods & Gdk.ModifierType.SHIFT_MASK) != 0,
                                                (drag_mods & Gdk.ModifierType.ALT_MASK) != 0,
                                                (drag_mods & Gdk.ModifierType.CONTROL_MASK) != 0, 4.0 / scale);
            after_edit (result);
        } while (waiting_drag && pressed);
        drag_busy = false;
    }

    private int count_click (double x, double y, uint32 time) {
        var settings = Gtk.Settings.get_default ();
        var near = settings.gtk_double_click_distance;
        var again = time - last_press <= settings.gtk_double_click_time
            && Math.fabs (x - last_press_x) <= near && Math.fabs (y - last_press_y) <= near;
        clicks = again ? clicks % 3 + 1 : 1;
        last_press = time;
        last_press_x = x;
        last_press_y = y;
        return clicks;
    }

    // The widget point of the slide's top left corner.
    private void origin (out double x, out double y) {
        var scale = effective_scale ();
        x = (get_width () - slide_width * scale) / 2 - pan_x;
        y = (get_height () - slide_height * scale) / 2 - pan_y;
    }

    private void to_slide (double x, double y, out double sx, out double sy) {
        var scale = effective_scale ();
        double ox, oy;
        origin (out ox, out oy);
        sx = (x - ox) / scale;
        sy = (y - oy) / scale;
    }

    private bool table_at (double x, double y) {
        double sx, sy;
        to_slide (x, y, out sx, out sy);
        for (int i = 0; i * 4 + 3 < tables.length; i++) {
            if (sx >= tables[i * 4] && sx <= tables[i * 4] + tables[i * 4 + 2]
                && sy >= tables[i * 4 + 1] && sy <= tables[i * 4 + 1] + tables[i * 4 + 3]) {
                return true;
            }
        }
        return false;
    }

    // Whether the point is in the selected text or table cells (by each quad's bounds).
    private bool highlighted_at (double x, double y) {
        double sx, sy;
        to_slide (x, y, out sx, out sy);
        for (int q = 0; q * 8 + 7 < highlight.length; q++) {
            double left = highlight[q * 8], right = left, top = highlight[q * 8 + 1], bottom = top;
            for (int c = 1; c < 4; c++) {
                left = double.min (left, highlight[q * 8 + c * 2]);
                right = double.max (right, highlight[q * 8 + c * 2]);
                top = double.min (top, highlight[q * 8 + c * 2 + 1]);
                bottom = double.max (bottom, highlight[q * 8 + c * 2 + 1]);
            }
            if (sx >= left && sx <= right && sy >= top && sy <= bottom) {
                return true;
            }
        }
        return false;
    }

    private const double PAN_MARGIN = 24;

    // How far the slide can move to either side of the centre.
    private double pan_limit (double slide_side, int view_side) {
        return double.max (0, (slide_side * effective_scale () + 2 * PAN_MARGIN - view_side) / 2);
    }

    private bool scroll_by (double dx, double dy) {
        var lx = pan_limit (slide_width, get_width ());
        var ly = pan_limit (slide_height, get_height ());
        if (lx == 0 && ly == 0) {
            return false;
        }
        pan_x = (pan_x + dx).clamp (-lx, lx);
        pan_y = (pan_y + dy).clamp (-ly, ly);
        update_adjustments ();
        queue_draw ();
        return true;
    }

    private void update_adjustments () {
        var lx = pan_limit (slide_width, get_width ());
        var ly = pan_limit (slide_height, get_height ());
        // Zoom to fit always shows the whole slide.
        if (zoom <= 0) {
            lx = ly = 0;
        }
        pan_x = pan_x.clamp (-lx, lx);
        pan_y = pan_y.clamp (-ly, ly);
        syncing_adjustments = true;
        hadjustment.configure (lx + pan_x, 0, get_width () + 2 * lx, 40, get_width (), get_width ());
        vadjustment.configure (ly + pan_y, 0, get_height () + 2 * ly, 40, get_height (), get_height ());
        syncing_adjustments = false;
    }

    private void on_scrolled () {
        if (syncing_adjustments) {
            return;
        }
        pan_x = hadjustment.value - (hadjustment.upper - hadjustment.page_size) / 2;
        pan_y = vadjustment.value - (vadjustment.upper - vadjustment.page_size) / 2;
        queue_draw ();
    }

    // Which empty placeholder's "add picture" button is at this widget point, or -1.
    private int picture_spot_at (double x, double y) {
        if (!editing) {
            return -1;
        }
        double sx, sy;
        to_slide (x, y, out sx, out sy);
        var reach = 24.0 / effective_scale ();
        for (int i = 0; i * 2 + 1 < picture_spots.length; i++) {
            if (Math.fabs (sx - picture_spots[i * 2]) <= reach && Math.fabs (sy - picture_spots[i * 2 + 1]) <= reach) {
                return i;
            }
        }
        return -1;
    }

    private void request_picture (int spot) {
        picture_requested (picture_spots[spot * 2], picture_spots[spot * 2 + 1]);
    }

    // The pointer shows what a drag would do: rotate, resize (by the handle's direction) or move.
    private void update_cursor (double x, double y) {
        if (picture_spot_at (x, y) >= 0) {
            set_cursor_from_name ("pointer");
            return;
        }
        double sx, sy;
        to_slide (x, y, out sx, out sy);
        var reach = 6.0 / effective_scale ();
        if (rotate_handle.length == 2 && Math.hypot (sx - rotate_handle[0], sy - rotate_handle[1]) <= reach) {
            set_cursor_from_name ("grab");
            return;
        }
        string[] names = { "nwse-resize", "ns-resize", "nesw-resize", "ew-resize" };
        for (int i = 0; i < selection_boxes.length[0]; i++) {
            double cx = 0, cy = 0;
            for (int c = 0; c < 4; c++) {
                cx += selection_boxes[i, c * 2] / 4;
                cy += selection_boxes[i, c * 2 + 1] / 4;
            }
            var inside = false;
            for (int c = 0; c < 4; c++) {
                var n = (c + 1) % 4;
                var ax = selection_boxes[i, c * 2];
                var ay = selection_boxes[i, c * 2 + 1];
                var bx = selection_boxes[i, n * 2];
                var by = selection_boxes[i, n * 2 + 1];
                double[] hx = { ax, (ax + bx) / 2 };
                double[] hy = { ay, (ay + by) / 2 };
                for (int k = 0; k < 2; k++) {
                    if (Math.hypot (sx - hx[k], sy - hy[k]) <= reach) {
                        var angle = Math.atan2 (hy[k] - cy, hx[k] - cx) * 180 / Math.PI;
                        // Eight directions, opposite ones sharing a cursor; east-west is index 3.
                        var sector = ((int) Math.round ((angle + 360) / 45)) % 4;
                        set_cursor_from_name (names[(sector + 3) % 4]);
                        return;
                    }
                }
                if ((ay > sy) != (by > sy) && sx < (bx - ax) * (sy - ay) / (by - ay) + ax) {
                    inside = !inside;
                }
            }
            if (inside) {
                set_cursor_from_name (caret_line.length > 0 ? "text" : "move");
                return;
            }
        }
        set_cursor_from_name (null);
    }

    // Widget coordinates to slide points; the slide is centred, drawn at `effective_scale`.
    private void send_pointer (string kind, double x, double y, Gdk.ModifierType mods) {
        var scale = effective_scale ();
        double sx, sy;
        to_slide (x, y, out sx, out sy);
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
            case Gdk.Key.Home: case Gdk.Key.KP_Home: name = "Home"; break;
            case Gdk.Key.End: case Gdk.Key.KP_End: name = "End"; break;
            default: break;
        }
        var cmd = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
        // Ctrl+Tab (and Ctrl+Shift+Tab) is the way out: Tab alone belongs to the slide, cycling its objects.
        if (cmd && (keyval == Gdk.Key.Tab || keyval == Gdk.Key.ISO_Left_Tab)) {
            leave (keyval == Gdk.Key.ISO_Left_Tab || (state & Gdk.ModifierType.SHIFT_MASK) != 0);
            return true;
        }
        if (keyval == Gdk.Key.ISO_Left_Tab) {
            name = "Tab";
        }
        if (keyval == Gdk.Key.Menu || (keyval == Gdk.Key.F10 && (state & Gdk.ModifierType.SHIFT_MASK) != 0)) {
            return false;
        }
        if (cmd) {
            switch (Gdk.keyval_to_lower (keyval)) {
                case Gdk.Key.c: copy.begin (false); return true;
                case Gdk.Key.x: copy.begin (true); return true;
                case Gdk.Key.v: paste.begin (); return true;
                default: break;
            }
        }
        if (name == null && cmd) {
            var unicode = Gdk.keyval_to_unicode (Gdk.keyval_to_lower (keyval));
            if (unicode != 0) {
                name = ((unichar) unicode).to_string ();
            }
        }
        if (name == null) {
            return false;
        }
        send_key.begin (name, (state & Gdk.ModifierType.SHIFT_MASK) != 0, (state & Gdk.ModifierType.ALT_MASK) != 0, cmd);
        return true;
    }

    /** Runs a key on the slide in the engine. */
    public async void send_key (string name, bool shift, bool alt, bool cmd) {
        var result = yield session.key (name, shift, alt, cmd);
        after_edit (result);
        // Ctrl+Enter after the last placeholder adds a slide.
        if (cmd && name == "Enter") {
            structure_changed (result.state);
        }
    }

    // Moves focus to the next (or previous) control outside the slide, wrapping round the window.
    public void leave (bool backward) {
        var window = get_root () as Gtk.Window;
        if (window == null) {
            return;
        }
        var direction = backward ? Gtk.DirectionType.TAB_BACKWARD : Gtk.DirectionType.TAB_FORWARD;
        can_focus = false;
        if (!window.child_focus (direction)) {
            window.set_focus (null);
            window.child_focus (direction);
        }
        can_focus = true;
    }

    // What the editor draws over the raster: selected shapes' corners and the text caret, in slide points.
    private double[,] selection_boxes = new double[0, 8];
    private double[] caret_line = {};
    private bool caret_visible = true;
    private uint blink_source = 0;
    private double[] rotate_handle = {};
    private double[] highlight = {};
    private double[] picture_spots = {};

    /** The person asked to put a picture into the empty placeholder centred at this slide point. */
    public signal void picture_requested (double x, double y);

    /** Takes the selection and caret from a document state (its `overlay`). */
    public void set_overlay (Json.Object? state) {
        if (state == null || !state.has_member ("overlay")) {
            return;
        }
        var overlay = state.get_object_member ("overlay");
        describe (state);
        tables = {};
        if (overlay.has_member ("tables")) {
            overlay.get_array_member ("tables").foreach_element ((a, i, e) => {
                for (uint c = 0; c < 4; c++) {
                    tables += e.get_array ().get_double_element (c);
                }
            });
        }
        var boxes = overlay.get_array_member ("boxes");
        selection_boxes = new double[boxes.get_length (), 8];
        for (uint i = 0; i < boxes.get_length (); i++) {
            var corners = boxes.get_array_element (i);
            for (uint c = 0; c < 4; c++) {
                var point = corners.get_array_element (c);
                selection_boxes[i, c * 2] = point.get_double_element (0);
                selection_boxes[i, c * 2 + 1] = point.get_double_element (1);
            }
        }
        caret_line = {};
        if (overlay.has_member ("caret") && !overlay.get_null_member ("caret")) {
            var line = overlay.get_array_member ("caret");
            caret_line = { line.get_double_element (0), line.get_double_element (1),
                           line.get_double_element (2), line.get_double_element (3) };
        }
        highlight = {};
        if (overlay.has_member ("highlight")) {
            overlay.get_array_member ("highlight").foreach_element ((a, i, e) => {
                var quad = e.get_array ();
                for (uint c = 0; c < 4; c++) {
                    highlight += quad.get_array_element (c).get_double_element (0);
                    highlight += quad.get_array_element (c).get_double_element (1);
                }
            });
        }
        rotate_handle = {};
        if (overlay.has_member ("rotate") && !overlay.get_null_member ("rotate")) {
            var point = overlay.get_array_member ("rotate");
            rotate_handle = { point.get_double_element (0), point.get_double_element (1) };
        }
        picture_spots = {};
        if (overlay.has_member ("pictures")) {
            overlay.get_array_member ("pictures").foreach_element ((a, i, e) => {
                picture_spots += e.get_array ().get_double_element (0);
                picture_spots += e.get_array ().get_double_element (1);
            });
        }
        caret_visible = true;
        if (caret_line.length > 0 && blink_source == 0) {
            // Blink at the desktop's rate while text is being edited.
            int time = 1200;
            Gtk.Settings.get_default ().get ("gtk-cursor-blink-time", out time);
            blink_source = Timeout.add (int.max (200, time / 2), () => {
                if (caret_line.length == 0) {
                    blink_source = 0;
                    return Source.REMOVE;
                }
                caret_visible = !caret_visible;
                queue_draw ();
                return Source.CONTINUE;
            });
        }
        queue_draw ();
    }

    private void open_context_menu (double x, double y) {
        table_menu.remove_all ();
        if (table_at (x, y)) {
            table_menu.append (_("Insert Row Above"), "win.table::insertRowAbove");
            table_menu.append (_("Insert Row Below"), "win.table::insertRowBelow");
            table_menu.append (_("Insert Column Left"), "win.table::insertColumnLeft");
            table_menu.append (_("Insert Column Right"), "win.table::insertColumnRight");
            table_menu.append (_("Delete Row"), "win.table::deleteRow");
            table_menu.append (_("Delete Column"), "win.table::deleteColumn");
            table_menu.append (_("Merge Cells"), "win.table::merge");
            table_menu.append (_("Split Cell"), "win.table::split");
            var borders = new Menu ();
            borders.append (_("All Borders"), "win.table::borders:all");
            borders.append (_("Outside Borders"), "win.table::borders:outside");
            borders.append (_("Inside Borders"), "win.table::borders:inside");
            borders.append (_("Top Border"), "win.table::borders:top");
            borders.append (_("Bottom Border"), "win.table::borders:bottom");
            borders.append (_("Left Border"), "win.table::borders:left");
            borders.append (_("Right Border"), "win.table::borders:right");
            borders.append (_("No Border"), "win.table::borders:none");
            table_menu.append_submenu (_("Cell Borders"), borders);
        }
        context_menu.pointing_to = { (int) x, (int) y, 1, 1 };
        context_menu.popup ();
        context_menu.present ();
    }

    public override void dispose () {
        if (context_menu != null) {
            context_menu.unparent ();
            context_menu = null;
        }
        if (blink_source != 0) {
            Source.remove (blink_source);
            blink_source = 0;
        }
        base.dispose ();
    }

    // Tells a screen reader which slide this is and what is selected.
    private void describe (Json.Object state) {
        var slide_number = (int) state.get_int_member_with_default ("currentSlide", 0) + 1;
        var total = (int) state.get_int_member_with_default ("slides", 0);
        var selected = state.has_member ("selectedShapes") ? (int) state.get_array_member ("selectedShapes").get_length () : 0;
        var what = state.get_boolean_member_with_default ("editingText", false) ? _("Editing text")
                   : selected == 0 ? _("Nothing selected")
                   : ngettext ("%d object selected", "%d objects selected", selected).printf (selected);
        update_property (Gtk.AccessibleProperty.LABEL, _("Slide %d of %d. %s.").printf (slide_number, total, what), -1);
    }

    /** Copies (or cuts) the selection to the clipboard. */
    public async void copy (bool cut = false) {
        var result = yield session.execute (cut ? "edit.cut" : "edit.copy", "{}");
        if (!result.ok || result.result == null) {
            return;
        }
        try {
            var reply = Json.from_string (result.result).get_object ();
            copied_text = reply.get_string_member_with_default ("text", "");
            get_clipboard ().set_text (copied_text);
        } catch (Error e) {
            warning ("Could not read the copy: %s", e.message);
        }
        if (cut) {
            after_edit (result);
            structure_changed (result.state);
        }
    }

    /** Copies (or cuts) the selected slides, to paste them again in this window. */
    public async void copy_slides (bool cut) {
        var result = yield session.execute ("edit.copy", "{\"scope\":\"slides\"}");
        if (!result.ok || result.result == null) {
            return;
        }
        try {
            // The titles stand for the slides on the system clipboard, so Paste knows they are still ours.
            copied_text = Json.from_string (result.result).get_object ().get_string_member_with_default ("text", "");
            get_clipboard ().set_text (copied_text);
        } catch (Error e) {
            warning ("Could not read the copy: %s", e.message);
        }
        if (cut) {
            var removed = yield session.execute ("edit.delete", "{\"scope\":\"slides\"}");
            after_edit (removed);
            structure_changed (removed.state);
        }
    }

    /** Pastes: our own copy as objects, other apps' text as text, and a copied image as a picture. */
    public async void paste () {
        var clipboard = get_clipboard ();
        string? text = null;
        try {
            text = yield clipboard.read_text_async (null);
        } catch (Error e) {
            text = null;
        }
        if (text != null && text != copied_text) {
            var builder = new Json.Builder ();
            builder.begin_object ().set_member_name ("text").add_string_value (text).end_object ();
            after_edit (yield session.execute ("edit.paste", Json.to_string (builder.get_root (), false)));
            return;
        }
        if (text == null && clipboard.get_formats ().contain_gtype (typeof (Gdk.Texture))) {
            try {
                var texture = yield clipboard.read_texture_async (null);
                if (texture != null) {
                    var path = Path.build_filename (Environment.get_user_cache_dir (), "lectern-paste.png");
                    texture.save_to_png (path);
                    var builder = new Json.Builder ();
                    builder.begin_object ().set_member_name ("path").add_string_value (path).end_object ();
                    after_edit (yield session.execute ("insert.picture", Json.to_string (builder.get_root (), false)));
                    FileUtils.unlink (path);
                }
            } catch (Error e) {
                warning ("Could not paste the image: %s", e.message);
            }
            return;
        }
        var result = yield session.execute ("edit.paste", "{}");
        after_edit (result);
        structure_changed (result.state);
    }

    private void after_edit (Engine.Session.Result result) {
        set_overlay (result.state);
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
        update_adjustments ();
        queue_draw ();
        schedule_render ();
    }

    private void set_zoom (double scale) {
        zoom = scale.clamp (MIN_ZOOM, MAX_ZOOM);
        update_percent ();
        update_adjustments ();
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
        // A popover's parent lays it out; without this the context menu is clipped.
        if (context_menu != null) {
            context_menu.present ();
        }
        update_percent ();
        update_adjustments ();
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
        double ox, oy;
        origin (out ox, out oy);
        var x = (float) ox;
        var y = (float) oy;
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
        draw_overlay (snapshot, bounds.get_x (), bounds.get_y (), (float) scale);
    }

    // A round accent button with a picture glyph, in the middle of an empty placeholder.
    private void draw_picture_button (Gtk.Snapshot snapshot, float x, float y, Gdk.RGBA accent) {
        var disc = new Gsk.PathBuilder ();
        disc.add_circle (Graphene.Point ().init (x, y), 22);
        snapshot.append_fill (disc.to_path (), Gsk.FillRule.WINDING, accent);
        var glyph = new Gsk.PathBuilder ();
        glyph.add_rect (Graphene.Rect ().init (x - 11, y - 9, 22, 18));
        glyph.move_to (x - 9, y + 7);
        glyph.line_to (x - 3, y - 1);
        glyph.line_to (x + 1, y + 4);
        glyph.line_to (x + 4, y + 1);
        glyph.line_to (x + 9, y + 7);
        glyph.add_circle (Graphene.Point ().init (x + 5, y - 4), 2);
        snapshot.append_stroke (glyph.to_path (), new Gsk.Stroke (1.8f), { 1, 1, 1, 1 });
    }

    private void draw_overlay (Gtk.Snapshot snapshot, float ox, float oy, float scale) {
        if (!editing) {
            return;
        }
        Gdk.RGBA accent;
        if (!get_style_context ().lookup_color ("accent_color", out accent)) {
            accent = { 0.21f, 0.54f, 0.9f, 1 };
        }
        var line = 1.5f;
        // Selected text: a translucent accent wash over each piece of the range, so the letters stay readable.
        var wash = accent;
        wash.alpha = 0.38f;
        for (int q = 0; q * 8 + 7 < highlight.length; q++) {
            var quad = new Gsk.PathBuilder ();
            quad.move_to (ox + (float) highlight[q * 8] * scale, oy + (float) highlight[q * 8 + 1] * scale);
            for (int c = 1; c < 4; c++) {
                quad.line_to (ox + (float) highlight[q * 8 + c * 2] * scale, oy + (float) highlight[q * 8 + c * 2 + 1] * scale);
            }
            quad.close ();
            snapshot.append_fill (quad.to_path (), Gsk.FillRule.WINDING, wash);
        }
        for (int i = 0; i < selection_boxes.length[0]; i++) {
            var path = new Gsk.PathBuilder ();
            float[] px = new float[4];
            float[] py = new float[4];
            for (int c = 0; c < 4; c++) {
                px[c] = ox + (float) selection_boxes[i, c * 2] * scale;
                py[c] = oy + (float) selection_boxes[i, c * 2 + 1] * scale;
            }
            path.move_to (px[0], py[0]);
            for (int c = 1; c < 4; c++) {
                path.line_to (px[c], py[c]);
            }
            path.close ();
            var stroke = new Gsk.Stroke (line);
            snapshot.append_stroke (path.to_path (), stroke, accent);
            // Handles at the corners and edge midpoints: small squares, white with an accent edge.
            var size = 8.0f;
            for (int c = 0; c < 4; c++) {
                var n = (c + 1) % 4;
                float[] hx = { px[c], (px[c] + px[n]) / 2 };
                float[] hy = { py[c], (py[c] + py[n]) / 2 };
                for (int k = 0; k < 2; k++) {
                    var handle = Graphene.Rect ().init (hx[k] - size / 2, hy[k] - size / 2, size, size);
                    snapshot.append_color ({ 1, 1, 1, 1 }, handle);
                    var edge = Gsk.RoundedRect ().init_from_rect (handle, 0);
                    float[] w = { 1.5f, 1.5f, 1.5f, 1.5f };
                    Gdk.RGBA[] edges = { accent, accent, accent, accent };
                    snapshot.append_border (edge, w, edges);
                }
            }
        }
        if (rotate_handle.length == 2) {
            var centre = Graphene.Point ().init (ox + (float) rotate_handle[0] * scale, oy + (float) rotate_handle[1] * scale);
            var circle = new Gsk.PathBuilder ();
            circle.add_circle (centre, 5);
            var path = circle.to_path ();
            snapshot.append_fill (path, Gsk.FillRule.WINDING, { 1, 1, 1, 1 });
            snapshot.append_stroke (path, new Gsk.Stroke (1.5f), accent);
        }
        for (int i = 0; i * 2 + 1 < picture_spots.length; i++) {
            draw_picture_button (snapshot, ox + (float) picture_spots[i * 2] * scale, oy + (float) picture_spots[i * 2 + 1] * scale, accent);
        }
        if (caret_line.length == 4 && caret_visible) {
            var caret = new Gsk.PathBuilder ();
            caret.move_to (ox + (float) caret_line[0] * scale, oy + (float) caret_line[1] * scale);
            caret.line_to (ox + (float) caret_line[2] * scale, oy + (float) caret_line[3] * scale);
            var path = caret.to_path ();
            // A light halo under a dark line, so it reads on a dark slide as well as a light one.
            snapshot.append_stroke (path, new Gsk.Stroke (4f), { 1, 1, 1, 0.8f });
            snapshot.append_stroke (path, new Gsk.Stroke (1.5f), { 0.05f, 0.05f, 0.05f, 1 });
        }
    }
}
