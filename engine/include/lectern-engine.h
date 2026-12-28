#ifndef LECTERN_ENGINE_H
#define LECTERN_ENGINE_H

#include <stddef.h>
#include <stdint.h>

/* Hand-maintained to match engine/src/lib.rs. */

#define LC_OK      0
#define LC_EINVAL  1  /* bad argument */
#define LC_EENGINE 2  /* engine error; see lc_session_error () */
#define LC_EPANIC  3  /* engine panicked; operation did not happen */

typedef struct LcSession LcSession;
typedef struct LcImage LcImage;

/* How one slide is drawn. scale is pixels per point; edit != 0 draws the editor's placeholder prompts; the
 * output is width x height pixels showing the slide shifted by (offset_x, offset_y) pixels (a tile of a zoomed
 * slide). A width or height of 0 means the whole slide at scale. */
typedef struct {
    int32_t  slide;
    double   scale;
    int32_t  edit;
    double   offset_x;
    double   offset_y;
    uint32_t width;
    uint32_t height;
} LcRenderRequest;

const char *lc_version (void);

LcSession  *lc_session_new (void);                         /* one blank presentation */
/* The name new comments and replies are signed with. */
void        lc_session_set_author (LcSession *session, const char *name);
void        lc_session_free (LcSession *session);
int         lc_session_open (LcSession *session, const char *path);
/* params_json: file.new's (theme, template, size, blank), or NULL. */
int         lc_session_new_deck (LcSession *session, const char *params_json);
const char *lc_session_error (const LcSession *session);   /* owned by session */
const char *lc_session_result (const LcSession *session);  /* owned by session; NULL if none */

/* Runs an engine command (e.g. "slide.new") with JSON-object parameters (NULL = {}). */
int         lc_session_run (LcSession *session, const char *command, const char *params_json);
/* JSON snapshot: title, path, dirty, revision, slides, size, current slide, selection, undo/redo. Free with lc_string_free. */
char       *lc_session_state (LcSession *session);
/* JSON array of every command with enabled state. Free with lc_string_free. */
char       *lc_session_outline (LcSession *session);
char       *lc_session_commands (LcSession *session);
/* JSON array of the UI requests the engine queued since the last call. Free with lc_string_free. */
char       *lc_session_take_requests (LcSession *session);

int         lc_session_slide_count (LcSession *session);   /* -1 when no presentation */
int         lc_session_slide_size (LcSession *session, double *width, double *height); /* points */
LcImage    *lc_session_render (LcSession *session, const LcRenderRequest *request);

/* Input. pointer: {"kind":"down","x":..,"y":..,"mods":{..},"tol":..} in slide points. key modifiers: 1 shift,
 * 2 alt, 4 command (Control on Linux). */
int         lc_session_pointer (LcSession *session, const char *event_json);
int         lc_session_key (LcSession *session, const char *key, uint32_t modifiers);
int         lc_session_type_text (LcSession *session, const char *text);

/* The slide show. lc_show_next / lc_show_prev / lc_show_step_done / lc_show_goto answer in the JSON result with
 * {"action": none|playStep|finishStep|stepBack|slide|end|exit, "n", "slide", "step", "steps", "playing",
 *  "ended", "duration"} (seconds of the playing step). lc_show_render draws the current slide at the animation
 * state of the step, `time` seconds into it. */
typedef struct {
    double scale;
    double time;
} LcShowRequest;

int         lc_show_begin (LcSession *session, int start);
int         lc_show_end (LcSession *session);
int         lc_show_next (LcSession *session);
int         lc_show_prev (LcSession *session);
int         lc_show_step_done (LcSession *session);
/* A click at a slide point: {"click": none|animated|show|open|exit, "url", "playing", + lc_show_next fields}.
 * lc_show_tick advances triggered animations: {"playing"}. `now` is seconds on the host's show clock. */
int         lc_show_click (LcSession *session, double x, double y, double now);
int         lc_show_tick (LcSession *session, double now);
int         lc_show_goto (LcSession *session, int index);
/* Media effects (play, pause, stop) of click step `step` between `from` (exclusive) and `to` seconds into it:
 * {"cues": [{"shape", "action"}]}. */
int         lc_show_cues (LcSession *session, int step, double from, double to);
/* Writes the slide's audio/video clips under `dir`; the JSON result lists them (shape, video, path, box, autoplay,
 * loop, volume, trimStart, trimEnd, rewind, hideUntilPlayed, fullScreen). */
int         lc_show_media (LcSession *session, int index, const char *dir);
LcImage    *lc_show_render (LcSession *session, const LcShowRequest *request);

uint32_t       lc_image_width (const LcImage *image);
uint32_t       lc_image_height (const LcImage *image);
size_t         lc_image_stride (const LcImage *image);
const uint8_t *lc_image_pixels (const LcImage *image);     /* premultiplied RGBA8 */
size_t         lc_image_len (const LcImage *image);
uint64_t       lc_image_revision (const LcImage *image);  /* document revision drawn */
void           lc_image_free (LcImage *image);

void lc_string_free (char *s);

#endif
