using Gee;
using Gtk;
using Dino.Entities;
using Xmpp;

[CCode (cname = "lingo_x11_configure_notification_window")]
internal extern static void lingo_x11_configure_notification_window(Gtk.Window window);

[CCode (cname = "lingo_x11_position_notification_window")]
internal extern static void lingo_x11_position_notification_window(Gtk.Window window, int logical_width, int logical_height, int margin, string position, string monitor_pref);

public class Dino.Ui.CustomPopupNotifier : NotificationProvider, Object {

    public delegate void ClickCallback();

    private class CardAction {
        public string label;
        public ClickCallback callback;

        public CardAction(string label, owned ClickCallback callback) {
            this.label = label;
            this.callback = (owned) callback;
        }
    }

    private class PopupCardEntry {
        public Gtk.Widget widget;
        public string title;
        public Conversation? conversation;
        public Call? call;
        public bool is_content;
        public bool is_preview;
        public uint timeout_id = 0;
        public bool expired_while_hovered = false;
    }

    private StreamInteractor? stream_interactor;
    private NotificationProvider? fallback_notifier = null;
    private Dino.Entities.Settings? settings = null;
    private ulong settings_notify_id = 0;

    private Gtk.Window? popup_window = null;
    private Gtk.Box? cards_box = null;
    private Gtk.CssProvider? popup_css_provider = null;
    private ArrayList<PopupCardEntry> entries = new ArrayList<PopupCardEntry>();
    private bool is_hovered = false;
    private uint hover_resume_source_id = 0;
    private uint reposition_idle_id = 0;
    private int preview_counter = 0;

    public CustomPopupNotifier(StreamInteractor? stream_interactor, Dino.Entities.Settings? settings_override = null) {
        this.stream_interactor = stream_interactor;
        if (settings_override != null) {
            this.settings = settings_override;
        } else {
            var app = Dino.Application.get_default();
            if (app != null) {
                this.settings = app.settings;
            }
        }
        if (this.settings != null) {
            settings_notify_id = this.settings.notify.connect(on_setting_changed);
        }
    }

    public void set_fallback_notifier(NotificationProvider? notifier) {
        this.fallback_notifier = notifier;
    }

    public double get_priority() {
        return 2;
    }

    private void on_setting_changed(ParamSpec pspec) {
        string name = pspec.name;
        if (name == "notif-bg-color" || name == "notif-bg-opacity" ||
            name == "notif-font-family" || name == "notif-font-size") {
            apply_popup_css();
            schedule_reposition();
        } else if (name == "notif-max-count") {
            enforce_max_count();
            schedule_reposition();
        } else if (name == "notif-position" || name == "notif-monitor") {
            schedule_reposition();
        } else if (name == "notif-custom-popup") {
            if (settings != null && !settings.notif_custom_popup) {
                clear_all_cards();
            }
        }
    }

    private bool use_custom_popup() {
        return settings == null || settings.notif_custom_popup;
    }

    public static string escape_css_string(string s) {
        return s.replace("\\", "\\\\").replace("\"", "\\\"");
    }

    public static string format_rgba_hex(Gdk.RGBA rgba) {
        int r = (int) Math.round(rgba.red.clamp(0.0f, 1.0f) * 255.0f);
        int g = (int) Math.round(rgba.green.clamp(0.0f, 1.0f) * 255.0f);
        int b = (int) Math.round(rgba.blue.clamp(0.0f, 1.0f) * 255.0f);
        return "#%02x%02x%02x".printf(r, g, b);
    }

    public static string build_popup_css(string bg_hex, int opacity_pct, string font_family, int font_size) {
        Gdk.RGBA rgba = Gdk.RGBA();
        if (!rgba.parse(bg_hex.strip())) {
            rgba.parse("#fffde1");
        }
        int r = (int) Math.round(rgba.red.clamp(0.0f, 1.0f) * 255.0f);
        int g = (int) Math.round(rgba.green.clamp(0.0f, 1.0f) * 255.0f);
        int b = (int) Math.round(rgba.blue.clamp(0.0f, 1.0f) * 255.0f);

        int pct = opacity_pct.clamp(15, 100);
        // Integer formatting avoids locale-dependent decimal commas in CSS
        string alpha_str = (pct == 100) ? "1.00" : "0.%02d".printf(pct);

        double lum = 0.299 * rgba.red + 0.587 * rgba.green + 0.114 * rgba.blue;
        string fg;
        string muted;
        string border;
        string btn_bg;
        string btn_hover;
        if (lum >= 0.55) {
            fg = "#1c1e21";
            muted = "rgba(28, 30, 33, 0.72)";
            border = "rgba(0, 0, 0, 0.22)";
            btn_bg = "rgba(0, 0, 0, 0.08)";
            btn_hover = "rgba(0, 0, 0, 0.15)";
        } else {
            fg = "#f5f7fa";
            muted = "rgba(245, 247, 250, 0.78)";
            border = "rgba(255, 255, 255, 0.22)";
            btn_bg = "rgba(255, 255, 255, 0.12)";
            btn_hover = "rgba(255, 255, 255, 0.22)";
        }

        string clean_family = font_family.strip();
        bool has_family = clean_family.length > 0;
        bool has_size = font_size >= 8;
        int base_pt = has_size ? font_size.clamp(8, 32) : 0;
        int title_pt = has_size ? (base_pt + 1).clamp(9, 34) : 0;
        int time_pt = has_size ? (base_pt - 1).clamp(7, 30) : 0;

        var css = new StringBuilder();
        css.append("window.lingo-notif-popup,\n");
        css.append("window.lingo-notif-popup.background {\n");
        css.append("    background-color: transparent;\n");
        css.append("    background-image: none;\n");
        css.append("    box-shadow: none;\n");
        css.append("}\n");

        css.append(".lingo-notif-card {\n");
        css.append_printf("    background-color: rgba(%d, %d, %d, %s);\n", r, g, b, alpha_str);
        css.append("    background-image: none;\n");
        css.append_printf("    color: %s;\n", fg);
        css.append_printf("    border: 1px solid %s;\n", border);
        css.append("    border-radius: 10px;\n");
        css.append("    padding: 10px 12px;\n");
        css.append("    box-shadow: 0 4px 14px rgba(0, 0, 0, 0.28);\n");
        css.append("}\n");

        css.append(".lingo-notif-title {\n");
        css.append_printf("    color: %s;\n", fg);
        css.append("    font-weight: bold;\n");
        if (has_family) {
            css.append_printf("    font-family: \"%s\";\n", escape_css_string(clean_family));
        }
        if (has_size) {
            css.append_printf("    font-size: %dpt;\n", title_pt);
        }
        css.append("}\n");

        css.append(".lingo-notif-body {\n");
        css.append_printf("    color: %s;\n", fg);
        if (has_family) {
            css.append_printf("    font-family: \"%s\";\n", escape_css_string(clean_family));
        }
        if (has_size) {
            css.append_printf("    font-size: %dpt;\n", base_pt);
        }
        css.append("}\n");

        css.append(".lingo-notif-time {\n");
        css.append_printf("    color: %s;\n", muted);
        if (has_family) {
            css.append_printf("    font-family: \"%s\";\n", escape_css_string(clean_family));
        }
        if (has_size) {
            css.append_printf("    font-size: %dpt;\n", time_pt);
        } else {
            css.append("    font-size: smaller;\n");
        }
        css.append("}\n");

        css.append(".lingo-notif-close {\n");
        css.append_printf("    color: %s;\n", fg);
        css.append("    background-color: transparent;\n");
        css.append("    background-image: none;\n");
        css.append("    border: none;\n");
        css.append("    box-shadow: none;\n");
        css.append("    min-width: 22px;\n");
        css.append("    min-height: 22px;\n");
        css.append("    padding: 2px;\n");
        css.append("    border-radius: 6px;\n");
        css.append("}\n");
        css.append(".lingo-notif-close:hover {\n");
        css.append_printf("    background-color: %s;\n", btn_hover);
        css.append("}\n");

        css.append(".lingo-notif-action-btn {\n");
        css.append_printf("    color: %s;\n", fg);
        css.append_printf("    background-color: %s;\n", btn_bg);
        css.append("    background-image: none;\n");
        css.append_printf("    border: 1px solid %s;\n", border);
        css.append("    border-radius: 6px;\n");
        css.append("    padding: 3px 10px;\n");
        if (has_family) {
            css.append_printf("    font-family: \"%s\";\n", escape_css_string(clean_family));
        }
        if (has_size) {
            css.append_printf("    font-size: %dpt;\n", base_pt);
        }
        css.append("}\n");
        css.append(".lingo-notif-action-btn:hover {\n");
        css.append_printf("    background-color: %s;\n", btn_hover);
        css.append("}\n");

        return css.str;
    }

    private void apply_popup_css() {
        if (popup_css_provider == null) return;
        string bg = settings != null ? settings.notif_bg_color : "#fffde1";
        int opacity = settings != null ? settings.notif_bg_opacity : 89;
        string family = settings != null ? settings.notif_font_family : "";
        int size = settings != null ? settings.notif_font_size : 11;
        popup_css_provider.load_from_string(build_popup_css(bg, opacity, family, size));
    }

    private void ensure_popup_window() {
        if (popup_window != null) return;

        popup_css_provider = new CssProvider();
        var display = Gdk.Display.get_default();
        if (display != null) {
            StyleContext.add_provider_for_display(display, popup_css_provider, STYLE_PROVIDER_PRIORITY_USER + 10);
        }
        apply_popup_css();

        popup_window = new Gtk.Window() {
            decorated = false,
            resizable = false,
            focusable = false,
            can_focus = false,
            title = "Lingo Notification"
        };
        popup_window.add_css_class("lingo-notif-popup");

        cards_box = new Gtk.Box(Orientation.VERTICAL, 8) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6,
            width_request = 340
        };
        popup_window.child = cards_box;

        var motion = new EventControllerMotion();
        motion.enter.connect(() => {
            is_hovered = true;
            if (hover_resume_source_id != 0) {
                Source.remove(hover_resume_source_id);
                hover_resume_source_id = 0;
            }
        });
        motion.leave.connect(() => {
            is_hovered = false;
            if (hover_resume_source_id != 0) {
                Source.remove(hover_resume_source_id);
            }
            hover_resume_source_id = Timeout.add(1500, () => {
                hover_resume_source_id = 0;
                if (is_hovered) return Source.REMOVE;
                var to_remove = new ArrayList<PopupCardEntry>();
                foreach (var e in entries) {
                    if (e.expired_while_hovered) {
                        to_remove.add(e);
                    }
                }
                foreach (var e in to_remove) {
                    remove_entry(e);
                }
                return Source.REMOVE;
            });
        });
        ((Gtk.Widget) popup_window).add_controller(motion);

        ((Gtk.Widget) popup_window).realize.connect(() => {
            lingo_x11_configure_notification_window(popup_window);
            schedule_reposition();
        });
        ((Gtk.Widget) popup_window).map.connect(() => {
            lingo_x11_configure_notification_window(popup_window);
            schedule_reposition();
        });
        popup_window.close_request.connect(() => {
            clear_all_cards();
            return true;
        });
    }

    private void schedule_reposition() {
        if (reposition_idle_id != 0) return;
        reposition_idle_id = Idle.add_full(Priority.DEFAULT, () => {
            reposition_idle_id = 0;
            if (popup_window == null || cards_box == null || !popup_window.visible) {
                return Source.REMOVE;
            }
            lingo_x11_configure_notification_window(popup_window);

            int min_w = 0, nat_w = 0, min_h = 0, nat_h = 0;
            cards_box.measure(Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
            int w = int.max(352, nat_w + 12);
            cards_box.measure(Orientation.VERTICAL, w - 12, out min_h, out nat_h, null, null);
            int h = int.max(64, nat_h + 12);

            popup_window.set_default_size(w, h);
            string pos = settings != null ? settings.notif_position : "top-right";
            string mon = settings != null ? settings.notif_monitor : "";
            lingo_x11_position_notification_window(popup_window, w, h, 16, pos, mon);
            return Source.REMOVE;
        });
    }

    private void enforce_max_count() {
        int max_count = settings != null ? settings.notif_max_count.clamp(1, 10) : 3;
        while (entries.size > max_count) {
            PopupCardEntry oldest = entries[entries.size - 1];
            remove_entry(oldest);
        }
    }

    private void remove_entry(PopupCardEntry entry) {
        if (entry.timeout_id != 0) {
            Source.remove(entry.timeout_id);
            entry.timeout_id = 0;
        }
        entries.remove(entry);
        if (cards_box != null && entry.widget.get_parent() == cards_box) {
            cards_box.remove(entry.widget);
        }
        if (entries.size == 0) {
            if (popup_window != null) {
                popup_window.set_visible(false);
            }
        } else {
            schedule_reposition();
        }
    }

    public void clear_all_cards() {
        if (hover_resume_source_id != 0) {
            Source.remove(hover_resume_source_id);
            hover_resume_source_id = 0;
        }
        foreach (var e in entries) {
            if (e.timeout_id != 0) {
                Source.remove(e.timeout_id);
                e.timeout_id = 0;
            }
            if (cards_box != null && e.widget.get_parent() == cards_box) {
                cards_box.remove(e.widget);
            }
        }
        entries.clear();
        if (popup_window != null) {
            popup_window.set_visible(false);
        }
    }

    private Gtk.Widget? build_conversation_icon(Conversation conversation) {
        if (stream_interactor == null) return null;
        var avatar = new AvatarPicture() {
            model = new ViewModel.CompatAvatarPictureModel(stream_interactor).set_conversation(conversation),
            width_request = 36,
            height_request = 36,
            valign = Align.START
        };
        return avatar;
    }

    private void add_popup_card(
        string title,
        string body,
        Gtk.Widget? icon_widget,
        Conversation? conversation,
        Call? call,
        bool is_content,
        bool is_preview,
        bool persistent,
        owned ClickCallback? on_click,
        Gee.List<CardAction>? actions = null
    ) {
        ensure_popup_window();

        var card = new Gtk.Box(Orientation.HORIZONTAL, 10) {
            width_request = 340
        };
        card.add_css_class("lingo-notif-card");

        if (icon_widget != null) {
            icon_widget.valign = Align.START;
            card.append(icon_widget);
        }

        var content_col = new Gtk.Box(Orientation.VERTICAL, 4) {
            hexpand = true
        };

        var header_row = new Gtk.Box(Orientation.HORIZONTAL, 6);
        var title_label = new Gtk.Label(title) {
            xalign = 0,
            hexpand = true,
            ellipsize = Pango.EllipsizeMode.END
        };
        title_label.add_css_class("lingo-notif-title");

        string time_str = new DateTime.now_local().format("%H:%M") ?? "";
        var time_label = new Gtk.Label(time_str) {
            valign = Align.CENTER
        };
        time_label.add_css_class("lingo-notif-time");

        var close_btn = new Gtk.Button.from_icon_name("window-close-symbolic") {
            valign = Align.CENTER,
            focusable = false,
            can_focus = false
        };
        close_btn.add_css_class("lingo-notif-close");

        header_row.append(title_label);
        header_row.append(time_label);
        header_row.append(close_btn);
        content_col.append(header_row);

        var body_label = new Gtk.Label(body) {
            xalign = 0,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            lines = 3,
            ellipsize = Pango.EllipsizeMode.END,
            max_width_chars = 36
        };
        body_label.add_css_class("lingo-notif-body");
        content_col.append(body_label);

        var entry = new PopupCardEntry() {
            widget = card,
            title = title,
            conversation = conversation,
            call = call,
            is_content = is_content,
            is_preview = is_preview
        };

        if (actions != null && actions.size > 0) {
            var actions_row = new Gtk.Box(Orientation.HORIZONTAL, 6) {
                halign = Align.END,
                margin_top = 4
            };
            actions_row.add_css_class("lingo-notif-actions");
            foreach (CardAction act in actions) {
                var btn = new Gtk.Button.with_label(act.label) {
                    focusable = false,
                    can_focus = false
                };
                btn.add_css_class("lingo-notif-action-btn");
                CardAction captured = act;
                btn.clicked.connect(() => {
                    captured.callback();
                    remove_entry(entry);
                });
                actions_row.append(btn);
            }
            content_col.append(actions_row);
        }

        card.append(content_col);

        close_btn.clicked.connect(() => {
            remove_entry(entry);
        });

        var click = new GestureClick();
        click.released.connect((n_press, x, y) => {
            Gtk.Widget? hit = card.pick(x, y, PickFlags.DEFAULT);
            if (hit != null && (hit is Gtk.Button || hit.get_ancestor(typeof(Gtk.Button)) != null)) {
                return;
            }
            if (on_click != null) {
                on_click();
            }
            remove_entry(entry);
        });
        card.add_controller(click);

        // Newest card always goes first (top of stack)
        entries.insert(0, entry);
        cards_box.prepend(card);
        enforce_max_count();

        if (!persistent) {
            int duration_sec = settings != null ? settings.notif_duration_sec.clamp(1, 60) : 6;
            entry.timeout_id = Timeout.add_seconds((uint) duration_sec, () => {
                entry.timeout_id = 0;
                if (is_hovered) {
                    entry.expired_while_hovered = true;
                } else {
                    remove_entry(entry);
                }
                return Source.REMOVE;
            });
        }

        // Never call present(): keep popup strictly non-focus-stealing
        if (popup_window.get_realized()) {
            lingo_x11_configure_notification_window(popup_window);
        }
        popup_window.set_visible(true);
        schedule_reposition();
    }

    public async void notify_message(Message message, Conversation conversation, string conversation_display_name, string? participant_display_name) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_message(message, conversation, conversation_display_name, participant_display_name);
            }
            return;
        }
        string body = message.body;
        if (participant_display_name != null) {
            body = @"$participant_display_name: $body";
        }
        int conv_id = conversation.id;
        add_popup_card(
            conversation_display_name,
            body,
            build_conversation_icon(conversation),
            conversation,
            null,
            true,
            false,
            false,
            () => {
                GLib.Application.get_default()?.activate_action("open-conversation", new Variant.int32(conv_id));
            }
        );
    }

    public async void notify_file(FileTransfer file_transfer, Conversation conversation, bool is_image, string conversation_display_name, string? participant_display_name) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_file(file_transfer, conversation, is_image, conversation_display_name, participant_display_name);
            }
            return;
        }
        string text;
        if (file_transfer.direction == Message.DIRECTION_SENT) {
            text = is_image ? _("Image sent") : _("File sent");
        } else {
            text = is_image ? _("Image received") : _("File received");
        }
        if (participant_display_name != null) {
            text = @"$participant_display_name: $text";
        }
        int conv_id = conversation.id;
        add_popup_card(
            conversation_display_name,
            text,
            build_conversation_icon(conversation),
            conversation,
            null,
            true,
            false,
            false,
            () => {
                GLib.Application.get_default()?.activate_action("open-conversation", new Variant.int32(conv_id));
            }
        );
    }

    public async void notify_call(Call call, Conversation conversation, bool video, bool multiparty, string conversation_display_name) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_call(call, conversation, video, multiparty, conversation_display_name);
            }
            return;
        }
        string body = video ? _("Incoming video call") : _("Incoming call");
        if (multiparty) {
            body = video ? _("Incoming video group call") : _("Incoming group call");
        }
        int conv_id = conversation.id;
        int call_id = call.id;
        var actions = new ArrayList<CardAction>();
        actions.add(new CardAction(_("Reject"), () => {
            var variant = new Variant.tuple(new Variant[] { new Variant.int32(conv_id), new Variant.int32(call_id) });
            GLib.Application.get_default()?.activate_action("reject-call", variant);
        }));
        actions.add(new CardAction(_("Accept"), () => {
            var variant = new Variant.tuple(new Variant[] { new Variant.int32(conv_id), new Variant.int32(call_id) });
            GLib.Application.get_default()?.activate_action("accept-call", variant);
        }));
        var icon = new Gtk.Image.from_icon_name("call-start-symbolic") {
            pixel_size = 32
        };
        add_popup_card(
            conversation_display_name,
            body,
            icon,
            conversation,
            call,
            false,
            false,
            true,
            () => {
                GLib.Application.get_default()?.activate_action("open-conversation", new Variant.int32(conv_id));
            },
            actions
        );
    }

    public async void retract_call_notification(Call call, Conversation conversation) {
        var to_remove = new ArrayList<PopupCardEntry>();
        foreach (var e in entries) {
            if (e.call != null && e.call.equals(call)) {
                to_remove.add(e);
            }
        }
        foreach (var e in to_remove) {
            remove_entry(e);
        }
        if (fallback_notifier != null) {
            yield fallback_notifier.retract_call_notification(call, conversation);
        }
    }

    public async void notify_subscription_request(Conversation conversation) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_subscription_request(conversation);
            }
            return;
        }
        int conv_id = conversation.id;
        var actions = new ArrayList<CardAction>();
        actions.add(new CardAction(_("Deny"), () => {
            GLib.Application.get_default()?.activate_action("deny-subscription", new Variant.int32(conv_id));
        }));
        actions.add(new CardAction(_("Accept"), () => {
            GLib.Application.get_default()?.activate_action("accept-subscription", new Variant.int32(conv_id));
        }));
        add_popup_card(
            _("Subscription request"),
            conversation.counterpart.to_string(),
            build_conversation_icon(conversation),
            conversation,
            null,
            false,
            false,
            false,
            () => {
                GLib.Application.get_default()?.activate_action("open-conversation", new Variant.int32(conv_id));
            },
            actions
        );
    }

    public async void notify_connection_error(Account account, ConnectionManager.ConnectionError error) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_connection_error(account, error);
            }
            return;
        }
        string summary = _("Could not connect to %s").printf(account.bare_jid.domainpart);
        string body = "";
        switch (error.source) {
            case ConnectionManager.ConnectionError.Source.SASL:
                body = _("Wrong password");
                break;
            case ConnectionManager.ConnectionError.Source.TLS:
                body = _("Invalid TLS certificate");
                break;
            default:
                break;
        }
        int acc_id = account.id;
        var icon = new Gtk.Image.from_icon_name("dialog-warning-symbolic") {
            pixel_size = 32
        };
        add_popup_card(
            summary,
            body,
            icon,
            null,
            null,
            false,
            false,
            false,
            () => {
                GLib.Application.get_default()?.activate_action("preferences-account", new Variant.int32(acc_id));
            }
        );
    }

    public async void notify_muc_invite(Account account, Jid room_jid, Jid from_jid, string inviter_display_name) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_muc_invite(account, room_jid, from_jid, inviter_display_name);
            }
            return;
        }
        Conversation direct_conversation = new Conversation(from_jid, account, Conversation.Type.CHAT);
        string display_room = room_jid.bare_jid.to_string();
        string summary = _("Invitation to %s").printf(display_room);
        string body = _("%s invited you to %s").printf(inviter_display_name, display_room);
        Conversation group_conversation = stream_interactor.get_module(ConversationManager.IDENTITY).create_conversation(room_jid, account, Conversation.Type.GROUPCHAT);
        int group_id = group_conversation.id;
        var actions = new ArrayList<CardAction>();
        actions.add(new CardAction(_("Reject"), () => {
            GLib.Application.get_default()?.activate_action("deny-invite", new Variant.int32(group_id));
        }));
        actions.add(new CardAction(_("Accept"), () => {
            GLib.Application.get_default()?.activate_action("open-muc-join", new Variant.int32(group_id));
        }));
        add_popup_card(
            summary,
            body,
            build_conversation_icon(direct_conversation),
            group_conversation,
            null,
            false,
            false,
            false,
            () => {
                GLib.Application.get_default()?.activate_action("open-muc-join", new Variant.int32(group_id));
            },
            actions
        );
    }

    public async void notify_voice_request(Conversation conversation, Jid from_jid) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_voice_request(conversation, from_jid);
            }
            return;
        }
        string display_name = Util.get_participant_display_name(stream_interactor, conversation, from_jid);
        string display_room = Util.get_conversation_display_name(stream_interactor, conversation);
        string summary = _("Permission request");
        string body = _("%s requests the permission to write in %s").printf(display_name, display_room);
        int conv_id = conversation.id;
        var actions = new ArrayList<CardAction>();
        actions.add(new CardAction(_("Deny"), () => {
            GLib.Application.get_default()?.activate_action("deny-voice-request", new Variant.int32(conv_id));
        }));
        actions.add(new CardAction(_("Accept"), () => {
            GLib.Application.get_default()?.activate_action("accept-voice-request", new Variant.int32(conv_id));
        }));
        add_popup_card(
            summary,
            body,
            build_conversation_icon(conversation),
            conversation,
            null,
            false,
            false,
            false,
            null,
            actions
        );
    }

    public async void notify_attention(Conversation conversation, string conversation_display_name, string? body) {
        if (!use_custom_popup()) {
            if (fallback_notifier != null) {
                yield fallback_notifier.notify_attention(conversation, conversation_display_name, body);
            }
            return;
        }
        string alert_text = (body != null && body.strip().length > 0)
            ? @"要求你注意！ $(body.strip())"
            : "要求你注意！";
        int conv_id = conversation.id;
        add_popup_card(
            conversation_display_name,
            alert_text,
            build_conversation_icon(conversation),
            conversation,
            null,
            false,
            false,
            false,
            () => {
                GLib.Application.get_default()?.activate_action("open-conversation", new Variant.int32(conv_id));
            }
        );
    }

    public async void retract_content_item_notifications() {
        var to_remove = new ArrayList<PopupCardEntry>();
        foreach (var e in entries) {
            if (e.is_content && !e.is_preview) {
                to_remove.add(e);
            }
        }
        foreach (var e in to_remove) {
            remove_entry(e);
        }
        if (fallback_notifier != null) {
            yield fallback_notifier.retract_content_item_notifications();
        }
    }

    public async void retract_conversation_notifications(Conversation conversation) {
        var to_remove = new ArrayList<PopupCardEntry>();
        foreach (var e in entries) {
            if (e.conversation != null && e.conversation.equals(conversation)) {
                to_remove.add(e);
            }
        }
        foreach (var e in to_remove) {
            remove_entry(e);
        }
        if (fallback_notifier != null) {
            yield fallback_notifier.retract_conversation_notifications(conversation);
        }
    }

    public static string describe_position(string pos) {
        switch (pos.strip().down()) {
            case "top-left": return "左上角";
            case "top-center": return "上方置中";
            case "top-right": return "右上角";
            case "bottom-left": return "左下角";
            case "bottom-center": return "下方置中";
            case "bottom-right": return "右下角";
            default:
                return "右上角";
        }
    }

    public void show_preview_notification() {
        preview_counter++;
        string bg = settings != null ? settings.notif_bg_color : "#fffde1";
        int opacity = settings != null ? settings.notif_bg_opacity : 89;
        int max_count = settings != null ? settings.notif_max_count : 3;
        int duration = settings != null ? settings.notif_duration_sec : 6;
        string pos_label = describe_position(settings != null ? settings.notif_position : "top-right");
        string title = "Lingo 通知快顯預覽 #%d".printf(preview_counter);
        string body = "位置 %s / 背景 %s / 不透明度 %d%% / 最多 %d 筆 / %d 秒後關閉".printf(pos_label, bg, opacity, max_count, duration);

        if (use_custom_popup()) {
            var icon = new Gtk.Image.from_icon_name(Application.get_app_icon_name()) {
                pixel_size = 32
            };
            add_popup_card(title, body, icon, null, null, false, true, false, null);
        } else if (fallback_notifier is FreeDesktopNotifier) {
            ((FreeDesktopNotifier) fallback_notifier).show_preview_dbus.begin(title, body);
        }
    }

    public int get_active_card_count() {
        return entries.size;
    }

    public Gee.List<string> get_active_card_titles() {
        var titles = new ArrayList<string>();
        foreach (var e in entries) {
            titles.add(e.title);
        }
        return titles;
    }

    public void dispose_popup() {
        if (settings != null && settings_notify_id != 0) {
            settings.disconnect(settings_notify_id);
            settings_notify_id = 0;
        }
        if (reposition_idle_id != 0) {
            Source.remove(reposition_idle_id);
            reposition_idle_id = 0;
        }
        clear_all_cards();
        if (popup_window != null) {
            popup_window.destroy();
            popup_window = null;
        }
        cards_box = null;
        if (popup_css_provider != null) {
            var display = Gdk.Display.get_default();
            if (display != null) {
                StyleContext.remove_provider_for_display(display, popup_css_provider);
            }
            popup_css_provider = null;
        }
    }
}
