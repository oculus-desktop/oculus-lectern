// libmythes behind a C interface; see lectern-thesaurus.h.
#include "lectern-thesaurus.h"

#include <cstdio>
#include <glib.h>
#include <mythes.hxx>

#include <cstring>

struct LtThesaurus {
    MyThes *thesaurus;
    char *encoding;
};

static bool readable (const char *path)
{
    return g_file_test (path, G_FILE_TEST_IS_REGULAR);
}

LtThesaurus *lt_thesaurus_open (const char *idx_path, const char *dat_path)
{
    if (!idx_path || !dat_path || !readable (idx_path) || !readable (dat_path)) {
        return nullptr;
    }
    auto *t = new MyThes (idx_path, dat_path);
    const char *encoding = t->get_th_encoding ();
    auto *handle = new LtThesaurus { t, g_strdup (encoding ? encoding : "UTF-8") };
    return handle;
}

void lt_thesaurus_free (LtThesaurus *handle)
{
    if (!handle) {
        return;
    }
    delete handle->thesaurus;
    g_free (handle->encoding);
    delete handle;
}

// Text from the data file's encoding to UTF-8, JSON-quoted into `out`.
static void append_quoted (GString *out, const char *text, const char *encoding)
{
    char *utf8 = g_convert (text, -1, "UTF-8", encoding, nullptr, nullptr, nullptr);
    const char *p = utf8 ? utf8 : "";
    g_string_append_c (out, '"');
    for (; *p; p++) {
        switch (*p) {
            case '"': g_string_append (out, "\\\""); break;
            case '\\': g_string_append (out, "\\\\"); break;
            case '\n': g_string_append (out, "\\n"); break;
            case '\t': g_string_append (out, "\\t"); break;
            default:
                if ((unsigned char) *p < 0x20) {
                    g_string_append_printf (out, "\\u%04x", *p);
                } else {
                    g_string_append_c (out, *p);
                }
        }
    }
    g_string_append_c (out, '"');
    g_free (utf8);
}

char *lt_thesaurus_lookup (LtThesaurus *handle, const char *word)
{
    if (!handle || !word || !*word) {
        return nullptr;
    }
    // The index is in the data file's encoding.
    char *native = g_convert (word, -1, handle->encoding, "UTF-8", nullptr, nullptr, nullptr);
    if (!native) {
        return nullptr;
    }
    mentry *entries = nullptr;
    int count = handle->thesaurus->Lookup (native, (int) strlen (native), &entries);
    g_free (native);
    if (count <= 0 || !entries) {
        return nullptr;
    }
    GString *out = g_string_new ("[");
    for (int i = 0; i < count; i++) {
        if (i > 0) {
            g_string_append_c (out, ',');
        }
        g_string_append (out, "{\"pos\":");
        append_quoted (out, entries[i].defn ? entries[i].defn : "", handle->encoding);
        g_string_append (out, ",\"synonyms\":[");
        for (int j = 0; j < entries[i].count; j++) {
            if (j > 0) {
                g_string_append_c (out, ',');
            }
            append_quoted (out, entries[i].psyns[j], handle->encoding);
        }
        g_string_append (out, "]}");
    }
    g_string_append_c (out, ']');
    handle->thesaurus->CleanUpAfterLookup (&entries, count);
    return g_string_free (out, FALSE);
}
