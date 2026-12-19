/** Sets how the selected slide comes in: the transition, its direction, its length and when it advances. */
public class Lectern.TransitionPopover : Gtk.Popover {
    private Engine.Session session;
    private string[] ids = {};
    private string[] labels = {};
    // Each transition's directions, joined with commas.
    private string[] options = {};

    private string[] options_of (uint kind) {
        return options[kind] == "" ? new string[0] : options[kind].split (",");
    }
    private Gtk.FlowBox gallery = new Gtk.FlowBox () {
        selection_mode = Gtk.SelectionMode.NONE, max_children_per_line = 4, min_children_per_line = 4, homogeneous = true
    };
    private Gtk.ToggleButton[] kind_buttons = {};
    private uint kind = 0;
    private Gtk.DropDown option_choice = new Gtk.DropDown (null, null);
    private Gtk.SpinButton duration = new Gtk.SpinButton.with_range (0, 60, 0.1) { digits = 1 };
    private Gtk.Switch on_click = new Gtk.Switch () { valign = Gtk.Align.CENTER, active = true };
    private Gtk.SpinButton after = new Gtk.SpinButton.with_range (0, 3600, 1);
    private bool syncing = false;
    /** The slide being edited, kept where the sorter is. */
    public int slide_index { get; set; default = 0; }

    /** The deck changed; carries the state after the command. */
    public signal void applied (Json.Object? state);

    /** Number of transitions the engine offers (test access). */
    public int kind_count { get { return ids.length; } }

    public TransitionPopover (Engine.Session session) {
        this.session = session;
        var form = new OculusCraft.Form ();
        var scroller = new Gtk.ScrolledWindow () {
            child = gallery, hscrollbar_policy = Gtk.PolicyType.NEVER, min_content_width = 440,
            max_content_height = 300, propagate_natural_height = true
        };
        form.row (_("Direction"), option_choice);
        form.row (_("Duration (seconds)"), duration);
        form.row (_("Advance on click"), on_click);
        form.row (_("Advance after (seconds, 0 = never)"), after);
        var all = new Gtk.Button.with_label (_("Apply to All Slides"));
        all.clicked.connect (() => apply_to_all.begin ());
        form.option (all);
        form.margin_start = form.margin_end = form.margin_top = form.margin_bottom = 12;
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        box.append (scroller);
        box.append (form);
        child = box;
        gallery.update_property (Gtk.AccessibleProperty.LABEL, _("Transition"), -1);
        option_choice.update_property (Gtk.AccessibleProperty.LABEL, _("Transition direction"), -1);
        duration.update_property (Gtk.AccessibleProperty.LABEL, _("Transition duration in seconds"), -1);
        on_click.update_property (Gtk.AccessibleProperty.LABEL, _("Advance on click"), -1);
        after.update_property (Gtk.AccessibleProperty.LABEL, _("Advance automatically after seconds"), -1);
        option_choice.notify["selected"].connect (() => {
            var opts_now = options_of (kind);
            if (!syncing && option_choice.selected < opts_now.length) {
                run.begin ("transition.options", "{\"option\":\"%s\",\"index\":%d}".printf (opts_now[option_choice.selected], slide_index));
            }
        });
        duration.value_changed.connect (() => {
            if (!syncing) {
                run.begin ("transition.timing", "{\"duration\":%d,\"index\":%d}".printf ((int) (duration.value * 1000 + 0.5), slide_index));
            }
        });
        on_click.notify["active"].connect (() => timing.begin ());
        after.value_changed.connect (() => timing.begin ());
        notify["visible"].connect (() => {
            if (visible) {
                load.begin ();
            }
        });
    }

    private async void timing () {
        if (syncing) {
            return;
        }
        var wait = after.value > 0 ? "%d".printf ((int) (after.value * 1000 + 0.5)) : "null";
        yield run ("transition.timing", "{\"onClick\":%s,\"after\":%s,\"index\":%d}".printf (on_click.active ? "true" : "false", wait, slide_index));
    }

    private async void apply_to_all () {
        yield run ("transition.applyAll", "{}");
    }

    private async void set_kind () {
        var id = ids[kind];
        var arguments = "{\"kind\":\"%s\",\"index\":%d}".printf (id, slide_index);
        if (yield run ("transition.set", arguments)) {
            yield load ();
        }
    }

    // Lists the transitions the first time and shows the selected slide's.
    public async void load (int index = -1) {
        if (index >= 0) {
            slide_index = index;
        }
        if (ids.length == 0) {
            var list = yield session.execute ("transition.list", "{}");
            if (!list.ok || list.result == null) {
                return;
            }
            try {
                var array = Json.from_string (list.result).get_array ();
                for (int i = 0; i < array.get_length (); i++) {
                    var item = array.get_object_element (i);
                    ids += item.get_string_member ("id");
                    labels += item.get_string_member ("label");
                    string[] opts = {};
                    var raw = item.get_array_member ("options");
                    for (int o = 0; o < raw.get_length (); o++) {
                        opts += raw.get_string_element (o);
                    }
                    options += string.joinv (",", opts);
                }
            } catch (Error e) {
                return;
            }
            for (int i = 0; i < labels.length; i++) {
                var button = new Gtk.ToggleButton.with_label (labels[i]);
                button.add_css_class ("flat");
                var chosen = i;
                button.clicked.connect (() => pick (chosen));
                gallery.append (button);
                kind_buttons += button;
            }
        }
        var inspected = yield session.execute ("slide.inspect", "{\"index\":%d}".printf (slide_index));
        string current = "none";
        string option = "";
        double seconds = 0;
        bool click = true;
        double wait = 0;
        try {
            if (inspected.ok && inspected.result != null) {
                var root = Json.from_string (inspected.result).get_object ();
                if (root.has_member ("transition") && root.get_member ("transition").get_node_type () == Json.NodeType.OBJECT) {
                    var t = root.get_object_member ("transition");
                    current = t.has_member ("kind") ? t.get_string_member ("kind") : "none";
                    option = t.has_member ("option") ? t.get_string_member ("option") : "";
                    seconds = t.has_member ("durationMs") ? t.get_int_member ("durationMs") / 1000.0 : 0;
                    click = !t.has_member ("advanceOnClick") || t.get_boolean_member ("advanceOnClick");
                    wait = t.has_member ("advanceAfterMs") && !t.get_null_member ("advanceAfterMs") ? t.get_int_member ("advanceAfterMs") / 1000.0 : 0;
                }
            }
        } catch (Error e) {
            // Show the defaults.
        }
        syncing = true;
        for (uint i = 0; i < ids.length; i++) {
            if (ids[i] == current) {
                this.kind = i;
            }
        }
        for (int i = 0; i < kind_buttons.length; i++) {
            kind_buttons[i].active = i == this.kind;
        }
        fill_options (option);
        duration.value = seconds;
        on_click.active = click;
        after.value = wait;
        syncing = false;
    }

    // Shows the directions of the chosen transition, with `current` selected.
    private void fill_options (string current) {
        var was = syncing;
        syncing = true;
        var opts = options_of (kind);
        option_choice.model = new Gtk.StringList (opts);
        option_choice.sensitive = opts.length > 0;
        for (uint i = 0; i < opts.length; i++) {
            if (opts[i] == current) {
                option_choice.selected = i;
            }
        }
        syncing = was;
    }

    /** Runs a transition command; false when the engine refused it. */
    public async bool run (string command, string params) {
        var result = yield session.execute (command, params);
        if (result.ok) {
            applied (result.state);
        }
        return result.ok;
    }

    // A click on a transition sets it.
    private void pick (int index) {
        kind = index;
        for (int i = 0; i < kind_buttons.length; i++) {
            kind_buttons[i].active = i == index;
        }
        fill_options ("");
        set_kind.begin ();
    }

    /** Chooses transition `id` for slide `index` the way its button does (test access). */
    public async bool choose (string id, int index) {
        yield load (index);
        for (uint i = 0; i < ids.length; i++) {
            if (ids[i] == id) {
                pick ((int) i);
                return true;
            }
        }
        return false;
    }
}
