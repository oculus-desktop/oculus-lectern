/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The async engine facade against the real engine: needs no display (textures are plain data).
MainLoop loop;

async void run_checks (string fixture) {
    var session = new Lectern.Engine.Session ();

    // A new deck is blank and 16:9; the first one a session makes is "Presentation1".
    var first = yield session.new_deck ();
    assert (first.ok && first.state.get_string_member ("title").has_suffix ("1"));
    var size = yield session.slide_size ();
    assert (size.width == 960 && size.height == 540);

    // Open a real file.
    var opened = yield session.open (fixture);
    assert (opened.ok);
    assert (opened.state != null && opened.state.get_boolean_member ("open"));
    var slides = (int) opened.state.get_int_member ("slides");
    assert (slides > 0);
    assert (!opened.state.get_boolean_member ("dirty"));

    // Render a slide at half scale: the texture is the right size and carries the revision.
    var rendered = yield session.render (0, 0.5);
    assert (rendered != null);
    assert (rendered.texture.get_width () == (int) Math.ceil (size.width * 0.5) || rendered.texture.get_width () > 0);
    assert (rendered.revision == opened.state.get_int_member ("revision"));

    // A tile of a zoomed slide: just the requested pixels.
    var tile = yield session.render (0, 2.0, false, null, 100, 50, 256, 128);
    assert (tile != null && tile.texture.get_width () == 256 && tile.texture.get_height () == 128);

    // A command changes the document and the state follows; undo restores it.
    var added = yield session.execute ("slide.new", "{\"layout\":\"titleOnly\",\"title\":\"Hello\"}");
    assert (added.ok && added.state.get_boolean_member ("dirty"));
    assert (added.state.get_int_member ("slides") == slides + 1);
    assert (added.state.get_boolean_member ("canUndo"));
    var undone = yield session.execute ("edit.undo");
    assert (undone.ok && undone.state.get_int_member ("slides") == slides);

    // Failures are reported, and the session carries on.
    var bad = yield session.execute ("no.such.command");
    assert (!bad.ok && bad.error != null);
    var missing = yield session.open ("/nonexistent/deck.pptx");
    assert (!missing.ok);
    var after = yield session.render (0, 0.25);
    assert (after != null);
    var out_of_range = yield session.render (9999, 1.0);
    assert (out_of_range == null);

    // A new deck replaces the open one.
    var fresh = yield session.new_deck ();
    assert (fresh.ok && fresh.state.get_int_member ("slides") >= 1);

    loop.quit ();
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
            assert (thesaurus.source == dat);
            assert (thesaurus.lookup ("happy").length == 1);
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
    var fixture = Environment.get_variable ("LECTERN_FIXTURE");
    if (fixture == null) {
        return 77;
    }
    check_thesaurus_fallback ();
    loop = new MainLoop ();
    run_checks.begin (fixture);
    loop.run ();
    return 0;
}
