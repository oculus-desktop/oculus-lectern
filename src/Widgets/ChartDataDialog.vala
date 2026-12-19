/** Edits the data of a chart: categories down the side, one column per series. */
public class Lectern.ChartDataDialog : Granite.Dialog {
    private Gtk.Grid grid = new Gtk.Grid () { row_spacing = 4, column_spacing = 4 };
    private Gtk.Entry[,] cells;
    private int rows = 0;
    private int columns = 0; // series
    private Gtk.Entry[] series_names = {};
    private Gtk.Entry[] category_names = {};

    /** The chart's JSON for `chart.data` was confirmed. */
    public signal void confirmed (string params, string? type_json, string? options_json);

    public ChartDataDialog (string[] categories, string[] names, double[,] values, string title_text = "") {
        Object (title: _("Chart Data"), modal: true, resizable: true);
        default_width = 460;
        rows = categories.length;
        columns = names.length;
        var scroller = new Gtk.ScrolledWindow () {
            child = grid, min_content_height = 220, min_content_width = 420, vexpand = true
        };
        original_title = title_text;
        title_entry.text = title_text;
        var form = new OculusCraft.Form ();
        form.row (_("Title"), title_entry);
        form.row (_("Type"), type_choice);
        form.row (_("Legend"), legend_choice);
        form.row (_("Data labels"), labels_choice);
        form.row (_("Gridlines"), grid_choice);
        get_content_area ().append (form);
        get_content_area ().append (scroller);
        var add_row = new Gtk.Button.with_label (_("Add Row"));
        add_row.clicked.connect (() => append_row ());
        var add_column = new Gtk.Button.with_label (_("Add Series"));
        add_column.clicked.connect (() => append_series ());
        var remove_row_button = new Gtk.Button.with_label (_("Remove Row"));
        remove_row_button.tooltip_text = _("Remove the row of the selected cell, or the last row");
        remove_row_button.clicked.connect (() => remove_row ());
        var remove_column_button = new Gtk.Button.with_label (_("Remove Series"));
        remove_column_button.tooltip_text = _("Remove the series of the selected cell, or the last series");
        remove_column_button.clicked.connect (() => remove_series ());
        var tools = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        tools.append (add_row);
        tools.append (add_column);
        tools.append (remove_row_button);
        tools.append (remove_column_button);
        get_content_area ().append (tools);
        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var apply = add_button (_("Apply"), Gtk.ResponseType.ACCEPT);
        apply.add_css_class ("suggested-action");
        set_default_response (Gtk.ResponseType.ACCEPT);

        // Remember the values as text, so growing the grid keeps what was typed.
        text = new string[rows + 1, columns + 1];
        for (int c = 0; c < columns; c++) {
            text[0, c + 1] = names[c];
        }
        for (int r = 0; r < rows; r++) {
            text[r + 1, 0] = categories[r];
            for (int c = 0; c < columns; c++) {
                text[r + 1, c + 1] = format (values[r, c]);
            }
        }
        rebuild ();
        response.connect ((code) => {
            if (code == Gtk.ResponseType.ACCEPT) {
                collect ();
                confirmed (to_params (), type_params (), options_params ());
            }
            destroy ();
        });
    }

    // The row and series of the cell that last had focus; -1 for none.
    private int focus_row = -1;
    private int focus_series = -1;

    public int row_count { get { return rows; } }
    public int series_count { get { return columns; } }

    /** Adds an empty category at the bottom. */
    public void append_row () {
        collect ();
        rows++;
        collect (); // grows `text` to the new size before the grid is built from it
        rebuild ();
    }

    /** Adds an empty series on the right. */
    public void append_series () {
        collect ();
        columns++;
        collect ();
        rebuild ();
    }

    /** Drops the row of the cell last focused, or the last row. Keeps at least one. */
    public void remove_row (int index = -1) {
        if (rows <= 1) {
            return;
        }
        collect ();
        var gone = index >= 0 ? index : (focus_row >= 0 && focus_row < rows ? focus_row : rows - 1);
        for (int r = gone; r < rows - 1; r++) {
            for (int c = 0; c <= columns; c++) {
                text[r + 1, c] = text[r + 2, c];
            }
        }
        rows--;
        focus_row = -1;
        collect ();
        rebuild ();
    }

    /** Drops the series of the cell last focused, or the last series. Keeps at least one. */
    public void remove_series (int index = -1) {
        if (columns <= 1) {
            return;
        }
        collect ();
        var gone = index >= 0 ? index : (focus_series >= 0 && focus_series < columns ? focus_series : columns - 1);
        for (int c = gone; c < columns - 1; c++) {
            for (int r = 0; r <= rows; r++) {
                text[r, c + 1] = text[r, c + 2];
            }
        }
        columns--;
        focus_series = -1;
        collect ();
        rebuild ();
    }

    private string[,] text;
    private string original_title = "";
    private Gtk.Entry title_entry = new Gtk.Entry ();
    private const string[] TYPES = { "column", "bar", "line", "pie", "doughnut", "area", "scatter", "stackedColumn" };
    private const string[] LEGENDS = { "b", "t", "l", "r" };
    private Gtk.DropDown type_choice = new Gtk.DropDown.from_strings ({
        _("Keep current"), _("Column"), _("Bar"), _("Line"), _("Pie"), _("Doughnut"), _("Area"), _("Scatter"), _("Stacked Column") });
    private Gtk.DropDown legend_choice = new Gtk.DropDown.from_strings ({
        _("Keep current"), _("None"), _("Bottom"), _("Top"), _("Left"), _("Right") });
    private Gtk.DropDown labels_choice = new Gtk.DropDown.from_strings ({ _("Keep current"), _("Show"), _("Hide") });
    private Gtk.DropDown grid_choice = new Gtk.DropDown.from_strings ({ _("Keep current"), _("Show"), _("Hide") });

    /** The `chart.type` parameters, or null to keep the type. */
    public string? type_params () {
        return type_choice.selected == 0 ? null : "{\"type\":\"%s\"".printf (TYPES[type_choice.selected - 1]) + "}";
    }

    /** The `chart.options` parameters for what was changed, or null when nothing was. */
    public string? options_params () {
        var b = new StringBuilder ();
        if (title_entry.text != original_title) {
            b.append ("\"title\":%s".printf (quote (title_entry.text)));
        }
        if (legend_choice.selected != 0) {
            b.append (b.len > 0 ? "," : "");
            b.append (legend_choice.selected == 1 ? "\"legend\":null" : "\"legend\":\"%s\"".printf (LEGENDS[legend_choice.selected - 2]));
        }
        if (labels_choice.selected != 0) {
            b.append (b.len > 0 ? "," : "").append ("\"dataLabels\":%s".printf (labels_choice.selected == 1 ? "true" : "false"));
        }
        if (grid_choice.selected != 0) {
            b.append (b.len > 0 ? "," : "").append ("\"gridlines\":%s".printf (grid_choice.selected == 1 ? "true" : "false"));
        }
        return b.len == 0 ? null : "{" + b.str + "}";
    }

    private static string format (double v) {
        // 15 significant digits: 4.2 stays 4.2, with a dot whatever the language.
        return v.format (new char[40], "%.15g");
    }

    // Copies the entries into `text`, resized to rows and columns.
    private void collect () {
        var next = new string[rows + 1, columns + 1];
        for (int r = 0; r <= rows; r++) {
            for (int c = 0; c <= columns; c++) {
                string value = "";
                if (r < text.length[0] && c < text.length[1]) {
                    value = text[r, c] ?? "";
                }
                next[r, c] = value;
            }
        }
        if (cells != null) {
            for (int c = 0; c < series_names.length && c < columns; c++) {
                next[0, c + 1] = series_names[c].text;
            }
            for (int r = 0; r < category_names.length && r < rows; r++) {
                next[r + 1, 0] = category_names[r].text;
                for (int c = 0; c < columns && r < cells.length[0] && c < cells.length[1]; c++) {
                    next[r + 1, c + 1] = cells[r, c].text;
                }
            }
        }
        text = next;
    }

    private Gtk.Entry entry (string value, bool numeric, string label, int row = -1, int series = -1) {
        var e = new Gtk.Entry () { text = value, width_chars = 9, hexpand = true };
        var focus = new Gtk.EventControllerFocus ();
        focus.enter.connect (() => {
            focus_row = row;
            focus_series = series;
        });
        e.add_controller (focus);
        if (numeric) {
            e.input_purpose = Gtk.InputPurpose.NUMBER;
            e.xalign = 1;
        }
        e.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        return e;
    }

    private void rebuild () {
        for (var c = grid.get_first_child (); c != null; c = grid.get_first_child ()) {
            grid.remove (c);
        }
        cells = new Gtk.Entry[rows, columns];
        series_names = new Gtk.Entry[columns];
        category_names = new Gtk.Entry[rows];
        grid.attach (new Gtk.Label (_("Category")) { xalign = 0 }, 0, 0);
        for (int c = 0; c < columns; c++) {
            series_names[c] = entry (text[0, c + 1], false, _("Series %d name").printf (c + 1), -1, c);
            grid.attach (series_names[c], c + 1, 0);
        }
        for (int r = 0; r < rows; r++) {
            category_names[r] = entry (text[r + 1, 0], false, _("Category %d").printf (r + 1), r, -1);
            grid.attach (category_names[r], 0, r + 1);
            for (int c = 0; c < columns; c++) {
                cells[r, c] = entry (text[r + 1, c + 1], true, _("Row %d, series %d").printf (r + 1, c + 1), r, c);
                grid.attach (cells[r, c], c + 1, r + 1);
            }
        }
    }

    private static string quote (string s) {
        return Json.to_string (new Json.Node.alloc ().init_string (s), false);
    }

    /** The `chart.data` parameters for what is typed. */
    public string to_params () {
        var b = new StringBuilder ("{\"categories\":[");
        for (int r = 0; r < rows; r++) {
            b.append (r > 0 ? "," : "").append (quote (text[r + 1, 0]));
        }
        b.append ("],\"series\":[");
        for (int c = 0; c < columns; c++) {
            b.append (c > 0 ? "," : "").append ("{\"name\":").append (quote (text[0, c + 1])).append (",\"values\":[");
            for (int r = 0; r < rows; r++) {
                double v = 0;
                double.try_parse (text[r + 1, c + 1].strip ().replace (",", "."), out v);
                b.append (r > 0 ? "," : "").append (format (v));
            }
            b.append ("]}");
        }
        b.append ("]}");
        return b.str;
    }
}
