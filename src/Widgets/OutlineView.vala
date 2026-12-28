/**
 * The presentation as an outline: every slide's title and bullets, to read and edit in one place. Tab and Shift+Tab
 * change a bullet's level; edits reach the slides as they are typed.
 */
public class Lectern.OutlineView : Gtk.Box {
    /** A slide's part of the outline (test access). */
    public class Entry : Object {
        public int index;
        public int64 title_id = -1;
        public int64 body_id = -1;
        public Gtk.Entry? title;
        public Gtk.TextView? body;
        /** What the engine holds, as far as this view knows: only a difference is sent. */
        internal string sent_title = "";
        internal string sent_body = "";
        internal uint pending = 0;
    }

    private Engine.Session session;
    private Gtk.Box list = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
        margin_start = 12, margin_end = 12, margin_top = 12, margin_bottom = 12
    };
    private Entry[] entries = {};
    private bool loading = false;

    /** The slides were edited from here; carries the state after it. */
    public signal void changed (Json.Object? state);
    /** The caret moved into a slide's text. */
    public signal void visited (int index);

    public OutlineView (Engine.Session session) {
        this.session = session;
        var scroller = new Gtk.ScrolledWindow () {
            child = list, hscrollbar_policy = Gtk.PolicyType.NEVER, hexpand = true, vexpand = true
        };
        append (scroller);
        update_property (Gtk.AccessibleProperty.LABEL, _("Outline"), -1);
    }

    public Entry? entry (int index) {
        return index >= 0 && index < entries.length ? entries[index] : null;
    }

    public int slide_count () {
        return entries.length;
    }

    /** Reads the slides again, leaving alone what is being typed. */
    public async void refresh () {
        var slides = yield session.outline ();
        if (slides == null) {
            return;
        }
        loading = true;
        if (!same_shapes (slides)) {
            rebuild (slides);
        }
        for (int i = 0; i < entries.length; i++) {
            var slide = slides.get_object_element (i);
            var item = entries[i];
            // Text typed and not yet sent stays
            if (item.pending != 0) {
                continue;
            }
            if (item.title != null) {
                var text = slide.get_object_member ("title").get_string_member ("text");
                item.sent_title = text;
                if (item.title.text != text) {
                    item.title.text = text;
                }
            }
            if (item.body != null) {
                var text = slide.get_object_member ("body").get_string_member ("text");
                item.sent_body = text;
                if (item.body.buffer.text != text) {
                    item.body.buffer.text = text;
                }
            }
        }
        loading = false;
    }

    /** Sends whatever is typed and still waiting. */
    public void flush () {
        foreach (var item in entries) {
            if (item.pending != 0) {
                Source.remove (item.pending);
                item.pending = 0;
                send.begin (item);
            }
        }
    }

    private static int64 shape_id (Json.Object slide, string member) {
        if (!slide.has_member (member) || slide.get_null_member (member)) {
            return -1;
        }
        return slide.get_object_member (member).get_int_member ("id");
    }

    private bool same_shapes (Json.Array slides) {
        if (slides.get_length () != entries.length) {
            return false;
        }
        for (int i = 0; i < entries.length; i++) {
            var slide = slides.get_object_element (i);
            if (shape_id (slide, "title") != entries[i].title_id || shape_id (slide, "body") != entries[i].body_id) {
                return false;
            }
        }
        return true;
    }

    private void rebuild (Json.Array slides) {
        flush ();
        for (var child = list.get_first_child (); child != null; child = list.get_first_child ()) {
            list.remove (child);
        }
        entries = {};
        for (int i = 0; i < slides.get_length (); i++) {
            var slide = slides.get_object_element (i);
            var item = new Entry () { index = i, title_id = shape_id (slide, "title"), body_id = shape_id (slide, "body") };
            var block = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            var number = new Gtk.Label (_("Slide %d").printf (i + 1)) { xalign = 0 };
            number.add_css_class (Granite.CssClass.DIM);
            block.append (number);
            if (item.title_id >= 0) {
                item.title = new Gtk.Entry () { placeholder_text = _("Title") };
                item.title.add_css_class ("heading");
                item.title.update_property (Gtk.AccessibleProperty.LABEL, _("Title of slide %d").printf (i + 1), -1);
                item.title.changed.connect (() => typed (item));
                block.append (item.title);
            }
            if (item.body_id >= 0) {
                var body = new Gtk.TextView () {
                    wrap_mode = Gtk.WrapMode.WORD_CHAR, left_margin = 8, right_margin = 8, top_margin = 6, bottom_margin = 6
                };
                var tabs = new Pango.TabArray (1, true);
                tabs.set_tab (0, Pango.TabAlign.LEFT, 24);
                body.tabs = tabs;
                body.update_property (Gtk.AccessibleProperty.LABEL, _("Bullets of slide %d").printf (i + 1), -1);
                // A line break inside a bullet cannot be written back from plain lines
                if (slide.get_object_member ("body").get_boolean_member ("locked")) {
                    body.editable = false;
                    body.tooltip_text = _("This text has line breaks: edit it on the slide");
                }
                var keys = new Gtk.EventControllerKey ();
                keys.key_pressed.connect ((key, code, mods) => {
                    if ((mods & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK)) != 0 || !body.editable) {
                        return false;
                    }
                    if (key == Gdk.Key.Tab && (mods & Gdk.ModifierType.SHIFT_MASK) == 0) {
                        change_level (body, 1);
                        return true;
                    }
                    if (key == Gdk.Key.ISO_Left_Tab || key == Gdk.Key.Tab) {
                        change_level (body, -1);
                        return true;
                    }
                    return false;
                });
                body.add_controller (keys);
                body.buffer.changed.connect (() => typed (item));
                item.body = body;
                var frame = new Gtk.Frame (null) { child = body };
                block.append (frame);
            }
            var focus = new Gtk.EventControllerFocus ();
            var index = i;
            focus.enter.connect (() => visited (index));
            focus.leave.connect (() => flush ());
            block.add_controller (focus);
            list.append (block);
            entries += item;
        }
    }

    /** Moves the caret's line one level in or out (levels are leading tabs, at most eight). */
    public void change_level (Gtk.TextView body, int by) {
        var buffer = body.buffer;
        Gtk.TextIter caret;
        buffer.get_iter_at_mark (out caret, buffer.get_insert ());
        Gtk.TextIter start;
        buffer.get_iter_at_line (out start, caret.get_line ());
        var end = start;
        var level = 0;
        while (end.get_char () == '\t') {
            end.forward_char ();
            level++;
        }
        buffer.begin_user_action ();
        if (by > 0 && level < 8) {
            buffer.insert (ref start, "\t", 1);
        } else if (by < 0 && level > 0) {
            end = start;
            end.forward_char ();
            buffer.delete (ref start, ref end);
        }
        buffer.end_user_action ();
    }

    private void typed (Entry item) {
        if (loading) {
            return;
        }
        if (item.pending != 0) {
            Source.remove (item.pending);
        }
        item.pending = Timeout.add (600, () => {
            item.pending = 0;
            send.begin (item);
            return Source.REMOVE;
        });
    }

    private static string set_params (int slide, int64 id, string text, bool outline) {
        var builder = new Json.Builder ();
        builder.begin_object ().set_member_name ("slide").add_int_value (slide)
            .set_member_name ("id").add_int_value (id)
            .set_member_name ("text").add_string_value (text);
        if (outline) {
            builder.set_member_name ("outline").add_boolean_value (true);
        }
        builder.end_object ();
        return Json.to_string (builder.get_root (), false);
    }

    private async void send (Entry item) {
        // Both are read before the first wait, so a rebuild meanwhile cannot mix them up
        var title = item.title != null ? item.title.text : "";
        var body = item.body != null ? item.body.buffer.text : "";
        var send_title = item.title != null && title != item.sent_title;
        var send_body = item.body != null && item.body.editable && body != item.sent_body;
        item.sent_title = title;
        item.sent_body = body;
        Engine.Session.Result? last = null;
        if (send_title && send_body) {
            // Both queued at once, so that a save asked for right after comes after both
            session.execute.begin ("text.set", set_params (item.index, item.title_id, title, false));
        } else if (send_title) {
            last = yield session.execute ("text.set", set_params (item.index, item.title_id, title, false));
        }
        if (send_body) {
            last = yield session.execute ("text.set", set_params (item.index, item.body_id, body, true));
        }
        if (last != null && last.ok) {
            changed (last.state);
        }
    }
}
