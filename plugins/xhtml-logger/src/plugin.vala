using Dino.Entities;

namespace Dino.Plugins.XhtmlLogger {

public class Plugin : RootInterface, Object {
    public Dino.Application app;
    private XhtmlLogWriter writer;
    private ulong new_item_handler_id = 0;

    public void registered(Dino.Application app) {
        this.app = app;
        this.writer = new XhtmlLogWriter(Path.build_filename(Dino.get_storage_dir(), "logs"));

        var store = app.stream_interactor.get_module(ContentItemStore.IDENTITY);
        if (store != null) {
            new_item_handler_id = store.new_item.connect(on_new_item);
        }
    }

    public void shutdown() {
        var store = app.stream_interactor.get_module(ContentItemStore.IDENTITY);
        if (store != null && new_item_handler_id != 0) {
            store.disconnect(new_item_handler_id);
            new_item_handler_id = 0;
        }
    }

    private void on_new_item(ContentItem item, Conversation conversation) {
        if (item is MessageItem) {
            log_message_item((MessageItem) item, conversation);
        } else if (item is FileItem) {
            log_file_item((FileItem) item, conversation);
        } else if (item is CallItem) {
            log_call_item((CallItem) item, conversation);
        }
    }

    private void log_message_item(MessageItem item, Conversation conversation) {
        Entities.Message msg = item.message;
        if (msg.body == null || msg.body.length == 0) {
            return;
        }
        string account_jid = conversation.account.bare_jid.to_string();
        string peer_jid = conversation.counterpart.bare_jid.to_string();
        string entry_key = msg.id >= 0
            ? @"msg-$(msg.id)"
            : @"msg-$(msg.stanza_id ?? Xmpp.random_uuid())";
        bool sent = (msg.direction == Entities.Message.DIRECTION_SENT);
        string sender = (msg.from != null) ? msg.from.to_string() : account_jid;
        DateTime time = msg.time ?? msg.local_time ?? new DateTime.now_utc();

        writer.log_message(
            account_jid,
            peer_jid,
            entry_key,
            msg.stanza_id,
            sent,
            sender,
            time,
            encryption_label(msg.encryption),
            msg.body
        );
    }

    private void log_file_item(FileItem item, Conversation conversation) {
        FileTransfer ft = item.file_transfer;
        if (ft.state == FileTransfer.State.COMPLETE) {
            write_completed_file(ft, conversation);
            return;
        }

        bool logged = false;
        ulong handler_id = 0;
        handler_id = ft.notify["state"].connect(() => {
            if (!logged && ft.state == FileTransfer.State.COMPLETE) {
                logged = true;
                write_completed_file(ft, conversation);
                if (handler_id != 0) {
                    ft.disconnect(handler_id);
                    handler_id = 0;
                }
            }
        });
    }

    private void write_completed_file(FileTransfer ft, Conversation conversation) {
        string account_jid = conversation.account.bare_jid.to_string();
        string peer_jid = conversation.counterpart.bare_jid.to_string();
        string entry_key = ft.id >= 0
            ? @"file-$(ft.id)"
            : @"file-$(ft.file_sharing_id ?? Xmpp.random_uuid())";
        bool sent = (ft.direction == FileTransfer.DIRECTION_SENT);
        string sender = (ft.from != null) ? ft.from.to_string() : account_jid;
        DateTime time = ft.time ?? ft.local_time ?? new DateTime.now_utc();
        string? local_path = (ft.get_file() != null) ? ft.get_file().get_path() : null;

        writer.log_file(
            account_jid,
            peer_jid,
            entry_key,
            sent,
            sender,
            time,
            encryption_label(ft.encryption),
            ft.file_name ?? "attachment",
            ft.mime_type,
            ft.size,
            local_path
        );
    }

    private void log_call_item(CallItem item, Conversation conversation) {
        Call call = item.call;
        string account_jid = conversation.account.bare_jid.to_string();
        string peer_jid = conversation.counterpart.bare_jid.to_string();
        string entry_key = call.id >= 0 ? @"call-$(call.id)" : @"call-$(item.id)";
        bool outgoing = (call.direction == Call.DIRECTION_OUTGOING);
        string proposer = (call.proposer != null) ? call.proposer.to_string() : account_jid;
        DateTime time = call.time ?? call.local_time ?? new DateTime.now_utc();

        writer.log_call(
            account_jid,
            peer_jid,
            entry_key,
            outgoing,
            proposer,
            time,
            encryption_label(call.encryption)
        );
    }

    private static string encryption_label(Encryption enc) {
        switch (enc) {
            case Encryption.OMEMO:
                return "OMEMO";
            case Encryption.PGP:
                return "OpenPGP";
            case Encryption.DTLS_SRTP:
                return "DTLS-SRTP";
            case Encryption.SRTP:
                return "SRTP";
            case Encryption.NONE:
                return "Plaintext";
            default:
                return "Unknown";
        }
    }
}

}
