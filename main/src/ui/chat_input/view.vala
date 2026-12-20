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
    [GtkChild] public unowned Button image_button;
    [GtkChild] public unowned Image image_button_icon;
    [GtkChild] public unowned MenuButton emoji_button;
    [GtkChild] public unowned Image emoji_button_icon;
    [GtkChild] public unowned MenuButton sticker_button;
    [GtkChild] public unowned Image sticker_button_icon;
    [GtkChild] public unowned Button attention_button;
    [GtkChild] public unowned Image attention_button_icon;
    [GtkChild] public unowned MenuButton encryption_button;
    [GtkChild] public unowned Image encryption_button_icon;
    [GtkChild] public unowned Label encryption_button_label;
    [GtkChild] public unowned Separator file_separator;
    [GtkChild] public unowned Label chat_input_status;

    public EncryptionButton encryption_widget;
    private CustomEmojiPopover? custom_emoji_popover = null;
    private CustomEmojiManager? emoji_manager = null;
    private Dino.Entities.Settings? app_settings = null;
    private ulong theme_notify_id = 0;

    public View init(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;

        encryption_widget = new EncryptionButton(stream_interactor, encryption_button, encryption_button_icon, encryption_button_label);

        EmojiChooser chooser = new EmojiChooser();
        chooser.emoji_picked.connect((emoji) => {
            chat_text_view.text_view.buffer.insert_at_cursor(emoji, emoji.data.length);
        });
        chooser.closed.connect(do_focus);

        emoji_button.set_popover(chooser);

        Dino.Ui.Application? ui_app = GLib.Application.get_default() as Dino.Ui.Application;
        if (ui_app != null && ui_app.custom_emoji_manager != null) {
            emoji_manager = ui_app.custom_emoji_manager;
        } else {
            emoji_manager = new CustomEmojiManager();
        }
        custom_emoji_popover = new CustomEmojiPopover(emoji_manager);
        custom_emoji_popover.emoji_selected.connect((item) => {
            chat_text_view.insert_custom_emoji(item.file_path, item.pack_name, item.name);
            custom_emoji_popover.popdown();
            do_focus();
        });
        custom_emoji_popover.closed.connect(do_focus);
        sticker_button.set_popover(custom_emoji_popover);

        file_button.tooltip_text = Util.string_if_tooltips_active("傳送檔案");
        image_button.tooltip_text = Util.string_if_tooltips_active("插入圖片（支援多選建立相簿）");

        Dino.Application? app = GLib.Application.get_default() as Dino.Application;
        if (app != null && app.settings != null) {
            app_settings = app.settings;
            theme_notify_id = app_settings.notify["ui-classic-3d"].connect(refresh_toolbar_icons);
        }
        refresh_toolbar_icons();

        Util.force_css(frame, "* { border-radius: 3px; }");

        return this;
    }

    ~View() {
        if (app_settings != null && theme_notify_id != 0) {
            app_settings.disconnect(theme_notify_id);
            theme_notify_id = 0;
        }
    }

    public void refresh_toolbar_icons() {
        LingoTheme.apply_pidgin_icon(file_button_icon, "toolbar", "send-file", "mail-attachment-symbolic", 16);
        LingoTheme.apply_pidgin_icon(image_button_icon, "toolbar", "insert-image", "insert-image-symbolic", 16);
        LingoTheme.apply_pidgin_icon(emoji_button_icon, "toolbar", "emote-select", "emoji-people-symbolic", 16);
        LingoTheme.apply_pidgin_icon(attention_button_icon, "toolbar", "get-attention", "dialog-warning-symbolic", 16);
    }

    public void set_file_upload_active(bool active) {
        file_button.visible = active;
        image_button.visible = active;
        sticker_button.visible = active;
        file_separator.visible = active;
    }

    public void initialize_for_conversation(Conversation conversation) {
        if (this.conversation != null) entry_cache[this.conversation] = chat_text_view.extract_segments(true);
        this.conversation = conversation;

        chat_text_view.text_view.buffer.text = "";
        if (entry_cache.has_key(conversation)) {
            chat_text_view.import_draft(entry_cache[conversation]);
        }

        attention_button.visible = (conversation.type_ != Conversation.Type.GROUPCHAT);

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
