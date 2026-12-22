using Gtk;
using Gee;
using Pango;

using Dino.Entities;

namespace Dino.Ui {

public class ConversationTitlebar : Object {

    public signal void back_pressed();
    public signal void avatar_clicked();
    public signal void title_double_clicked();

    public new string? title { get { return title_label.label; } set { title_label.label = value; } }
    public new string? subtitle { get { return subtitle_label.label; } set { subtitle_label.label = value; subtitle_label.visible = (value != null); } }
    public bool back_button_visible {
        get { return back_revealer.reveal_child; }
        set {
            back_revealer.visible = value;
            back_revealer.reveal_child = value;
        }
    }

    public Adw.HeaderBar header_bar = new Adw.HeaderBar();
    private Button avatar_button = new Button() { has_frame=false, valign=Align.CENTER, visible=false };
    private AvatarPicture avatar_picture = new AvatarPicture() { width_request=26, height_request=26, valign=Align.CENTER, visible=false };
    private Image status_image = new Image() { pixel_size=14, visible=false };
    private Label title_label = new Label("") { ellipsize=EllipsizeMode.END, xalign=0 };
    private Label subtitle_label = new Label("") { use_markup=true, ellipsize=EllipsizeMode.END, xalign=0, visible=false };
    private Box title_click_box;
    private Revealer back_revealer;

    public ConversationTitlebar() {
        Box titles_box = new Box(Orientation.VERTICAL, 0) { valign=Align.CENTER, halign=Align.START, margin_start=4 };
        Box title_row = new Box(Orientation.HORIZONTAL, 6) { halign=Align.START };
        title_click_box = new Box(Orientation.HORIZONTAL, 6) {
            valign = Align.CENTER,
            halign = Align.START,
            tooltip_text = "雙擊開啟對話詳細資訊"
        };
        title_click_box.set_cursor_from_name("pointer");
        title_label.attributes = new AttrList();
        title_label.attributes.insert(Pango.attr_weight_new(Weight.BOLD));
        avatar_button.set_child(avatar_picture);
        avatar_button.tooltip_text = "點選管理好友頭像";
        avatar_button.set_cursor_from_name("pointer");
        avatar_button.clicked.connect(() => avatar_clicked());
        title_click_box.append(status_image);
        title_click_box.append(title_label);
        title_row.append(avatar_button);
        title_row.append(title_click_box);
        titles_box.append(title_row);
        subtitle_label.attributes = new AttrList();
        subtitle_label.attributes.insert(Pango.attr_scale_new(Pango.Scale.SMALL));
        subtitle_label.add_css_class("dim-label");
        titles_box.append(subtitle_label);

        var dbl_click = new GestureClick() {
            button = 1,
            propagation_phase = PropagationPhase.CAPTURE
        };
        dbl_click.pressed.connect((n_press, x, y) => {
            if (n_press == 2) {
                dbl_click.set_state(EventSequenceState.CLAIMED);
                title_double_clicked();
            }
        });
        title_click_box.add_controller(dbl_click);

        var right_click_block = new GestureClick() {
            button = 3,
            propagation_phase = PropagationPhase.CAPTURE
        };
        right_click_block.pressed.connect((n_press, x, y) => {
            right_click_block.set_state(EventSequenceState.CLAIMED);
        });
        header_bar.add_controller(right_click_block);

        back_revealer = new Revealer() { visible = false, transition_type = RevealerTransitionType.SLIDE_RIGHT, transition_duration = 200, can_focus = false, reveal_child = false };
        Button back_button = new Button.from_icon_name("go-previous-symbolic") { visible = false, valign = Align.CENTER };
        back_button.get_style_context().add_class("image-button");
        back_button.clicked.connect(() => back_pressed());
        back_revealer.set_child(back_button);

        header_bar.pack_start(titles_box);
        header_bar.set_title_widget(new Box(Orientation.HORIZONTAL, 0));
    }

    public Widget get_title_click_widget() {
        return title_click_box;
    }

    public void set_presence_show(string? show) {
        LingoTheme.apply_presence_icon(status_image, show, 16);
        status_image.visible = true;
    }

    public void set_presence_icon(string? icon_name) {
        if (icon_name != null && icon_name.length > 0) {
            if (icon_name == "dino-status-chat") {
                LingoTheme.apply_pidgin_icon(status_image, "status", "chat", icon_name, 16);
            } else {
                status_image.set_from_icon_name(icon_name);
            }
            status_image.visible = true;
        } else {
            status_image.visible = false;
        }
    }

    public void set_avatar_model(ViewModel.AvatarPictureModel? model) {
        avatar_picture.model = model;
        avatar_button.visible = (model != null);
        avatar_picture.visible = (model != null);
    }

    public Widget get_avatar_anchor() {
        return avatar_button;
    }

    public void insert_button(Widget button) {
        header_bar.pack_end(button);
    }

    public Widget get_widget() {
        return header_bar;
    }
}

}
