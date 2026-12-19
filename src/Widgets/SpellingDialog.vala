/** Spelling: steps through the misspelled words of the deck with the engine's suggestions. */
public class Lectern.SpellingDialog : Granite.Dialog {
    private Engine.Session session;
    private Json.Array issues;
    private int at = 0;
    private Gtk.Label word_label = new Gtk.Label ("") { xalign = 0 };
    private Gtk.Label where_label = new Gtk.Label ("") { xalign = 0 };
    private Gtk.ListBox suggestions = new Gtk.ListBox ();
    private Gtk.Button change_button;
    private Gtk.Button change_all_button;
    private Gtk.Button skip_button;
    private Gtk.Button add_button_;

    /** Text was changed; carries the state after it. */
    public signal void changed (Json.Object? state);
    /** The slide holding the word on screen, so the main window can follow along. */
    public signal void visiting (int slide);

    /** The word on screen (test access). */
    public string word { get { return word_label.label; } }

    /** Words left to look at (test access). */
    public int remaining { get { return issues != null ? (int) issues.get_length () - at : 0; } }

    public SpellingDialog (Engine.Session session) {
        Object (title: _("Spelling"), modal: true, resizable: false);
        this.session = session;
        default_width = 380;
        word_label.add_css_class ("title-2");
        where_label.add_css_class (Granite.CssClass.DIM);
        suggestions.add_css_class ("rich-list");
        var scroller = new Gtk.ScrolledWindow () {
            child = suggestions, min_content_height = 140, hscrollbar_policy = Gtk.PolicyType.NEVER
        };
        var box = get_content_area ();
        box.append (word_label);
        box.append (where_label);
        box.append (new Gtk.Label (_("Suggestions")) { xalign = 0, margin_top = 12 });
        box.append (scroller);
        add_button (_("Close"), Gtk.ResponseType.CLOSE);
        skip_button = (Gtk.Button) add_button (_("Ignore"), Gtk.ResponseType.NO);
        add_button_ = (Gtk.Button) add_button (_("Add to Dictionary"), Gtk.ResponseType.APPLY);
        change_all_button = (Gtk.Button) add_button (_("Change All"), Gtk.ResponseType.YES);
        change_button = (Gtk.Button) add_button (_("Change"), Gtk.ResponseType.ACCEPT);
        change_button.add_css_class ("suggested-action");
        response.connect ((code) => {
            switch (code) {
                case Gtk.ResponseType.ACCEPT: change.begin (false); break;
                case Gtk.ResponseType.YES: change.begin (true); break;
                case Gtk.ResponseType.NO: advance (); break;
                case Gtk.ResponseType.APPLY: add_to_dictionary.begin (); break;
                default: destroy (); break;
            }
        });
    }

    /** Reads the misspellings; false when there are none. */
    public async bool start () {
        var result = yield session.execute ("review.spelling", "{}");
        issues = new Json.Array ();
        if (result.ok && result.result != null) {
            try {
                issues = Json.from_string (result.result).get_array ();
            } catch (Error e) {
                issues = new Json.Array ();
            }
        }
        at = 0;
        show_current ();
        return issues.get_length () > 0;
    }

    private Json.Object? current () {
        return at < issues.get_length () ? issues.get_object_element (at) : null;
    }

    private void advance () {
        at++;
        show_current ();
    }

    private void show_current () {
        suggestions.remove_all ();
        var issue = current ();
        if (issue == null) {
            word_label.label = _("Spelling check complete");
            where_label.label = "";
            foreach (var b in new Gtk.Button[] { change_button, change_all_button, skip_button, add_button_ }) {
                b.sensitive = false;
            }
            return;
        }
        var repeated = issue.has_member ("repeated") && issue.get_boolean_member ("repeated");
        word_label.label = issue.get_string_member ("word");
        where_label.label = repeated
            ? _("Repeated word on slide %d").printf ((int) issue.get_int_member ("slide") + 1)
            : _("Slide %d").printf ((int) issue.get_int_member ("slide") + 1);
        visiting ((int) issue.get_int_member ("slide"));
        var fixable = !repeated && (issue.has_member ("notes") || issue.has_member ("shape"));
        // A repeated word is put right by deleting the second one.
        change_button.label = repeated ? _("Delete") : _("Change");
        change_button.sensitive = fixable || (repeated && issue.has_member ("deleteFrom"));
        change_all_button.sensitive = fixable;
        skip_button.sensitive = true;
        add_button_.sensitive = !repeated;
        if (issue.has_member ("suggestions")) {
            var list = issue.get_array_member ("suggestions");
            for (int i = 0; i < list.get_length (); i++) {
                suggestions.append (new Gtk.Label (list.get_string_element (i)) { xalign = 0 });
            }
            if (list.get_length () > 0) {
                suggestions.select_row (suggestions.get_row_at_index (0));
            }
        }
    }

    private static string quote (string text) {
        return Json.to_string (new Json.Node.alloc ().init_string (text), false);
    }

    private async void change (bool all) {
        var issue = current ();
        if (issue != null && issue.has_member ("repeated") && issue.get_boolean_member ("repeated")) {
            yield delete_repeated (issue);
            return;
        }
        var row = suggestions.get_selected_row ();
        if (issue == null || row == null) {
            return;
        }
        var replacement = ((Gtk.Label) row.child).label;
        if (issue.has_member ("notes")) {
            // The engine's spelling change skips speaker notes; its replace reaches them.
            var notes = new StringBuilder ("{\"text\":%s,\"with\":%s,\"matchCase\":true,\"wholeWords\":true".printf (
                quote (issue.get_string_member ("word")), quote (replacement)));
            if (!all) {
                notes.append (",\"at\":{\"slide\":%d,\"para\":%d,\"start\":%d}".printf ((int) issue.get_int_member ("slide"),
                    (int) issue.get_int_member ("para"), (int) issue.get_int_member ("start")));
            }
            notes.append ("}");
            yield finish_change (yield session.execute ("text.replace", notes.str));
            return;
        }
        var b = new StringBuilder ("{");
        b.append ("\"shape\":%d,".printf ((int) issue.get_int_member ("shape")));
        b.append ("\"word\":%s,\"to\":%s".printf (quote (issue.get_string_member ("word")), quote (replacement)));
        if (all) {
            b.append (",\"all\":true");
        } else {
            foreach (var key in new string[] { "para", "start", "row", "col" }) {
                if (issue.has_member (key)) {
                    b.append (",\"%s\":%d".printf (key, (int) issue.get_int_member (key)));
                }
            }
        }
        b.append ("}");
        yield finish_change (yield session.execute ("review.spellingChange", b.str));
    }

    // Deletes the second of two equal words (and the space before it), on the slide the main window is showing.
    private async void delete_repeated (Json.Object issue) {
        var para = (int) issue.get_int_member ("para");
        var target = issue.has_member ("notes") ? "\"notes\":true" : "\"id\":%d".printf ((int) issue.get_int_member ("shape"));
        if (issue.has_member ("row")) {
            target += ",\"cell\":[%d,%d]".printf ((int) issue.get_int_member ("row"), (int) issue.get_int_member ("col"));
        }
        yield session.execute ("slide.go", "{\"index\":%d}".printf ((int) issue.get_int_member ("slide")));
        var result = yield session.execute ("text.edit", "{%s}".printf (target));
        if (!result.ok) {
            return;
        }
        yield session.execute ("text.select", "{\"anchor\":[%d,%d],\"caret\":[%d,%d]}".printf (
            para, (int) issue.get_int_member ("deleteFrom"), para, (int) issue.get_int_member ("end")));
        result = yield session.execute ("text.delete", "{}");
        yield session.execute ("text.exit", "{}");
        yield finish_change (result);
    }

    private async void finish_change (Engine.Session.Result result) {
        if (result.ok) {
            changed (result.state);
            // Offsets shift after a change, so read the list again and carry on from the same word.
            var seen = at;
            yield start ();
            at = int.min (seen, (int) issues.get_length ());
            show_current ();
        }
    }

    private async void add_to_dictionary () {
        var issue = current ();
        if (issue == null) {
            return;
        }
        var result = yield session.execute ("review.addToDictionary", "{\"word\":%s}".printf (quote (issue.get_string_member ("word"))));
        if (result.ok) {
            advance ();
        }
    }
}
