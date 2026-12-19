/** One audio or video clip of a slide, played through GStreamer. Video is drawn from the paintable of
 *  gtk4paintablesink, so frames go to the GPU without a copy through the CPU. */
public class Lectern.MediaPlayer : Object {
    public Engine.Session.MediaInfo info { get; construct; }
    /** The current video frame, or null for audio or when no video sink is installed. */
    public Gdk.Paintable? paintable { get; private set; default = null; }
    public bool playing { get; private set; default = false; }
    /** Played at least once, so there is a frame to show. */
    public bool started { get; private set; default = false; }
    /** The picture changed. */
    public signal void redraw ();

    private Gst.Element? pipeline = null;
    private uint watch = 0;
    private bool positioned = false;
    private bool uses_frames = false;

    // Streaming thread: copy the frame out and hand it to the main loop.
    private Gst.FlowReturn on_sample (Gst.App.Sink sink) {
        var sample = sink.pull_sample ();
        if (sample == null) {
            return Gst.FlowReturn.OK;
        }
        unowned Gst.Structure? structure = sample.get_caps ().get_structure (0);
        int width, height;
        structure.get_int ("width", out width);
        structure.get_int ("height", out height);
        var buffer = sample.get_buffer ();
        Gst.MapInfo map = Gst.MapInfo ();
        if (width > 0 && height > 0 && buffer.map (out map, Gst.MapFlags.READ)) {
            var bytes = new Bytes (map.data);
            buffer.unmap (map);
            Idle.add (() => {
                if (pipeline != null) {
                    paintable = new Gdk.MemoryTexture (width, height, Gdk.MemoryFormat.R8G8B8A8, bytes, width * 4);
                    redraw ();
                }
                return Source.REMOVE;
            });
        }
        return Gst.FlowReturn.OK;
    }

    public MediaPlayer (Engine.Session.MediaInfo info) {
        Object (info: info);
    }

    static construct {
        if (!Gst.is_initialized ()) {
            unowned string[]? no_args = null;
            Gst.init (ref no_args);
        }
    }

    construct {
        // Nothing to play for a linked video: the show opens its address.
        if (info.link != "") {
            return;
        }
        pipeline = Gst.ElementFactory.make ("playbin", null);
        if (pipeline == null) {
            return;
        }
        pipeline.set ("uri", File.new_for_path (info.path).get_uri ());
        pipeline.set ("volume", info.volume > 0 ? info.volume : 1.0);
        if (info.video) {
            var sink = Gst.ElementFactory.make ("gtk4paintablesink", null);
            if (sink != null) {
                Gdk.Paintable p;
                sink.get ("paintable", out p);
                paintable = p;
                p.invalidate_contents.connect (() => redraw ());
                p.invalidate_size.connect (() => redraw ());
                pipeline.set ("video-sink", sink);
            } else {
                // No GPU sink installed: take RGBA frames and upload each one as a texture.
                var app = Gst.ElementFactory.make ("appsink", null) as Gst.App.Sink;
                if (app != null) {
                    app.caps = Gst.Caps.from_string ("video/x-raw,format=RGBA");
                    app.emit_signals = true;
                    app.max_buffers = 2;
                    app.drop = true;
                    app.new_sample.connect (on_sample);
                    pipeline.set ("video-sink", app);
                    uses_frames = true;
                }
            }
        }
        var bus = pipeline.get_bus ();
        watch = bus.add_watch (Priority.DEFAULT, on_message);
    }

    /** Starts at the clip's own start point (or carries on after a pause). */
    public void play () {
        if (pipeline == null || playing) {
            return;
        }
        playing = true;
        started = true;
        pipeline.set_state (positioned ? Gst.State.PLAYING : Gst.State.PAUSED);
    }

    public void pause () {
        if (pipeline != null && playing) {
            playing = false;
            pipeline.set_state (Gst.State.PAUSED);
        }
    }

    public void toggle () {
        if (playing) {
            pause ();
        } else {
            play ();
        }
    }

    /** Stops and releases the pipeline. */
    public void stop () {
        playing = false;
        if (watch != 0) {
            Source.remove (watch);
            watch = 0;
        }
        if (pipeline != null) {
            pipeline.set_state (Gst.State.NULL);
            pipeline = null;
        }
    }

    ~MediaPlayer () {
        stop ();
    }

    private void seek_to_start () {
        var flags = Gst.SeekFlags.FLUSH | Gst.SeekFlags.ACCURATE;
        var start = (int64) info.trim_start * Gst.MSECOND;
        if (info.trim_end > 0) {
            pipeline.seek (1.0, Gst.Format.TIME, flags, Gst.SeekType.SET, start,
                           Gst.SeekType.SET, (int64) info.trim_end * Gst.MSECOND);
        } else {
            pipeline.seek (1.0, Gst.Format.TIME, flags, Gst.SeekType.SET, start, Gst.SeekType.NONE, 0);
        }
    }

    private bool on_message (Gst.Bus bus, Gst.Message message) {
        switch (message.type) {
            case Gst.MessageType.ASYNC_DONE:
                // Prerolled: jump to the trim start once, then run.
                if (!positioned) {
                    positioned = true;
                    if (info.trim_start > 0 || info.trim_end > 0) {
                        seek_to_start ();
                    }
                    if (playing) {
                        pipeline.set_state (Gst.State.PLAYING);
                    }
                }
                break;
            case Gst.MessageType.EOS:
                if (info.loop) {
                    seek_to_start ();
                } else {
                    playing = false;
                    pipeline.set_state (Gst.State.PAUSED);
                    if (info.rewind) {
                        seek_to_start ();
                    }
                    redraw ();
                }
                break;
            case Gst.MessageType.ERROR:
                GLib.Error err;
                string debug;
                message.parse_error (out err, out debug);
                warning ("media %s: %s", info.path, err.message);
                playing = false;
                break;
            default:
                break;
        }
        return Source.CONTINUE;
    }
}
