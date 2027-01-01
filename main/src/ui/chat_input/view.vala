using Gdk;
using Gee;
using Gtk;

using Dino.Entities;
using Xmpp;

namespace Dino.Ui.ChatInput {

[GtkTemplate (ui = "/im/dino/Dino/chat_input.ui")]
public class View : Box {

    public string text {
        owned get { return chat_text_view.text_view.buffer.text; }
        set { chat_text_view.text_view.buffer.text = value; }
    }

    private StreamInteractor stream_interactor;
    private Conversation? conversation;
    private HashMap<Conversation, Gee.List<ChatInputSegment>> entry_cache = new HashMap<Conversation, Gee.List<ChatInputSegment>>(Conversation.hash_func, Conversation.equals_func);

    [GtkChild] public unowned Frame frame;
    [GtkChild] public unowned Box quote_box;
    [GtkChild] public unowned ChatTextView chat_text_view;
    [GtkChild] public unowned Button file_button;
    [GtkChild] public unowned Image file_button_icon;
    [GtkChild] public unowned MenuButton emoji_button;
    [GtkChild] public unowned Image emoji_button_icon;
    [GtkChild] public unowned Button attention_button;
    [GtkChild] public unowned Image attention_button_icon;
    [GtkChild] public unowned MenuButton encryption_button;
    [GtkChild] public unowned Image encryption_button_icon;
    [GtkChild] public unowned Label encryption_button_label;
    [GtkChild] public unowned Separator file_separator;
    [GtkChild] public unowned Separator attention_separator;
    [GtkChild] public unowned Label chat_input_status;

    public EncryptionButton encryption_widget;
    public CustomEmojiPopover? custom_emoji_popover = null;
    public EmojiChooser? system_emoji_chooser = null;
    private CustomEmojiManager? emoji_manager = null;
    private Dino.Entities.Settings? app_settings = null;
    private ulong theme_notify_id = 0;
    private ulong input_rows_notify_id = 0;
    private ulong font_size_notify_id = 0;
    private ulong font_family_notify_id = 0;

    public View init(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;

        encryption_widget = new EncryptionButton(stream_interactor, encryption_button, encryption_button_icon, encryption_button_label);

        Dino.Ui.Application? ui_app = GLib.Application.get_default() as Dino.Ui.Application;
        if (ui_app != null && ui_app.custom_emoji_manager != null) {
            emoji_manager = ui_app.custom_emoji_manager;
        } else {
            emoji_manager = new CustomEmojiManager();
        }
        custom_emoji_popover = new CustomEmojiPopover(emoji_manager);
        custom_emoji_popover.unicode_emoji_selected.connect((emoji) => {
            chat_text_view.text_view.buffer.insert_at_cursor(emoji, emoji.data.length);
            emoji_manager.record_recent_unicode(emoji);
            custom_emoji_popover.popdown();
            do_focus();
        });
        custom_emoji_popover.emoji_selected.connect((item) => {
            chat_text_view.insert_custom_emoji(item.file_path, item.pack_name, item.name);
            emoji_manager.record_recent(item.file_path);
            custom_emoji_popover.popdown();
            do_focus();
        });
        custom_emoji_popover.closed.connect(do_focus);
        emoji_button.set_popover(custom_emoji_popover);

        system_emoji_chooser = new EmojiChooser();
        system_emoji_chooser.add_css_class("lingo-emoji-popover");
        system_emoji_chooser.set_parent(this);
        system_emoji_chooser.emoji_picked.connect((emoji) => {
            chat_text_view.text_view.buffer.insert_at_cursor(emoji, emoji.data.length);
            emoji_manager.record_recent_unicode(emoji);
            do_focus();
        });
        system_emoji_chooser.closed.connect(do_focus);

        custom_emoji_popover.open_system_emoji_requested.connect(() => {
            custom_emoji_popover.popdown();
            Idle.add_full(Priority.DEFAULT, () => {
                open_system_emoji_chooser();
                return Source.REMOVE;
            });
        });

        file_button.tooltip_text = Util.string_if_tooltips_active("插入檔案或圖片（支援多選，圖片自動預覽／建立相簿）");

        Dino.Application? app = GLib.Application.get_default() as Dino.Application;
        if (app != null && app.settings != null) {
            app_settings = app.settings;
            theme_notify_id = app_settings.notify["ui-classic-3d"].connect(refresh_toolbar_icons);
            input_rows_notify_id = app_settings.notify["chatbox-input-rows"].connect(() => {
                chat_text_view.set_min_rows(app_settings.chatbox_input_rows);
            });
            font_size_notify_id = app_settings.notify["chatbox-font-size"].connect(() => {
                Idle.add(() => {
                    if (app_settings != null) {
                        chat_text_view.set_min_rows(app_settings.chatbox_input_rows);
                    }
                    return Source.REMOVE;
                });
            });
            font_family_notify_id = app_settings.notify["chatbox-font-family"].connect(() => {
                Idle.add(() => {
                    if (app_settings != null) {
                        chat_text_view.set_min_rows(app_settings.chatbox_input_rows);
                    }
                    return Source.REMOVE;
                });
            });
            chat_text_view.set_min_rows(app_settings.chatbox_input_rows);
        }
        refresh_toolbar_icons();

        Util.force_css(frame, "* { border-radius: 3px; }");

        return this;
    }

    public override void dispose() {
        if (app_settings != null) {
            if (theme_notify_id != 0) {
                if (SignalHandler.is_connected(app_settings, theme_notify_id)) {
                    app_settings.disconnect(theme_notify_id);
                }
                theme_notify_id = 0;
            }
            if (input_rows_notify_id != 0) {
                if (SignalHandler.is_connected(app_settings, input_rows_notify_id)) {
                    app_settings.disconnect(input_rows_notify_id);
                }
                input_rows_notify_id = 0;
            }
            if (font_size_notify_id != 0) {
                if (SignalHandler.is_connected(app_settings, font_size_notify_id)) {
                    app_settings.disconnect(font_size_notify_id);
                }
                font_size_notify_id = 0;
            }
            if (font_family_notify_id != 0) {
                if (SignalHandler.is_connected(app_settings, font_family_notify_id)) {
                    app_settings.disconnect(font_family_notify_id);
                }
                font_family_notify_id = 0;
            }
            app_settings = null;
        }
        if (system_emoji_chooser != null) {
            system_emoji_chooser.unparent();
            system_emoji_chooser = null;
        }
        base.dispose();
    }

    public void open_system_emoji_chooser() {
        if (system_emoji_chooser == null) return;
        Graphene.Rect bounds;
        if (emoji_button.compute_bounds(this, out bounds)) {
            system_emoji_chooser.set_pointing_to(Gdk.Rectangle() {
                x = (int) bounds.origin.x,
                y = (int) bounds.origin.y,
                width = (int) bounds.size.width,
                height = (int) bounds.size.height
            });
        }
        system_emoji_chooser.popup();
    }

    public void refresh_toolbar_icons() {
        LingoTheme.apply_pidgin_icon(file_button_icon, "toolbar", "send-file", "mail-attachment-symbolic", 16);
        LingoTheme.apply_pidgin_icon(emoji_button_icon, "toolbar", "emote-select", "emoji-people-symbolic", 16);
        LingoTheme.apply_pidgin_icon(attention_button_icon, "toolbar", "get-attention", "dialog-warning-symbolic", 16);
    }

    public void set_file_upload_active(bool active) {
        file_button.visible = active;
        file_separator.visible = active;
        if (custom_emoji_popover != null) {
            custom_emoji_popover.custom_packs_enabled = active;
        }
    }

    public void initialize_for_conversation(Conversation conversation) {
        if (this.conversation != null) entry_cache[this.conversation] = chat_text_view.extract_segments(true);
        this.conversation = conversation;

        chat_text_view.text_view.buffer.text = "";
        if (entry_cache.has_key(conversation)) {
            chat_text_view.import_draft(entry_cache[conversation]);
        }

        attention_button.visible = (conversation.type_ != Conversation.Type.GROUPCHAT);
        attention_separator.visible = attention_button.visible;

        do_focus();
    }

    public void set_input_state(Plugins.InputFieldStatus.MessageType message_type) {
        switch (message_type) {
            case Plugins.InputFieldStatus.MessageType.NONE:
                this.remove_css_class("dino-input-warning");
                this.remove_css_class("dino-input-error");
                break;
            case Plugins.InputFieldStatus.MessageType.INFO:
                this.remove_css_class("dino-input-warning");
                this.remove_css_class("dino-input-error");
                break;
            case Plugins.InputFieldStatus.MessageType.WARNING:
                this.add_css_class("dino-input-warning");
                this.remove_css_class("dino-input-error");
                break;
            case Plugins.InputFieldStatus.MessageType.ERROR:
                this.remove_css_class("dino-input-warning");
                this.add_css_class("dino-input-error");
                break;
        }
    }

    public void highlight_state_description() {
        chat_input_status.add_css_class("input-status-highlight-once");
        Timeout.add(500, () => {
            chat_input_status.remove_css_class("input-status-highlight-once");
            return false;
        });
    }

    public void set_quoted_message(Widget quote_widget) {
        Widget? quote_box_child = quote_box.get_first_child();
        if (quote_box_child != null) quote_box.remove(quote_box_child);
        quote_box.append(quote_widget);
        quote_box.visible = true;
    }

    public void unset_quoted_message() {
        Widget? quote_box_child = quote_box.get_first_child();
        if (quote_box_child != null) quote_box.remove(quote_box_child);
        quote_box.visible = false;
    }

    public void do_focus() {
        chat_text_view.text_view.grab_focus();
    }
}

}
