[CCode (cheader_filename = "lectern-engine.h")]
namespace LecternEngine {
    [CCode (cname = "lc_version")]
    public unowned string version ();

    [CCode (cname = "int", cprefix = "LC_", has_type_id = false)]
    public enum Status {
        OK,
        EINVAL,
        EENGINE,
        EPANIC
    }

    /* Premultiplied RGBA8 slide raster. */
    [Compact, CCode (cname = "LcImage", free_function = "lc_image_free", cprefix = "lc_image_")]
    public class Image {
        public uint32 width ();
        public uint32 height ();
        public size_t stride ();
        public size_t len ();
        public uint64 revision ();
        [CCode (cname = "lc_image_pixels")]
        public unowned uint8* pixels ();
    }

    /* How one slide is drawn: see lectern-engine.h. */
    [CCode (cname = "LcRenderRequest", has_type_id = false)]
    public struct RenderRequest {
        public int32 slide;
        public double scale;
        public int32 edit;
        public double offset_x;
        public double offset_y;
        public uint32 width;
        public uint32 height;
    }

    /* One frame of the slide show: see lectern-engine.h. */
    [CCode (cname = "LcShowRequest", has_type_id = false)]
    public struct ShowRequest {
        public double scale;
        public double time;
    }

    [Compact, CCode (cname = "LcSession", free_function = "lc_session_free", cprefix = "lc_session_")]
    public class Session {
        [CCode (cname = "lc_session_new")]
        public Session ();
        public void set_author (string name);
        public int open (string path);
        public int new_deck (string? params_json);
        public unowned string? error ();
        public unowned string? result ();
        public int run (string command, string? params_json);
        [CCode (cname = "lc_session_state")]
        public string? get_state ();
        public string? outline ();
        public string? commands ();
        public string? take_requests ();
        public int slide_count ();
        public int slide_size (out double width, out double height);
        public Image? render (RenderRequest request);
        public int pointer (string event_json);
        public int key (string key, uint32 modifiers);
        public int type_text (string text);
        [CCode (cname = "lc_show_begin")]
        public int show_begin (int32 start);
        [CCode (cname = "lc_show_end")]
        public int show_end ();
        [CCode (cname = "lc_show_next")]
        public int show_next ();
        [CCode (cname = "lc_show_prev")]
        public int show_prev ();
        [CCode (cname = "lc_show_step_done")]
        public int show_step_done ();
        [CCode (cname = "lc_show_click")]
        public int show_click (double x, double y, double now);
        [CCode (cname = "lc_show_cues")]
        public int show_cues (int step, double from, double to);
        [CCode (cname = "lc_show_tick")]
        public int show_tick (double now);
        [CCode (cname = "lc_show_goto")]
        public int show_goto (int32 index);
        [CCode (cname = "lc_show_media")]
        public int show_media (int32 index, string dir);
        [CCode (cname = "lc_show_render")]
        public Image? show_render (ShowRequest request);
    }
}
