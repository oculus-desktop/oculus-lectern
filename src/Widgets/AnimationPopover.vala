/** The animations of the selected slide: the list in play order, and adding the selected shapes' effects. */
public class Lectern.AnimationPopover : Gtk.Popover {
    private Engine.Session session;
    private Gtk.ListBox list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
    private Gtk.Label empty = new Gtk.Label (_("No animations on this slide.")) { margin_top = 6, margin_bottom = 6 };
    private string[] ids = {};
    private string[] labels = {};
    private string[] classes = {};
    private HashTable<string, string> names = new HashTable<string, string> (str_hash, str_equal);
    private Gtk.FlowBox effects = new Gtk.FlowBox () {
        selection_mode = Gtk.SelectionMode.NONE, max_children_per_line = 3, min_children_per_line = 3, homogeneous = true
    };
    private Gtk.DropDown start_choice = new Gtk.DropDown.from_strings ({ _("On click"), _("With previous"), _("After previous") });
    private Gtk.SpinButton duration = new Gtk.SpinButton.with_range (0.1, 60, 0.1) { digits = 1, value = 0.5 };
    private const string[] STARTS = { "onClick", "withPrevious", "afterPrevious" };

    /** The slide being edited, kept where the sorter is. */
    public int slide_index { get; set; default = 0; }
    /** Animations listed (test access). */
    public int count { get; private set; default = 0; }
    /** The deck changed; carries the state after the command. */
    public signal void applied (Json.Object? state);
    /** A command was refused (usually: no shape is selected). */
    public signal void refused ();

    public AnimationPopover (Engine.Session session) {
        this.session = session;
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) { margin_start = 12, margin_end = 12, margin_top = 12, margin_bottom = 12 };
        var heading = new Gtk.Label (_("Animations")) { xalign = 0 };
        heading.add_css_class ("heading");
        box.append (heading);
        var scroller = new Gtk.ScrolledWindow () { child = list, min_content_height = 120, min_content_width = 360, max_content_height = 240, propagate_natural_height = true };
        list.set_placeholder (empty);
        box.append (scroller);
        var add_heading = new Gtk.Label (_("Add to the selected shapes")) { xalign = 0, margin_top = 6 };
        add_heading.add_css_class ("heading");
        box.append (add_heading);
        box.append (new Gtk.ScrolledWindow () {
            child = effects, min_content_height = 180, hscrollbar_policy = Gtk.PolicyType.NEVER
        });
        var form = new OculusCraft.Form ();
        form.row (_("Start"), start_choice);
        form.row (_("Duration (seconds)"), duration);
        box.append (form);
        effects.update_property (Gtk.AccessibleProperty.LABEL, _("Animation effect"), -1);
        start_choice.update_property (Gtk.AccessibleProperty.LABEL, _("When the animation starts"), -1);
        duration.update_property (Gtk.AccessibleProperty.LABEL, _("Animation duration in seconds"), -1);
        var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        var clear = new Gtk.Button.with_label (_("Remove All"));
        clear.clicked.connect (() => run.begin ("animation.clear", "{\"index\":%d}".printf (slide_index)));
        buttons.append (clear);
        box.append (buttons);
        child = box;
        notify["visible"].connect (() => {
            if (visible) {
                load.begin ();
            }
        });
    }

    /** Adds effect `effect` (its place in the gallery) to the selected shapes; false when none is selected. */
    public async bool add_selected (int effect = 0) {
        yield ensure_gallery ();
        if (effect >= ids.length) {
            return false;
        }
        var arguments = "{\"effect\":\"%s\",\"class\":\"%s\",\"start\":\"%s\",\"duration\":%d}".printf (
            ids[effect], classes[effect], STARTS[start_choice.selected], (int) (duration.value * 1000 + 0.5));
        return yield run ("animation.add", arguments);
    }

    /** Runs an animation command and refreshes the list; false when the engine refused it. */
    public async bool run (string command, string params) {
        var result = yield session.execute (command, params);
        if (result.ok) {
            applied (result.state);
            yield load ();
        } else {
            refused ();
        }
        return result.ok;
    }

    private async void ensure_gallery () {
        if (ids.length > 0) {
            return;
        }
        var gallery = yield session.execute ("animation.list", "{}");
        if (!gallery.ok || gallery.result == null) {
            return;
        }
        try {
            var array = Json.from_string (gallery.result).get_array ();
            for (int i = 0; i < array.get_length (); i++) {
                var item = array.get_object_element (i);
                ids += item.get_string_member ("id");
                var klass = item.has_member ("class") ? item.get_string_member ("class") : "entrance";
                classes += klass;
                labels += "%s (%s)".printf (item.get_string_member ("label"), klass);
            }
        } catch (Error e) {
            return;
        }
        for (int i = 0; i < labels.length; i++) {
            var button = new Gtk.Button.with_label (labels[i]);
            button.add_css_class ("flat");
            var effect = i;
            button.clicked.connect (() => add_selected.begin (effect));
            effects.append (button);
        }
    }

    /** Lists the slide's animations. */
    public async void load () {
        yield ensure_gallery ();
        // Shapes are listed by the names PowerPoint gives them, not by their ids.
        names.remove_all ();
        var inspected = yield session.execute ("slide.inspect", "{\"index\":%d}".printf (slide_index));
        if (inspected.ok && inspected.result != null) {
            try {
                var shapes = Json.from_string (inspected.result).get_object ().get_array_member ("shapes");
                for (int i = 0; i < shapes.get_length (); i++) {
                    var shape = shapes.get_object_element (i);
                    names.insert (shape.get_int_member ("id").to_string (), shape.get_string_member ("name"));
                }
            } catch (Error e) {
                debug ("Slide shapes: %s", e.message);
            }
        }
        var result = yield session.execute ("animation.get", "{\"slide\":%d}".printf (slide_index));
        // remove_all keeps the placeholder ("No animations on this slide"); removing every child would not.
        list.remove_all ();
        count = 0;
        if (!result.ok || result.result == null) {
            return;
        }
        try {
            var array = Json.from_string (result.result).get_array ();
            count = (int) array.get_length ();
            for (int i = 0; i < array.get_length (); i++) {
                list.append (make_row (i, array.get_object_element (i), array.get_length ()));
            }
        } catch (Error e) {
            count = 0;
        }
    }

    private Gtk.Widget make_row (int index, Json.Object animation, uint total) {
        var effect = animation.has_member ("effect") ? animation.get_string_member ("effect") : "";
        var name = effect;
        for (int i = 0; i < ids.length; i++) {
            if (ids[i] == effect) {
                name = labels[i];
            }
        }
        var start = animation.has_member ("start") ? animation.get_string_member ("start") : "onClick";
        var when = start == "withPrevious" ? _("with previous") : (start == "afterPrevious" ? _("after previous") : _("on click"));
        var id = animation.get_int_member ("shape").to_string ();
        var text = _("%d. %s, %s, %s").printf (index + 1, name, names.lookup (id) ?? _("shape %s").printf (id), when);
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
        row.append (new Gtk.Label (text) { xalign = 0, hexpand = true, ellipsize = Pango.EllipsizeMode.END });
        var up = icon_button ("go-up-symbolic", _("Move Earlier"), index > 0);
        up.clicked.connect (() => run.begin ("animation.move", "{\"index\":%d,\"to\":%d}".printf (index, index - 1)));
        var down = icon_button ("go-down-symbolic", _("Move Later"), index + 1 < total);
        down.clicked.connect (() => run.begin ("animation.move", "{\"index\":%d,\"to\":%d}".printf (index, index + 1)));
        var remove = icon_button ("edit-delete-symbolic", _("Remove Animation"), true);
        remove.clicked.connect (() => run.begin ("animation.remove", "{\"index\":%d}".printf (index)));
        row.append (up);
        row.append (down);
        row.append (remove);
        return row;
    }

    private Gtk.Button icon_button (string icon, string tip, bool enabled) {
        var button = new Gtk.Button.from_icon_name (icon) { tooltip_text = tip, sensitive = enabled };
        button.add_css_class ("flat");
        button.update_property (Gtk.AccessibleProperty.LABEL, tip, -1);
        return button;
    }
}
