/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The formatting bar over the slide: font, size, character styles, colour and alignment, built from the shared
// OculusCraft.FormatControls. It only turns clicks into engine commands and shows the selection's formatting.
public class Lectern.FormatBar : Gtk.Box {
    private const string[] ALIGNMENTS = { "l", "ctr", "r", "just" };

    private OculusCraft.FormatControls controls = new OculusCraft.FormatControls ("lectern");
    private OculusCraft.FontPicker fonts;
    private Gtk.SpinButton size_spin;
    private Gtk.ToggleButton bold_button;
    private Gtk.ToggleButton italic_button;
    private Gtk.ToggleButton underline_button;
    private OculusCraft.AlignmentGroup alignment_group;

    /** An engine command to run, e.g. ("format.size", "{\"size\":14}"). */
    public signal void command (string name, string? params_json);
    /** Give keyboard focus back to the slide. */
    public signal void done ();

    construct {
        orientation = Gtk.Orientation.VERTICAL;
        controls.command.connect ((name, params_json) => command (name, params_json));
        controls.done.connect (() => done ());

        var wrap = controls.wrap_row ();

        fonts = controls.font_picker ("format.font", "family");
        fonts.use_installed ();
        size_spin = controls.size_spin ("format.size");
        var face = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        face.append (fonts.widget);
        face.append (size_spin);
        wrap.append (face);
        wrap.append (controls.separator ());

        var character = controls.group ();
        bold_button = controls.toggle ("format-text-bold-symbolic", _("Bold"), null, "format.bold");
        italic_button = controls.toggle ("format-text-italic-symbolic", _("Italic"), null, "format.italic");
        underline_button = controls.toggle ("format-text-underline-symbolic", _("Underline"), null, "format.underline");
        character.append (bold_button);
        character.append (italic_button);
        character.append (underline_button);
        wrap.append (character);

        wrap.append (controls.color_button (_("Text Colour"), "format.color", { 0, 0, 0, 1 }, true));
        wrap.append (controls.separator ());

        string[] icons = { "format-justify-left-symbolic", "format-justify-center-symbolic",
                           "format-justify-right-symbolic", "format-justify-fill-symbolic" };
        string[] names = { _("Align Left"), _("Centre"), _("Align Right"), _("Justify") };
        string?[] actions = { null, null, null, null };
        string[] commands = { "format.alignLeft", "format.alignCenter", "format.alignRight", "format.justify" };
        alignment_group = controls.alignment (ALIGNMENTS, icons, names, actions, commands);
        wrap.append (alignment_group.widget);

        append (wrap);
        sensitive = false;
    }

    /** Follows the selection: `state` is the engine's `format.state`, or null when nothing can be formatted. */
    public void show_state (Json.Object? state) {
        sensitive = state != null;
        controls.syncing = true;
        fonts.show (string_member (state, "font"));
        if (state != null && state.has_member ("size") && !state.get_null_member ("size")) {
            size_spin.value = state.get_double_member ("size");
        }
        bold_button.active = bool_member (state, "bold");
        italic_button.active = bool_member (state, "italic");
        var underline = state != null && state.has_member ("underline") && !state.get_null_member ("underline");
        underline_button.active = underline && state.get_member ("underline").get_value_type () == typeof (bool)
            ? state.get_boolean_member ("underline") : underline;
        alignment_group.show (string_member (state, "align"));
        controls.syncing = false;
    }

    private static string? string_member (Json.Object? o, string name) {
        if (o == null || !o.has_member (name) || o.get_null_member (name)) {
            return null;
        }
        return o.get_member (name).get_value_type () == typeof (string) ? o.get_string_member (name) : null;
    }

    private static bool bool_member (Json.Object? o, string name) {
        return o != null && o.has_member (name) && !o.get_null_member (name)
            && o.get_member (name).get_value_type () == typeof (bool) && o.get_boolean_member (name);
    }
}
