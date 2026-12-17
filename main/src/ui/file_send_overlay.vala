using Gee;
using Gdk;
using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public class FileSendOverlay : Object {

    public signal void close();
    public signal void send_file();

    public Box main_box;
    public unowned Button close_button;
    public unowned Button send_button;
    public unowned SizingBin file_widget_insert;
    public unowned Label info_label;

    private bool can_send = true;

    public FileSendOverlay(File file, FileInfo file_info) {
        var files = new ArrayList<File>();
        files.add(file);
        var infos = new ArrayList<FileInfo>();
        infos.add(file_info);
        this.for_files(files, infos);
    }

    public FileSendOverlay.for_files(Gee.List<File> files, Gee.List<FileInfo> file_infos) {
        Builder builder = new Builder.from_resource("/im/dino/Dino/file_send_overlay.ui");
        main_box = (Box) builder.get_object("main_box");
        close_button = (Button) builder.get_object("close_button");
        send_button = (Button) builder.get_object("send_button");
        file_widget_insert = (SizingBin) builder.get_object("file_widget_insert");
        info_label = (Label) builder.get_object("info_label");

        close_button.clicked.connect(() => {
            close();
        });
        send_button.clicked.connect(() => {
            send_file();
            close();
        });

        if (files.size == 1 && file_infos.size == 1) {
            load_file_widget.begin(files[0], file_infos[0]);
        } else {
            load_multi_file_widget.begin(files, file_infos);
            info_label.label = @"將傳送 $(files.size) 個檔案";
        }

        main_box.realize.connect(() => {
            if (can_send) {
                send_button.grab_focus();
            } else {
                close_button.grab_focus();
            }
        });

        var key_events = new EventControllerKey();
        key_events.key_pressed.connect((keyval) => {
            if (keyval == Gdk.Key.Escape) {
                close();
            }
            return false;
        });
        this.main_box.add_controller(key_events);
    }

    private async void load_file_widget(File file, FileInfo file_info) {
        string file_name = file_info.get_display_name();
        string mime_type = file_info.get_content_type();

        bool is_image = Dino.Util.is_pixbuf_supported_mime_type(mime_type);

        Widget? widget = null;
        if (is_image) {
            FileImageWidget image_widget = new FileImageWidget(420, 260);
            try {
                yield image_widget.load_from_file(file, file_name);
                widget = image_widget;
            } catch (Error e) { }
        }

        if (widget == null) {
            FileDefaultWidget default_widget = new FileDefaultWidget();
            default_widget.name_label.label = file_name;
            default_widget.set_static_file_info(mime_type);
            widget = default_widget;
        }

        widget.set_parent(file_widget_insert);
    }

    private async void load_multi_file_widget(Gee.List<File> files, Gee.List<FileInfo> file_infos) {
        var scrolled = new ScrolledWindow() {
            max_content_height = 240,
            propagate_natural_height = true,
            hscrollbar_policy = PolicyType.NEVER,
            hexpand = true
        };
        var flow = new FlowBox() {
            max_children_per_line = 4,
            min_children_per_line = 2,
            column_spacing = 6,
            row_spacing = 6,
            selection_mode = SelectionMode.NONE,
            homogeneous = true
        };

        for (int i = 0; i < files.size; i++) {
            File file = files[i];
            FileInfo info = file_infos[i];
            string file_name = info.get_display_name();
            string mime_type = info.get_content_type();
            bool is_image = Dino.Util.is_pixbuf_supported_mime_type(mime_type);

            var tile = new Box(Orientation.VERTICAL, 3);
            bool loaded_thumb = false;
            if (is_image && file.get_path() != null) {
                try {
                    Pixbuf? pb = new Pixbuf.from_file_at_scale(file.get_path(), 128, 128, true);
                    if (pb != null) {
                        Pixbuf? oriented = pb.apply_embedded_orientation();
                        if (oriented != null) pb = oriented;
                        var pic = new Picture() {
                            width_request = 92,
                            height_request = 92,
                            content_fit = ContentFit.COVER,
                            can_shrink = true,
                            paintable = Texture.for_pixbuf(pb)
                        };
                        pic.add_css_class("lingo-send-thumb");
                        tile.append(pic);
                        loaded_thumb = true;
                    }
                } catch (GLib.Error e) { }
            }
            if (!loaded_thumb) {
                var icon_img = new Image.from_icon_name("text-x-generic-symbolic") {
                    pixel_size = 48,
                    width_request = 92,
                    height_request = 92
                };
                tile.append(icon_img);
            }
            var name_lbl = new Label(file_name) {
                ellipsize = Pango.EllipsizeMode.MIDDLE,
                max_width_chars = 12
            };
            name_lbl.add_css_class("caption");
            tile.append(name_lbl);
            flow.append(tile);
        }

        scrolled.set_child(flow);
        scrolled.set_parent(file_widget_insert);
    }

    public void set_file_too_large() {
        info_label.label= _("The file exceeds the server's maximum upload size.");
        Util.force_error_color(info_label);
        send_button.sensitive = false;
        can_send = false;
    }

    public Widget get_widget() {
        return main_box;
    }
}

}
