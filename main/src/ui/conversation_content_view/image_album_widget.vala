using Gee;
using Gdk;
using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public class ImageAlbumWidget : Box {
    private const int MAX_VISIBLE_TILES = 6;
    private const int TILE_SIZE = 116;

    private StreamInteractor stream_interactor;
    private Gee.List<FileTransfer> transfers = new ArrayList<FileTransfer>();
    private Label header_label = new Label("") { xalign = 0 };
    private Grid grid = new Grid() { row_spacing = 4, column_spacing = 4 };
    private Gee.List<ulong> transfer_signal_ids = new ArrayList<ulong>();
    private Gee.List<FileTransfer> bound_transfers = new ArrayList<FileTransfer>();
    private HashMap<Widget, int> tile_index_map = new HashMap<Widget, int>();
    private Gee.List<Overlay> tile_overlays = new ArrayList<Overlay>();
    private Gee.List<Picture> tile_pictures = new ArrayList<Picture>();
    private Dino.Entities.Settings? zoom_settings = null;
    private ulong zoom_notify_id = 0;

    public ImageAlbumWidget(Gee.List<FileTransfer> initial_transfers, StreamInteractor stream_interactor) {
        Object(orientation: Orientation.VERTICAL, spacing: 4);
        this.stream_interactor = stream_interactor;
        this.halign = Align.START;
        this.margin_top = 4;
        this.add_css_class("lingo-image-album");

        Dino.Application? app = Dino.Application.get_default();
        if (app != null && app.settings != null) {
            zoom_settings = app.settings;
            zoom_notify_id = zoom_settings.notify["chatbox-zoom-percent"].connect(apply_zoom_size);
        }

        var header = new Box(Orientation.HORIZONTAL, 6);
        header.append(new Image.from_icon_name("image-x-generic-symbolic") { pixel_size = 14 });
        header_label.add_css_class("dim-label");
        header_label.add_css_class("caption");
        header_label.hexpand = true;
        header.append(header_label);

        var browse_btn = new Button.with_label("瀏覽全部") { has_frame = false };
        browse_btn.add_css_class("caption");
        browse_btn.clicked.connect(() => open_lightbox(0));
        header.append(browse_btn);

        this.append(header);
        this.append(grid);

        update_transfers(initial_transfers);
    }

    public void update_transfers(Gee.List<FileTransfer> new_transfers) {
        bool same = (new_transfers.size == this.transfers.size);
        if (same) {
            for (int i = 0; i < new_transfers.size; i++) {
                if (new_transfers[i] != this.transfers[i]) {
                    same = false;
                    break;
                }
            }
        }
        if (same) return;

        disconnect_transfer_signals();
        this.transfers.clear();
        foreach (FileTransfer ft in new_transfers) {
            this.transfers.add(ft);
        }
        rebuild_grid();
    }

    private void disconnect_transfer_signals() {
        for (int i = 0; i < bound_transfers.size; i++) {
            if (SignalHandler.is_connected(bound_transfers[i], transfer_signal_ids[i])) {
                bound_transfers[i].disconnect(transfer_signal_ids[i]);
            }
        }
        bound_transfers.clear();
        transfer_signal_ids.clear();
    }

    private int get_scaled_tile_size() {
        int pct = (zoom_settings != null) ? zoom_settings.chatbox_zoom_percent.clamp(50, 250) : 100;
        return ((int) Math.round(TILE_SIZE * (pct / 100.0))).clamp(58, 260);
    }

    private void apply_zoom_size() {
        int sz = get_scaled_tile_size();
        foreach (Overlay ov in tile_overlays) {
            ov.width_request = sz;
            ov.height_request = sz;
        }
        foreach (Picture pic in tile_pictures) {
            pic.width_request = sz;
            pic.height_request = sz;
        }
        grid.queue_resize();
    }

    private void rebuild_grid() {
        tile_index_map.clear();
        tile_overlays.clear();
        tile_pictures.clear();
        Widget? child = grid.get_first_child();
        while (child != null) {
            Widget? next = child.get_next_sibling();
            grid.remove(child);
            child = next;
        }

        header_label.label = @"相簿 · $(transfers.size) 張圖片";
        int cols = (transfers.size == 2 || transfers.size == 4) ? 2 : 3;
        int visible_count = int.min(transfers.size, MAX_VISIBLE_TILES);

        for (int i = 0; i < visible_count; i++) {
            int tile_idx = i;
            FileTransfer ft = transfers[i];
            Widget tile = build_tile(ft, tile_idx);
            tile_index_map[tile] = tile_idx;
            grid.attach(tile, i % cols, i / cols, 1, 1);
        }
    }

    public int find_tile_index_for_widget(Widget? w) {
        Widget? cur = w;
        while (cur != null && cur != this) {
            if (tile_index_map.has_key(cur)) {
                return tile_index_map[cur];
            }
            cur = cur.get_parent();
        }
        return -1;
    }

    public FileTransfer? get_transfer_at(int idx) {
        if (idx >= 0 && idx < transfers.size) {
            return transfers[idx];
        }
        return null;
    }

    public void open_lightbox_at(int idx) {
        open_lightbox(idx);
    }

    public void open_transfer_file(FileTransfer ft) {
        File? f = ft.get_file();
        if (f == null) return;
        try {
            AppInfo.launch_default_for_uri(f.get_uri(), null);
        } catch (GLib.Error err) {
            warning("Failed to open %s - %s", f.get_uri(), err.message);
        }
    }

    public void save_transfer_file_as(FileTransfer ft) {
        File? f = ft.get_file();
        if (f == null) return;
        var save_dialog = new FileChooserNative(_("Save as…"), this.get_root() as Gtk.Window, FileChooserAction.SAVE, null, null);
        save_dialog.set_modal(true);
        save_dialog.set_current_name(ft.file_name);

        save_dialog.response.connect((response) => {
            if (response == ResponseType.ACCEPT && save_dialog.get_file() != null) {
                try {
                    GLib.File.new_for_uri(f.get_uri()).copy(save_dialog.get_file(), GLib.FileCopyFlags.OVERWRITE, null);
                } catch (GLib.Error err) {
                    warning("Failed copy file %s - %s", f.get_uri(), err.message);
                }
            }
            save_dialog.destroy();
        });

        save_dialog.show();
    }

    public void download_transfer(FileTransfer ft) {
        stream_interactor.get_module(FileManager.IDENTITY).download_file.begin(ft);
    }

    public void cancel_transfer(FileTransfer ft) {
        ft.cancellable.cancel();
    }

    private delegate void RefreshTileFunc();

    private Widget build_tile(FileTransfer ft, int tile_idx) {
        int sz = get_scaled_tile_size();
        var overlay = new Overlay();
        overlay.add_css_class("lingo-album-tile");
        overlay.overflow = Overflow.HIDDEN;
        overlay.width_request = sz;
        overlay.height_request = sz;

        var picture = new Picture() {
            width_request = sz,
            height_request = sz,
            content_fit = ContentFit.COVER,
            can_shrink = true
        };
        tile_overlays.add(overlay);
        tile_pictures.add(picture);
        overlay.set_child(picture);

        var spinner = new Spinner() { halign = Align.CENTER, valign = Align.CENTER, visible = false };
        overlay.add_overlay(spinner);

        var dl_icon = new Image.from_icon_name("folder-download-symbolic") {
            pixel_size = 28,
            halign = Align.CENTER,
            valign = Align.CENTER,
            visible = false
        };
        dl_icon.add_css_class("osd");
        overlay.add_overlay(dl_icon);

        if (tile_idx == MAX_VISIBLE_TILES - 1 && transfers.size > MAX_VISIBLE_TILES) {
            var more_lbl = new Label(@"+$(transfers.size - MAX_VISIBLE_TILES)") {
                halign = Align.FILL,
                valign = Align.FILL,
                hexpand = true,
                vexpand = true
            };
            more_lbl.add_css_class("lingo-album-more-overlay");
            overlay.add_overlay(more_lbl);
        }

        string? loaded_path = null;
        bool loaded_thumb = false;

        RefreshTileFunc refresh_tile = () => {
            File? f = ft.get_file();
            if (ft.path != null && f != null && f.query_exists() && loaded_path != ft.path) {
                loaded_path = ft.path;
                load_file_thumb.begin(f, picture);
            } else if (!loaded_thumb && loaded_path == null && ft.thumbnails.size > 0) {
                loaded_thumb = true;
                Pixbuf? pb = FileImageWidget.parse_thumbnail(ft.thumbnails[0]);
                if (pb != null) {
                    picture.paintable = Texture.for_pixbuf(pb);
                }
            }

            if (ft.state == FileTransfer.State.IN_PROGRESS) {
                spinner.visible = true;
                spinner.start();
                dl_icon.visible = false;
                overlay.set_cursor_from_name("default");
            } else if (ft.state == FileTransfer.State.NOT_STARTED && ft.direction == FileTransfer.DIRECTION_RECEIVED) {
                spinner.stop();
                spinner.visible = false;
                dl_icon.visible = true;
                overlay.set_cursor_from_name("pointer");
            } else {
                spinner.stop();
                spinner.visible = false;
                dl_icon.visible = false;
                overlay.set_cursor_from_name("zoom-in");
            }
        };

        ulong sid1 = ft.notify["state"].connect(() => { refresh_tile(); });
        ulong sid2 = ft.notify["path"].connect(() => { refresh_tile(); });
        bound_transfers.add(ft);
        transfer_signal_ids.add(sid1);
        bound_transfers.add(ft);
        transfer_signal_ids.add(sid2);
        refresh_tile();

        var click = new GestureClick() { button = 1 };
        click.released.connect((n_press, x, y) => {
            if (ft.state == FileTransfer.State.NOT_STARTED && ft.direction == FileTransfer.DIRECTION_RECEIVED) {
                stream_interactor.get_module(FileManager.IDENTITY).download_file.begin(ft);
            } else if (ft.state == FileTransfer.State.COMPLETE || (ft.path != null && ft.get_file() != null && ft.get_file().query_exists())) {
                open_lightbox(tile_idx);
            }
        });
        overlay.add_controller(click);

        return overlay;
    }

    private async void load_file_thumb(File file, Picture picture) {
        try {
            Pixbuf? pb = new Pixbuf.from_file_at_scale(file.get_path(), 260, 260, true);
            if (pb != null) {
                Pixbuf? oriented = pb.apply_embedded_orientation();
                if (oriented != null) pb = oriented;
                picture.paintable = Texture.for_pixbuf(pb);
            }
        } catch (GLib.Error e) {
            warning("Failed loading album tile %s: %s", file.get_path() ?? "", e.message);
        }
    }

    private void open_lightbox(int index) {
        var lightbox = new ImageLightboxWindow(transfers, index, this.get_root() as Gtk.Window);
        lightbox.present();
    }

    public override void dispose() {
        if (zoom_settings != null && zoom_notify_id != 0) {
            if (SignalHandler.is_connected(zoom_settings, zoom_notify_id)) {
                zoom_settings.disconnect(zoom_notify_id);
            }
            zoom_notify_id = 0;
        }
        zoom_settings = null;
        disconnect_transfer_signals();
        base.dispose();
    }
}

}
