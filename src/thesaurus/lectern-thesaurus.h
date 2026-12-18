/* A C face for libmythes (a C++ library), so Vala can look words up in a MyThes thesaurus. */
#ifndef LECTERN_THESAURUS_H
#define LECTERN_THESAURUS_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct LtThesaurus LtThesaurus;

/* Opens a MyThes index (.idx) and data (.dat) file pair; NULL when they cannot be read. */
LtThesaurus *lt_thesaurus_open (const char *idx_path, const char *dat_path);

/* The senses of `word` as a UTF-8 JSON array [{"pos": "(noun)", "synonyms": ["…"]}], or NULL when the word has no
 * entry. Free with g_free. */
char *lt_thesaurus_lookup (LtThesaurus *thesaurus, const char *word);

void lt_thesaurus_free (LtThesaurus *thesaurus);

#ifdef __cplusplus
}
#endif

#endif
