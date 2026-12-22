using Dino.Entities;
using Gtk;

namespace Dino.Ui {
    public Plugins.MessageAction get_reaction_action(ContentItem content_item, Conversation conversation, StreamInteractor stream_interactor) {
        Plugins.MessageAction action = new Plugins.MessageAction();
        action.name = "reaction";
        action.icon_name = "dino-emoticon-add-symbolic";
        action.tooltip = _("Add reaction");

        action.callback = (variant) => {
            string emoji = variant.get_string();
            stream_interactor.get_module(Reactions.IDENTITY).add_reaction(conversation, content_item, emoji);
        };

        // Disable the button if reaction aren't possible.
        bool supports_reactions = stream_interactor.get_module(Reactions.IDENTITY).conversation_supports_reactions(conversation);
        string? message_id = stream_interactor.get_module(ContentItemStore.IDENTITY).get_message_id_for_content_item(conversation, content_item);

        if (!supports_reactions) {
            action.tooltip = _("This conversation does not support reactions.");
            action.sensitive = false;
        } else if (message_id == null) {
            action.tooltip = "This message does not support reactions.";
            action.sensitive = false;
        }
        return action;
    }

    public Plugins.MessageAction get_reply_action(ContentItem content_item, Conversation conversation, StreamInteractor stream_interactor) {
        Plugins.MessageAction action = new Plugins.MessageAction();
        action.name = "reply";
        action.icon_name = "mail-reply-sender-symbolic";
        action.tooltip = _("Reply");
        action.callback = () => {
            GLib.Application.get_default().activate_action("quote", new GLib.Variant.tuple(new GLib.Variant[] { new GLib.Variant.int32(conversation.id), new GLib.Variant.int32(content_item.id) }));
        };

        // Disable the button if replies aren't possible.
        string? message_id = stream_interactor.get_module(ContentItemStore.IDENTITY).get_message_id_for_content_item(conversation, content_item);
        if (message_id == null) {
            action.sensitive = false;
            if (conversation.type_.is_muc_semantic()) {
                action.tooltip = _("This conversation does not support replies.");
            } else {
                action.tooltip = "This message does not support replies.";
            }
        }
        return action;
    }

    public Plugins.MessageAction? get_retract_action(ContentItem content_item, Conversation conversation, StreamInteractor stream_interactor) {
        MessageRetraction? retraction = stream_interactor.get_module(MessageRetraction.IDENTITY);
        if (retraction == null || !retraction.can_retract(conversation, content_item)) {
            return null;
        }

        Plugins.MessageAction action = new Plugins.MessageAction();
        action.name = "retract";
        action.icon_name = "edit-undo-symbolic";
        action.tooltip = (content_item is FileItem) ? "收回檔案" : "收回訊息";
        action.callback = () => {
            Gtk.Window? parent = (GLib.Application.get_default() as Gtk.Application)?.active_window;
            string heading = (content_item is FileItem) ? "確定要收回這個檔案？" : "確定要收回這則訊息？";
            string body = "收回後將從本機對話紀錄與 XHTML 記錄中移除，並通知對方客戶端（若對方支援 XEP-0424）一併收回。";

            var dialog = new Adw.MessageDialog(parent, heading, body);
            dialog.add_response("cancel", "取消");
            dialog.add_response("retract", "收回");
            dialog.set_response_appearance("retract", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.set_default_response("cancel");
            dialog.set_close_response("cancel");
            dialog.response.connect((resp) => {
                if (resp == "retract") {
                    Idle.add_full(Priority.DEFAULT, () => {
                        retraction.retract_item(conversation, content_item);
                        return Source.REMOVE;
                    });
                }
            });
            dialog.present();
        };
        return action;
    }
}