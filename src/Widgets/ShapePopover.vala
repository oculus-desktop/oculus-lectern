/** Formats the selected shapes: fill, outline, order, rotation, alignment and size. */
public class Lectern.ShapePopover : Gtk.Popover {
    private Engine.Session session;
    private Gtk.SpinButton outline_width = new Gtk.SpinButton.with_range (0, 20, 0.5) { value = 1 };
    private Gtk.SpinButton pos_x = new Gtk.SpinButton.with_range (-2000, 4000, 1);
    private Gtk.SpinButton pos_y = new Gtk.SpinButton.with_range (-2000, 4000, 1);
    private Gtk.SpinButton size_w = new Gtk.SpinButton.with_range (1, 4000, 1);
    private Gtk.SpinButton size_h = new Gtk.SpinButton.with_range (1, 4000, 1);

    /** A command changed the deck; carries the state after it. */
    public signal void changed (Json.Object? state);
    /** A command was refused (usually: nothing is selected). */
    public signal void refused ();

    private const string[] COLORS = { "#ffffff", "#000000", "#c0392b", "#e67e22", "#f1c40f", "#27ae60", "#2980b9", "#8e44ad" };

    public ShapePopover (Engine.Session session) {
        this.session = session;
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) { margin_start = 12, margin_end = 12, margin_top = 12, margin_bottom = 12 };
        box.append (heading (_("Fill")));
        box.append (swatches (true));
        box.append (theme_fill);
        box.append (heading (_("Outline")));
        box.append (swatches (false));
        box.append (theme_line);
        var width_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        width_row.append (new Gtk.Label (_("Width")) { xalign = 0, hexpand = true });
        width_row.append (outline_width);
        outline_width.update_property (Gtk.AccessibleProperty.LABEL, _("Outline width"), -1);
        outline_width.value_changed.connect (() => run.begin ("shape.line", "{\"width\":%s}".printf (outline_width.value.to_str (new char[40]))));
        box.append (width_row);
        box.append (heading (_("Arrange")));
        var order = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        order.add_css_class ("linked");
        order.append (command_button ("go-top-symbolic", _("Bring to Front"), "arrange.bringToFront"));
        order.append (command_button ("go-up-symbolic", _("Bring Forward"), "arrange.bringForward"));
        order.append (command_button ("go-down-symbolic", _("Send Backward"), "arrange.sendBackward"));
        order.append (command_button ("go-bottom-symbolic", _("Send to Back"), "arrange.sendToBack"));
        box.append (order);
        turn = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        turn.add_css_class ("linked");
        turn.append (command_button ("object-rotate-left-symbolic", _("Rotate Left"), "arrange.rotateLeft"));
        turn.append (command_button ("object-rotate-right-symbolic", _("Rotate Right"), "arrange.rotateRight"));
        turn.append (command_button ("object-flip-horizontal-symbolic", _("Flip Horizontal"), "arrange.flipHorizontal"));
        turn.append (command_button ("object-flip-vertical-symbolic", _("Flip Vertical"), "arrange.flipVertical"));
        box.append (turn);
        var align = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        align.add_css_class ("linked");
        string[] edges = { "left", "center", "right", "top", "middle", "bottom" };
        string[] labels = { _("Align Left"), _("Align Center"), _("Align Right"), _("Align Top"), _("Align Middle"), _("Align Bottom") };
        string[] icons = { "format-justify-left-symbolic", "format-justify-center-symbolic", "format-justify-right-symbolic",
                           "go-top-symbolic", "lectern-align-middle-symbolic", "go-bottom-symbolic" };
        for (int i = 0; i < edges.length; i++) {
            align.append (command_button (icons[i], labels[i], "arrange.align", "{\"edge\":\"%s\"}".printf (edges[i])));
        }
        box.append (align);
        box.append (heading (_("Position and Size")));
        var grid = new Gtk.Grid () { row_spacing = 4, column_spacing = 6 };
        grid.attach (new Gtk.Label (_("X")) { xalign = 1 }, 0, 0);
        grid.attach (pos_x, 1, 0);
        grid.attach (new Gtk.Label (_("Y")) { xalign = 1 }, 2, 0);
        grid.attach (pos_y, 3, 0);
        grid.attach (new Gtk.Label (_("W")) { xalign = 1 }, 0, 1);
        grid.attach (size_w, 1, 1);
        grid.attach (new Gtk.Label (_("H")) { xalign = 1 }, 2, 1);
        grid.attach (size_h, 3, 1);
        pos_x.update_property (Gtk.AccessibleProperty.LABEL, _("X position"), -1);
        pos_y.update_property (Gtk.AccessibleProperty.LABEL, _("Y position"), -1);
        size_w.update_property (Gtk.AccessibleProperty.LABEL, _("Width"), -1);
        size_h.update_property (Gtk.AccessibleProperty.LABEL, _("Height"), -1);
        box.append (grid);
        apply = new Gtk.Button.with_label (_("Apply Position and Size"));
        apply.clicked.connect (() => set_position_size.begin (pos_x.value, pos_y.value, size_w.value, size_h.value));
        box.append (apply);
        child = box;
        notify["visible"].connect (() => {
            if (visible) {
                load_theme.begin ();
                read_geometry.begin ();
            }
        });
    }

    private Gtk.Button apply;
    private Gtk.Box turn;

    /** Whether the rotate and flip buttons apply to the selection (test access). */
    public bool can_turn {
        get { return turn.sensitive; }
    }
    private Gtk.Box theme_fill = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
    private Gtk.Box theme_line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);

    // The theme's own colours, applied by name so they follow a change of theme.
    private async void load_theme () {
        var current = yield session.execute ("design.variants", "{}");
        var gallery = yield session.execute ("design.themes", "{}");
        if (!current.ok || !gallery.ok || current.result == null || gallery.result == null) {
            return;
        }
        Json.Array? colors = null;
        try {
            var name = Json.from_string (current.result).get_object ().get_string_member ("theme");
            var themes = Json.from_string (gallery.result).get_object ().get_array_member ("themes");
            for (int i = 0; i < themes.get_length (); i++) {
                var theme = themes.get_object_element (i);
                if (theme.get_string_member ("name") == name) {
                    colors = theme.get_array_member ("colors");
                }
            }
        } catch (Error e) {
            return;
        }
        foreach (var row in new Gtk.Box[] { theme_fill, theme_line }) {
            for (var c = row.get_first_child (); c != null; c = row.get_first_child ()) {
                row.remove (c);
            }
            var fill = row == theme_fill;
            for (int i = 0; colors != null && i < colors.get_length () && i < 6; i++) {
                var accent = "accent%d".printf (i + 1);
                var tip = fill ? _("Fill with theme colour %d").printf (i + 1) : _("Outline with theme colour %d").printf (i + 1);
                row.append (swatch_button (colors.get_string_element (i), tip, fill ? "shape.fill" : "shape.line", accent));
            }
        }
    }

    private Gtk.Button swatch_button (string color, string tip, string command, string value) {
        var area = new Gtk.DrawingArea () { content_width = 18, content_height = 18 };
        var shade = color;
        area.set_draw_func ((a, cr, w, h) => {
            var rgba = Gdk.RGBA ();
            rgba.parse (shade);
            cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, 1);
            cr.rectangle (0, 0, w, h);
            cr.fill ();
            cr.set_source_rgba (0, 0, 0, 0.3);
            cr.rectangle (0.5, 0.5, w - 1, h - 1);
            cr.stroke ();
        });
        var button = new Gtk.Button () { child = area, tooltip_text = tip };
        button.update_property (Gtk.AccessibleProperty.LABEL, tip, -1);
        var chosen = value;
        button.clicked.connect (() => run.begin (command, "{\"color\":\"%s\"}".printf (chosen)));
        return button;
    }

    // Any other colour, from the system's chooser.
    private async void pick_other (bool fill) {
        try {
            var dialog = new Gtk.ColorDialog () { title = fill ? _("Fill Colour") : _("Outline Colour"), with_alpha = false };
            var color = yield dialog.choose_rgba (get_root () as Gtk.Window, null, null);
            if (color != null) {
                yield run (fill ? "shape.fill" : "shape.line", "{\"color\":\"#%s\"}".printf (OculusCraft.FormatControls.hex (color)));
            }
        } catch (Error e) {
            debug ("Colour dialog: %s", e.message);
        }
    }

    private Gtk.Widget heading (string text) {
        var label = new Gtk.Label (text) { xalign = 0, margin_top = 4 };
        label.add_css_class ("heading");
        return label;
    }

    private Gtk.Widget command_button (string icon, string tip, string command, string params = "{}") {
        var button = new Gtk.Button.from_icon_name (icon) { tooltip_text = tip };
        button.update_property (Gtk.AccessibleProperty.LABEL, tip, -1);
        button.clicked.connect (() => run.begin (command, params));
        return button;
    }

    private Gtk.Button[] fill_swatches = {};
    private Gtk.Button[] line_swatches = {};

    // Marks the swatch matching the selected shape's own colour (`node` is its fill), or none.
    private void mark (Gtk.Button[] buttons, Json.Object? fill) {
        var current = "";
        if (fill != null && fill.get_string_member_with_default ("kind", "") == "solid") {
            var base_color = fill.get_object_member ("color").get_object_member ("base");
            if (base_color.has_member ("rgb")) {
                var rgb = base_color.get_object_member ("rgb");
                current = "#%02x%02x%02x".printf ((uint) rgb.get_int_member ("r"), (uint) rgb.get_int_member ("g"),
                                                  (uint) rgb.get_int_member ("b"));
            }
        }
        for (int i = 0; i < buttons.length; i++) {
            var chosen = COLORS[i] == current;
            if (chosen) {
                buttons[i].add_css_class ("lectern-chosen");
            } else {
                buttons[i].remove_css_class ("lectern-chosen");
            }
            buttons[i].update_state (Gtk.AccessibleState.PRESSED, chosen ? Gtk.AccessibleTristate.TRUE : Gtk.AccessibleTristate.FALSE, -1);
        }
    }

    private Gtk.Widget swatches (bool fill) {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
        foreach (var color in COLORS) {
            var area = new Gtk.DrawingArea () { content_width = 18, content_height = 18 };
            var chosen = color;
            area.set_draw_func ((a, cr, w, h) => {
                var rgba = Gdk.RGBA ();
                rgba.parse (chosen);
                cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, 1);
                cr.rectangle (0, 0, w, h);
                cr.fill ();
                cr.set_source_rgba (0, 0, 0, 0.3);
                cr.rectangle (0.5, 0.5, w - 1, h - 1);
                cr.stroke ();
            });
            var name = fill ? _("Fill %s").printf (color) : _("Outline %s").printf (color);
            var button = new Gtk.Button () { child = area, tooltip_text = name };
            button.update_property (Gtk.AccessibleProperty.LABEL, name, -1);
            button.clicked.connect (() => run.begin (fill ? "shape.fill" : "shape.line", "{\"color\":\"%s\"}".printf (chosen)));
            row.append (button);
            if (fill) {
                fill_swatches += button;
            } else {
                line_swatches += button;
            }
        }
        var none = new Gtk.Button.with_label (_("None"));
        none.clicked.connect (() => run.begin (fill ? "shape.fill" : "shape.line", "{\"none\":true}"));
        row.append (none);
        var more = new Gtk.Button.with_label (_("More…"));
        more.clicked.connect (() => {
            popdown ();
            pick_other.begin (fill);
        });
        row.append (more);
        return row;
    }

    /** Runs a formatting command on the selection; false when the engine refused it. */
    public async bool run (string command, string params) {
        // A table is filled and outlined by its cells: the selected ones, else all of them.
        if ((command == "shape.fill" || command == "shape.line") && yield table_selected ()) {
            if (command == "shape.fill") {
                command = "table.cellFill";
            } else {
                command = "table.borders";
                if (params.contains ("\"none\"")) {
                    params = "{\"which\":\"none\"}";
                }
            }
        }
        var result = yield session.execute (command, params);
        if (result.ok) {
            changed (result.state);
            yield read_geometry ();
        } else {
            refused ();
        }
        return result.ok;
    }

    private async bool table_selected () {
        var result = yield session.execute ("shape.inspect", "{}");
        if (!result.ok || result.result == null) {
            return false;
        }
        try {
            var root = Json.from_string (result.result).get_object ();
            var shape = root.has_member ("shape") ? root.get_object_member ("shape") : null;
            var kind = shape != null && shape.has_member ("kind") ? shape.get_object_member ("kind") : null;
            return kind != null && kind.get_string_member_with_default ("type", "") == "table";
        } catch (Error e) {
            return false;
        }
    }

    private async void set_position_size (double x, double y, double w, double h) {
        var d = new char[40];
        var args = "{\"x\":%s,".printf (x.to_str (d)) + "\"y\":%s,".printf (y.to_str (d)) +
                   "\"w\":%s,".printf (w.to_str (d)) + "\"h\":%s}".printf (h.to_str (d));
        yield run ("shape.sizePosition", args);
    }

    // Shows the selected shape's box in the fields.
    /** Reads the selection again (the popover does this when it opens). */
    public async void read_geometry () {
        var result = yield session.execute ("shape.inspect", "{}");
        // With nothing selected there is no position or size to show or change.
        var selected = result.ok && result.result != null;
        foreach (var spin in new Gtk.SpinButton[] { pos_x, pos_y, size_w, size_h }) {
            spin.sensitive = selected;
            if (!selected) {
                spin.text = "";
            }
        }
        apply.sensitive = selected;
        var fixed_frame = result.state != null && !result.state.get_boolean_member_with_default ("turnable", true);
        turn.sensitive = !fixed_frame;
        turn.tooltip_text = fixed_frame ? _("Tables and charts cannot be rotated or flipped") : null;
        if (!selected) {
            return;
        }
        try {
            var root = Json.from_string (result.result).get_object ();
            if (root.has_member ("shape")) {
                var shape = root.get_object_member ("shape");
                mark (fill_swatches, shape.has_member ("fill") && !shape.get_null_member ("fill") ? shape.get_object_member ("fill") : null);
                var line = shape.has_member ("line") && !shape.get_null_member ("line") ? shape.get_object_member ("line") : null;
                mark (line_swatches, line != null && line.has_member ("fill") && !line.get_null_member ("fill") ? line.get_object_member ("fill") : null);
            }
            if (!root.has_member ("box")) {
                return;
            }
            var node = root.get_member ("box");
            if (node.get_node_type () == Json.NodeType.ARRAY) {
                var box = node.get_array ();
                pos_x.value = box.get_double_element (0);
                pos_y.value = box.get_double_element (1);
                size_w.value = box.get_double_element (2);
                size_h.value = box.get_double_element (3);
            } else if (node.get_node_type () == Json.NodeType.OBJECT) {
                var box = node.get_object ();
                pos_x.value = box.get_double_member ("x");
                pos_y.value = box.get_double_member ("y");
                size_w.value = box.get_double_member ("w");
                size_h.value = box.get_double_member ("h");
            }
        } catch (Error e) {
            // No box to show.
        }
    }
}
