/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Lectern.Application : OculusCraft.Application {
    public static GLib.Settings settings;
    public static OculusCraft.Recovery recovery;

    static construct {
        settings = new Settings ("com.oculusdesktop.lectern");
        GLib.Intl.setlocale (LocaleCategory.ALL, "");
        GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        GLib.Intl.textdomain (GETTEXT_PACKAGE);
        recovery = new OculusCraft.Recovery ("lectern", _("Untitled Presentation"), { "deckcraft" });
    }

    public Application () {
        unowned string[]? no_args = null;
        Gst.init (ref no_args);
        base ("com.oculusdesktop.lectern", _("Start a new presentation"));
    }

    protected override OculusCraft.AppWindow create_window () {
        return new MainWindow (this);
    }

    protected override void configure () {
        Style.load ();
        OculusCraft.ZoomControl.add_accels (this);
        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("win.open", { "<Control>o" });
        set_accels_for_action ("win.ask", { "<Control><Alt>a" });
        set_accels_for_action ("win.save", { "<Control>s" });
        set_accels_for_action ("win.save-as", { "<Control><Shift>s" });
        set_accels_for_action ("win.print", { "<Control>p" });
        set_accels_for_action ("win.find", { "<Control>f" });
        set_accels_for_action ("win.link", { "<Control>k" });
        set_accels_for_action ("win.preferences", { "<Control>comma" });
        set_accels_for_action ("win.spelling", { "F7" });
        set_accels_for_action ("win.thesaurus", { "<Shift>F7" });
        set_accels_for_action ("win.present", { "F5" });
        set_accels_for_action ("win.present-current", { "<Shift>F5" });
        set_accels_for_action ("win.present-presenter", { "<Alt>F5" });
        set_accels_for_action ("win.replace", { "<Control>h" });
        set_accels_for_action ("win.new-slide", { "<Control>m", "<Control><Shift>n" });
        set_accels_for_action ("win.duplicate-slide", { "<Control>d", "<Control><Shift>d" });
        set_accels_for_action ("win.undo", { "<Control>z" });
        set_accels_for_action ("win.redo", { "<Control><Shift>z", "<Control>y" });
        set_accels_for_action ("win.new", { "<Control>n" });
        set_accels_for_action ("win.previous-slide", { "Page_Up" });
        set_accels_for_action ("win.next-slide", { "Page_Down" });
    }
}
