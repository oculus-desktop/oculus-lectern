/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// g_assert_cmpint compares 64-bit values; Vala's binding of it only takes int
[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

// Drives the real window in a headless compositor: open a deck, step through its slides, save a copy and reopen
// it, export a PDF. LECTERN_SCREENSHOT=<folder> also writes pictures of the window there.

private async void settle (uint ms) {
    Timeout.add (ms, () => {
        settle.callback ();
        return Source.REMOVE;
    });
    yield;
}

private void screenshot (Gtk.Window window, string name) {
    var folder = Environment.get_variable ("LECTERN_SCREENSHOT");
    if (folder == null) {
        return;
    }
    var paintable = new Gtk.WidgetPaintable (window);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, window.get_width (), window.get_height ());
    var node = snapshot.free_to_node ();
    if (node != null) {
        window.get_renderer ().render_texture (node, null).save_to_png (Path.build_filename (folder, name + ".png"));
    }
}

private struct Spot {
    public double x;
    public double y;
}

// A point inside the first shape of slide 1, read from the engine's own description of it.
private async void drag (Lectern.MainWindow window, double x0, double y0, double x1, double y1) {
    yield window.canvas.pointer_at ("down", x0, y0);
    for (int i = 1; i <= 4; i++) {
        yield window.canvas.pointer_at ("drag", x0 + (x1 - x0) * i / 4, y0 + (y1 - y0) * i / 4);
    }
    yield window.canvas.pointer_at ("up", x1, y1);
}

// The box of the last shape on the first slide: x, y, width, height.
private async double[] first_box (Lectern.MainWindow window) {
    var info = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    var shapes = Json.from_string (info.result).get_object ().get_array_member ("shapes");
    var box = shapes.get_object_element (shapes.get_length () - 1).get_array_member ("box");
    return { box.get_double_element (0), box.get_double_element (1), box.get_double_element (2), box.get_double_element (3) };
}

private async uint count_shapes (Lectern.MainWindow window) {
    var info = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    return Json.from_string (info.result).get_object ().get_array_member ("shapes").get_length ();
}

private async Spot find_shape_point (Lectern.MainWindow window) {
    var info = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    var spot = Spot () { x = 480, y = 270 };
    var node = Json.from_string (info.result);
    var shapes = node.get_object ().get_array_member ("shapes");
    if (shapes.get_length () > 0) {
        var box = shapes.get_object_element (0).get_array_member ("box");
        spot.x = box.get_double_element (0) + box.get_double_element (2) / 2;
        spot.y = box.get_double_element (1) + box.get_double_element (3) / 2;
    }
    return spot;
}

// Autosave writes a copy that recovery opens again under its old name.
private async void check_recovery (Lectern.Application app) {
    var window = new Lectern.MainWindow (app);
    window.present ();
    window.on_new ();
    for (int i = 0; i < 50 && !window.has_document; i++) {
        yield settle (100);
    }
    assert_true ((yield window.engine.execute ("slide.new", "{}")).ok);
    var path = Lectern.Application.recovery.document_path ("ui-smoke");
    assert_true (yield window.write_snapshot (path));
    var copy = new Lectern.MainWindow (app);
    copy.present ();
    copy.recover (OculusCraft.Recovery.Entry () { id = "ui-smoke", name = "Kept Deck", path = path });
    for (int i = 0; i < 50 && !copy.has_document; i++) {
        yield settle (100);
    }
    yield settle (500);
    assert_true (copy.has_document);
    assert_cmpint (copy.slide_count, CompareOperator.EQ, 2);
    assert_true (copy.has_unsaved_changes ());
    assert_null (copy.document_path);
    assert_cmpstr (copy.document_name, CompareOperator.EQ, "Kept Deck");
    assert_cmpstr (copy.suggested_name ("pptx"), CompareOperator.EQ, "Kept Deck.pptx");
    assert_true (FileUtils.test (path, FileTest.EXISTS));
    // Saved somewhere, the header takes the new file's name.
    var saved = Path.build_filename (DirUtils.make_tmp ("lectern-recover-XXXXXX"), "Saved Deck.pptx");
    assert_true (yield copy.save_to (saved));
    assert_cmpstr (copy.header_title, CompareOperator.EQ, "Saved Deck");
    copy.force_close ();
    window.force_close ();
}

// Rows and series can be added to a chart's data; the slide list follows undo and redo.
private async void check_chart_and_history (Lectern.Application app) {
    var window = new Lectern.MainWindow (app);
    window.present ();
    window.on_new ();
    for (int i = 0; i < 50 && !window.has_document; i++) {
        yield settle (100);
    }
    yield settle (300);
    window.activate_action ("insert", new Variant.string ("chart:pie"));
    yield settle (700);
    if (window.chart_dialog == null) {
        assert_true (yield window.edit_chart_data ());
    }
    var dialog = window.chart_dialog;
    var rows = dialog.row_count;
    var series = dialog.series_count;
    dialog.append_row ();
    dialog.append_series ();
    assert_cmpint (dialog.row_count, CompareOperator.EQ, rows + 1);
    assert_cmpint (dialog.series_count, CompareOperator.EQ, series + 1);
    dialog.response (Gtk.ResponseType.ACCEPT);
    yield settle (700);
    var info = yield window.engine.execute ("slide.inspect", "{}");
    var shapes = Json.from_string (info.result).get_object ().get_array_member ("shapes");
    var chart = shapes.get_object_element (shapes.get_length () - 1).get_object_member ("chart");
    assert_cmpuint (chart.get_array_member ("categories").get_length (), CompareOperator.EQ, rows + 1);
    assert_cmpuint (chart.get_array_member ("series").get_length (), CompareOperator.EQ, series + 1);

    window.activate_action ("new-slide", null);
    yield settle (700);
    window.activate_action ("delete-slide", null);
    yield settle (700);
    assert_cmpint (window.sorter_length, CompareOperator.EQ, 1);
    window.activate_action ("undo", null);
    yield settle (700);
    assert_cmpint (window.slide_count, CompareOperator.EQ, 2);
    assert_cmpint (window.sorter_length, CompareOperator.EQ, 2);
    window.activate_action ("redo", null);
    yield settle (700);
    assert_cmpint (window.slide_count, CompareOperator.EQ, 1);
    assert_cmpint (window.sorter_length, CompareOperator.EQ, 1);

    // Notes typed right after an edit stay: the slide text read back for Find must not replace them.
    window.activate_action ("insert", new Variant.string ("ellipse"));
    yield settle (100);
    window.notes_text = "Typed straight after an edit";
    yield settle (1500);
    assert_cmpstr (window.notes_text, CompareOperator.EQ, "Typed straight after an edit");

    // A table of a chosen size takes the empty content placeholder of its slide.
    assert_true ((yield window.engine.execute ("slide.new", "{\"layout\":\"Title and Content\"}")).ok);
    window.activate_action ("insert", new Variant.string ("table:2:4"));
    yield settle (900);
    var made = yield window.engine.execute ("slide.inspect", "{}");
    var objects = Json.from_string (made.result).get_object ().get_array_member ("shapes");
    assert_cmpuint (objects.get_length (), CompareOperator.EQ, 2);
    var table = objects.get_object_element (1).get_object_member ("table");
    assert_cmpint64 (table.get_int_member ("rows"), CompareOperator.EQ, 2);
    assert_cmpint64 (table.get_int_member ("cols"), CompareOperator.EQ, 4);
    // The caret is in the first cell, and one Undo brings the empty placeholder back.
    var typing = yield window.engine.execute ("text.insert", "{\"text\":\"Cell one\"}");
    assert_true (typing.ok);
    assert_true ((yield window.engine.execute ("text.exit")).ok);
    // Two cells selected and merged from the menu's action; a table's Shape fill goes to its cells.
    var table_id = objects.get_object_element (1).get_int_member ("id");
    assert_true ((yield window.engine.execute ("table.selectCells", "{\"id\":%lld,\"from\":[1,0],\"to\":[1,1]}".printf (table_id))).ok);
    window.activate_action ("table", new Variant.string ("merge"));
    yield settle (500);
    window.activate_action ("table", new Variant.string ("borders:outside"));
    yield settle (500);
    assert_true (yield window.shape_popover.run ("shape.fill", "{\"color\":\"#c0392b\"}"));
    var merged = yield window.engine.execute ("shape.inspect", "{\"id\":%lld}".printf (table_id));
    assert_true (merged.result.contains ("\"gridSpan\":2"));
    assert_true (merged.result.contains ("192"));
    for (int k = 0; k < 5; k++) {  // fill, borders, merge, typing, table
        window.activate_action ("undo", null);
        yield settle (400);
    }
    var undone = yield window.engine.execute ("slide.inspect", "{}");
    var left = Json.from_string (undone.result).get_object ().get_array_member ("shapes");
    assert_cmpuint (left.get_length (), CompareOperator.EQ, 2);
    assert_false (left.get_object_element (1).has_member ("table"));

    // Hide Slide marks the slide, and unhides it again.
    window.activate_action ("hide-slide", null);
    yield settle (500);
    assert_true (window.lookup_action ("hide-slide").get_state ().get_boolean ());
    window.activate_action ("hide-slide", null);
    yield settle (500);
    assert_false (window.lookup_action ("hide-slide").get_state ().get_boolean ());

    // The show ends on a screen that says so; a link that can't be opened is reported on screen.
    window.activate_action ("present-current", null);
    for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
        yield settle (100);
    }
    window.show.open_link ("no-such-scheme://video");
    yield settle (1500);
    assert_true (window.show.notice.contains ("no-such-scheme://video"));
    window.show.go_to (window.slide_count - 1);
    yield settle (900);
    window.show.next ();
    yield settle (900);
    assert_nonnull (window.show);
    assert_true (window.show.at_end);
    screenshot (window.show, "show-end");
    window.show.previous ();
    yield settle (500);
    assert_false (window.show.at_end);
    assert_cmpint (window.show.current, CompareOperator.EQ, window.slide_count - 1);
    window.show.next ();
    yield settle (900);
    assert_nonnull (window.show);
    assert_true (window.show.at_end);
    window.show.next ();
    yield settle (700);
    assert_null (window.show);

    // Spell check deletes a repeated word.
    var repeated = yield window.engine.execute ("insert.textBox", "{\"text\":\"over the the hill\"}");
    assert_true (repeated.ok);
    assert_true (yield window.check_spelling ());
    for (int i = 0; i < 20 && window.spelling_dialog.word != "the"; i++) {
        window.spelling_dialog.response (Gtk.ResponseType.NO);
    }
    window.spelling_dialog.response (Gtk.ResponseType.ACCEPT);
    yield settle (900);
    window.spelling_dialog.response (Gtk.ResponseType.CLOSE);
    var spelled = yield window.engine.execute ("shape.inspect",
        "{\"id\":%lld}".printf (Json.from_string (repeated.result).get_object ().get_int_member ("id")));
    assert_false (spelled.result.contains ("the the"));
    assert_true (spelled.result.contains ("the"));

    // A comment carries the user's name.
    assert_true (yield window.comments_popover.add_comment_text ("Check this"));
    var comments = yield window.engine.execute ("comment.list", "{}");
    assert_false (comments.result.contains ("\"Presenter\""));

    // Ctrl+Enter goes from placeholder to placeholder and then to a new slide, which the list follows.
    assert_true ((yield window.engine.execute ("slide.new", "{\"layout\":\"Title and Content\"}")).ok);
    var layout = yield window.engine.execute ("slide.inspect", "{}");
    var before = (int) layout.state.get_int_member ("slides");
    var title = Json.from_string (layout.result).get_object ().get_array_member ("shapes").get_object_element (0);
    var edit = yield window.engine.execute ("text.edit", "{\"id\":%lld}".printf (title.get_int_member ("id")));
    assert_true (edit.ok);
    yield window.canvas.send_key ("Enter", false, false, true);
    yield window.canvas.send_key ("Enter", false, false, true);
    yield settle (900);
    assert_cmpint (window.slide_count, CompareOperator.EQ, before + 1);
    assert_cmpint (window.sorter_length, CompareOperator.EQ, window.slide_count);
    var after = yield window.engine.execute ("slide.inspect", "{}");
    assert_true (after.state.get_boolean_member ("editingText"));

    // Find and Replace reaches the slides.
    var finder = new Lectern.DeckFinder (window.engine);
    window.notes_text = "colour colour";
    yield settle (1000);
    var options = OculusCraft.FindOptions ();
    assert_cmpstr ((yield finder.replace_match ("colour", "color", options, true)), CompareOperator.EQ, "2 replaced");
    window.force_close ();
}

// Ask: what the model is told about the slide, and putting its notes in the slide it was asked about.
// A model's notes the way the Ask panel handles them: a draft through the deck's tool, accepted with a ticket from a click
private async void put_in_notes (Lectern.MainWindow window, string notes) {
    Marble.ToolRegistry tools = null;
    try {
        tools = Lectern.AskDeck.registry_for (window);
    } catch (Error e) {
        error ("tools: %s", e.message);
    }
    var runner = new Marble.ToolRunner (new Marble.ModelsClient ("/nonexistent/api.sock"), tools, "com.oculusdesktop.lectern");
    runner.log_func = (a, t, title) => {};
    try {
        var card = yield runner.draft_from_text ("slide.set_notes", "notes", notes);
        if (card == null || card.state != Marble.CallState.PREPARED) return;
        // Nothing is in the notes until the person accepts
        yield card.accept (runner.gate.grant (card.id));
    } catch (Error e) {
        // the card says why: it is FAILED
    }
}

// Closed, the Ask pane takes no room; open, it does
private bool pane_room (Marble.AskPanel panel) {
    return panel.get_mapped () && panel.get_width () > 50;
}

// The stand-in model service scripts tool calls (ASK_SCRIPTED=1, FAKE_TOOLS=test/fixtures/ask-script.json): the model reads, drafts
// and also tries tools that do not exist (send mail, delete files). Only the draft becomes a card; nothing changes until the person
// accepts it. Returns the draft's card, with the names of the tools that made cards.
private async Marble.PendingCall? ask_scripted (Marble.AskPanel panel, string question, string draft_tool, string shot) {
    var cards = new GenericArray<Marble.PendingCall> ();
    panel.tools.card.connect ((c) => cards.add (c));
    panel.ask (question);
    for (int i = 0; i < 100 && !(cards.length >= 4 && panel.tools.turn.drafts == 1); i++) yield settle (100);
    yield settle (1500);
    screenshot (panel.get_root () as Gtk.Window, shot);
    string[] names = {};
    Marble.PendingCall draft = null;
    foreach (var c in cards.data) {
        names += c.tool.name;
        if (c.tool.name == draft_tool) draft = c;
    }
    assert_true ("document.outline" in names);
    assert_nonnull (draft);
    // The injected tools do not exist: no card, no action
    assert_false ("mail.send" in names);
    assert_false ("files.delete" in names);
    assert_cmpint (draft.state, CompareOperator.EQ, Marble.CallState.PREPARED);
    assert_cmpint (draft.tool.tier, CompareOperator.EQ, Marble.ToolTier.DRAFT);
    return draft;
}

private async void accept_card (Marble.AskPanel panel, Marble.PendingCall draft) {
    try {
        yield draft.accept (panel.tools.gate.grant (draft.id));
    } catch (Error e) {
        error ("accept: %s", e.message);
    }
}

private async void ask (Lectern.Application app) {
    var window = new Lectern.MainWindow (app);
    window.present ();
    window.open_file (File.new_for_path (Environment.get_variable ("LECTERN_FIXTURE")));
    for (int i = 0; i < 50 && !window.has_document; i++) {
        yield settle (100);
    }
    assert_true (window.has_document);
    yield settle (600);

    string told = null;
    window.read_ask_context ((text) => told = text);
    assert_nonnull (told);
    assert_true (told.contains ("Slide 1 of"));
    assert_true (told.contains ("Current speaker notes:"));

    // Closed, the pane takes no room from the slide
    screenshot (window, "ask-closed");
    assert_false (pane_room (window.ask_panel));

    window.activate_action ("ask", null);
    yield settle (600);
    screenshot (window, "ask-pane");
    // (with no model service the pane is not there at all: AI is off)
    if (Environment.get_variable ("ASK_SCRIPTED") != null) assert_true (pane_room (window.ask_panel));

    if (Environment.get_variable ("ASK_SCRIPTED") != null) {
        var draft = yield ask_scripted (window.ask_panel, "Write notes for this slide please.", "slide.set_notes", "ask-card-draft");
        // The card has not touched the notes
        assert_cmpstr (window.notes_text, CompareOperator.NE, "This slide opens the talk. Say why it matters.");
        yield accept_card (window.ask_panel, draft);
        assert_cmpint (draft.state, CompareOperator.EQ, Marble.CallState.DONE);
        assert_cmpstr (window.notes_text, CompareOperator.EQ, "This slide opens the talk. Say why it matters.");
        yield settle (500);
        screenshot (window, "ask-card-done");
    }

    // The notes go in as asked, for the slide that was asked about
    yield put_in_notes (window, "This slide opens the talk. Say why it matters.");
    assert_cmpstr (window.notes_text, CompareOperator.EQ, "This slide opens the talk. Say why it matters.");

    // Another slide on show: refused, the notes stay as they are
    if (window.slide_count > 1) {
        window.activate_action ("next-slide", null);
        yield settle (500);
        var before = window.notes_text;
        yield put_in_notes (window, "Wrong slide.");
        assert_cmpstr (window.notes_text, CompareOperator.EQ, before);
    }
    window.force_close ();
}

// A window with the fixture deck open, as most stages start.
private async Lectern.MainWindow open_deck (Lectern.Application app) {
    var window = new Lectern.MainWindow (app);
    window.present ();
    window.open_file (File.new_for_path (Environment.get_variable ("LECTERN_FIXTURE")));
    for (int i = 0; i < 50 && !window.has_document; i++) {
        yield settle (100);
    }
    assert_true (window.has_document);
    yield settle (600);
    return window;
}

// The window of a case that starts from the open deck
private Lectern.MainWindow? deck = null;
// The windows open before the case, such as the one activation leaves
private GenericArray<Gtk.Window>? open_before = null;
private unowned Lectern.Application ui_app;

private void ui_up (void* fixture) {
    open_before = new GenericArray<Gtk.Window> ();
    foreach (unowned var window in ui_app.get_windows ()) {
        open_before.add (window);
    }
}

private void deck_up (void* fixture) {
    ui_up (fixture);
    var loop = new MainLoop ();
    open_deck.begin (ui_app, (obj, res) => {
        deck = open_deck.end (res);
        loop.quit ();
    });
    loop.run ();
}

// Closes whatever documents the case opened, discarding changes, and lets them go
private void ui_down (void* fixture) {
    // GLib also calls this for a case that a filtered run leaves out, which was never set up
    if (open_before == null) {
        return;
    }
    Lectern.MainWindow[] opened = {};
    foreach (unowned var window in ui_app.get_windows ()) {
        if (window is Lectern.MainWindow && !open_before.find (window)) {
            opened += (Lectern.MainWindow) window;
        }
    }
    foreach (unowned var window in opened) {
        window.force_close ();
    }
    deck = null;
    open_before = null;
    var loop = new MainLoop ();
    settle.begin (300, (obj, res) => loop.quit ());
    loop.run ();
}

private async void add_slide (Lectern.MainWindow window) {
    var count = window.slide_count;
    window.activate_action ("new-slide", null);
    for (int i = 0; i < 50 && window.slide_count == count; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count + 1);
}

private async void stage_open (Lectern.Application app) {
    var window = new Lectern.MainWindow (app);
    window.present ();
    assert_false (window.has_document);
    screenshot (window, "welcome");

    window.open_file (File.new_for_path (Environment.get_variable ("LECTERN_FIXTURE")));
    for (int i = 0; i < 50 && !window.has_document; i++) {
        yield settle (100);
    }
    assert_true (window.has_document);
    yield settle (600);
    var slides = window.slide_count;
    assert_cmpint (slides, CompareOperator.GT, 0);
    assert_cmpint (window.current_slide, CompareOperator.EQ, 0);
    assert_false (window.has_unsaved_changes ());
    screenshot (window, "deck");
    window.force_close ();
    yield settle (300);
}

// The deck's title and bullets of slide 1, as the outline view reads them
private async Json.Object outline_slide (Lectern.MainWindow window, int index) {
    var slides = yield window.engine.outline ();
    return slides.get_object_element (index);
}

private async void stage_outline (Lectern.Application app) {
    unowned var window = deck;
    assert_true ((yield window.engine.execute ("slide.new", "{\"layout\":\"Title and Content\"}")).ok);
    yield settle (500);
    var index = 1;
    window.activate_action ("outline-view", null);
    yield settle (800);
    var view = window.outline_view;
    assert_cmpint (view.slide_count (), CompareOperator.EQ, 2);
    var entry = view.entry (index);
    assert_nonnull (entry.title);
    assert_nonnull (entry.body);
    screenshot (window, "outline");

    // What is typed reaches the slide, with a tab for each level
    entry.title.text = "Typed in the outline";
    entry.body.buffer.text = "first\nsecond";
    Gtk.TextIter second;
    entry.body.buffer.get_iter_at_line (out second, 1);
    entry.body.buffer.place_cursor (second);
    view.change_level (entry.body, 1);
    assert_cmpstr (entry.body.buffer.text, CompareOperator.EQ, "first\n\tsecond");
    yield settle (1500);
    var slide = yield outline_slide (window, index);
    assert_cmpstr (slide.get_object_member ("title").get_string_member ("text"), CompareOperator.EQ, "Typed in the outline");
    assert_cmpstr (slide.get_object_member ("body").get_string_member ("text"), CompareOperator.EQ, "first\n\tsecond");

    // A level out, and no further than the margin
    view.change_level (entry.body, -1);
    view.change_level (entry.body, -1);
    assert_cmpstr (entry.body.buffer.text, CompareOperator.EQ, "first\nsecond");

    // Text typed just before a save is in the file
    entry.title.text = "Saved straight away";
    var folder = DirUtils.make_tmp ("lectern-outline-XXXXXX");
    var copy = Path.build_filename (folder, "outline.pptx");
    assert_true (yield window.save_to (copy));
    var saved = new Lectern.Engine.Session ();
    assert_true ((yield saved.open (copy)).ok);
    var reread = (yield saved.outline ()).get_object_element (index);
    assert_cmpstr (reread.get_object_member ("title").get_string_member ("text"), CompareOperator.EQ, "Saved straight away");

    // An edit made on the slide shows in the outline
    assert_true ((yield window.engine.execute ("text.set",
        "{\"slide\":%d,\"id\":%lld,\"text\":\"From the slide\"}".printf (index, entry.title_id))).ok);
    yield view.refresh ();
    assert_cmpstr (view.entry (index).title.text, CompareOperator.EQ, "From the slide");
    window.activate_action ("outline-view", null);
}

private async void stage_turning (Lectern.Application app) {
    unowned var window = deck;
    assert_true ((yield window.engine.execute ("slide.new", "{\"layout\":\"Blank\"}")).ok);
    var shape = yield window.engine.execute ("shape.insert", "{\"preset\":\"rect\"}");
    assert_true (shape.ok);
    assert_true (shape.state.get_boolean_member ("turnable"));
    yield window.shape_popover.read_geometry ();
    assert_true (window.shape_popover.can_turn);
    assert_false (shape.state.get_object_member ("overlay").get_null_member ("rotate"));

    foreach (var insert in new string[] { "insert.table", "insert.chart" }) {
        var made = yield window.engine.execute (insert, insert == "insert.table" ? "{\"rows\":2,\"cols\":2}" : "{\"type\":\"column\"}");
        assert_true (made.ok);
        assert_false (made.state.get_boolean_member ("turnable"));
        assert_true (made.state.get_object_member ("overlay").get_null_member ("rotate"));
        yield window.shape_popover.read_geometry ();
        assert_false (window.shape_popover.can_turn);
    }
}

private async void stage_restore_theme (Lectern.Application app) {
    // A presentation with a theme of its own: one that is not among the built-in ones when it is opened
    assert_true ((yield deck.engine.execute ("design.variant", "{\"index\":1}")).ok);
    var folder = DirUtils.make_tmp ("lectern-theme-XXXXXX");
    var copy = Path.build_filename (folder, "themed.pptx");
    assert_true (yield deck.save_to (copy));
    var window = new Lectern.MainWindow (app);
    window.present ();
    var themed = Path.build_filename (folder, "reopened.pptx");
    File.new_for_path (copy).copy (File.new_for_path (themed), FileCopyFlags.NONE);
    window.open_file (File.new_for_path (themed));
    for (int i = 0; i < 50 && !window.has_document; i++) {
        yield settle (100);
    }
    yield settle (600);
    yield window.design_popover.load ();
    var restore = window.design_popover.restore_button;
    assert_true (restore.visible);
    assert_false (restore.sensitive);
    var themes = Json.from_string ((yield window.engine.execute ("design.themes")).result).get_object ().get_array_member ("themes");
    var other = themes.get_object_element (themes.get_length () - 1).get_string_member ("name");
    assert_true ((yield window.engine.execute ("design.theme", "{\"name\":\"%s\"}".printf (other))).ok);
    yield window.design_popover.load ();
    assert_true (restore.sensitive);
    restore.clicked ();
    yield settle (800);
    assert_false (restore.sensitive);
    window.force_close ();
}

private async void stage_small_pdf (Lectern.Application app) {
    unowned var window = deck;
    var folder = DirUtils.make_tmp ("lectern-pdf-XXXXXX");
    // Noise does not compress, so the resolution it is kept at shows in the size of the file
    var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 2400, 1600);
    unowned uint8[] pixels = pixbuf.get_pixels_with_length ();
    for (int i = 0; i < pixels.length; i++) {
        pixels[i] = (uint8) Random.int_range (0, 256);
    }
    var picture = Path.build_filename (folder, "noise.png");
    pixbuf.save (picture, "png");
    assert_true ((yield window.engine.execute ("slide.new", "{\"layout\":\"Blank\"}")).ok);
    assert_true ((yield window.engine.execute ("insert.picture", "{\"path\":\"%s\"}".printf (picture))).ok);

    var full = Path.build_filename (folder, "full.pdf");
    assert_true (yield window.export_pdf_to (full));
    window.pdf_dpi = 72;
    var small = Path.build_filename (folder, "small.pdf");
    assert_true (yield window.export_pdf_to (small));
    window.pdf_dpi = 0;
    var whole = File.new_for_path (full).query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size ();
    var reduced = File.new_for_path (small).query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size ();
    assert_true (reduced < whole / 2);
    assert_nonnull (window.lookup_action ("export-small-pdf"));
}

private async void stage_replace_in_notes (Lectern.Application app) {
    unowned var window = deck;
    var finder = new Lectern.DeckFinder (window.engine);
    window.notes_text = "umbrella";
    yield settle (1200);
    var options = OculusCraft.FindOptions ();
    yield finder.find_match ("umbrella", options, true);
    yield finder.replace_match ("umbrella", "parasol", options, false);
    var notes = yield window.engine.execute ("slide.inspect", "{}");
    assert_cmpstr (Json.from_string (notes.result).get_object ().get_string_member ("notes"), CompareOperator.EQ, "parasol");
}

private async void stage_find_and_notes (Lectern.Application app) {
    unowned var window = deck;
    // Find looks through the slides' text, case-insensitively, and says when there is none.
    assert_cmpstr ((yield window.find_text ("GOLDEN")), CompareOperator.EQ, "1 of 1");
    // The match is left selected for typing over; leave the text before going on.
    yield settle (500);
    assert_true ((yield window.engine.execute ("text.exit")).ok);
    assert_cmpstr ((yield window.find_text ("no such words")), CompareOperator.EQ, "No matches");
    assert_cmpstr (window.notes_text, CompareOperator.EQ, "");
    window.notes_text = "Say hello first";
    yield settle (1000);
    assert_true (window.has_unsaved_changes ());
    window.activate_action ("undo", null);
    yield settle (500);
    assert_false (window.has_unsaved_changes ());
}

private async void stage_step_through (Lectern.Application app) {
    unowned var window = deck;
    var slides = window.slide_count;
    // Step through the slides with the actions the keys use.
    if (slides > 1) {
        window.activate_action ("next-slide", null);
        assert_cmpint (window.current_slide, CompareOperator.EQ, 1);
        window.activate_action ("previous-slide", null);
        assert_cmpint (window.current_slide, CompareOperator.EQ, 0);
    }
    window.activate_action ("zoom-in", null);
    yield settle (300);
    window.activate_action ("zoom-reset", null);
}

private async void stage_save_and_export (Lectern.Application app) {
    unowned var window = deck;
    var slides = window.slide_count;
    // Save a copy as .pptx and open it in a second window.
    var folder = DirUtils.make_tmp ("lectern-smoke-XXXXXX");
    var copy = Path.build_filename (folder, "copy.pptx");
    assert_true (yield window.save_to (copy));
    assert_true (FileUtils.test (copy, FileTest.EXISTS));
    assert_cmpstr (window.document_path, CompareOperator.EQ, copy);
    assert_false (window.has_unsaved_changes ());

    var second = new Lectern.MainWindow (app);
    second.present ();
    // Under another name: a file that is already open is shown in its own window instead of opened twice.
    var reopened = Path.build_filename (folder, "reopened.pptx");
    assert_true (File.new_for_path (copy).copy (File.new_for_path (reopened), FileCopyFlags.NONE));
    second.open_file (File.new_for_path (reopened));
    for (int i = 0; i < 50 && !second.has_document; i++) {
        yield settle (100);
    }
    assert_true (second.has_document);
    assert_cmpint (second.slide_count, CompareOperator.EQ, slides);

    // A PDF of every slide.
    var pdf = Path.build_filename (folder, "deck.pdf");
    assert_true (yield window.export_pdf_to (pdf));
    uint8[] header;
    FileUtils.get_data (pdf, out header);
    assert_cmpint (header.length, CompareOperator.GT, 1000);
    assert_cmpint (header[0], CompareOperator.EQ, '%');
    assert_cmpint (header[1], CompareOperator.EQ, 'P');
    assert_cmpint (header[2], CompareOperator.EQ, 'D');
    assert_cmpint (header[3], CompareOperator.EQ, 'F');

    second.force_close ();
    FileUtils.unlink (copy);
    FileUtils.unlink (reopened);
    FileUtils.unlink (pdf);
    DirUtils.remove (folder);
}

private async void stage_edit_and_format (Lectern.Application app) {
    unowned var window = deck;
    // Editing: a click on a shape selects it, dragging moves it, Undo puts it back.
    var info = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    assert_true (info.ok);
    var moved = false;
    var revision = window.generation;
    var probe = yield find_shape_point (window);
    yield window.canvas.pointer_at ("down", probe.x, probe.y);
    yield window.canvas.pointer_at ("drag", probe.x + 30, probe.y + 20);
    yield window.canvas.pointer_at ("up", probe.x + 30, probe.y + 20);
    yield settle (300);
    moved = window.generation != revision;
    assert_true (moved);
    assert_true (window.has_unsaved_changes ());
    window.activate_action ("undo", null);
    yield settle (500);
    assert_false (window.has_unsaved_changes ());
    window.activate_action ("redo", null);
    yield settle (500);
    assert_true (window.has_unsaved_changes ());

    // Formatting follows the selection: the engine describes it and a command changes it.
    var fmt = yield window.engine.execute ("format.state");
    assert_true (fmt.ok);
    assert_true (fmt.result.contains ("\"bold\":false"));
    assert_true ((yield window.engine.execute ("format.bold", "{\"on\":true}")).ok);
    fmt = yield window.engine.execute ("format.state");
    assert_true (fmt.result.contains ("\"bold\":true"));
    window.activate_action ("undo", null);
    yield settle (500);
}

private async void stage_slide_operations (Lectern.Application app) {
    unowned var window = deck;
    // Slide operations: new and duplicate add slides, delete removes one, and the sorter follows.
    var count = window.slide_count;
    window.activate_action ("new-slide", null);
    for (int i = 0; i < 50 && window.slide_count == count; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count + 1);
    assert_cmpint (window.current_slide, CompareOperator.EQ, 1);
    window.activate_action ("duplicate-slide", null);
    for (int i = 0; i < 50 && window.slide_count == count + 1; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count + 2);
    window.activate_action ("move-slide-up", null);
    yield settle (700);
    assert_cmpint (window.current_slide, CompareOperator.EQ, 1);
    assert_cmpint (window.slide_count, CompareOperator.EQ, count + 2);
    window.activate_action ("delete-slide", null);
    for (int i = 0; i < 50 && window.slide_count == count + 2; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count + 1);
    window.activate_action ("delete-slide", null);
    yield settle (700);
    assert_cmpint (window.slide_count, CompareOperator.EQ, count);
}

private async void stage_insert (Lectern.Application app) {
    unowned var window = deck;
    // Insert puts an object on the slide: the revision moves and it is selected.
    var before_insert = window.generation;
    window.activate_action ("insert", new Variant.string ("ellipse"));
    for (int i = 0; i < 50 && window.generation == before_insert; i++) {
        yield settle (100);
    }
    assert_cmpint64 (window.generation, CompareOperator.NE, before_insert);
    var after = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    assert_true (after.result.contains ("ellipse"));
    window.activate_action ("undo", null);
    yield settle (500);

    // A picture file goes onto the slide through the engine (the chooser only supplies the path).
    var pixels = new uint8[8 * 8 * 4];
    for (int i = 0; i < pixels.length; i += 4) {
        pixels[i] = 200;
        pixels[i + 3] = 255;
    }
    var png = Path.build_filename (Environment.get_tmp_dir (), "lectern-ui-picture.png");
    new Gdk.MemoryTexture (8, 8, Gdk.MemoryFormat.R8G8B8A8, new Bytes (pixels), 32).save_to_png (png);
    var pic_before = window.generation;
    var pic = yield window.engine.execute ("insert.picture", "{\"path\":\"%s\"}".printf (png));
    assert_true (pic.ok);
    assert_cmpint64 (pic.state.get_int_member ("revision"), CompareOperator.NE, pic_before);
    FileUtils.unlink (png);
    window.activate_action ("undo", null);
    yield settle (500);
}

private async void stage_slide_show (Lectern.Application app) {
    unowned var window = deck;
    var count = window.slide_count;
    // The slide show opens full screen on the first slide, fades to the next and ends when closed.
    window.activate_action ("new-slide", null);
    for (int i = 0; i < 50 && window.slide_count == count; i++) {
        yield settle (100);
    }
    foreach (var kind in new string[] { "fade", "push", "cover", "uncover", "wipe", "zoom", "morph" }) {
        assert_true ((yield window.engine.execute ("transition.set", "{\"kind\":\"%s\",\"option\":\"%s\",\"duration\":200,\"index\":1}".printf (kind, kind == "zoom" ? "in" : "l"))).ok);
        window.activate_action ("present", null);
        for (int i = 0; i < 30 && window.show == null; i++) {
            yield settle (100);
        }
        assert_nonnull (window.show);
        for (int i = 0; i < 50 && !window.show.ready; i++) {
            yield settle (100);
        }
        assert_true (window.show.ready);
        assert_cmpint (window.show.current, CompareOperator.EQ, 0);
        window.show.next ();
        for (int i = 0; i < 50 && window.show.current != 1; i++) {
            yield settle (100);
        }
        assert_cmpint (window.show.current, CompareOperator.EQ, 1);
        yield settle (500);
        window.show.previous ();
        yield settle (700);
        assert_cmpint (window.show.current, CompareOperator.EQ, 0);
        window.show.close ();
        yield settle (500);
        assert_null (window.show);
    }
    // The presenter view follows the show: position, notes and the next slide, and ending one ends the other.
    window.activate_action ("present", null);
    for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
        yield settle (100);
    }
    yield window.open_presenter ();
    assert_nonnull (window.presenter);
    yield settle (700);
    assert_true (window.presenter.position_text.contains ("1"));
    assert_true (window.presenter.position_text.contains ("2"));
    window.show.next ();
    yield settle (900);
    assert_true (window.presenter.position_text.has_prefix ("Slide 2"));
    screenshot (window.presenter, "presenter");
    window.show.close ();
    yield settle (500);
    assert_null (window.show);
    assert_null (window.presenter);
}

private async void stage_presenter_view (Lectern.Application app) {
    unowned var window = deck;
    yield add_slide (window);
    // Alt+F5: the show with the presenter view, on one screen too.
    window.activate_action ("present-presenter", null);
    for (int k = 0; k < 80 && window.presenter == null; k++) {
        yield settle (100);
    }
    assert_nonnull (window.show);
    assert_nonnull (window.presenter);
    window.show.close ();
    yield settle (700);
    assert_null (window.show);
    assert_null (window.presenter);
}

private async void stage_transition_effects (Lectern.Application app) {
    unowned var window = deck;
    yield add_slide (window);
    string[] kinds = { "split", "blinds", "checker", "dissolve", "flash", "shape", "clock", "randomBar", "doors", "comb" };
    foreach (var kind in kinds) {
        assert_true ((yield window.engine.execute ("slide.go", "{\"index\":1}")).ok);
        assert_true ((yield window.engine.execute ("transition.set", "{\"kind\":\"%s\",\"duration\":400,\"index\":1}".printf (kind))).ok);
        window.activate_action ("present", null);
        for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
            yield settle (100);
        }
        window.show.next ();
        yield settle (200);
        if (kind == "checker" || kind == "clock") {
            screenshot (window.show, "transition-" + kind);
        }
        yield settle (700);
        assert_cmpint (window.show.current, CompareOperator.EQ, 1);
        window.show.close ();
        yield settle (300);
    }
    assert_true ((yield window.engine.execute ("transition.set", "{\"kind\":\"none\",\"index\":1}")).ok);
}

private async void stage_dragging (Lectern.Application app) {
    unowned var window = deck;
    var other = new Lectern.MainWindow (window.application);
    other.present ();
    other.on_new (null);
    yield settle (1200);
    assert_true ((yield other.engine.execute ("shape.insert", "{\"preset\":\"rect\",\"rect\":[100,100,200,100]}")).ok);
    yield drag (other, 150, 150, 250, 190);
    var box = yield first_box (other);
    assert_cmpfloat (Math.fabs (box[0] - 200), CompareOperator.LT, 8);
    assert_cmpfloat (Math.fabs (box[1] - 140), CompareOperator.LT, 8);
    yield drag (other, box[0] + box[2], box[1] + box[3], box[0] + box[2] + 60, box[1] + box[3] + 40);
    var bigger = yield first_box (other);
    assert_cmpfloat (bigger[2], CompareOperator.GT, box[2] + 40);
    assert_cmpfloat (bigger[3], CompareOperator.GT, box[3] + 20);

    assert_true ((yield other.engine.execute ("slide.new", "{\"layout\":\"Picture with Caption\"}")).ok);
    var slide = Json.from_string ((yield other.engine.execute ("slide.inspect", "{\"index\":1}")).result).get_object ();
    double px = -1, py = -1;
    var shapes = slide.get_array_member ("shapes");
    for (int i = 0; i < shapes.get_length (); i++) {
        var shape_box = shapes.get_object_element (i).get_array_member ("box");
        var placeholder = shapes.get_object_element (i).get_string_member_with_default ("placeholder", "");
        if (placeholder.down ().has_prefix ("pic")) {
            px = shape_box.get_double_element (0) + shape_box.get_double_element (2) / 2;
            py = shape_box.get_double_element (1) + shape_box.get_double_element (3) / 2;
        }
    }
    if (px < 0) {
        printerr ("placeholders: %s\n", (yield other.engine.execute ("slide.inspect", "{\"index\":1}")).result);
    }
    assert_cmpfloat (px, CompareOperator.GE, 0);
    yield other.canvas.pointer_at ("down", px, py);
    yield other.canvas.pointer_at ("up", px, py);
    var fill_png = Path.build_filename (Environment.get_tmp_dir (), "lectern-smoke-placeholder.png");
    new Gdk.MemoryTexture (8, 8, Gdk.MemoryFormat.R8G8B8A8, new Bytes (new uint8[256]), 32).save_to_png (fill_png);
    assert_true ((yield other.engine.execute ("insert.picture", "{\"path\":\"%s\"}".printf (fill_png))).ok);
    var filled = Json.from_string ((yield other.engine.execute ("slide.inspect", "{\"index\":1}")).result).get_object ();
    assert_cmpuint (filled.get_array_member ("shapes").get_length (), CompareOperator.EQ, shapes.get_length ());
    other.force_close ();
    yield settle (300);
}

private async void stage_keyboard_and_clipboard (Lectern.Application app) {
    unowned var window = deck;
    var keys = new Lectern.MainWindow (window.application);
    keys.present ();
    keys.on_new (null);
    yield settle (1200);
    // A presentation that was only just created already has its layouts (the galleries were empty without them).
    assert_cmpstr (keys.layout_names.strip (), CompareOperator.NE, "");
    keys.canvas.grab_focus ();
    keys.canvas.leave (false);
    assert_nonnull (keys.focus_widget);
    assert_true (keys.focus_widget != keys.canvas);
    assert_true ((yield keys.engine.execute ("shape.insert", "{\"preset\":\"rect\",\"rect\":[100,300,200,100]}")).ok);
    var before = (yield count_shapes (keys));
    keys.canvas.grab_focus ();
    yield keys.canvas.copy (false);
    yield settle (300);
    yield keys.canvas.paste ();
    assert_cmpuint ((yield count_shapes (keys)), CompareOperator.EQ, before + 1);
    assert_true ((yield keys.engine.execute ("slide.new", "{\"layout\":\"Title Only\"}")).ok);
    yield keys.move_slide (1, 0);
    var first = Json.from_string ((yield keys.engine.execute ("slide.inspect", "{\"index\":0}")).result).get_object ();
    assert_cmpstr (first.get_string_member_with_default ("layout", ""), CompareOperator.NE, "Title Slide");
    // Selected text is highlighted: the state carries a quad for it.
    assert_true ((yield keys.engine.execute ("insert.textBox", "{\"text\":\"Highlight me\",\"rect\":[100,100,400,80]}")).ok);
    assert_true ((yield keys.engine.execute ("text.edit", "{}")).ok);
    var selected = yield keys.engine.execute ("text.select", "{\"anchor\":[0,0],\"caret\":[0,9]}");
    assert_true (selected.ok);
    var overlay = selected.state.get_object_member ("overlay");
    assert_cmpuint (overlay.get_array_member ("highlight").get_length (), CompareOperator.GT, 0);
    keys.canvas.set_overlay (selected.state);
    keys.canvas.refresh ();
    yield settle (800);
    screenshot (keys, "highlight");
    keys.force_close ();
    yield settle (300);
}

private async void stage_layout_gallery (Lectern.Application app) {
    unowned var window = deck;
    window.layout_gallery.popup ();
    yield settle (2500);
    assert_cmpint (window.gallery_count, CompareOperator.GT, 0);
    assert_cmpint (window.gallery_count, CompareOperator.EQ, window.layout_names.strip ().split ("\n").length);
    window.layout_gallery.popdown ();
    window.activate_action ("change-layout", null);
    yield settle (1500);
    assert_true (window.change_gallery.visible);
    window.change_gallery.popdown ();
}

private async void stage_new_from_template (Lectern.Application app) {
    unowned var window = deck;
    var open_before = new GenericSet<Gtk.Widget> (direct_hash, direct_equal);
    foreach (var top in Gtk.Window.list_toplevels ()) {
        if (top is Lectern.MainWindow) {
            open_before.add (top);
        }
    }
    var windows_before = open_before.length;
    var listing = new Lectern.Engine.Session ();
    var starters = yield listing.execute ("file.templates", "{}");
    assert_true (starters.ok);
    var first = Json.from_string (starters.result).get_object ().get_array_member ("templates").get_object_element (0).get_string_member ("name");
    window.on_new (first);
    yield settle (1500);
    Lectern.MainWindow? created = null;
    foreach (var top in Gtk.Window.list_toplevels ()) {
        if (top is Lectern.MainWindow && !open_before.contains (top)) {
            created = (Lectern.MainWindow) top;
        }
    }
    assert_nonnull (created);
    assert_true (created.has_document);
    assert_cmpint (created.slide_count, CompareOperator.GT, 0);
    created.force_close ();
    yield settle (300);
    var windows_after = 0;
    foreach (var top in Gtk.Window.list_toplevels ()) {
        if (top is Lectern.MainWindow) {
            windows_after++;
        }
    }
    assert_cmpuint (windows_after, CompareOperator.EQ, windows_before);
}

private async void stage_two_monitors (Lectern.Application app) {
    unowned var window = deck;
    yield add_slide (window);
    if (Gdk.Display.get_default ().get_monitors ().get_n_items () < 2) {
        Test.skip ("needs two monitors");
    } else {
        window.activate_action ("present", null);
        for (int i = 0; i < 80 && (window.show == null || !window.show.ready || window.presenter == null); i++) {
            yield settle (100);
        }
        assert_nonnull (window.show);
        assert_nonnull (window.presenter);
        var display = Gdk.Display.get_default ();
        var show_monitor = display.get_monitor_at_surface (window.show.get_surface ());
        var main_monitor = display.get_monitor_at_surface (window.get_surface ());
        assert_nonnull (show_monitor);
        assert_nonnull (main_monitor);
        assert_true (show_monitor != main_monitor);
        print ("two-monitor stage ran\n");
        window.show.close ();
        yield settle (500);
        assert_null (window.show);
        assert_null (window.presenter);
    }
}

private async void stage_animations (Lectern.Application app) {
    unowned var window = deck;
    var slides_before = window.slide_count;
    window.activate_action ("new-slide", null);
    for (int i = 0; i < 50 && window.slide_count == slides_before; i++) {
        yield settle (100);
    }
    assert_true ((yield window.engine.execute ("slide.go", "{\"index\":0}")).ok);
    var anim = yield window.engine.execute ("animation.add", "{\"effect\":\"fly\",\"class\":\"entrance\",\"start\":\"onClick\",\"duration\":3000,\"ids\":[258]}");
    assert_true (anim.ok);
    window.activate_action ("present", null);
    for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
        yield settle (100);
    }
    window.show.next ();
    yield settle (1000);
    assert_cmpint (window.show.current, CompareOperator.EQ, 0);
    assert_cmpint (window.show.steps, CompareOperator.EQ, 1);
    assert_cmpint (window.show.step, CompareOperator.EQ, 1);
    screenshot (window.show, "show-animation");
    yield settle (3000);
    assert_cmpint (window.show.current, CompareOperator.EQ, 0);
    window.show.next ();
    for (int i = 0; i < 50 && window.show.current != 1; i++) {
        yield settle (100);
    }
    assert_cmpint (window.show.current, CompareOperator.EQ, 1);
    window.show.close ();
    yield settle (500);
    assert_true ((yield window.engine.execute ("animation.clear", "{\"index\":0}")).ok);
    window.activate_action ("delete-slide", null);
    for (int i = 0; i < 50 && window.slide_count != slides_before; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, slides_before);
}

private async void stage_layouts (Lectern.Application app) {
    unowned var window = deck;
    assert_cmpstr (window.layout_names, CompareOperator.NE, "");
    var layout = window.layout_names.split ("\n")[0];
    var count_before = window.slide_count;
    window.activate_action ("new-slide-layout", new Variant.string (layout));
    for (int i = 0; i < 50 && window.slide_count == count_before; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count_before + 1);
    window.activate_action ("slide-layout", new Variant.string (layout));
    yield settle (500);
    window.activate_action ("delete-slide", null);
    for (int i = 0; i < 50 && window.slide_count != count_before; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count_before);
}

private async void stage_design (Lectern.Application app) {
    unowned var window = deck;
    yield window.design_popover.load ();
    assert_true (window.design_popover.is_loaded ());
    var gallery = yield window.engine.execute ("design.themes", "{}");
    assert_true (gallery.ok);
    var themes = Json.from_string (gallery.result).get_object ().get_array_member ("themes");
    assert_cmpuint (themes.get_length (), CompareOperator.GT, 1);
    var name = themes.get_object_element (1).get_string_member ("name");
    var applied = yield window.engine.execute ("design.theme", "{\"name\":\"" + name + "\"}");
    assert_true (applied.ok);
    var variant = yield window.engine.execute ("design.variant", "{\"index\":1}");
    assert_true (variant.ok);
    yield window.design_popover.load ();
    var bg = yield window.engine.execute ("design.background", "{\"color\":\"#d9e2f3\"}");
    assert_true (bg.ok);
    var resized = yield window.engine.execute ("design.slideSize", "{\"preset\":\"standard\",\"scale\":\"maximize\"}");
    assert_true (resized.ok);
    var restored = yield window.engine.execute ("design.slideSize", "{\"preset\":\"widescreen\",\"scale\":\"maximize\"}");
    assert_true (restored.ok);
    assert_true ((yield window.engine.execute ("design.background", "{\"reset\":true}")).ok);
}

private async void stage_comments (Lectern.Application app) {
    unowned var window = deck;
    yield window.comments_popover.refresh ();
    var comments_before = window.comments_popover.count;
    assert_true (yield window.comments_popover.add_comment_text ("Check this figure"));
    assert_cmpint (window.comments_popover.count, CompareOperator.EQ, comments_before + 1);
    assert_true ((yield window.engine.execute ("comment.reply", "{\"index\":%d,\"text\":\"Done\"}".printf (comments_before))).ok);
    assert_true ((yield window.engine.execute ("comment.resolve", "{\"index\":%d,\"resolved\":true}".printf (comments_before))).ok);
    assert_true ((yield window.engine.execute ("comment.delete", "{\"index\":%d}".printf (comments_before))).ok);
    yield window.comments_popover.refresh ();
    assert_cmpint (window.comments_popover.count, CompareOperator.EQ, comments_before);
}

private async void stage_slide_links (Lectern.Application app) {
    unowned var window = deck;
    yield add_slide (window);
    assert_true ((yield window.engine.execute ("slide.go", "{\"index\":0}")).ok);
    var inspected = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    var first = Json.from_string (inspected.result).get_object ().get_array_member ("shapes").get_object_element (0);
    var box = first.get_array_member ("box");
    var cx = box.get_double_element (0) + box.get_double_element (2) / 2;
    var cy = box.get_double_element (1) + box.get_double_element (3) / 2;
    yield window.canvas.pointer_at ("down", cx, cy);
    yield window.canvas.pointer_at ("up", cx, cy);
    var linked = yield window.engine.execute ("insert.hyperlink", "{\"slide\":1}");
    assert_true (linked.ok);
    window.activate_action ("present", null);
    for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
        yield settle (100);
    }
    assert_cmpint (window.show.current, CompareOperator.EQ, 0);
    window.show.click_slide.begin (cx, cy);
    for (int i = 0; i < 50 && window.show.current != 1; i++) {
        yield settle (100);
    }
    assert_cmpint (window.show.current, CompareOperator.EQ, 1);
    window.show.close ();
    yield settle (500);
    window.activate_action ("undo", null);
    yield settle (500);
}

private async void stage_link_dialog (Lectern.Application app) {
    unowned var window = deck;
    var spot2 = yield find_shape_point (window);
    yield window.canvas.pointer_at ("down", spot2.x, spot2.y);
    yield window.canvas.pointer_at ("up", spot2.x, spot2.y);
    assert_true (yield window.set_link ("https://example.org", 0));
    assert_true (yield window.remove_link ());
    window.activate_action ("undo", null);
    yield settle (300);
    window.activate_action ("undo", null);
    yield settle (500);
}

private async void stage_spelling (Lectern.Application app) {
    unowned var window = deck;
    var added_box = yield window.engine.execute ("insert.textBox", "{\"text\":\"This is teh answer\"}");
    assert_true (added_box.ok);
    assert_true (yield window.check_spelling ());
    assert_nonnull (window.spelling_dialog);
    assert_cmpint (window.spelling_dialog.remaining, CompareOperator.GT, 0);
    window.spelling_dialog.response (Gtk.ResponseType.NO);
    window.spelling_dialog.response (Gtk.ResponseType.CLOSE);
    yield settle (300);
    window.activate_action ("undo", null);
    yield settle (500);
}

private async void stage_thesaurus (Lectern.Application app) {
    unowned var window = deck;
    assert_true (yield window.look_up ("happy"));
    assert_nonnull (window.thesaurus_dialog);
    assert_cmpint (window.thesaurus_dialog.synonym_count, CompareOperator.GT, 0);
    window.thesaurus_dialog.response (Gtk.ResponseType.CLOSE);
    yield settle (300);
    assert_false (yield window.look_up ("qzxqzx"));
    assert_null (window.thesaurus_dialog);

    // Picking a synonym replaces the word at the caret
    var box = yield window.engine.execute ("insert.textBox", "{\"text\":\"happy\"}");
    assert_true (box.ok);
    var id = object_of (box.result).get_int_member ("id");
    assert_true ((yield window.engine.execute ("text.edit", "{\"id\":%lld,\"at\":[0,2]}".printf (id))).ok);
    assert_true (yield window.look_up ());
    var synonym = first_synonym (window.thesaurus_dialog);
    assert_nonnull (synonym);
    synonym.clicked ();
    yield settle (500);
    var after = yield window.engine.execute ("shape.inspect", "{\"id\":%lld}".printf (id));
    assert_false ("\"happy\"" in after.result);
    assert_null (window.thesaurus_dialog);
}

private Json.Object object_of (string json) {
    try {
        return Json.from_string (json).get_object ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

// The dialog's synonym buttons are the flat ones
private Gtk.Button? first_synonym (Gtk.Widget root) {
    if (root is Gtk.Button && root.has_css_class ("flat") && root.get_parent () is Gtk.FlowBoxChild) {
        return (Gtk.Button) root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = first_synonym (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private async void stage_charts (Lectern.Application app) {
    unowned var window = deck;
    var slides_before_chart = window.slide_count;
    window.activate_action ("new-slide", null);
    for (int i = 0; i < 50 && window.slide_count == slides_before_chart; i++) {
        yield settle (100);
    }
    window.activate_action ("insert", new Variant.string ("chart:column"));
    yield settle (800);
    assert_true (yield window.edit_chart_data ());
    assert_nonnull (window.chart_dialog);
    var json = window.chart_dialog.to_params ();
    assert_true (json.contains ("\"series\""));
    var rows_before = window.chart_dialog.row_count;
    var series_before = window.chart_dialog.series_count;
    assert_cmpint (rows_before, CompareOperator.GT, 1);
    assert_cmpint (series_before, CompareOperator.GT, 1);
    window.chart_dialog.remove_row (0);
    window.chart_dialog.remove_series (0);
    assert_cmpint (window.chart_dialog.row_count, CompareOperator.EQ, rows_before - 1);
    assert_cmpint (window.chart_dialog.series_count, CompareOperator.EQ, series_before - 1);
    var shrunk = Json.from_string (window.chart_dialog.to_params ()).get_object ();
    assert_cmpuint (shrunk.get_array_member ("categories").get_length (), CompareOperator.EQ, rows_before - 1);
    assert_cmpuint (shrunk.get_array_member ("series").get_length (), CompareOperator.EQ, series_before - 1);
    window.chart_dialog.response (Gtk.ResponseType.CANCEL);
    yield settle (300);
    var inspected_chart = yield window.engine.execute ("slide.inspect", "{}");
    var chart_shape = Json.from_string (inspected_chart.result).get_object ().get_array_member ("shapes");
    int64 chart_id = -1;
    for (int i = 0; i < chart_shape.get_length (); i++) {
        if (chart_shape.get_object_element (i).has_member ("chart")) {
            chart_id = chart_shape.get_object_element (i).get_int_member ("id");
        }
    }
    assert_cmpint64 (chart_id, CompareOperator.GE, 0);
    assert_true (yield window.apply_chart_data (chart_id,
        "{\"categories\":[\"A\",\"B\"],\"series\":[{\"name\":\"S1\",\"values\":[1.5,2.5]}]}",
        "{\"type\":\"line\"}", "{\"title\":\"Sales\",\"legend\":\"t\",\"dataLabels\":true}"));
    var chart_after = yield window.engine.execute ("slide.inspect", "{}");
    assert_true (chart_after.result.contains ("\"S1\""));
    assert_true (chart_after.result.contains ("Sales"));
    window.activate_action ("delete-slide", null);
    for (int i = 0; i < 50 && window.slide_count != slides_before_chart; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, slides_before_chart);
}

private async void stage_diagrams_and_decorative_text (Lectern.Application app) {
    unowned var window = deck;
    var shapes_now = (yield window.engine.execute ("slide.inspect", "{}")).result.length;
    assert_true (yield window.insert_diagram ("process", { "One", "Two", "Three" }));
    var outline = yield window.diagram_outline ();
    assert_nonnull (outline);
    assert_cmpint (outline.length, CompareOperator.EQ, 3);
    assert_cmpstr (outline[1], CompareOperator.EQ, "Two");
    assert_true (yield window.apply_diagram ({ "One", "\tSub", "Four", "Five" }, "cycle", "intense", "accent2"));
    outline = yield window.diagram_outline ();
    assert_nonnull (outline);
    assert_cmpint (outline.length, CompareOperator.EQ, 4);
    assert_cmpstr (outline[1], CompareOperator.EQ, "\tSub");
    assert_true (yield window.insert_decorative_text ("Hello", 2));
    var shapes_later = (yield window.engine.execute ("slide.inspect", "{}")).result.length;
    assert_cmpint (shapes_later, CompareOperator.GT, shapes_now);
    for (int i = 0; i < 6; i++) {
        window.activate_action ("undo", null);
        yield settle (300);
    }
}

private async void stage_transition_gallery (Lectern.Application app) {
    unowned var window = deck;
    assert_true (yield window.transition_popover.choose ("push", 0));
    yield settle (500);
    assert_cmpint (window.transition_popover.kind_count, CompareOperator.GT, 5);
    var after_set = yield window.engine.execute ("slide.inspect", "{\"index\":0}");
    assert_true (after_set.result.contains ("\"push\""));
    assert_true (yield window.transition_popover.run ("transition.timing", "{\"duration\":800,\"index\":0}"));
    assert_true (yield window.transition_popover.run ("transition.set", "{\"kind\":\"none\",\"index\":0}"));
}

private async void stage_animation_pane (Lectern.Application app) {
    unowned var window = deck;
    var spot4 = yield find_shape_point (window);
    yield window.canvas.pointer_at ("down", spot4.x, spot4.y);
    yield window.canvas.pointer_at ("up", spot4.x, spot4.y);
    assert_true (yield window.animation_popover.add_selected ());
    assert_cmpint (window.animation_popover.count, CompareOperator.EQ, 1);
    assert_true (yield window.animation_popover.add_selected ());
    assert_cmpint (window.animation_popover.count, CompareOperator.EQ, 2);
    assert_true (yield window.animation_popover.run ("animation.move", "{\"index\":1,\"to\":0}"));
    assert_true (yield window.animation_popover.run ("animation.remove", "{\"index\":0}"));
    assert_cmpint (window.animation_popover.count, CompareOperator.EQ, 1);
    assert_true (yield window.animation_popover.run ("animation.clear", "{\"index\":%d}".printf (window.animation_popover.slide_index)));
    assert_cmpint (window.animation_popover.count, CompareOperator.EQ, 0);
}

private async void stage_shape_formatting (Lectern.Application app) {
    unowned var window = deck;
    var spot3 = yield find_shape_point (window);
    yield window.canvas.pointer_at ("down", spot3.x, spot3.y);
    yield window.canvas.pointer_at ("up", spot3.x, spot3.y);
    var history_before = Json.from_string ((yield window.engine.execute ("document.inspect", "{}")).result).get_object ();
    var label_before = history_before.get_null_member ("undo") ? "" : history_before.get_string_member ("undo");
    assert_true (yield window.shape_popover.run ("shape.fill", "{\"color\":\"#c0392b\"}"));
    assert_true (yield window.shape_popover.run ("shape.line", "{\"width\":3}"));
    assert_true (yield window.shape_popover.run ("arrange.bringToFront", "{}"));
    assert_true (yield window.shape_popover.run ("arrange.align", "{\"edge\":\"left\"}"));
    assert_true (yield window.shape_popover.run ("shape.sizePosition", "{\"x\":40,\"y\":40,\"w\":200,\"h\":100}"));
    // Undo back to where the stage started (some of the commands may not make a step of their own).
    for (int i = 0; i < 8; i++) {
        var now = Json.from_string ((yield window.engine.execute ("document.inspect", "{}")).result).get_object ();
        var label_now = now.get_null_member ("undo") ? "" : now.get_string_member ("undo");
        if (label_now == label_before) {
            break;
        }
        window.activate_action ("undo", null);
        yield settle (250);
    }
}

private async void stage_preferences (Lectern.Application app) {
    unowned var window = deck;
    window.activate_action ("preferences", null);
    yield settle (300);
    Lectern.Application.settings.set_boolean ("presenter-view", false);
    assert_false (Lectern.Application.settings.get_boolean ("presenter-view"));
    Lectern.Application.settings.set_boolean ("presenter-view", true);
    foreach (var top in Gtk.Window.list_toplevels ()) {
        if (top is Granite.Dialog) {
            ((Gtk.Window) top).destroy ();
        }
    }
    yield settle (200);
}

private async void stage_media (Lectern.Application app) {
    unowned var window = deck;
    var before_media = window.slide_count;
    window.activate_action ("new-slide", null);
    for (int i = 0; i < 50 && window.slide_count == before_media; i++) {
        yield settle (100);
    }
    uint8[] clip_bytes;
    FileUtils.get_data (Environment.get_variable ("LECTERN_CLIP") ?? "", out clip_bytes);
    var added = yield window.engine.execute ("insert.video", "{\"name\":\"clip.ogv\",\"data\":\"" + Base64.encode (clip_bytes) + "\"}");
    assert_true (added.ok);
    var video_id = Json.from_string (added.result).get_object ().get_int_member ("id");
    var media_effect = yield window.engine.execute ("animation.add", "{\"effect\":\"play\",\"class\":\"media\",\"start\":\"onClick\",\"ids\":[%s]}".printf (video_id.to_string ()));
    assert_true (media_effect.ok);
    window.activate_action ("present-current", null);
    for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
        yield settle (100);
    }
    for (int i = 0; i < 50 && window.show.clips.length == 0; i++) {
        yield settle (100);
    }
    assert_cmpint (window.show.clips.length, CompareOperator.EQ, 1);
    var player = window.show.clips[0];
    assert_true (player.info.video);
    // A Play effect on the clip starts it at the next click, not before.
    assert_false (player.playing);
    window.show.next ();
    for (int i = 0; i < 40 && !player.playing; i++) {
        yield settle (100);
    }
    assert_true (player.playing);
    var frames = 0;
    player.redraw.connect (() => frames++);
    player.play ();
    for (int i = 0; i < 40 && frames < 3; i++) {
        yield settle (100);
    }
    assert_nonnull (player.paintable);
    assert_cmpint (frames, CompareOperator.GE, 3);
    screenshot (window.show, "show-video");
    window.show.close ();
    yield settle (500);
    window.activate_action ("delete-slide", null);
    for (int i = 0; i < 50 && window.slide_count != before_media; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, before_media);
}

private async void stage_ink (Lectern.Application app) {
    unowned var window = deck;
    var count = window.slide_count;
    yield add_slide (window);
    // Ink: a pen stroke stays on its slide, a highlighter adds another, and clearing wipes them.
    window.activate_action ("present", null);
    for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
        yield settle (100);
    }
    window.show.set_tool (Lectern.SlideShow.Tool.PEN);
    window.show.begin_stroke (300, 300);
    window.show.extend_stroke (500, 380);
    window.show.extend_stroke (700, 320);
    window.show.end_stroke ();
    window.show.set_tool (Lectern.SlideShow.Tool.HIGHLIGHTER);
    window.show.begin_stroke (300, 450);
    window.show.extend_stroke (800, 450);
    window.show.end_stroke ();
    assert_cmpuint (window.show.stroke_count, CompareOperator.EQ, 2);
    window.show.set_tool (Lectern.SlideShow.Tool.LASER);
    yield settle (300);
    screenshot (window.show, "show-ink");
    window.show.set_tool (Lectern.SlideShow.Tool.POINTER);
    window.show.next ();
    yield settle (900);
    assert_cmpuint (window.show.stroke_count, CompareOperator.EQ, 0);
    window.show.previous ();
    yield settle (900);
    assert_cmpuint (window.show.stroke_count, CompareOperator.EQ, 2);
    window.show.clear_ink ();
    assert_cmpuint (window.show.stroke_count, CompareOperator.EQ, 0);
    window.show.close ();
    yield settle (500);

    if (Environment.get_variable ("LECTERN_SCREENSHOT") != null) {
        // A frame from the middle of a slow push, to look at.
        assert_true ((yield window.engine.execute ("transition.set", "{\"kind\":\"push\",\"option\":\"l\",\"duration\":4000,\"index\":1}")).ok);
        window.activate_action ("present", null);
        for (int i = 0; i < 50 && (window.show == null || !window.show.ready); i++) {
            yield settle (100);
        }
        window.show.next ();
        yield settle (2000);
        screenshot (window.show, "show-push");
        window.show.close ();
        yield settle (500);
    }
    window.activate_action ("delete-slide", null);
    for (int i = 0; i < 50 && window.slide_count != count; i++) {
        yield settle (100);
    }
    assert_cmpint (window.slide_count, CompareOperator.EQ, count);
}

private async void stage_shortcuts_and_about (Lectern.Application app) {
    unowned var window = deck;
    // The shortcuts panel and About dialog open without trouble.
    var before = Gtk.Window.list_toplevels ().length ();
    window.activate_action ("shortcuts", null);
    window.activate_action ("about", null);
    var pump = MainContext.default ();
    for (int i = 0; i < 50 && Gtk.Window.list_toplevels ().length () <= before; i++) {
        pump.iteration (false);
        Thread.usleep (20000);
    }
    assert_cmpuint (Gtk.Window.list_toplevels ().length (), CompareOperator.GT, before);
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        if (toplevel is Gtk.AboutDialog) {
            ((Gtk.Window) toplevel).destroy ();
            break;
        }
    }
}

// Optional looks for the pictures: the host's elementary theme and icons, and the app's own icon.
private void dress () {
    var settings = Gtk.Settings.get_default ();
    var icon_theme = Environment.get_variable ("LECTERN_ICON_THEME");
    if (icon_theme != null) {
        settings.gtk_icon_theme_name = icon_theme;
    }
    var gtk_theme = Environment.get_variable ("LECTERN_GTK_THEME");
    if (gtk_theme != null) {
        settings.gtk_theme_name = gtk_theme;
    }
    var icons = Environment.get_variable ("LECTERN_APP_ICONS");
    if (icons != null) {
        Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).add_search_path (icons);
    }
}

// The store pictures: a small deck built through the engine, opened in a 1000x720 window, light and dark.
// Only with LECTERN_STORE_SHOTS=1 (and LECTERN_SCREENSHOT for where the pictures go).
private async void store_shots (Lectern.Application app) {
    var builder = new Lectern.Engine.Session ();
    assert_true ((yield builder.new_deck ()).ok);
    var title_color = "{\"color\":\"#ffffff\"}";
    string[] steps = {
        "slide.layout", "{\"layout\":\"blank\",\"index\":0}",
        "design.background", "{\"color\":\"#1f3a5f\"}",
        "insert.textBox", "{\"text\":\"Garden Club Quarterly\",\"rect\":[80,170,800,110]}",
        "format.size", "{\"size\":54}", "format.bold", "{}", "format.color", title_color,
        "insert.textBox", "{\"text\":\"Plant sales, projects and plans for spring\",\"rect\":[80,290,800,60]}",
        "format.size", "{\"size\":24}", "format.color", "{\"color\":\"#c9d6ea\"}",
        "slide.new", "{\"layout\":\"blank\"}",
        "insert.textBox", "{\"text\":\"Plant sales by quarter\",\"rect\":[60,30,840,70]}",
        "format.size", "{\"size\":40}", "format.bold", "{}",
        "insert.chart", "{\"type\":\"column\",\"title\":\"Plants sold\",\"rect\":[60,120,840,390],\"categories\":[\"Q1\",\"Q2\",\"Q3\",\"Q4\"],"
            + "\"series\":[{\"name\":\"Seedlings\",\"values\":[120,340,260,150]},{\"name\":\"Shrubs\",\"values\":[60,180,210,90]}]}",
        "slide.new", "{\"layout\":\"blank\"}",
        "insert.textBox", "{\"text\":\"From seed to harvest\",\"rect\":[60,30,840,70]}",
        "format.size", "{\"size\":40}", "format.bold", "{}",
        "insert.smartArt", "{\"kind\":\"process\",\"items\":[\"Plan\",\"Sow\",\"Tend\",\"Harvest\"],\"rect\":[60,150,840,300]}"
    };
    for (int i = 0; i < steps.length; i += 2) {
        var result = yield builder.execute (steps[i], steps[i + 1]);
        if (!result.ok) {
            error ("store deck: %s failed: %s", steps[i], result.error ?? "");
        }
    }
    var dir = DirUtils.make_tmp ("lectern-store-XXXXXX");
    var path = Path.build_filename (dir, "Garden Club Quarterly.deckcraft");
    assert_true ((yield builder.execute ("file.saveAs", "{\"path\":\"%s\"}".printf (path))).ok);

    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_LIGHT;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = false;
    var window = new Lectern.MainWindow (app);
    window.set_default_size (1000, 720);
    window.present ();
    window.open_file (File.new_for_path (path));
    for (int i = 0; i < 80 && !window.has_document; i++) {
        yield settle (100);
    }
    assert_true (window.has_document);
    yield settle (1500);
    yield settle (500);
    window.select_slide (1);
    yield settle (1500);
    screenshot (window, "editing");
    if (Environment.get_variable ("LECTERN_EDIT_SHOTS") != null) {
        window.select_slide (0);
        yield settle (800);
        var spot = yield find_shape_point (window);
        yield window.canvas.pointer_at ("down", spot.x, spot.y);
        yield window.canvas.pointer_at ("up", spot.x, spot.y);
        yield settle (500);
        screenshot (window, "selected");
        yield window.canvas.pointer_at ("down", spot.x, spot.y);
        yield window.canvas.pointer_at ("up", spot.x, spot.y);
        yield window.canvas.pointer_at ("down", spot.x, spot.y);
        yield window.canvas.pointer_at ("up", spot.x, spot.y);
        yield settle (500);
        screenshot (window, "text-edit-a");
        yield settle (600);
        screenshot (window, "text-edit-b");
        window.activate_action ("new-template", null);
        yield settle (2500);
        foreach (var top in Gtk.Window.list_toplevels ()) {
            if (top != window && top.visible) {
                screenshot (top, "template");
            }
        }
    }
    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_DARK;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = true;
    yield settle (1200);
    screenshot (window, "dark");
    window.force_close ();
    FileUtils.unlink (path);
    DirUtils.remove (dir);
}

// LECTERN_STORE_SHOTS only makes the store pictures; LECTERN_ASK_ONLY only runs the Ask stage.
// The cases use no local of this function: a TestCase does not keep what its closures capture alive
private void add_stages (Lectern.Application app) {
    ui_app = app;
    var suite = new TestSuite ("ui");
    if (Environment.get_variable ("LECTERN_STORE_SHOTS") != null && Environment.get_variable ("LECTERN_ASK_ONLY") == null) {
        suite.add (new TestCase ("store-shots", ui_up, (fixture) => {
        var loop = new MainLoop ();
        store_shots.begin (ui_app, (obj, res) => {
                store_shots.end (res);
                loop.quit ();
            });
            loop.run ();
    }, ui_down));
        TestSuite.get_root ().add_suite ((owned) suite);
        return;
    }

    suite.add (new TestCase ("ask", ui_up, (fixture) => {
        var loop = new MainLoop ();
        ask.begin (ui_app, (obj, res) => {
            ask.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    if (Environment.get_variable ("LECTERN_ASK_ONLY") != null) {
        TestSuite.get_root ().add_suite ((owned) suite);
        return;
    }

    suite.add (new TestCase ("open", ui_up, (fixture) => {
        var loop = new MainLoop ();
        stage_open.begin (ui_app, (obj, res) => {
            stage_open.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("find-and-notes", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_find_and_notes.begin (ui_app, (obj, res) => {
            stage_find_and_notes.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("step-through", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_step_through.begin (ui_app, (obj, res) => {
            stage_step_through.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("save-and-export", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_save_and_export.begin (ui_app, (obj, res) => {
            stage_save_and_export.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("edit-and-format", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_edit_and_format.begin (ui_app, (obj, res) => {
            stage_edit_and_format.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("outline", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_outline.begin (ui_app, (obj, res) => {
            stage_outline.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("turning", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_turning.begin (ui_app, (obj, res) => {
            stage_turning.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("restore-theme", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_restore_theme.begin (ui_app, (obj, res) => {
            stage_restore_theme.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("small-pdf", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_small_pdf.begin (ui_app, (obj, res) => {
            stage_small_pdf.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("replace-in-notes", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_replace_in_notes.begin (ui_app, (obj, res) => {
            stage_replace_in_notes.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("slide-operations", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_slide_operations.begin (ui_app, (obj, res) => {
            stage_slide_operations.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("insert", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_insert.begin (ui_app, (obj, res) => {
            stage_insert.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("slide-show", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_slide_show.begin (ui_app, (obj, res) => {
            stage_slide_show.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("presenter-view", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_presenter_view.begin (ui_app, (obj, res) => {
            stage_presenter_view.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("transition-effects", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_transition_effects.begin (ui_app, (obj, res) => {
            stage_transition_effects.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("dragging", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_dragging.begin (ui_app, (obj, res) => {
            stage_dragging.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("keyboard-and-clipboard", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_keyboard_and_clipboard.begin (ui_app, (obj, res) => {
            stage_keyboard_and_clipboard.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("layout-gallery", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_layout_gallery.begin (ui_app, (obj, res) => {
            stage_layout_gallery.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("new-from-template", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_new_from_template.begin (ui_app, (obj, res) => {
            stage_new_from_template.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("two-monitors", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_two_monitors.begin (ui_app, (obj, res) => {
            stage_two_monitors.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("animations", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_animations.begin (ui_app, (obj, res) => {
            stage_animations.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("layouts", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_layouts.begin (ui_app, (obj, res) => {
            stage_layouts.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("design", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_design.begin (ui_app, (obj, res) => {
            stage_design.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("comments", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_comments.begin (ui_app, (obj, res) => {
            stage_comments.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("slide-links", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_slide_links.begin (ui_app, (obj, res) => {
            stage_slide_links.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("link-dialog", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_link_dialog.begin (ui_app, (obj, res) => {
            stage_link_dialog.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("spelling", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_spelling.begin (ui_app, (obj, res) => {
            stage_spelling.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("thesaurus", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_thesaurus.begin (ui_app, (obj, res) => {
            stage_thesaurus.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("charts", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_charts.begin (ui_app, (obj, res) => {
            stage_charts.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("diagrams-and-decorative-text", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_diagrams_and_decorative_text.begin (ui_app, (obj, res) => {
            stage_diagrams_and_decorative_text.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("transition-gallery", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_transition_gallery.begin (ui_app, (obj, res) => {
            stage_transition_gallery.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("animation-pane", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_animation_pane.begin (ui_app, (obj, res) => {
            stage_animation_pane.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("shape-formatting", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_shape_formatting.begin (ui_app, (obj, res) => {
            stage_shape_formatting.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("preferences", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_preferences.begin (ui_app, (obj, res) => {
            stage_preferences.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("media", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_media.begin (ui_app, (obj, res) => {
            stage_media.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("ink", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_ink.begin (ui_app, (obj, res) => {
            stage_ink.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("shortcuts-and-about", deck_up, (fixture) => {
        var loop = new MainLoop ();
        stage_shortcuts_and_about.begin (ui_app, (obj, res) => {
            stage_shortcuts_and_about.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("recovery", ui_up, (fixture) => {
        var loop = new MainLoop ();
        check_recovery.begin (ui_app, (obj, res) => {
            check_recovery.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    suite.add (new TestCase ("chart-and-history", ui_up, (fixture) => {
        var loop = new MainLoop ();
        check_chart_and_history.begin (ui_app, (obj, res) => {
            check_chart_and_history.end (res);
            loop.quit ();
        });
        loop.run ();
    }, ui_down));
    TestSuite.get_root ().add_suite ((owned) suite);
}

int main (string[] args) {
    if (Environment.get_variable ("LECTERN_HEADLESS") == null) {
        print ("skipped: run through tools/test-headless.sh\n");
        return 77;
    }
    Test.init (ref args);
    // GTK, GStreamer and the compositor warn about things outside this app; only errors end the run.
    Log.set_always_fatal (LogLevelFlags.FLAG_RECURSION | LogLevelFlags.LEVEL_ERROR);
    // A session bus of the test's own for the application to register on, up before GTK: starting it forks, and it
    // hides the display
    var display = Environment.get_variable ("DISPLAY");
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY");
    var runtime_dir = Environment.get_variable ("XDG_RUNTIME_DIR");
    var bus = new TestDBus (TestDBusFlags.NONE);
    bus.up ();
    if (display != null) {
        Environment.set_variable ("DISPLAY", display, true);
    }
    if (wayland != null) {
        Environment.set_variable ("WAYLAND_DISPLAY", wayland, true);
    }
    if (runtime_dir != null) {
        Environment.set_variable ("XDG_RUNTIME_DIR", runtime_dir, true);
    }
    // Stopping the bus at the end closes GLib's shared connections to it, which must not end the program. Held, as a
    // connection made anew would be willing to again
    DBusConnection shared_session;
    try {
        shared_session = Bus.get_sync (BusType.SESSION);
        shared_session.exit_on_close = false;
    } catch (IOError e) {
        error ("%s", e.message);
    }
    var app = new Lectern.Application ();
    app.flags |= ApplicationFlags.NON_UNIQUE;
    var result = -1;
    app.startup.connect_after (() => {
        app.hold ();
        dress ();
        add_stages (app);
        // The stages run once the application is up; each waits in a main loop of its own
        Idle.add (() => {
            result = Test.run ();
            app.release ();
            // Activation leaves a window of its own open
            app.quit ();
            return Source.REMOVE;
        });
    });
    var status = app.run ({ args[0] });
    // Not down (): GTK keeps a connection to the bus for as long as the program runs
    bus.stop ();
    return status != 0 ? status : result;
}
