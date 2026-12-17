using Gee;
using Gdk;
using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public class ImageLightboxWindow : Adw.Window {

    private class PageData {
        public FileTransfer transfer;
        public Box container;
        public ScrolledWindow scrolled;
        public Picture? picture;
        public int orig_width = 0;
        public int orig_height = 0;
        public double scale = 0.0; // 0.0 = fit to window
    }

    private Gee.List<FileTransfer> transfers = new ArrayList<FileTransfer>();
    private Gee.List<PageData> pages = new ArrayList<PageData>();
    private Gee.List<Button> thumb_buttons = new ArrayList<Button>();
    private int current_index = 0;

    private Adw.Carousel carousel = new Adw.Carousel();
    private Label title_label = new Label("") { ellipsize = Pango.EllipsizeMode.END };
    private Label zoom_label = new Label("適應");
    private Button prev_btn = new Button.from_icon_name("go-previous-symbolic");
    private Button next_btn = new Button.from_icon_name("go-next-symbolic");
    private Button open_btn = new Button.from_icon_name("external-link-symbolic");
    private Button save_btn = new Button.from_icon_name("document-save-symbolic");

    public ImageLightboxWindow(Gee.List<FileTransfer> input_transfers, int initial_index = 0, Gtk.Window? transient_parent = null) {
        foreach (FileTransfer ft in input_transfers) {
            this.transfers.add(ft);
        }
        if (this.transfers.size > 0) {
            this.current_index = initial_index.clamp(0, this.transfers.size - 1);
        }

        this.default_width = 900;
        this.default_height = 680;
        this.modal = false;
        if (transient_parent != null) {
            this.transient_for = transient_parent;
        }
        this.add_css_class("lingo-lightbox-window");

        var root = new Box(Orientation.VERTICAL, 0);

        // Header bar
        var header = new Adw.HeaderBar();
        header.set_title_widget(title_label);

        var zoom_box = new Box(Orientation.HORIZONTAL, 2);
        zoom_box.add_css_class("linked");
        var zoom_out_btn = new Button.from_icon_name("zoom-out-symbolic") { tooltip_text = "縮小 (-)" };
        zoom_out_btn.clicked.connect(() => step_zoom(-0.25));
        var zoom_fit_btn = new Button.from_icon_name("zoom-fit-best-symbolic") { tooltip_text = "適應視窗 (0)" };
        zoom_fit_btn.clicked.connect(() => reset_zoom_fit());
        var zoom_in_btn = new Button.from_icon_name("zoom-in-symbolic") { tooltip_text = "放大 (+)" };
        zoom_in_btn.clicked.connect(() => step_zoom(0.25));
        zoom_box.append(zoom_out_btn);
        zoom_box.append(zoom_fit_btn);
        zoom_box.append(zoom_in_btn);
        header.pack_start(zoom_box);

        zoom_label.add_css_class("dim-label");
        zoom_label.add_css_class("caption");
        zoom_label.margin_start = 6;
        header.pack_start(zoom_label);

        open_btn.tooltip_text = "以系統程式開啟";
        open_btn.clicked.connect(open_current_external);
        save_btn.tooltip_text = "另存此圖片…";
        save_btn.clicked.connect(save_current_image);

        header.pack_end(open_btn);
        header.pack_end(save_btn);

        if (this.transfers.size > 1) {
            var save_all_btn = new Button.from_icon_name("folder-download-symbolic") { tooltip_text = "全部另存…" };
            save_all_btn.clicked.connect(save_all_images);
            header.pack_end(save_all_btn);
        }

        root.append(header);

        // Main carousel + nav overlays
        var overlay = new Overlay();
        overlay.hexpand = true;
        overlay.vexpand = true;

        carousel.hexpand = true;
        carousel.vexpand = true;
        carousel.allow_scroll_wheel = false;
        carousel.allow_mouse_drag = true;
        carousel.page_changed.connect((idx) => {
            if ((int) idx != current_index) {
                current_index = (int) idx;
                update_ui_for_current();
            }
        });

        for (int i = 0; i < this.transfers.size; i++) {
            var page = build_page(this.transfers[i]);
            pages.add(page);
            carousel.append(page.container);
        }
        overlay.set_child(carousel);

        if (this.transfers.size > 1) {
            prev_btn.halign = Align.START;
            prev_btn.valign = Align.CENTER;
            prev_btn.margin_start = 12;
            prev_btn.add_css_class("osd");
            prev_btn.add_css_class("circular");
            prev_btn.tooltip_text = "上一張 (←)";
            prev_btn.clicked.connect(() => navigate(-1));
            overlay.add_overlay(prev_btn);

            next_btn.halign = Align.END;
            next_btn.valign = Align.CENTER;
            next_btn.margin_end = 12;
            next_btn.add_css_class("osd");
            next_btn.add_css_class("circular");
            next_btn.tooltip_text = "下一張 (→)";
            next_btn.clicked.connect(() => navigate(1));
            overlay.add_overlay(next_btn);
        }

        root.append(overlay);

        // Bottom thumbnail strip for albums
        if (this.transfers.size > 1) {
            var strip_scroll = new ScrolledWindow();
            strip_scroll.vscrollbar_policy = PolicyType.NEVER;
            strip_scroll.hscrollbar_policy = PolicyType.AUTOMATIC;
            strip_scroll.height_request = 72;
            strip_scroll.add_css_class("lingo-lightbox-strip");

            var strip_box = new Box(Orientation.HORIZONTAL, 6);
            strip_box.halign = Align.CENTER;
            strip_box.margin_top = 6;
            strip_box.margin_bottom = 6;
            strip_box.margin_start = 10;
            strip_box.margin_end = 10;

            for (int i = 0; i < this.transfers.size; i++) {
                int idx = i;
                var btn = new Button() { has_frame = false };
                btn.add_css_class("lingo-lightbox-thumb");
                var thumb = new Picture() {
                    width_request = 54,
                    height_request = 54,
                    content_fit = ContentFit.COVER,
                    can_shrink = true
                };
                load_thumbnail_into_picture.begin(this.transfers[i], thumb);
                btn.set_child(thumb);
                btn.clicked.connect(() => jump_to(idx));
                thumb_buttons.add(btn);
                strip_box.append(btn);
            }
            strip_scroll.set_child(strip_box);
            root.append(strip_scroll);
        }

        // Keyboard navigation
        var key_ctrl = new EventControllerKey();
        key_ctrl.key_pressed.connect((keyval, keycode, state) => {
            switch (keyval) {
                case Gdk.Key.Escape:
                    this.close();
                    return true;
                case Gdk.Key.Left:
                    navigate(-1);
                    return true;
                case Gdk.Key.Right:
                    navigate(1);
                    return true;
                case Gdk.Key.plus:
                case Gdk.Key.equal:
                case Gdk.Key.KP_Add:
                    step_zoom(0.25);
                    return true;
                case Gdk.Key.minus:
                case Gdk.Key.KP_Subtract:
                    step_zoom(-0.25);
                    return true;
                case Gdk.Key.@0:
                case Gdk.Key.KP_0:
                    reset_zoom_fit();
                    return true;
            }
            return false;
        });
        ((Widget) this).add_controller(key_ctrl);

        this.set_content(root);
        update_ui_for_current();

        if (this.current_index > 0 && this.current_index < pages.size) {
            Idle.add(() => {
                if (this.current_index >= 0 && this.current_index < pages.size) {
                    carousel.scroll_to(pages[this.current_index].container, false);
                }
                return false;
            });
        }
    }

    private PageData build_page(FileTransfer ft) {
        var page = new PageData() { transfer = ft };
        page.container = new Box(Orientation.VERTICAL, 0) { hexpand = true, vexpand = true };
        page.scrolled = new ScrolledWindow() { hexpand = true, vexpand = true };

        if (ft.path != null && ft.get_file() != null && ft.get_file().query_exists()) {
            try {
                Pixbuf? pixbuf = new Pixbuf.from_file(ft.get_file().get_path());
                if (pixbuf != null) {
                    Pixbuf? oriented = pixbuf.apply_embedded_orientation();
                    if (oriented != null) pixbuf = oriented;
                    page.orig_width = pixbuf.get_width();
                    page.orig_height = pixbuf.get_height();

                    var picture = new Picture() {
                        paintable = Texture.for_pixbuf(pixbuf),
                        content_fit = ContentFit.CONTAIN,
                        can_shrink = true,
                        hexpand = true,
                        vexpand = true
                    };
                    page.picture = picture;

                    var dbl_click = new GestureClick() { button = 1 };
                    dbl_click.pressed.connect((n_press, x, y) => {
                        if (n_press == 2) {
                            if (page.scale == 0.0) {
                                set_page_scale(page, 1.0);
                            } else {
                                set_page_scale(page, 0.0);
                            }
                            update_zoom_label();
                        }
                    });
                    picture.add_controller(dbl_click);

                    var scroll_ctrl = new EventControllerScroll(EventControllerScrollFlags.VERTICAL);
                    scroll_ctrl.scroll.connect((dx, dy) => {
                        var state = scroll_ctrl.get_current_event_state();
                        if ((state & Gdk.ModifierType.CONTROL_MASK) != 0) {
                            step_zoom(dy < 0 ? 0.25 : -0.25);
                            return true;
                        }
                        return false;
                    });
                    page.scrolled.add_controller(scroll_ctrl);

                    page.scrolled.set_child(picture);
                }
            } catch (GLib.Error e) {
                page.scrolled.set_child(new Label(@"無法載入圖片：$(ft.file_name)") { valign = Align.CENTER, halign = Align.CENTER });
            }
        } else {
            page.scrolled.set_child(new Label(@"圖片尚未下載：$(ft.file_name)") { valign = Align.CENTER, halign = Align.CENTER });
        }

        page.container.append(page.scrolled);
        return page;
    }

    private async void load_thumbnail_into_picture(FileTransfer ft, Picture thumb) {
        try {
            File? file = ft.get_file();
            if (file != null && file.query_exists()) {
                Pixbuf? pb = new Pixbuf.from_file_at_scale(file.get_path(), 112, 112, true);
                if (pb != null) {
                    Pixbuf? oriented = pb.apply_embedded_orientation();
                    if (oriented != null) pb = oriented;
                    thumb.paintable = Texture.for_pixbuf(pb);
                    return;
                }
            }
            if (ft.thumbnails.size > 0) {
                Pixbuf? pb = FileImageWidget.parse_thumbnail(ft.thumbnails[0]);
                if (pb != null) {
                    thumb.paintable = Texture.for_pixbuf(pb);
                }
            }
        } catch (GLib.Error e) { }
    }

    private void jump_to(int index) {
        if (index < 0 || index >= pages.size) return;
        current_index = index;
        carousel.scroll_to(pages[index].container, true);
        update_ui_for_current();
    }

    private void navigate(int delta) {
        jump_to(current_index + delta);
    }

    private void set_page_scale(PageData page, double scale) {
        if (page.picture == null || page.orig_width <= 0 || page.orig_height <= 0) return;
        page.scale = scale;
        if (scale <= 0.0) {
            page.picture.width_request = -1;
            page.picture.height_request = -1;
            page.picture.hexpand = true;
            page.picture.vexpand = true;
            page.picture.content_fit = ContentFit.CONTAIN;
        } else {
            double clamped = scale.clamp(0.25, 4.0);
            page.scale = clamped;
            page.picture.hexpand = false;
            page.picture.vexpand = false;
            page.picture.halign = Align.CENTER;
            page.picture.valign = Align.CENTER;
            page.picture.width_request = int.max(32, (int) (page.orig_width * clamped));
            page.picture.height_request = int.max(32, (int) (page.orig_height * clamped));
        }
    }

    private void step_zoom(double delta) {
        if (current_index < 0 || current_index >= pages.size) return;
        PageData page = pages[current_index];
        double base_scale = (page.scale <= 0.0) ? 1.0 : page.scale;
        set_page_scale(page, (base_scale + delta).clamp(0.25, 4.0));
        update_zoom_label();
    }

    private void reset_zoom_fit() {
        if (current_index < 0 || current_index >= pages.size) return;
        set_page_scale(pages[current_index], 0.0);
        update_zoom_label();
    }

    private void update_zoom_label() {
        if (current_index < 0 || current_index >= pages.size) return;
        double s = pages[current_index].scale;
        zoom_label.label = (s <= 0.0) ? "適應" : @"$((int) Math.round(s * 100))%";
    }

    private void update_ui_for_current() {
        if (transfers.size == 0) return;
        FileTransfer ft = transfers[current_index];
        if (transfers.size > 1) {
            title_label.label = @"$(ft.file_name)  ($(current_index + 1) / $(transfers.size))";
        } else {
            title_label.label = ft.file_name;
        }

        prev_btn.sensitive = (current_index > 0);
        next_btn.sensitive = (current_index + 1 < transfers.size);

        bool has_file = (ft.get_file() != null && ft.get_file().query_exists());
        open_btn.sensitive = has_file;
        save_btn.sensitive = has_file;

        for (int i = 0; i < thumb_buttons.size; i++) {
            if (i == current_index) {
                thumb_buttons[i].add_css_class("lingo-lightbox-thumb-active");
            } else {
                thumb_buttons[i].remove_css_class("lingo-lightbox-thumb-active");
            }
        }
        update_zoom_label();
    }

    private void open_current_external() {
        if (current_index < 0 || current_index >= transfers.size) return;
        File? file = transfers[current_index].get_file();
        if (file == null) return;
        try {
            AppInfo.launch_default_for_uri(file.get_uri(), null);
        } catch (GLib.Error e) {
            warning("Failed opening %s: %s", file.get_uri(), e.message);
        }
    }

    private void save_current_image() {
        if (current_index < 0 || current_index >= transfers.size) return;
        FileTransfer ft = transfers[current_index];
        File? src = ft.get_file();
        if (src == null || !src.query_exists()) return;

        var dialog = new FileChooserNative(_("Save as…"), this, FileChooserAction.SAVE, _("Save"), _("Cancel"));
        dialog.modal = true;
        dialog.set_current_name(ft.file_name);
        dialog.response.connect((response) => {
            if (response == ResponseType.ACCEPT && dialog.get_file() != null) {
                try {
                    src.copy(dialog.get_file(), FileCopyFlags.OVERWRITE, null);
                } catch (GLib.Error e) {
                    warning("Failed saving image %s: %s", ft.file_name, e.message);
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void save_all_images() {
        var dialog = new FileChooserNative("全部另存至資料夾", this, FileChooserAction.SELECT_FOLDER, _("Select"), _("Cancel"));
        dialog.modal = true;
        dialog.response.connect((response) => {
            if (response == ResponseType.ACCEPT && dialog.get_file() != null) {
                File dir = dialog.get_file();
                var used_names = new HashSet<string>();
                int index = 1;
                foreach (FileTransfer ft in transfers) {
                    File? src = ft.get_file();
                    if (src == null || !src.query_exists()) continue;
                    string base_name = ft.file_name;
                    string dest_name = base_name;
                    while (used_names.contains(dest_name)) {
                        dest_name = @"$(index)_$base_name";
                        index++;
                    }
                    used_names.add(dest_name);
                    File dest = dir.get_child(dest_name);
                    try {
                        src.copy(dest, FileCopyFlags.OVERWRITE, null);
                    } catch (GLib.Error e) {
                        warning("Failed saving album image %s: %s", dest_name, e.message);
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }
}

}
