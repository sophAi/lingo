using Gee;
using Gdk;
using Gtk;
using Markup;

using Dino.Entities;

namespace Dino.Ui.ConversationSummary {

public class ConversationItemSkeleton : Plugins.ConversationItemWidgetInterface, Object {

    public Grid main_grid { get; set; }
    public Label name_label { get; set; }
    public Label time_label { get; set; }
    public AvatarPicture avatar_picture { get; set; }
    public Image encryption_image { get; set; }
    public Image received_image { get; set; }

    private HashMap<int, Widget> content_widgets = new HashMap<int, Widget>();

    private bool show_skeleton_ = false;
    public bool show_skeleton {
        get { return show_skeleton_; }
        set {
            show_skeleton_ = value && content_meta_item != null && content_meta_item.requires_header && content_meta_item.requires_avatar; }
    }

    public StreamInteractor stream_interactor;
    public Conversation conversation { get; set; }
    public Plugins.MetaConversationItem item;
    public bool item_in_edit_mode { get; set; }
    public Entities.Message.Marked item_mark { get; set; }
    public ContentMetaItem content_meta_item = null;
    public Widget? widget = null;
    private ReactionsController? reactions_controller = null;

    private uint time_update_timeout = 0;
    private ulong updated_roster_handler_id = 0;
    private ulong item_encryption_handler_id = 0;
    private ulong item_mark_handler_id = 0;
    private Binding? item_mark_binding = null;
    private bool header_initialized = false;
    private bool is_disposed = false;

    private bool bubble_mode = false;
    private Box? bubble_outer_box = null;
    private Box? bubble_hbox = null;
    private Box? bubble_content_box = null;
    private Box? bubble_meta_box = null;
    private Label? bubble_sender_label = null;
    private Label? bubble_read_label = null;
    private Label? bubble_time_label = null;

    private static bool is_bubble_mode_active() {
        Dino.Application? app = Dino.Application.get_default();
        return app != null && app.settings != null && app.settings.chatbox_message_style == "line_bubble";
    }

    private bool is_own_item() {
        if (item is MessageMetaItem) {
            MessageItem? mi = content_meta_item != null ? (content_meta_item.content_item as MessageItem) : null;
            if (mi != null && mi.message != null) {
                return mi.message.direction == Message.DIRECTION_SENT;
            }
        } else if (item is FileMetaItem) {
            FileMetaItem fm = (FileMetaItem) item;
            if (fm.file_transfer != null) {
                return fm.file_transfer.direction == FileTransfer.DIRECTION_SENT;
            }
        } else if (content_meta_item != null && content_meta_item.content_item is CallItem) {
            CallItem ci = (CallItem) content_meta_item.content_item;
            if (ci.call != null) {
                return ci.call.direction == Call.DIRECTION_OUTGOING;
            }
        }
        return item.jid != null && conversation != null && conversation.account != null && item.jid.equals_bare(conversation.account.bare_jid);
    }

    private bool is_media_only_bubble() {
        return (item is FileMetaItem) && ((FileMetaItem) item).is_image_transfer();
    }

    private string format_bubble_time() {
        if (item.time == null) return "";
        return format_time(item.time.to_local(), "%H:%M", "%l:%M %p");
    }

    public ConversationItemSkeleton(StreamInteractor stream_interactor, Conversation conversation, Plugins.MetaConversationItem item) {
        this.stream_interactor = stream_interactor;
        this.conversation = conversation;
        this.item = item;
        this.content_meta_item = item as ContentMetaItem;
        this.bubble_mode = is_bubble_mode_active() && (item is ContentMetaItem);

        item.bind_property("in-edit-mode", this, "item-in-edit-mode");
        this.notify["item-in-edit-mode"].connect(update_edit_mode);

        Builder builder = new Builder.from_resource("/im/dino/Dino/conversation_item_widget.ui");
        main_grid = (Grid) builder.get_object("main_grid");
        main_grid.add_css_class("message-box");
        name_label = (Label) builder.get_object("name_label");
        time_label = (Label) builder.get_object("time_label");
        avatar_picture = (AvatarPicture) builder.get_object("avatar_picture");
        encryption_image = (Image) builder.get_object("encrypted_image");
        received_image = (Image) builder.get_object("marked_image");

        if (bubble_mode) {
            bool own = is_own_item();
            bubble_outer_box = new Box(Orientation.VERTICAL, 2) {
                hexpand = true,
                halign = Align.FILL
            };
            bubble_hbox = new Box(Orientation.HORIZONTAL, 6) {
                hexpand = true,
                halign = own ? Align.END : Align.START
            };
            bubble_content_box = new Box(Orientation.VERTICAL, 4) {
                valign = Align.END
            };
            bubble_content_box.add_css_class("lingo-bubble-container");
            if (is_media_only_bubble()) {
                bubble_content_box.add_css_class("lingo-bubble-media");
            } else if (own) {
                bubble_content_box.add_css_class("lingo-bubble-sent");
            } else {
                bubble_content_box.add_css_class("lingo-bubble-received");
            }

            bubble_meta_box = new Box(Orientation.VERTICAL, 0) {
                valign = Align.END
            };
            bubble_meta_box.add_css_class("lingo-bubble-meta");

            if (conversation.type_ == Conversation.Type.GROUPCHAT && !own) {
                bubble_sender_label = new Label(Util.get_participant_display_name(stream_interactor, conversation, item.jid, true)) {
                    xalign = 0,
                    halign = Align.START,
                    ellipsize = Pango.EllipsizeMode.END,
                    max_width_chars = 28
                };
                bubble_sender_label.add_css_class("lingo-bubble-sender");
                bubble_outer_box.append(bubble_sender_label);
            }

            if (own) {
                bubble_read_label = new Label("已讀") {
                    xalign = 1,
                    halign = Align.END,
                    visible = false
                };
                bubble_read_label.add_css_class("lingo-bubble-read");
                bubble_time_label = new Label(format_bubble_time()) {
                    xalign = 1,
                    halign = Align.END
                };
                bubble_time_label.add_css_class("lingo-bubble-time");
                bubble_meta_box.append(bubble_read_label);
                bubble_meta_box.append(bubble_time_label);
                bubble_hbox.append(bubble_meta_box);
                bubble_hbox.append(bubble_content_box);
            } else {
                bubble_time_label = new Label(format_bubble_time()) {
                    xalign = 0,
                    halign = Align.START
                };
                bubble_time_label.add_css_class("lingo-bubble-time");
                bubble_meta_box.append(bubble_time_label);
                bubble_hbox.append(bubble_content_box);
                bubble_hbox.append(bubble_meta_box);
            }

            bubble_outer_box.append(bubble_hbox);
            main_grid.attach(bubble_outer_box, 0, 1, 5, 1);

            if (content_meta_item != null) {
                item_mark_binding = item.bind_property("mark", this, "item-mark", BindingFlags.SYNC_CREATE);
                item_mark_handler_id = this.notify["item-mark"].connect_after(update_received_mark);
                update_received_mark();
            }
        }

        widget = item.get_widget(this, Plugins.WidgetType.GTK4) as Widget;
        if (widget != null) {
            widget.valign = Align.END;
            set_widget(widget, Plugins.WidgetType.GTK4, 2);
        }

        if (item.requires_header && !bubble_mode) {
            // TODO: For MUC messags, use real jid from message if known
            avatar_picture.model = new ViewModel.CompatAvatarPictureModel(stream_interactor).add_participant(conversation, item.jid);
        }

        this.notify["show-skeleton"].connect(update_margin);
        this.notify["show-skeleton"].connect(set_header);

        ContentMetaItem? content_meta_item = item as ContentMetaItem;
        if (content_meta_item != null) {
            reactions_controller = new ReactionsController(conversation, content_meta_item.content_item, stream_interactor);
            reactions_controller.box_activated.connect(on_reaction_box_activated);
            reactions_controller.init();
        }

        update_margin();
    }

    private void set_header() {
        if (!show_skeleton || header_initialized || is_disposed) return;
        header_initialized = true;

        update_name_label();
        updated_roster_handler_id = stream_interactor.get_module(RosterManager.IDENTITY).updated_roster_item.connect((account, jid, roster_item) => {
            if (this.conversation.account.equals(account) && this.conversation.counterpart.equals_bare(jid)) {
                update_name_label();
            }
        });

        if (bubble_mode) {
            return;
        }

        update_encryption_icon();

        if (item.time != null) {
            update_time();
        }

        if (item_mark_binding == null) {
            item_mark_binding = item.bind_property("mark", this, "item-mark", BindingFlags.SYNC_CREATE);
            item_mark_handler_id = this.notify["item-mark"].connect_after(update_received_mark);
            update_received_mark();
        }
    }

    public void set_widget(Object object, Plugins.WidgetType type, int priority) {
        if (bubble_mode && bubble_content_box != null && bubble_outer_box != null) {
            foreach (var content_widget in content_widgets.values) {
                content_widget.unparent();
            }

            content_widgets[priority] = (Widget) object;
            for (int i = 0; i < 5; i++) {
                if (!content_widgets.has_key(i)) continue;
                Widget cw = content_widgets[i];
                if (i < 3) {
                    bubble_content_box.append(cw);
                } else {
                    cw.halign = is_own_item() ? Align.END : Align.START;
                    cw.add_css_class("lingo-bubble-reactions");
                    bubble_outer_box.append(cw);
                }
            }
            return;
        }

        foreach (var content_widget in content_widgets.values) {
            content_widget.unparent();
        }

        content_widgets[priority] = (Widget) object;
        int row_no = 1;
        for (int i = 0; i < 5; i++) {
            if (!content_widgets.has_key(i)) continue;
            main_grid.attach(content_widgets[i], 0, row_no, 5, 1);
            row_no++;
        }
    }

    public void set_album_override_widget(Widget? album_widget) {
        if (album_widget != null) {
            if (content_widgets.has_key(2) && content_widgets[2] == album_widget) return;
            set_widget(album_widget, Plugins.WidgetType.GTK4, 2);
        } else if (this.widget != null) {
            if (content_widgets.has_key(2) && content_widgets[2] == this.widget) return;
            set_widget(this.widget, Plugins.WidgetType.GTK4, 2);
        }
    }

    private void update_margin() {
        avatar_picture.visible = false;

        if (item is MetaDateItem) {
            main_grid.remove_css_class("lingo-pidgin-inline");
            main_grid.add_css_class("lingo-date-separator-row");
            name_label.visible = false;
            time_label.visible = false;
            encryption_image.visible = false;
            received_image.visible = false;
            main_grid.remove_css_class("has-skeleton");
            return;
        }

        if (item is UnreadIndicatorItem) {
            main_grid.remove_css_class("lingo-pidgin-inline");
            main_grid.add_css_class("lingo-unread-separator-row");
            name_label.visible = false;
            time_label.visible = false;
            encryption_image.visible = false;
            received_image.visible = false;
            main_grid.remove_css_class("has-skeleton");
            return;
        }

        if (bubble_mode) {
            main_grid.remove_css_class("lingo-pidgin-inline");
            main_grid.remove_css_class("has-skeleton");
            main_grid.add_css_class("lingo-bubble-row");
            name_label.visible = false;
            time_label.visible = false;
            encryption_image.visible = false;
            received_image.visible = false;
            if (bubble_sender_label != null) {
                bubble_sender_label.visible = show_skeleton;
            }
            return;
        }

        main_grid.add_css_class("lingo-pidgin-inline");

        if (item is MessageMetaItem) {
            name_label.visible = false;
            time_label.visible = false;
            encryption_image.visible = false;
            received_image.visible = false;
            main_grid.remove_css_class("has-skeleton");
            return;
        }

        name_label.visible = show_skeleton;
        time_label.visible = show_skeleton;
        encryption_image.visible = false;
        received_image.visible = show_skeleton;

        if (show_skeleton || content_meta_item == null) {
            main_grid.add_css_class("has-skeleton");
        }
    }

    private void update_edit_mode() {
        if (item.in_edit_mode) {
            main_grid.add_css_class("edit-mode");
        } else {
            main_grid.remove_css_class("edit-mode");
        }
    }

    private void update_error_mode() {
        if (item_mark == Message.Marked.ERROR) {
            main_grid.add_css_class("error");
        } else {
            main_grid.remove_css_class("error");
        }
    }

    private void update_encryption_icon() {
        if (encryption_image == null) return;
        encryption_image.icon_name = null;
        encryption_image.visible = false;
    }

    private void on_reaction_box_activated(Widget widget) {
        set_widget(widget, Plugins.WidgetType.GTK4, 3);
    }

    private void on_time_update_timeout() {
        if (main_grid.parent != null) update_time();
    }

    private void update_time() {
        time_label.label = get_relative_time(item.time.to_local()).to_string();

        time_update_timeout = Dino.WeakTimeout.add_seconds_once((int) get_next_time_change(item.time), this, on_time_update_timeout);
    }

    private void update_name_label() {
        string display = Util.get_participant_display_name(stream_interactor, conversation, item.jid, true);
        name_label.label = display;
        if (bubble_sender_label != null) {
            bubble_sender_label.label = display;
        }
    }

    private void update_received_mark() {
        if (content_meta_item == null) return;
        if (bubble_mode) {
            if (bubble_read_label != null) {
                switch (content_meta_item.mark) {
                    case Message.Marked.READ:
                        bubble_read_label.label = "已讀";
                        bubble_read_label.remove_css_class("lingo-bubble-read-error");
                        bubble_read_label.add_css_class("lingo-bubble-read");
                        bubble_read_label.visible = true;
                        break;
                    case Message.Marked.WONTSEND:
                    case Message.Marked.ERROR:
                        bubble_read_label.label = "傳送失敗";
                        bubble_read_label.remove_css_class("lingo-bubble-read");
                        bubble_read_label.add_css_class("lingo-bubble-read-error");
                        bubble_read_label.visible = true;
                        break;
                    default:
                        bubble_read_label.visible = false;
                        break;
                }
            }
            return;
        }
        switch (content_meta_item.mark) {
            case Message.Marked.RECEIVED: 
                received_image.icon_name = "dino-tick-symbolic";
                received_image.tooltip_text = Util.string_if_tooltips_active(_("Delivered"));
                break;
            case Message.Marked.READ:
                received_image.icon_name = "dino-double-tick-symbolic";
                received_image.tooltip_text = Util.string_if_tooltips_active(_("Read"));
                break;
            case Message.Marked.WONTSEND:
                received_image.icon_name = "dialog-warning-symbolic";
                Util.force_error_color(received_image);
                Util.force_error_color(time_label);
                string error_text = Util.string_if_tooltips_active(_("Unable to send message"));
                received_image.tooltip_text = error_text;
                time_label.tooltip_text = error_text;
                break;
            default: received_image.icon_name = null; break;
        }
    }

    public static int get_next_time_change(DateTime datetime) {
        DateTime now = new DateTime.now_local();
        TimeSpan timespan = now.difference(datetime);

        if (timespan < 10 * TimeSpan.MINUTE) {
            if (now.get_second() < datetime.get_second()) {
                return datetime.get_second() - now.get_second();
            } else {
                return 60 - (now.get_second() - datetime.get_second());
            }
        } else {
            return (23 - now.get_hour()) * 3600 + (59 - now.get_minute()) * 60 + (59 - now.get_second());
        }
    }

    public static string format_time(DateTime datetime, string format_24h, string format_12h) {
        string format = Util.is_24h_format() ? format_24h : format_12h;
        if (!get_charset(null)) {
            // No UTF-8 support, use simple colon for time instead
            format = format.replace("∶", ":");
        }
        return datetime.format(format);
    }

    public static string get_relative_time(DateTime datetime) {
        DateTime now = new DateTime.now_local();
        TimeSpan timespan = now.difference(datetime);
        if (timespan > 365 * TimeSpan.DAY) {
            return format_time(datetime,
                /* xgettext:no-c-format */ /* Date + time in 24h format (w/o seconds) */ _("%x, %H∶%M"),
                /* xgettext:no-c-format */ /* Date + time in 12h format (w/o seconds)*/ _("%x, %l∶%M %p"));
        } else if (timespan > 7 * TimeSpan.DAY) {
            return format_time(datetime,
                /* xgettext:no-c-format */ /* Month, day and time in 24h format (w/o seconds) */ _("%b %d, %H∶%M"),
                /* xgettext:no-c-format */ /* Month, day and time in 12h format (w/o seconds) */ _("%b %d, %l∶%M %p"));
        } else if (datetime.get_day_of_month() != now.get_day_of_month()) {
            return format_time(datetime,
                /* xgettext:no-c-format */ /* Day of week and time in 24h format (w/o seconds) */ _("%a, %H∶%M"),
                /* xgettext:no-c-format */ /* Day of week and time in 12h format (w/o seconds) */_("%a, %l∶%M %p"));
        } else if (timespan > 9 * TimeSpan.MINUTE) {
            return format_time(datetime,
                /* xgettext:no-c-format */  /* Time in 24h format (w/o seconds) */ _("%H∶%M"),
                /* xgettext:no-c-format */  /* Time in 12h format (w/o seconds) */ _("%l∶%M %p"));
        } else if (timespan > TimeSpan.MINUTE) {
            ulong mins = (ulong) (timespan.abs() / TimeSpan.MINUTE);
            /* xgettext:this is the beginning of a sentence. */
            return n("%i min ago", "%i mins ago", mins).printf(mins);
        } else {
            return _("Just now");
        }
    }

    public Widget get_widget() {
        return main_grid;
    }

    public void cleanup() {
        if (is_disposed) return;
        is_disposed = true;

        if (time_update_timeout != 0) {
            Source.remove(time_update_timeout);
            time_update_timeout = 0;
        }
        if (updated_roster_handler_id != 0){
            stream_interactor.get_module(RosterManager.IDENTITY).disconnect(updated_roster_handler_id);
            updated_roster_handler_id = 0;
        }
        if (item_encryption_handler_id != 0 && item != null) {
            item.disconnect(item_encryption_handler_id);
            item_encryption_handler_id = 0;
        }
        if (item_mark_binding != null) {
            item_mark_binding.unbind();
            item_mark_binding = null;
        }
        if (item_mark_handler_id != 0) {
            this.disconnect(item_mark_handler_id);
            item_mark_handler_id = 0;
        }
        if (reactions_controller != null) {
            reactions_controller.cleanup();
            reactions_controller = null;
        }

        foreach (Widget content_widget in content_widgets.values) {
            content_widget.unparent();
        }
        content_widgets.clear();
        widget = null;

        if (bubble_outer_box != null) {
            bubble_outer_box.unparent();
            bubble_outer_box = null;
        }
        bubble_hbox = null;
        bubble_content_box = null;
        bubble_meta_box = null;
        bubble_sender_label = null;
        bubble_read_label = null;
        bubble_time_label = null;

        if (name_label != null) {
            name_label.unparent();
            name_label = null;
        }
        if (time_label != null) {
            time_label.unparent();
            time_label = null;
        }
        if (avatar_picture != null) {
            avatar_picture.unparent();
            avatar_picture = null;
        }
        if (encryption_image != null) {
            encryption_image.unparent();
            encryption_image = null;
        }
        if (received_image != null) {
            received_image.unparent();
            received_image = null;
        }
    }

    public override void dispose() {
        cleanup();
        base.dispose();
    }
}

}
