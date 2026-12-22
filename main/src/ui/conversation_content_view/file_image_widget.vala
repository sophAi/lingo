using Gee;
using Gdk;
using Gtk;
using Xmpp;

using Dino.Entities;

namespace Dino.Ui {

public class FileImageWidget : Widget {
    enum State {
        EMPTY,
        PREVIEW,
        IMAGE
    }
    private State state = State.EMPTY;

    private Stack stack = new Stack() { transition_duration=600, transition_type=StackTransitionType.CROSSFADE, hhomogeneous = false, vhomogeneous = false, interpolate_size = true };
    private Overlay overlay = new Overlay();
    private int max_width;
    private int max_height;
    private bool is_sticker = false;
    private Gdk.PixbufAnimation? gif_animation = null;
    private Gdk.PixbufAnimationIter? gif_iter = null;
    private FixedRatioPicture? gif_picture = null;
    private uint gif_timeout_id = 0;

    private bool show_image_overlay_toolbar = false;
    private Gtk.Box image_overlay_toolbar = new Gtk.Box(Orientation.VERTICAL, 0) { halign=Align.END, valign=Align.START, margin_top=10, margin_start=10, margin_end=10, margin_bottom=10, vexpand=false, visible=false };
    private Label file_size_label = new Label(null) { halign=Align.START, valign=Align.END, margin_bottom=4, margin_start=4, visible=false };

    private FileTransfer file_transfer;
    private bool is_disposed = false;
    private MenuButton? overlay_menu_button = null;
    private EventControllerMotion? motion_controller = null;
    private ulong ft_state_handler_id = 0;
    private ulong ft_sources_handler_id = 0;
    private uint progress_hide_timeout_id = 0;

    private FileTransmissionProgress transmission_progress = new FileTransmissionProgress() { halign=Align.CENTER, valign=Align.CENTER, visible=false };

    construct {
        layout_manager = new BinLayout();
    }

    public FileImageWidget(int max_width=240, int max_height=180, bool is_sticker=false) {
        this.max_width = max_width;
        this.max_height = max_height;
        this.is_sticker = is_sticker;
        this.halign = Align.START;

        this.add_css_class("file-image-widget");
        if (this.is_sticker) {
            this.add_css_class("lingo-sticker-image");
        }
        ((Gtk.Widget) this).map.connect(start_gif_animation);
        ((Gtk.Widget) this).unmap.connect(stop_gif_animation);

        // Setup menu button overlay
        MenuButton button = new MenuButton();
        button.icon_name = "view-more";
        Menu menu_model = new Menu();
        menu_model.append("放大檢視", "file.zoom");
        menu_model.append(_("Open"), "file.open");
        menu_model.append(_("Save as…"), "file.save_as");
        Gtk.PopoverMenu popover_menu = new Gtk.PopoverMenu.from_model(menu_model);
        button.popover = popover_menu;
        overlay_menu_button = button;
        image_overlay_toolbar.append(button);
        image_overlay_toolbar.add_css_class("card");
        image_overlay_toolbar.add_css_class("toolbar");
        image_overlay_toolbar.add_css_class("overlay-toolbar");
        image_overlay_toolbar.set_cursor_from_name("default");

        file_size_label.add_css_class("file-details");

        overlay.set_child(stack);
        overlay.set_measure_overlay(stack, true);
        overlay.add_overlay(file_size_label);
        overlay.add_overlay(transmission_progress);
        overlay.add_overlay(image_overlay_toolbar);
        overlay.set_clip_overlay(image_overlay_toolbar, true);

        overlay.insert_after(this, null);

        GestureClick gesture_click_controller = new GestureClick();
        gesture_click_controller.button = 1; // listen for left clicks
        gesture_click_controller.released.connect(on_image_clicked);
        stack.add_controller(gesture_click_controller);

        EventControllerMotion this_motion_events = new EventControllerMotion();
        motion_controller = this_motion_events;
        this.add_controller(this_motion_events);
        this_motion_events.enter.connect((controller, x, y) => {
            FileImageWidget? self_w = controller.widget as FileImageWidget;
            if (self_w == null || self_w.is_disposed) return;
            self_w.on_motion_event_enter();
        });
        this_motion_events.leave.connect((controller) => {
            FileImageWidget? self_w = controller.widget as FileImageWidget;
            if (self_w == null || self_w.is_disposed) return;
            if (self_w.overlay_menu_button != null && self_w.overlay_menu_button.popover != null && self_w.overlay_menu_button.popover.visible) return;
            if (self_w.image_overlay_toolbar != null) self_w.image_overlay_toolbar.visible = false;
            if (self_w.file_size_label != null) self_w.file_size_label.visible = false;
        });
    }

    private void on_motion_event_enter() {
        if (is_disposed) return;
        image_overlay_toolbar.visible = show_image_overlay_toolbar;
        file_size_label.visible = file_transfer != null && file_transfer.direction == FileTransfer.DIRECTION_RECEIVED && file_transfer.state == FileTransfer.State.NOT_STARTED && !file_transfer.sfs_sources.is_empty;
    }

    public async void set_file_transfer(FileTransfer file_transfer) {
        if (is_disposed) return;
        if (this.file_transfer != null) {
            if (ft_state_handler_id != 0) {
                this.file_transfer.disconnect(ft_state_handler_id);
                ft_state_handler_id = 0;
            }
            if (ft_sources_handler_id != 0) {
                this.file_transfer.disconnect(ft_sources_handler_id);
                ft_sources_handler_id = 0;
            }
        }
        this.file_transfer = file_transfer;

        this.file_transfer.bind_property("size", file_size_label, "label", BindingFlags.SYNC_CREATE, file_size_label_transform);
        this.file_transfer.bind_property("size", transmission_progress, "file-size", BindingFlags.SYNC_CREATE);
        this.file_transfer.bind_property("transferred-bytes", transmission_progress, "transferred-size");

        ft_state_handler_id = file_transfer.notify["state"].connect(refresh_state);
        ft_sources_handler_id = file_transfer.sources_changed.connect(refresh_state);
        refresh_state();
    }

    private static bool file_size_label_transform(Binding binding, Value from_value, ref Value to_value) {
        to_value = FileDefaultWidget.get_size_string((int64) from_value);
        return true;
    }

    private void refresh_state() {
        if (is_disposed || file_transfer == null) return;
        if ((state == EMPTY || state == PREVIEW) && file_transfer.path != null) {
            load_from_file.begin(file_transfer.get_file(), file_transfer.file_name);
            show_image_overlay_toolbar = true;
            this.set_cursor_from_name("zoom-in");

            state = IMAGE;
        } else if (state == EMPTY && file_transfer.thumbnails.size > 0) {
            load_from_thumbnail.begin(file_transfer);

            transmission_progress.visible = true;
            show_image_overlay_toolbar = false;

            state = PREVIEW;
        }

        if (file_transfer.state == IN_PROGRESS || file_transfer.state == NOT_STARTED || file_transfer.state == FAILED) {
            transmission_progress.visible = true;
            show_image_overlay_toolbar = false;
        } else if (transmission_progress.visible) {
            if (progress_hide_timeout_id != 0) {
                Source.remove(progress_hide_timeout_id);
            }
            progress_hide_timeout_id = Timeout.add(250, () => {
                progress_hide_timeout_id = 0;
                if (is_disposed) return Source.REMOVE;
                transmission_progress.transferred_size = transmission_progress.file_size;
                transmission_progress.visible = false;
                show_image_overlay_toolbar = true;
                return Source.REMOVE;
            });
        }

        if (file_transfer.direction == FileTransfer.DIRECTION_RECEIVED) {
            if (file_transfer.state == IN_PROGRESS) {
                transmission_progress.state = DOWNLOADING;
            } else if (file_transfer.sfs_sources.is_empty) {
                transmission_progress.state = UNKNOWN_SOURCE;
            } else if (file_transfer.state == NOT_STARTED) {
                transmission_progress.state = DOWNLOAD_NOT_STARTED;
            } else if (file_transfer.state == FAILED) {
                transmission_progress.state = DOWNLOAD_NOT_STARTED_FAILED_BEFORE;
            }
        } else if (file_transfer.direction == FileTransfer.DIRECTION_SENT) {
            if (file_transfer.state == IN_PROGRESS) {
                transmission_progress.state = UPLOADING;
            } else if (file_transfer.state == FAILED) {
                transmission_progress.state = UPLOAD_FAILED;
            }
        }
    }

    private void start_gif_animation() {
        if (is_disposed || gif_animation == null || gif_iter == null || gif_picture == null) return;
        if (!((Gtk.Widget) this).get_mapped()) return;
        if (gif_timeout_id != 0) return;

        int delay = gif_iter.get_delay_time();
        if (delay < 0) return;
        if (delay < 20) delay = 100;

        gif_timeout_id = Timeout.add((uint) delay, () => {
            gif_timeout_id = 0;
            if (is_disposed || gif_iter == null || gif_picture == null || !((Gtk.Widget) this).get_mapped()) {
                return Source.REMOVE;
            }
            gif_iter.advance(null);
            Gdk.Pixbuf? frame = gif_iter.get_pixbuf();
            if (frame != null) {
                gif_picture.paintable = Texture.for_pixbuf(frame);
            }
            start_gif_animation();
            return Source.REMOVE;
        });
    }

    private void stop_gif_animation() {
        if (gif_timeout_id != 0) {
            Source.remove(gif_timeout_id);
            gif_timeout_id = 0;
        }
    }

    public async void load_from_file(File file, string file_name) throws GLib.Error {
        if (is_disposed) return;
        int min_dim = is_sticker ? 32 : 64;
        string? file_path = file.get_path();
        bool is_gif = (file_transfer != null && file_transfer.mime_type == "image/gif") || file_name.down().has_suffix(".gif");
        if (is_gif && file_path != null) {
            try {
                var anim = new PixbufAnimation.from_file(file_path);
                if (is_disposed) return;
                if (anim != null && !anim.is_static_image()) {
                    stop_gif_animation();
                    gif_animation = anim;
                    gif_iter = anim.get_iter(null);
                    Gdk.Pixbuf? first_frame = gif_iter.get_pixbuf();
                    if (first_frame != null) {
                        FixedRatioPicture anim_image = new FixedRatioPicture() { min_width=min_dim, min_height=min_dim, max_width=this.max_width, max_height=this.max_height };
                        anim_image.paintable = Texture.for_pixbuf(first_frame);
                        gif_picture = anim_image;
                        stack.add_child(anim_image);
                        stack.set_visible_child(anim_image);
                        start_gif_animation();
                        return;
                    }
                }
            } catch (Error e) {
                debug("Failed to load GIF animation for %s: %s", file_name, e.message);
            }
        }

        if (is_disposed) return;
        FixedRatioPicture image = new FixedRatioPicture() { min_width=min_dim, min_height=min_dim, max_width=this.max_width, max_height=this.max_height };

        // Work-around because Gtk.Picture does not apply the orientation itself
        Gdk.Pixbuf? pixbuf = new Pixbuf.from_file(file_path);
        pixbuf = pixbuf.apply_embedded_orientation();
        image.paintable = Texture.for_pixbuf(pixbuf);

        stack.add_child(image);
        stack.set_visible_child(image);
    }

    public async void load_from_thumbnail(FileTransfer file_transfer) throws GLib.Error {
        if (is_disposed) return;
        this.file_transfer = file_transfer;

        Gdk.Pixbuf? pixbuf = null;
        foreach (Xep.JingleContentThumbnails.Thumbnail thumbnail in file_transfer.thumbnails) {
            pixbuf = parse_thumbnail(thumbnail);
            if (pixbuf != null) {
                break;
            }
        }
        if (pixbuf == null) {
            warning("Can't load thumbnails of file %s", file_transfer.file_name);
            throw new Error(-1, 0, "Error loading preview image");
        }
        // TODO: should this be executed? If yes, before or after scaling
        pixbuf = pixbuf.apply_embedded_orientation();

        if (file_transfer.width > 0 && file_transfer.height > 0) {
            pixbuf = pixbuf.scale_simple(file_transfer.width, file_transfer.height, InterpType.BILINEAR);
        } else {
            warning("Preview: Not scaling image, width: %d, height: %d\n", file_transfer.width, file_transfer.height);
        }
        if (pixbuf == null) {
            warning("Can't scale thumbnail %s", file_transfer.file_name);
            throw new Error(-1, 0, "Error scaling preview image");
        }

        FixedRatioPicture image = new FixedRatioPicture() { min_width=64, min_height=64, max_width=this.max_width, max_height=this.max_height };
        image.paintable = Texture.for_pixbuf(pixbuf);
        stack.add_child(image);
        stack.set_visible_child(image);
    }

    public void on_image_clicked(GestureClick gesture_click_controller, int n_press, double x, double y) {
        if (this.file_transfer.state != COMPLETE) return;

        switch (gesture_click_controller.get_device().source) {
            case Gdk.InputSource.TOUCHSCREEN:
            case Gdk.InputSource.PEN:
                if (n_press == 1) {
                    image_overlay_toolbar.visible = !image_overlay_toolbar.visible;
                } else if (n_press == 2) {
                    this.activate_action("file.zoom", null);
                    image_overlay_toolbar.visible = false;
                }
                break;
            default:
                this.activate_action("file.zoom", null);
                image_overlay_toolbar.visible = false;
                break;
        }
    }

    public static Pixbuf? parse_thumbnail(Xep.JingleContentThumbnails.Thumbnail thumbnail) {
        string[] splits = thumbnail.uri.split(":", 2);
        if (splits.length != 2) {
            warning("Thumbnail parsing error: ':' not found");
            return null;
        }
        if (splits[0] != "data") {
            warning("Unsupported thumbnail: unimplemented uri type\n");
            return null;
        }
        splits = splits[1].split(";", 2);
        if (splits.length != 2) {
            warning("Thumbnail parsing error: ';' not found");
            return null;
        }
        if (splits[0] != "image/png") {
            warning("Unsupported thumbnail: unsupported mime-type\n");
            return null;
        }
        splits = splits[1].split(",", 2);
        if (splits.length != 2) {
            warning("Thumbnail parsing error: ',' not found");
            return null;
        }
        if (splits[0] != "base64") {
            warning("Unsupported thumbnail: data is not base64 encoded\n");
            return null;
        }
        uint8[] data = Base64.decode(splits[1]);
        MemoryInputStream input_stream = new MemoryInputStream.from_data(data);
        Pixbuf pixbuf = new Pixbuf.from_stream(input_stream);
        return pixbuf;
    }

    public static bool can_display(FileTransfer file_transfer) {
        return file_transfer.mime_type != null && Dino.Util.is_pixbuf_supported_mime_type(file_transfer.mime_type) &&
                (file_transfer.state == FileTransfer.State.COMPLETE || file_transfer.thumbnails.size > 0);
    }

    public override void dispose() {
        if (is_disposed) {
            base.dispose();
            return;
        }
        is_disposed = true;
        stop_gif_animation();
        if (progress_hide_timeout_id != 0) {
            Source.remove(progress_hide_timeout_id);
            progress_hide_timeout_id = 0;
        }
        if (file_transfer != null) {
            if (ft_state_handler_id != 0) {
                file_transfer.disconnect(ft_state_handler_id);
                ft_state_handler_id = 0;
            }
            if (ft_sources_handler_id != 0) {
                file_transfer.disconnect(ft_sources_handler_id);
                ft_sources_handler_id = 0;
            }
        }
        if (motion_controller != null) {
            this.remove_controller(motion_controller);
            motion_controller = null;
        }
        overlay_menu_button = null;
        gif_iter = null;
        gif_animation = null;
        gif_picture = null;
        if (overlay != null && overlay.parent != null) overlay.unparent();
        base.dispose();
    }
}

}
