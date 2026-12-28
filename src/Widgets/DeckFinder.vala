/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// What the shared find bar searches in Lectern: the text on every slide and in its notes. A match is shown on its
// slide with the word selected.
public class Lectern.DeckFinder : Object, OculusCraft.FindProvider {
    /** A match, as the engine's `text.find` reports it. */
    public class Hit : Object {
        public int slide { get; set; }
        /** The shape holding it, or -1 for the speaker notes. */
        public int64 shape { get; set; default = -1; }
        /** Row and column in a table, or -1. */
        public int row { get; set; default = -1; }
        public int col { get; set; default = -1; }
        public int para { get; set; }
        public int start { get; set; }
        public int end { get; set; }
    }

    private Engine.Session session;

    /** A match to show: the window selects its slide and the word. */
    public signal void found (Hit hit);
    /** Text was replaced; carries the state after it. */
    public signal void changed (Json.Object? state);

    // The match on show, its search, and the slide on screen (where a new search starts).
    private Hit? current = null;
    private string searched = "";
    private int slide = 0;

    public DeckFinder (Engine.Session session) {
        this.session = session;
    }

    public string find_label { owned get { return _("Find in Presentation"); } }
    public bool has_options { get { return true; } }
    public bool has_previous { get { return true; } }
    public bool find_as_you_type { get { return true; } }
    public bool has_replace { get { return true; } }

    /** Forgets the match on show, after another presentation is opened. */
    public void reset () {
        current = null;
        searched = "";
    }

    /** Keeps the search position in step with the slide on show. */
    public void follow (int index) {
        slide = index;
    }

    private static string params (string text, OculusCraft.FindOptions options, string extra = "") {
        return "{\"text\":%s,\"matchCase\":%s,\"wholeWords\":%s%s}".printf (
            Json.to_string (new Json.Node.alloc ().init_string (text), false),
            options.match_case ? "true" : "false", options.whole_word ? "true" : "false", extra);
    }

    private async Hit[] search (string text, OculusCraft.FindOptions options) {
        Hit[] hits = {};
        var result = yield session.execute ("text.find", params (text, options));
        if (!result.ok || result.result == null) {
            return hits;
        }
        var node = OculusCraft.EngineSession.parse (result.result);
        if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
            return hits;
        }
        node.get_array ().foreach_element ((a, i, e) => {
            var o = e.get_object ();
            var hit = new Hit () {
                slide = (int) o.get_int_member ("slide"), para = (int) o.get_int_member ("para"),
                start = (int) o.get_int_member ("start"), end = (int) o.get_int_member ("end")
            };
            if (!o.get_null_member ("shape")) {
                hit.shape = o.get_int_member ("shape");
            }
            if (o.has_member ("cell") && !o.get_null_member ("cell")) {
                hit.row = (int) o.get_array_member ("cell").get_int_element (0);
                hit.col = (int) o.get_array_member ("cell").get_int_element (1);
            }
            hits += hit;
        });
        return hits;
    }

    // Where `hit` comes relative to `other`, in the order `text.find` lists matches.
    private static int order (Hit[] hits, Hit other) {
        for (int i = 0; i < hits.length; i++) {
            var h = hits[i];
            if (h.slide == other.slide && h.shape == other.shape && h.row == other.row && h.col == other.col
                && h.para == other.para && h.start == other.start) {
                return i;
            }
        }
        return -1;
    }

    public async string? find_match (string text, OculusCraft.FindOptions options, bool forward) {
        if (text == "") {
            return null;
        }
        var hits = yield search (text, options);
        if (hits.length == 0) {
            current = null;
            return _("No matches");
        }
        // Typing more of the word stays on the match; Enter and the arrows move to the next or previous one.
        var same = searched == text;
        searched = text;
        var at = -1;
        if (current != null && current.slide == slide) {
            at = order (hits, current);
        }
        int target;
        if (at >= 0) {
            target = same ? (at + (forward ? 1 : hits.length - 1)) % hits.length : at;
        } else {
            target = forward ? 0 : hits.length - 1;
            for (int i = 0; i < hits.length; i++) {
                if (forward && hits[i].slide >= slide) {
                    target = i;
                    break;
                }
                if (!forward && hits[i].slide <= slide) {
                    target = i;
                }
            }
        }
        current = hits[target];
        slide = current.slide;
        found (current);
        return _("%d of %d").printf (target + 1, hits.length);
    }

    public async string? replace_match (string text, string with, OculusCraft.FindOptions options, bool all) {
        var extra = ",\"with\":%s".printf (Json.to_string (new Json.Node.alloc ().init_string (with), false));
        if (!all) {
            // Replace acts on the match on show; with none yet, it finds one first.
            if (current == null || searched != text) {
                return yield find_match (text, options, true);
            }
            var at = ",\"at\":{\"slide\":%d,\"para\":%d,\"start\":%d".printf (current.slide, current.para, current.start);
            // The engine wants the shape named; null is the speaker notes
            at += current.shape >= 0 ? ",\"shape\":%lld".printf (current.shape) : ",\"shape\":null";
            if (current.row >= 0) {
                at += ",\"cell\":[%d,%d]".printf (current.row, current.col);
            }
            extra += at + "}";
        }
        var place = all ? -1 : order (yield search (text, options), current);
        var result = yield session.execute ("text.replace", params (text, options, extra));
        if (!result.ok) {
            return _("No matches");
        }
        if (all) {
            // The word selected for the last match is no longer where it was.
            var left = yield session.execute ("text.exit");
            changed (left.ok ? left.state : result.state);
        } else {
            changed (result.state);
        }
        if (all) {
            current = null;
            var count = 0;
            var node = OculusCraft.EngineSession.parse (result.result);
            if (node != null) {
                count = (int) node.get_object ().get_int_member ("replaced");
            }
            return ngettext ("%d replaced", "%d replaced", count).printf (count);
        }
        current = null;
        var hits = yield search (text, options);
        if (hits.length == 0) {
            return _("No matches");
        }
        // The next match now stands where the replaced one did, unless the replacement holds the search text.
        var again = options.match_case ? with.contains (text) : with.down ().contains (text.down ());
        var target = (int.max (place, 0) + (again ? 1 : 0)) % hits.length;
        current = hits[target];
        slide = current.slide;
        found (current);
        return _("%d of %d").printf (target + 1, hits.length);
    }

    public void focus_content () {
    }
}
