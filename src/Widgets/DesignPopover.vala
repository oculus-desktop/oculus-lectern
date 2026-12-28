/** The Design popover: the theme gallery and the four colour variants of the current theme. */
public class Lectern.DesignPopover : Gtk.Popover {
    private Engine.Session session;
    private Gtk.ListBox themes = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
    private Gtk.Box variants = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
    private bool loaded = false;
    private Gtk.Button restore = new Gtk.Button.with_label (_("Restore This Presentation’s Theme")) { visible = false };

    /** A theme or variant was applied; carries the state after it. */
    public signal void applied (Json.Object? state);

    public DesignPopover (Engine.Session session) {
        this.session = session;
        themes.add_css_class ("rich-list");
        var scroller = new Gtk.ScrolledWindow () {
            child = themes, min_content_height = 260, min_content_width = 280, hscrollbar_policy = Gtk.PolicyType.NEVER
        };
        var themes_title = new Gtk.Label (_("Themes")) { xalign = 0, margin_top = 6 };
        themes_title.add_css_class ("heading");
        var variants_title = new Gtk.Label (_("Variants")) { xalign = 0, margin_top = 6 };
        variants_title.add_css_class ("heading");
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { margin_start = 12, margin_end = 12, margin_top = 6, margin_bottom = 12 };
        var slide_title = new Gtk.Label (_("Slide")) { xalign = 0 };
        slide_title.add_css_class ("heading");
        box.append (slide_title);
        box.append (slide_controls ());
        box.append (variants_title);
        box.append (variants);
        box.append (themes_title);
        restore.clicked.connect (() => apply.begin ("design.theme", "{\"opened\":true}"));
        box.append (restore);
        box.append (scroller);
        child = box;
        // The lists are read when the popover opens, so they follow the open deck.
        notify["visible"].connect (() => {
            if (visible) {
                refresh.begin ();
            }
        });
    }

    private Gtk.CheckButton all_slides = new Gtk.CheckButton.with_label (_("Apply background to all slides"));

    // Slide size and background of the slide on screen.
    private Gtk.Widget slide_controls () {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        var sizes = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        sizes.add_css_class ("linked");
        foreach (var preset in new string[] { "widescreen", "standard" }) {
            var label = preset == "widescreen" ? _("Widescreen 16:9") : _("Standard 4:3");
            var button = new Gtk.Button.with_label (label);
            var name = preset;
            button.clicked.connect (() => apply.begin ("design.slideSize", "{\"preset\":\"%s\",\"scale\":\"ensureFit\"}".printf (name)));
            sizes.append (button);
        }
        box.append (sizes);
        var colors = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        string[] choices = { "#ffffff", "#f2f2f2", "#d9e2f3", "#fff2cc", "#404040", "#000000" };
        string[] names = { _("White"), _("Light Grey"), _("Light Blue"), _("Light Yellow"), _("Dark Grey"), _("Black") };
        for (int i = 0; i < choices.length; i++) {
            var color = choices[i];
            var area = new Gtk.DrawingArea () { content_width = 20, content_height = 20 };
            area.set_draw_func ((a, cr, w, h) => {
                var rgba = Gdk.RGBA ();
                rgba.parse (color);
                cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, 1);
                cr.rectangle (0, 0, w, h);
                cr.fill ();
            });
            var button = new Gtk.Button () { child = area, tooltip_text = _("Background: %s").printf (names[i]) };
            button.update_property (Gtk.AccessibleProperty.LABEL, _("Background: %s").printf (names[i]), -1);
            button.clicked.connect (() => apply.begin ("design.background",
                "{\"color\":\"%s\",\"all\":%s}".printf (color, all_slides.active ? "true" : "false")));
            colors.append (button);
        }
        var reset = new Gtk.Button.with_label (_("Reset"));
        reset.clicked.connect (() => apply.begin ("design.background",
            "{\"reset\":true,\"all\":%s}".printf (all_slides.active ? "true" : "false")));
        colors.append (reset);
        box.append (colors);
        box.append (all_slides);
        return box;
    }

    private async Json.Object? query (string command) {
        var result = yield session.execute (command, "{}");
        if (!result.ok || result.result == null) {
            return null;
        }
        try {
            return Json.from_string (result.result).get_object ();
        } catch (Error e) {
            return null;
        }
    }

    private Gtk.Widget swatch (Json.Array colors, int count) {
        var area = new Gtk.DrawingArea () { content_width = 16 * count, content_height = 16, valign = Gtk.Align.CENTER };
        area.set_draw_func ((a, cr, w, h) => {
            for (int i = 0; i < count && i < colors.get_length (); i++) {
                var color = Gdk.RGBA ();
                color.parse (colors.get_string_element (i));
                cr.set_source_rgba (color.red, color.green, color.blue, 1);
                cr.rectangle (i * 16, 0, 16, 16);
                cr.fill ();
            }
        });
        return area;
    }

    private async void apply (string command, string params) {
        var result = yield session.execute (command, params);
        if (result.ok) {
            applied (result.state);
            yield refresh ();
        }
    }

    private async void refresh () {
        var gallery = yield query ("design.themes");
        var current = yield query ("design.variants");
        if (gallery == null) {
            return;
        }
        for (var c = variants.get_first_child (); c != null; c = variants.get_first_child ()) {
            variants.remove (c);
        }
        var applied_variant = current != null && !current.get_null_member ("current") ? (int) current.get_int_member ("current") : -1;
        if (current != null) {
            var list = current.get_array_member ("variants");
            for (int i = 0; i < list.get_length (); i++) {
                var v = list.get_object_element (i);
                var button = new Gtk.ToggleButton () {
                    child = swatch (v.get_array_member ("colors"), 4), active = i == applied_variant,
                    tooltip_text = v.get_string_member ("name")
                };
                button.update_property (Gtk.AccessibleProperty.LABEL, v.get_string_member ("name"), -1);
                var index = i;
                button.clicked.connect (() => apply.begin ("design.variant", "{\"index\":%d}".printf (index)));
                variants.append (button);
            }
        }
        // Offered for a presentation that came with a theme of its own
        var opened = gallery.has_member ("opened") && !gallery.get_null_member ("opened") ? gallery.get_object_member ("opened") : null;
        var own = opened != null && opened.has_member ("theme") && !opened.get_null_member ("theme")
            ? opened.get_object_member ("theme") : null;
        restore.visible = own != null;
        restore.sensitive = own != null && !own.get_boolean_member ("applied");
        var current_theme = current != null ? current.get_string_member ("theme") : "";
        themes.remove_all ();
        var list = gallery.get_array_member ("themes");
        for (int i = 0; i < list.get_length (); i++) {
            var t = list.get_object_element (i);
            var name = t.get_string_member ("name");
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            // The engine's default theme is named after the engine; call it what it is.
            var shown = name == "DeckCraft" ? _("Default") : name;
            var label = new Gtk.Label (shown) { xalign = 0, hexpand = true };
            if (name == current_theme) {
                label.add_css_class ("accent");
                label.add_css_class ("heading");
            }
            row.append (label);
            row.append (swatch (t.get_array_member ("colors"), 6));
            var button = new Gtk.Button () { child = row, tooltip_text = shown };
            button.add_css_class ("flat");
            button.update_property (Gtk.AccessibleProperty.LABEL, shown, -1);
            button.clicked.connect (() => apply.begin ("design.theme", "{\"name\":%s}".printf (Json.to_string (new Json.Node.alloc ().init_string (name), false))));
            themes.append (button);
        }
        loaded = true;
    }

    /** The restore button (test access). */
    public Gtk.Button restore_button {
        get { return restore; }
    }

    /** Whether the lists were read at least once (test access). */
    public bool is_loaded () {
        return loaded;
    }

    /** Loads the lists now, for tests. */
    public async void load () {
        yield refresh ();
    }
}
