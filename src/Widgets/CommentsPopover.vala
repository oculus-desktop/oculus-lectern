/** The comments of the slide on screen: read, add, reply, resolve and delete. */
public class Lectern.CommentsPopover : Gtk.Popover {
    private Engine.Session session;
    private Gtk.Box list = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
    private Gtk.Entry entry = new Gtk.Entry () {
        placeholder_text = _("Add a comment…"), hexpand = true
    };
    /** Comments on the slide, as last read (test access). */
    public int count { get; private set; default = 0; }

    /** A comment was added, changed or removed; carries the state after it. */
    public signal void changed (Json.Object? state);

    public CommentsPopover (Engine.Session session) {
        this.session = session;
        var scroller = new Gtk.ScrolledWindow () {
            child = list, min_content_height = 200, min_content_width = 320, hscrollbar_policy = Gtk.PolicyType.NEVER
        };
        var add = new Gtk.Button.with_label (_("Add"));
        add.add_css_class (Granite.CssClass.SUGGESTED);
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        row.append (entry);
        row.append (add);
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) { margin_start = 12, margin_end = 12, margin_top = 12, margin_bottom = 12 };
        box.append (scroller);
        box.append (row);
        child = box;
        add.clicked.connect (() => add_comment.begin ());
        entry.activate.connect (() => add_comment.begin ());
        notify["visible"].connect (() => {
            if (visible) {
                refresh.begin ();
            }
        });
    }

    private static string quote (string text) {
        return Json.to_string (new Json.Node.alloc ().init_string (text), false);
    }

    /** Adds a comment to the slide on screen. */
    public async bool add_comment_text (string text) {
        if (text.strip () == "") {
            return false;
        }
        var result = yield session.execute ("comment.add", "{\"text\":%s}".printf (quote (text)));
        if (result.ok) {
            changed (result.state);
            yield refresh ();
        }
        return result.ok;
    }

    private async void add_comment () {
        if (yield add_comment_text (entry.text)) {
            entry.text = "";
        }
    }

    private async void run (string command, string params) {
        var result = yield session.execute (command, params);
        if (result.ok) {
            changed (result.state);
            yield refresh ();
        }
    }

    /** Re-reads the comments of the slide on screen. */
    public async void refresh () {
        var result = yield session.execute ("comment.list", "{}");
        for (var c = list.get_first_child (); c != null; c = list.get_first_child ()) {
            list.remove (c);
        }
        count = 0;
        if (!result.ok || result.result == null) {
            return;
        }
        Json.Array comments;
        try {
            comments = Json.from_string (result.result).get_array ();
        } catch (Error e) {
            return;
        }
        count = (int) comments.get_length ();
        if (count == 0) {
            var empty = new Gtk.Label (_("No comments on this slide")) { margin_top = 12, margin_bottom = 12 };
            empty.add_css_class (Granite.CssClass.DIM);
            list.append (empty);
        }
        for (int i = 0; i < count; i++) {
            list.append (thread (comments.get_object_element (i), i));
        }
    }

    private Gtk.Widget thread (Json.Object comment, int index) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        var resolved = comment.get_boolean_member ("resolved");
        var author = comment.get_string_member ("author");
        var head = new Gtk.Label (author != "" ? author : _("Unknown author")) { xalign = 0, hexpand = true };
        head.add_css_class ("heading");
        var text = new Gtk.Label (comment.get_string_member ("text")) { xalign = 0, wrap = true, selectable = true };
        if (resolved) {
            text.add_css_class (Granite.CssClass.DIM);
        }
        var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        var who = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { hexpand = true };
        who.append (head);
        var made = new DateTime.from_iso8601 (comment.get_string_member_with_default ("date", ""), new TimeZone.utc ());
        if (made != null) {
            var when = new Gtk.Label (Granite.DateTime.get_relative_datetime (made.to_local ())) { xalign = 0 };
            when.add_css_class (Granite.CssClass.DIM);
            who.append (when);
        }
        top.append (who);
        var resolve = new Gtk.ToggleButton () { icon_name = "object-select-symbolic", active = resolved, tooltip_text = _("Resolved") };
        resolve.add_css_class ("flat");
        resolve.update_property (Gtk.AccessibleProperty.LABEL, _("Resolved"), -1);
        resolve.toggled.connect (() => run.begin ("comment.resolve", "{\"index\":%d,\"resolved\":%s}".printf (index, resolve.active ? "true" : "false")));
        top.append (resolve);
        var remove = new Gtk.Button.from_icon_name ("edit-delete-symbolic") { tooltip_text = _("Delete Comment") };
        remove.add_css_class ("flat");
        remove.update_property (Gtk.AccessibleProperty.LABEL, _("Delete Comment"), -1);
        remove.clicked.connect (() => run.begin ("comment.delete", "{\"index\":%d}".printf (index)));
        top.append (remove);
        box.append (top);
        box.append (text);
        var replies = comment.get_array_member ("replies");
        for (int i = 0; i < replies.get_length (); i++) {
            var r = replies.get_object_element (i);
            var reply = new Gtk.Label ("%s: %s".printf (r.get_string_member ("author"), r.get_string_member ("text"))) {
                xalign = 0, wrap = true, margin_start = 18
            };
            box.append (reply);
        }
        var reply_entry = new Gtk.Entry () { placeholder_text = _("Reply…"), margin_start = 18 };
        reply_entry.activate.connect (() => {
            if (reply_entry.text.strip () != "") {
                run.begin ("comment.reply", "{\"index\":%d,\"text\":%s}".printf (index, quote (reply_entry.text)));
            }
        });
        box.append (reply_entry);
        return box;
    }
}
