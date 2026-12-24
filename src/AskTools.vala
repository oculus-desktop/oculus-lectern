/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// What Lectern gives Marble's tools (ADR 0041): the slide the question was asked about. Marble's ToolRunner calls these only
// after its policy allows a call, and the apply step of the notes only after the person pressed Accept on the card. Nothing
// here reacts to model output by itself.
public class Lectern.AskDeck : Object, Marble.DocumentProvider, Marble.ContextProvider {
    private MainWindow window;

    public AskDeck (MainWindow window) {
        this.window = window;
    }

    /** The registry the Ask panel uses: Marble's core and document packs (reading only) and the one tool Lectern adds. */
    public static Marble.ToolRegistry registry_for (MainWindow window) throws Error {
        var deck = new AskDeck (window);
        var tools = new Marble.ToolRegistry ();
        tools.provide ("document.read", deck);
        tools.provide ("document.write", deck);
        tools.provide ("context.read", deck);
        tools.provide ("selection.read", deck);
        tools.add_pack (new Marble.CorePack ());
        // A deck has no running text to replace, insert into or edit by offset: only the outline and find stay
        tools.add_pack (new Marble.DocumentPack () {
            exclude = { "document.replace_selection", "document.insert", "document.edit_range", "document.apply_style" }
        });
        tools.add (new SetNotesTool ());
        return tools;
    }

    // What the model is told: the slide the panel read when the question was asked. Read again only when there is none.
    public async string read_context () throws Error {
        if (window.ask_text != "") return window.ask_text;
        string got = "";
        window.read_ask_context ((t) => got = t);
        return got;
    }

    public async string read_selection () throws Error {
        return yield read_context ();
    }

    public async string outline () throws Error {
        if (!window.has_document) throw new Marble.ToolError.FAILED ("No presentation is open.");
        var text = new StringBuilder ();
        for (int i = 0; i < window.slide_count; i++) {
            var title = window.slide_title_of (i);
            text.append_printf ("Slide %d: %s%s\n", i + 1, title == "" ? "(no title)" : title, i == window.current_slide ? " (on show)" : "");
        }
        return text.str;
    }

    public async string find (string query) throws Error {
        if (!window.has_document) throw new Marble.ToolError.FAILED ("No presentation is open.");
        var wanted = query.down ();
        var text = new StringBuilder ();
        for (int i = 0; i < window.slide_count; i++) {
            if (window.slide_text_of (i).down ().contains (wanted)) {
                text.append_printf ("Slide %d: %s\n", i + 1, window.slide_title_of (i));
            }
        }
        return text.len > 0 ? text.str : "No matches.";
    }

    public async bool replace_selection (string text) throws Error {
        throw new Marble.ToolError.FAILED ("Lectern has no text selection to replace.");
    }

    public async void insert (string text, string where) throws Error {
        throw new Marble.ToolError.FAILED ("Lectern has no text to insert into.");
    }

    public async void edit_range (int start, int end, string text) throws Error {
        throw new Marble.ToolError.FAILED ("Lectern does not edit by offsets.");
    }

    public async void apply_style (string style) throws Error {
        throw new Marble.ToolError.FAILED ("Lectern has no styles to apply.");
    }

    public async string run_command (string command, string arguments) throws Error {
        throw new Marble.ToolError.FAILED ("Lectern has no command %s.".printf (command));
    }

    public async void undo () throws Error {
        window.activate_action ("undo", null);
    }

    /** The notes as they may go in, or an error that says why not. */
    public static string checked_notes (string text) throws Error {
        var notes = text.strip ();
        if (notes == "" || notes.length > 20000) {
            throw new Marble.ToolError.FAILED (_("That answer is not something to put in the notes."));
        }
        return notes;
    }

    public async void set_notes (string text) throws Error {
        var notes = checked_notes (text);
        // The answer was made for one slide: it is not put in the notes of another
        if (window.current_slide != window.asked_slide || window.asked_slide < 0) {
            throw new Marble.ToolError.FAILED (_("Another slide is on show, so nothing was changed."));
        }
        // Typing into the notes saves them a moment later, as one step the engine can undo
        window.notes_text = notes;
        window.reveal_notes ();
    }
}

// Speaker notes for the slide the question was about. A draft: the card shows them, and Accept (a person's click) puts them in
// the notes, replacing what is there, as one undoable step.
public class Lectern.SetNotesTool : Marble.Tool {
    private const string[] PERMISSIONS = { "document.write" };
    public override bool undoable { get { return true; } }

    public SetNotesTool () {
        Object (
            name: "slide.set_notes",
            description: "Put speaker notes in the notes of the slide the question was about, replacing what is there. Plain "
                + "sentences the presenter can say aloud.",
            schema: "{\"type\":\"object\",\"properties\":{\"notes\":{\"type\":\"string\",\"description\":\"The speaker notes\"}},\"required\":[\"notes\"]}",
            tier: Marble.ToolTier.DRAFT,
            permissions: PERMISSIONS
        );
        accept_label = _("Put in Notes");
    }

    private static string notes_arg (Json.Object args) throws Error {
        if (!args.has_member ("notes") || args.get_member ("notes").get_value_type () != typeof (string)) {
            throw new Marble.ToolError.BAD_ARGUMENTS ("notes is missing");
        }
        return AskDeck.checked_notes (args.get_string_member ("notes"));
    }

    public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
        var result = new Marble.ToolResult ("Ready.");
        result.preview = notes_arg (args);
        return result;
    }

    public override async void apply (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult prepared) throws Error {
        yield ((AskDeck) ctx.capability ("document.write")).set_notes (notes_arg (args));
    }

    public override async void undo (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult done) throws Error {
        yield ((AskDeck) ctx.capability ("document.write")).undo ();
    }

    public override string describe (Json.Object args) {
        return _("Put speaker notes in the slide");
    }
}
