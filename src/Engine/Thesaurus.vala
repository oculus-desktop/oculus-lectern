/** A MyThes thesaurus (the format LibreOffice uses) found on the system, read through libmythes. */
public class Lectern.Thesaurus : Object {
    /** One meaning of a word: its part of speech and the synonyms for it. */
    public class Sense : Object {
        public string pos { get; set; default = ""; }
        public string[] synonyms { get; set; default = {}; }
    }

    private LecternThesaurus.Handle? handle = null;
    /** Where the data came from, for the About box and tests. */
    public string? source { get; private set; default = null; }

    /** Opens the thesaurus for `locale` (like `en_US`), trying its language's other regions after it. */
    public Thesaurus (string locale) {
        foreach (var dir in search_dirs ()) {
            foreach (var name in candidates (dir, locale)) {
                var idx = Path.build_filename (dir, name + ".idx");
                var dat = Path.build_filename (dir, name + ".dat");
                var opened = new LecternThesaurus.Handle (idx, dat);
                if (opened != null) {
                    handle = (owned) opened;
                    source = dat;
                    return;
                }
            }
        }
    }

    /** Whether a thesaurus was found. */
    public bool available { get { return handle != null; } }

    private static string[] search_dirs () {
        string[] dirs = {};
        var override = Environment.get_variable ("LECTERN_MYTHES_DIR");
        if (override != null) {
            dirs += override;
        }
        dirs += Path.build_filename (Environment.get_user_data_dir (), "mythes");
        foreach (var d in Environment.get_system_data_dirs ()) {
            dirs += Path.build_filename (d, "mythes");
        }
        dirs += "/app/share/mythes";
        dirs += "/usr/share/mythes";
        return dirs;
    }

    // th_en_US_v2 for en_US, then any other th_en_*_v2 and th_en_v2 in the folder.
    private static string[] candidates (string dir, string locale) {
        string[] names = {};
        var clean = locale.split (".")[0].split ("@")[0];
        // "C", "C.UTF-8" and "POSIX" name no language.
        if (clean == "C" || clean == "POSIX") {
            clean = "en_US";
        }
        names += "th_%s_v2".printf (clean);
        var language = clean.split ("_")[0];
        names += "th_%s_v2".printf (language);
        try {
            var listing = Dir.open (dir);
            string? entry;
            var others = new GenericArray<string> ();
            while ((entry = listing.read_name ()) != null) {
                if (entry.has_prefix ("th_" + language + "_") && entry.has_suffix ("_v2.idx")) {
                    others.add (entry.substring (0, entry.length - 4));
                }
            }
            others.sort (strcmp);
            for (int i = 0; i < others.length; i++) {
                names += others[i];
            }
        } catch (FileError e) {
            // No such folder.
        }
        return names;
    }

    /** The senses of `word`, trying the lower-case form and simple English endings; empty when unknown. */
    public Sense[] lookup (string word) {
        Sense[] none = {};
        if (handle == null) {
            return none;
        }
        var plain = word.strip ();
        var lower = plain.down ();
        var tries = new GenericArray<string> ();
        tries.add (plain);
        tries.add (lower);
        // "goals" -> "goal", "improved" -> "improve", "growing" -> "grow".
        string[] endings = { "ies", "es", "s", "ied", "ed", "ed", "ing", "ing" };
        string[] added = { "y", "", "", "y", "e", "", "e", "" };
        for (int i = 0; i < endings.length; i++) {
            if (lower.has_suffix (endings[i]) && lower.length - endings[i].length >= 2) {
                tries.add (lower.substring (0, lower.length - endings[i].length) + added[i]);
            }
        }
        for (int i = 0; i < tries.length; i++) {
            var json = handle.lookup (tries[i]);
            if (json == null) {
                continue;
            }
            try {
                var list = Json.from_string (json).get_array ();
                Sense[] senses = {};
                for (int j = 0; j < list.get_length (); j++) {
                    var o = list.get_object_element (j);
                    var sense = new Sense () { pos = o.get_string_member ("pos") };
                    string[] synonyms = {};
                    var array = o.get_array_member ("synonyms");
                    for (int k = 0; k < array.get_length (); k++) {
                        synonyms += array.get_string_element (k);
                    }
                    sense.synonyms = synonyms;
                    senses += sense;
                }
                return senses;
            } catch (Error e) {
                continue;
            }
        }
        return none;
    }
}
