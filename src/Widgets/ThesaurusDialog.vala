/** The thesaurus: synonyms of the word at the caret or in the selection; picking one replaces the word. */
public class Lectern.ThesaurusDialog : Granite.Dialog {
    private Engine.Session session;
    private Thesaurus thesaurus;
    private Gtk.Box senses_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
    private Gtk.Label heading = new Gtk.Label ("") { xalign = 0 };

    /** The word looked up, null when there was none. */
    public string? word { get; private set; default = null; }
    /** Synonyms offered (test access). */
    public int synonym_count { get; private set; default = 0; }
    /** A synonym replaced the word; carries the state after it. */
    public signal void replaced (Json.Object? state);

    public ThesaurusDialog (Engine.Session session) {
        Object (title: _("Thesaurus"), modal: true, resizable: false);
        this.session = session;
        var locale = Intl.setlocale (LocaleCategory.MESSAGES, null);
        thesaurus = new Thesaurus (locale != null && locale != "C" ? locale : "en_US");
        default_width = 360;
        heading.add_css_class ("title-2");
        var scroller = new Gtk.ScrolledWindow () {
            child = senses_box, min_content_height = 220, hscrollbar_policy = Gtk.PolicyType.NEVER
        };
        var box = get_content_area ();
        box.append (heading);
        box.append (scroller);
        add_button (_("Close"), Gtk.ResponseType.CLOSE);
        response.connect (() => destroy ());
    }

    /** Looks the word up (the word at the caret when `word` is null); false when there is none or no entry. */
    public async bool lookup (string? given = null) {
        var target = given;
        if (target == null) {
            // The engine knows the word under the caret or in the selection.
            var result = yield session.execute ("review.thesaurus", "{}");
            if (!result.ok || result.result == null) {
                return false;
            }
            try {
                target = Json.from_string (result.result).get_object ().get_string_member ("word");
            } catch (Error e) {
                return false;
            }
        }
        if (target == null || target.strip () == "") {
            return false;
        }
        word = target;
        var senses = thesaurus.lookup (target);
        if (senses.length == 0) {
            return false;
        }
        heading.label = target;
        foreach (var sense in senses) {
            var flow = new Gtk.FlowBox () { selection_mode = Gtk.SelectionMode.NONE, max_children_per_line = 4 };
            foreach (var synonym in sense.synonyms) {
                var button = new Gtk.Button.with_label (synonym) { tooltip_text = _("Replace with “%s”").printf (synonym) };
                button.add_css_class ("flat");
                var chosen = strip_note (synonym);
                button.clicked.connect (() => replace_with.begin (chosen));
                flow.append (button);
                synonym_count++;
            }
            var title = new Gtk.Label (sense.pos) { xalign = 0 };
            title.add_css_class ("heading");
            senses_box.append (title);
            senses_box.append (flow);
        }
        return synonym_count > 0;
    }

    // "metropolis (generic term)" is a note on a related term; the word itself is what replaces.
    private static string strip_note (string synonym) {
        var open = synonym.index_of (" (");
        return open > 0 ? synonym.substring (0, open) : synonym;
    }

    private async void replace_with (string synonym) {
        var result = yield session.execute ("review.replaceWord",
            "{\"with\":%s}".printf (Json.to_string (new Json.Node.alloc ().init_string (synonym), false)));
        if (result.ok) {
            replaced (result.state);
        }
        destroy ();
    }
}
