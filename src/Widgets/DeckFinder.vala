/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// What the shared find bar searches in Lectern: the text on every slide and in its notes. A match selects its slide.
public class Lectern.DeckFinder : Object, OculusCraft.FindProvider {
    public delegate void ShowSlide (int index);

    private unowned Engine.Session.SlideText[] texts;
    private ShowSlide show;
    private int current = -1;

    public DeckFinder (owned ShowSlide show) {
        this.show = (owned) show;
    }

    /** The text to search, after each open; resets the position. */
    public void set_texts (Engine.Session.SlideText[] texts) {
        this.texts = texts;
        current = -1;
    }

    public string find_label { owned get { return _("Find in Presentation"); } }
    public bool has_options { get { return true; } }
    public bool has_previous { get { return true; } }
    public bool find_as_you_type { get { return true; } }
    public bool has_replace { get { return false; } }

    /** True if `haystack` has `needle` under the options. */
    public static bool matches (string haystack, string needle, OculusCraft.FindOptions options) {
        if (needle == "") {
            return false;
        }
        var pattern = Regex.escape_string (needle);
        if (options.whole_word) {
            pattern = "(?<![\\p{L}\\p{N}_])" + pattern + "(?![\\p{L}\\p{N}_])";
        }
        try {
            var regex = new Regex (pattern, options.match_case ? 0 : RegexCompileFlags.CASELESS);
            return regex.match (haystack);
        } catch (RegexError e) {
            return false;
        }
    }

    public async string? find_match (string text, OculusCraft.FindOptions options, bool forward) {
        if (text == "" || texts.length == 0) {
            return null;
        }
        var hits = new Array<int> ();
        for (int i = 0; i < texts.length; i++) {
            if (matches (texts[i].body + "\n" + texts[i].notes, text, options)) {
                hits.append_val (i);
            }
        }
        if (hits.length == 0) {
            return _("No matches");
        }
        // The next hit after the slide on show (wrapping), so typing keeps the current one when it still matches.
        int target = hits.index (0);
        if (forward) {
            foreach (var hit in hits.data) {
                if (hit > current) {
                    target = hit;
                    break;
                }
            }
        } else {
            target = hits.index (hits.length - 1);
            for (int i = (int) hits.length - 1; i >= 0; i--) {
                if (hits.index (i) < current) {
                    target = hits.index (i);
                    break;
                }
            }
        }
        current = target;
        show (target);
        return ngettext ("%d slide", "%d slides", hits.length).printf ((int) hits.length);
    }

    public async string? replace_match (string text, string with, OculusCraft.FindOptions options, bool all) {
        return null;
    }

    public void focus_content () {
    }

    /** Keeps the search position in step with the slide on show. */
    public void follow (int index) {
        current = index;
    }
}
