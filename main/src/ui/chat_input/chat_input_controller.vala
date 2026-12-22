using Gee;
using Gdk;
using Gtk;
using Xmpp;

using Xmpp;
using Dino.Entities;

namespace Dino.Ui {
private const string OPEN_CONVERSATION_DETAILS_URI = "x-dino:open-conversation-details";

public class ChatInputController : Object {

    public signal void activate_last_message_correction();
    public signal void file_picker_selected();
    public signal void clipboard_pasted();

    public new string? conversation_display_name { get; set; }
    public string? conversation_topic { get; set; }

    private Conversation? conversation;
    private ChatInput.View chat_input;
    private Label status_description_label;

    private StreamInteractor stream_interactor;
    private Plugins.InputFieldStatus input_field_status;
    private ChatTextViewController chat_text_view_controller;

    private ContentItem? quoted_content_item = null;
    private uint attention_status_timeout_id = 0;
    private ulong received_occupant_role_id = 0;
    private ulong room_info_updated_id = 0;

    public ChatInputController(ChatInput.View chat_input, StreamInteractor stream_interactor) {
        this.chat_input = chat_input;
        this.status_description_label = chat_input.chat_input_status;
        this.stream_interactor = stream_interactor;
        this.chat_text_view_controller = new ChatTextViewController(chat_input.chat_text_view, stream_interactor);

        chat_input.init(stream_interactor);

        reset_input_field_status();

        var text_input_key_events = new EventControllerKey() { name = "dino-text-input-controller-key-events" };
        text_input_key_events.key_pressed.connect(on_text_input_key_press);
        chat_input.chat_text_view.text_view.add_controller(text_input_key_events);

        chat_input.chat_text_view.text_view.paste_clipboard.connect(() => clipboard_pasted());
        chat_input.chat_text_view.text_view.buffer.changed.connect(on_text_input_changed);

        chat_text_view_controller.send_text.connect(send_text);

        chat_input.encryption_widget.encryption_changed.connect(on_encryption_changed);

        chat_input.file_button.clicked.connect(() => file_picker_selected());
        chat_input.attention_button.clicked.connect(() => trigger_attention(null));

        received_occupant_role_id = stream_interactor.get_module(MucManager.IDENTITY).received_occupant_role.connect(update_moderated_input_status);
        room_info_updated_id = stream_interactor.get_module(MucManager.IDENTITY).room_info_updated.connect(update_moderated_input_status);

        status_description_label.activate_link.connect((uri) => {
            if (uri == OPEN_CONVERSATION_DETAILS_URI){
                var conversation_details = ConversationDetails.setup_dialog(conversation, stream_interactor, (Window)chat_input.get_root());
                conversation_details.present();
            }
            return true;
        });
    }

    public void quote_content_item(int content_item_id) {
        if (this.conversation == null) return;
        ContentItem? content_item = stream_interactor.get_module(ContentItemStore.IDENTITY).get_item_by_id(this.conversation, content_item_id);
        if (content_item == null) return;

        quoted_content_item = content_item;
        var quote_model = new Quote.Model.from_content_item(content_item, this.conversation, stream_interactor) { can_abort = true };
        quote_model.aborted.connect(() => {
            quoted_content_item = null;
            chat_input.unset_quoted_message();
        });
        chat_input.set_quoted_message(Quote.get_widget(quote_model));
        chat_input.do_focus();
    }

    public void cleanup() {
        if (stream_interactor != null) {
            if (received_occupant_role_id != 0) {
                stream_interactor.get_module(MucManager.IDENTITY).disconnect(received_occupant_role_id);
                received_occupant_role_id = 0;
            }
            if (room_info_updated_id != 0) {
                stream_interactor.get_module(MucManager.IDENTITY).disconnect(room_info_updated_id);
                room_info_updated_id = 0;
            }
        }
        if (attention_status_timeout_id != 0) {
            Source.remove(attention_status_timeout_id);
            attention_status_timeout_id = 0;
        }
        conversation = null;
        quoted_content_item = null;
    }

    public void set_conversation(Conversation conversation) {
        reset_input_field_status();
        this.quoted_content_item = null;
        chat_input.unset_quoted_message();

        this.conversation = conversation;

        chat_input.encryption_widget.set_conversation(conversation);

        chat_input.initialize_for_conversation(conversation);
        chat_text_view_controller.initialize_for_conversation(conversation);

        update_moderated_input_status(conversation.account);
    }

    public void set_file_upload_active(bool active) {
        chat_input.set_file_upload_active(active);
    }

    private void on_encryption_changed(Encryption encryption) {
        reset_input_field_status();

        if (encryption == Encryption.NONE) return;

        Application app = GLib.Application.get_default() as Application;
        var encryption_entry = app.plugin_registry.encryption_list_entries[encryption];
        if (encryption_entry == null || conversation == null) return;
        Conversation? target_conv = this.conversation;
        encryption_entry.encryption_activated(conversation, (status) => {
            if (this.conversation != null && target_conv != null && this.conversation.equals(target_conv)) {
                set_input_field_status(status);
            }
        });
    }

    private void set_input_field_status(Plugins.InputFieldStatus? status) {
        input_field_status = status;

        chat_input.set_input_state(status.message_type);

        status_description_label.use_markup = status.contains_markup;

        status_description_label.label = status.message;

        chat_input.file_button.sensitive = status.input_state == Plugins.InputFieldStatus.InputState.NORMAL;
    }

    private void reset_input_field_status() {
        set_input_field_status(new Plugins.InputFieldStatus("", Plugins.InputFieldStatus.MessageType.NONE, Plugins.InputFieldStatus.InputState.NORMAL));
    }

    private void send_text() {
        // Don't do anything if we're in a NO_SEND state. Don't clear the chat input, don't send.
        if (input_field_status.input_state == Plugins.InputFieldStatus.InputState.NO_SEND) {
            chat_input.highlight_state_description();
            return;
        }

        var segments = chat_input.chat_text_view.extract_segments(false);
        if (segments.size == 0) return;

        bool has_emoji = false;
        foreach (var seg in segments) {
            if (seg.is_emoji) {
                has_emoji = true;
                break;
            }
        }

        if (has_emoji) {
            Conversation target_conv = conversation;
            int quote_id = quoted_content_item != null ? quoted_content_item.id : 0;

            chat_input.chat_text_view.text_view.buffer.text = "";
            chat_input.unset_quoted_message();
            quoted_content_item = null;

            send_segments_sequentially.begin(target_conv, segments, quote_id);
            return;
        }

        string text = chat_input.chat_text_view.text_view.buffer.text;
        ContentItem? quoted_content_item_bak = quoted_content_item;
        var markups = chat_input.chat_text_view.get_markups();

        // Reset input state. Has do be done before parsing commands, because those directly return.
        chat_input.chat_text_view.text_view.buffer.text = "";
        chat_input.unset_quoted_message();
        quoted_content_item = null;

        if (text.has_prefix("/")) {
            string[] token = text.split(" ", 2);
            switch(token[0]) {
                case "/me":
                    // Just send as is.
                    break;
                case "/say":
                    if (token.length == 1) return;
                    text = token[1];
                    break;
                case "/kick":
                    stream_interactor.get_module(MucManager.IDENTITY).kick(conversation.account, conversation.counterpart, token[1]);
                    return;
                case "/affiliate":
                    if (token.length > 1) {
                        string[] user_role = token[1].split(" ");
                        if (user_role.length >= 2) {
                            string nick = string.joinv(" ", user_role[0:user_role.length - 1]).strip();
                            string role = user_role[user_role.length - 1].strip();
                            stream_interactor.get_module(MucManager.IDENTITY).change_affiliation(conversation.account, conversation.counterpart, nick, role);
                        }
                    }
                    return;
                case "/nick":
                    stream_interactor.get_module(MucManager.IDENTITY).change_nick.begin(conversation, token[1]);
                    return;
                case "/ping":
                    Xmpp.XmppStream? stream = stream_interactor.get_stream(conversation.account);
                    try {
                        stream.get_module(Xmpp.Xep.Ping.Module.IDENTITY).send_ping.begin(stream, conversation.counterpart.with_resource(token[1]));
                    } catch (Xmpp.InvalidJidError e) {
                        warning("Could not ping invalid Jid: %s", e.message);
                    }
                    return;
                case "/topic":
                    stream_interactor.get_module(MucManager.IDENTITY).change_subject(conversation.account, conversation.counterpart, token[1]);
                    return;
                case "/buzz":
                case "/attention":
                    trigger_attention(token.length > 1 ? token[1] : null);
                    return;
                default:
                    if (token[0].has_prefix("//")) {
                        text = text.substring(1);
                    } else {
                        string cmd_name = token[0].substring(1);
                        Dino.Application app = GLib.Application.get_default() as Dino.Application;
                        if (app != null && app.plugin_registry.text_commands.has_key(cmd_name)) {
                            string? new_text = app.plugin_registry.text_commands[cmd_name].handle_command(token[1], conversation);
                            if (new_text == null) return;
                            text = (!)new_text;
                        }
                    }
                    break;
            }
        }

        Dino.send_message(conversation, text, quoted_content_item_bak != null ? quoted_content_item_bak.id : 0, null, markups);
    }

    private async void send_segments_sequentially(Conversation target_conv, Gee.List<ChatInputSegment> segments, int quote_id) {
        int pending_quote_id = quote_id;
        FileManager file_manager = stream_interactor.get_module(FileManager.IDENTITY);
        Dino.Ui.Application? ui_app = GLib.Application.get_default() as Dino.Ui.Application;

        foreach (var seg in segments) {
            if (!seg.is_emoji) {
                Dino.send_message(target_conv, seg.text, pending_quote_id, null, seg.markups);
                pending_quote_id = 0;
                Timeout.add(60, () => {
                    send_segments_sequentially.callback();
                    return Source.REMOVE;
                });
                yield;
            } else if (seg.emoji_file_path != null) {
                if (!FileUtils.test(seg.emoji_file_path, FileTest.IS_REGULAR)) {
                    continue;
                }
                ui_app?.custom_emoji_manager?.record_recent(seg.emoji_file_path);
                File file = File.new_for_path(seg.emoji_file_path);

                StickerSyncManager? sticker_sync = stream_interactor.get_module(StickerSyncManager.IDENTITY);
                if (sticker_sync != null) {
                    bool sent_by_ref = yield sticker_sync.try_send_sticker_by_ref(file, target_conv, seg.emoji_pack_name);
                    if (sent_by_ref) {
                        continue;
                    }
                }

                bool can_upload = yield file_manager.is_upload_available(target_conv);
                if (!can_upload) {
                    status_description_label.use_markup = false;
                    status_description_label.label = "伺服器不支援檔案上傳，無法送出自訂表情";
                    chat_input.highlight_state_description();
                    continue;
                }
                yield file_manager.send_sticker(file, target_conv, seg.emoji_pack_name);
            }
        }
    }

    private void trigger_attention(string? body) {
        if (conversation == null || conversation.type_ == Conversation.Type.GROUPCHAT) return;

        bool sent = stream_interactor.get_module(CounterpartInteractionManager.IDENTITY).send_attention(conversation, body);
        string msg;
        if (sent) {
            string name = Util.get_conversation_display_name(stream_interactor, conversation);
            msg = @"已向 $name 送出「注意！」提示";
        } else if (stream_interactor.get_stream(conversation.account) == null) {
            msg = "尚未連線，無法送出「注意！」";
        } else {
            msg = "請稍候幾秒再送出「注意！」";
        }

        status_description_label.use_markup = false;
        status_description_label.label = msg;
        chat_input.highlight_state_description();

        if (attention_status_timeout_id != 0) {
            Source.remove(attention_status_timeout_id);
        }
        attention_status_timeout_id = Timeout.add_seconds(4, () => {
            if (status_description_label.label == msg) {
                status_description_label.label = "";
            }
            attention_status_timeout_id = 0;
            return false;
        });

        chat_input.do_focus();
    }

    private void on_text_input_changed() {
        if (chat_input.chat_text_view.text_view.buffer.text != "") {
            stream_interactor.get_module(ChatInteraction.IDENTITY).on_message_entered(conversation);
        } else {
            stream_interactor.get_module(ChatInteraction.IDENTITY).on_message_cleared(conversation);
        }
    }

    private void update_moderated_input_status(Account account, Xmpp.Jid? jid = null) {
        if (conversation != null && conversation.type_ == Conversation.Type.GROUPCHAT){
            Xmpp.Jid? own_jid = stream_interactor.get_module(MucManager.IDENTITY).get_own_jid(conversation.counterpart, conversation.account);
            if (own_jid == null) return;
            if (stream_interactor.get_module(MucManager.IDENTITY).is_moderated_room(conversation.account, conversation.counterpart) &&
                    stream_interactor.get_module(MucManager.IDENTITY).get_role(own_jid, conversation.account) == Xmpp.Xep.Muc.Role.VISITOR) {
                string msg_str = _("This conference does not allow you to send messages.") + " <a href=\"" + OPEN_CONVERSATION_DETAILS_URI + "\">" + _("Request permission") + "</a>";
                set_input_field_status(new Plugins.InputFieldStatus(msg_str, Plugins.InputFieldStatus.MessageType.ERROR, Plugins.InputFieldStatus.InputState.NO_SEND, true));
            } else {
                reset_input_field_status();
            }
        }
    }

    private bool on_text_input_key_press(uint keyval, uint keycode, Gdk.ModifierType state) {
        if (keyval == Gdk.Key.Up && chat_input.chat_text_view.text_view.buffer.text == "") {
            activate_last_message_correction();
            return true;
        } else {
            chat_input.do_focus();
        }
        return false;
    }
}

}
