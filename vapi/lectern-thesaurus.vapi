[CCode (cheader_filename = "lectern-thesaurus.h")]
namespace LecternThesaurus {
    [Compact, CCode (cname = "LtThesaurus", free_function = "lt_thesaurus_free", cprefix = "lt_thesaurus_")]
    public class Handle {
        [CCode (cname = "lt_thesaurus_open")]
        public Handle (string idx_path, string dat_path);
        public string? lookup (string word);
    }
}
