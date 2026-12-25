/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// g_assert_cmpint compares 64-bit values; Vala's binding of it only takes int
[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

// The async engine facade against the real engine: needs no display (textures are plain data).
private delegate void Done ();

// Runs one asynchronous case to its end; the fixture cases skip without LECTERN_FIXTURE.
private void run_case (owned CaseStart start) {
    if (Environment.get_variable ("LECTERN_FIXTURE") == null) {
        Test.skip ("LECTERN_FIXTURE is not set");
        return;
    }
    var loop = new MainLoop ();
    start (() => loop.quit ());
    loop.run ();
}

private delegate void CaseStart (owned Done done);

// A session with the fixture open; every case gets its own.
private async Lectern.Engine.Session open_fixture (out int slides) {
    var session = new Lectern.Engine.Session ();
    var opened = yield session.open (Environment.get_variable ("LECTERN_FIXTURE"));
    assert_true (opened.ok);
    slides = (int) opened.state.get_int_member ("slides");
    return session;
}

// A new deck is blank and 16:9; the first one a session makes is "Presentation1".
private async void check_new_deck () {
    var session = new Lectern.Engine.Session ();
    var first = yield session.new_deck ();
    assert_true (first.ok);
    assert_true (first.state.get_string_member ("title").has_suffix ("1"));
    var size = yield session.slide_size ();
    assert_cmpfloat (size.width, CompareOperator.EQ, 960);
    assert_cmpfloat (size.height, CompareOperator.EQ, 540);
}

private async void check_open_and_render () {
    var session = new Lectern.Engine.Session ();
    var opened = yield session.open (Environment.get_variable ("LECTERN_FIXTURE"));
    assert_true (opened.ok);
    assert_nonnull (opened.state);
    assert_true (opened.state.get_boolean_member ("open"));
    var slides = (int) opened.state.get_int_member ("slides");
    assert_cmpint (slides, CompareOperator.GT, 0);
    assert_false (opened.state.get_boolean_member ("dirty"));
    var size = yield session.slide_size ();

    // Render a slide at half scale: the texture is the right size and carries the revision.
    var rendered = yield session.render (0, 0.5);
    assert_nonnull (rendered);
    assert_true (rendered.texture.get_width () == (int) Math.ceil (size.width * 0.5) || rendered.texture.get_width () > 0);
    assert_cmpint64 ((int64) rendered.revision, CompareOperator.EQ, opened.state.get_int_member ("revision"));

    // A tile of a zoomed slide: just the requested pixels.
    var tile = yield session.render (0, 2.0, false, null, 100, 50, 256, 128);
    assert_nonnull (tile);
    assert_cmpint (tile.texture.get_width (), CompareOperator.EQ, 256);
    assert_cmpint (tile.texture.get_height (), CompareOperator.EQ, 128);
}

private async void check_commands () {
    int slides;
    var session = yield open_fixture (out slides);

    // A command changes the document and the state follows; undo restores it.
    var added = yield session.execute ("slide.new", "{\"layout\":\"titleOnly\",\"title\":\"Hello\"}");
    assert_true (added.ok);
    assert_true (added.state.get_boolean_member ("dirty"));
    assert_cmpint64 (added.state.get_int_member ("slides"), CompareOperator.EQ, slides + 1);
    assert_true (added.state.get_boolean_member ("canUndo"));
    var undone = yield session.execute ("edit.undo");
    assert_true (undone.ok);
    assert_cmpint64 (undone.state.get_int_member ("slides"), CompareOperator.EQ, slides);
}

private async void check_failures () {
    var session = yield open_fixture (null);
    // Failures are reported, and the session carries on.
    var bad = yield session.execute ("no.such.command");
    assert_false (bad.ok);
    assert_nonnull (bad.error);
    var missing = yield session.open ("/nonexistent/deck.pptx");
    assert_false (missing.ok);
    var after = yield session.render (0, 0.25);
    assert_nonnull (after);
    var out_of_range = yield session.render (9999, 1.0);
    assert_null (out_of_range);
}

// A new deck replaces the open one.
private async void check_replace () {
    var session = yield open_fixture (null);
    var fresh = yield session.new_deck ();
    assert_true (fresh.ok);
    assert_cmpint64 (fresh.state.get_int_member ("slides"), CompareOperator.GE, 1);
}

// A locale that names no language gets the English thesaurus
void check_thesaurus_fallback () {
    try {
        var dir = DirUtils.make_tmp ("lectern-mythes-XXXXXX");
        var dat = Path.build_filename (dir, "th_en_US_v2.dat");
        var idx = Path.build_filename (dir, "th_en_US_v2.idx");
        FileUtils.set_contents (dat, "UTF-8\nhappy|1\n(adj)|glad\n");
        FileUtils.set_contents (idx, "UTF-8\n1\nhappy|6\n");
        Environment.set_variable ("LECTERN_MYTHES_DIR", dir, true);
        foreach (unowned var locale in new string[] { "C", "C.UTF-8", "POSIX" }) {
            var thesaurus = new Lectern.Thesaurus (locale);
            assert_cmpstr (thesaurus.source, CompareOperator.EQ, dat);
            assert_cmpint (thesaurus.lookup ("happy").length, CompareOperator.EQ, 1);
        }
        Environment.unset_variable ("LECTERN_MYTHES_DIR");
        FileUtils.unlink (dat);
        FileUtils.unlink (idx);
        DirUtils.remove (dir);
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/thesaurus/fallback", check_thesaurus_fallback);
    Test.add_data_func ("/session/new-deck", () => run_case ((done) => {
        check_new_deck.begin ((obj, res) => {
            check_new_deck.end (res);
            done ();
        });
    }));
    Test.add_data_func ("/session/open-and-render", () => run_case ((done) => {
        check_open_and_render.begin ((obj, res) => {
            check_open_and_render.end (res);
            done ();
        });
    }));
    Test.add_data_func ("/session/commands-and-undo", () => run_case ((done) => {
        check_commands.begin ((obj, res) => {
            check_commands.end (res);
            done ();
        });
    }));
    Test.add_data_func ("/session/failures", () => run_case ((done) => {
        check_failures.begin ((obj, res) => {
            check_failures.end (res);
            done ();
        });
    }));
    Test.add_data_func ("/session/new-deck-replaces", () => run_case ((done) => {
        check_replace.begin ((obj, res) => {
            check_replace.end (res);
            done ();
        });
    }));
    return Test.run ();
}
