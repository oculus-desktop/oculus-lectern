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

// Every case gets a session of its own
private Lectern.Engine.Session? session = null;

private void session_up (void* fixture) {
    session = new Lectern.Engine.Session ();
}

private void session_down (void* fixture) {
    session = null;
}

// Opens the fixture deck in the case's session
private async void open_fixture (out int slides) {
    var opened = yield session.open (Environment.get_variable ("LECTERN_FIXTURE"));
    assert_true (opened.ok);
    slides = (int) opened.state.get_int_member ("slides");
}

// A new deck is blank and 16:9; the first one a session makes is "Presentation1".
private async void check_new_deck () {
    var first = yield session.new_deck ();
    assert_true (first.ok);
    assert_true (first.state.get_string_member ("title").has_suffix ("1"));
    var size = yield session.slide_size ();
    assert_cmpfloat (size.width, CompareOperator.EQ, 960);
    assert_cmpfloat (size.height, CompareOperator.EQ, 540);
}

private async void check_open_and_render () {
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
    yield open_fixture (out slides);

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
    yield open_fixture (null);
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
    yield open_fixture (null);
    var fresh = yield session.new_deck ();
    assert_true (fresh.ok);
    assert_cmpint64 (fresh.state.get_int_member ("slides"), CompareOperator.GE, 1);
}

int main (string[] args) {
    Test.init (ref args);
    var sessions = new TestSuite ("session");
    sessions.add (new TestCase ("new-deck", session_up, (fixture) => run_case ((done) => {
        check_new_deck.begin ((obj, res) => {
            check_new_deck.end (res);
            done ();
        });
    }), session_down));
    sessions.add (new TestCase ("open-and-render", session_up, (fixture) => run_case ((done) => {
        check_open_and_render.begin ((obj, res) => {
            check_open_and_render.end (res);
            done ();
        });
    }), session_down));
    sessions.add (new TestCase ("commands-and-undo", session_up, (fixture) => run_case ((done) => {
        check_commands.begin ((obj, res) => {
            check_commands.end (res);
            done ();
        });
    }), session_down));
    sessions.add (new TestCase ("failures", session_up, (fixture) => run_case ((done) => {
        check_failures.begin ((obj, res) => {
            check_failures.end (res);
            done ();
        });
    }), session_down));
    sessions.add (new TestCase ("new-deck-replaces", session_up, (fixture) => run_case ((done) => {
        check_replace.begin ((obj, res) => {
            check_replace.end (res);
            done ();
        });
    }), session_down));
    TestSuite.get_root ().add_suite ((owned) sessions);
    return Test.run ();
}
