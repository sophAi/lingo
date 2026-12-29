using Gee;

using Xmpp;
using Xmpp.Xep;
using Dino.Entities;
using Qlite;

namespace Dino {

public class MessageRetraction : StreamInteractionModule, Object {
    public static ModuleIdentity<MessageRetraction> IDENTITY = new ModuleIdentity<MessageRetraction>("message_retraction");
    public string id { get { return IDENTITY.id; } }

    public signal void item_retracted(Conversation conversation, int content_item_id, string? log_entry_key, DateTime? item_time, string? file_name);

    private const int MAX_PENDING_KEYS = 200;

    private class PendingRetraction {
        public Conversation conversation;
        public Jid from_jid;
        public Message retract_msg;
    }

    private StreamInteractor stream_interactor;
    private Database db;
    private HashMap<string, Gee.List<PendingRetraction>> pending_retractions = new HashMap<string, Gee.List<PendingRetraction>>();

    public static void start(StreamInteractor stream_interactor, Database db) {
        MessageRetraction m = new MessageRetraction(stream_interactor, db);
        stream_interactor.add_module(m);
    }

    private MessageRetraction(StreamInteractor stream_interactor, Database db) {
        this.stream_interactor = stream_interactor;
        this.db = db;

        stream_interactor.account_added.connect(on_account_added);
        stream_interactor.get_module(ContentItemStore.IDENTITY).new_item.connect(on_new_item);
    }

    private void on_account_added(Account account) {
        var mod = stream_interactor.module_manager.get_module(account, Xep.MessageRetraction.Module.IDENTITY);
        if (mod != null) {
            mod.received_retraction.connect((stream, from_jid, target_id, stanza) => {
                on_received_retraction.begin(account, from_jid, target_id, stanza);
            });
        }
    }

    public bool can_retract(Conversation conversation, ContentItem content_item) {
        if (content_item is MessageItem) {
            Message msg = ((MessageItem) content_item).message;
            if (msg.direction != Message.DIRECTION_SENT) {
                return false;
            }
        } else if (content_item is FileItem) {
            FileTransfer ft = ((FileItem) content_item).file_transfer;
            if (ft.direction != FileTransfer.DIRECTION_SENT) {
                return false;
            }
            if ((ft.provider != FileManager.HTTP_PROVIDER_ID && ft.provider != FileManager.SFS_PROVIDER_ID) || ft.info == null) {
                return false;
            }
        } else {
            return false;
        }

        string? target_id = stream_interactor.get_module(ContentItemStore.IDENTITY).get_message_id_for_content_item(conversation, content_item);
        return target_id != null && target_id.length > 0;
    }

    public bool retract_item(Conversation conversation, ContentItem content_item) {
        if (!can_retract(conversation, content_item)) {
            return false;
        }

        string? target_id = stream_interactor.get_module(ContentItemStore.IDENTITY).get_message_id_for_content_item(conversation, content_item);
        if (target_id == null || target_id.length == 0) {
            return false;
        }

        XmppStream? stream = stream_interactor.get_stream(conversation.account);
        if (stream != null) {
            string stanza_type = (conversation.type_ == Conversation.Type.GROUPCHAT)
                ? MessageStanza.TYPE_GROUPCHAT
                : MessageStanza.TYPE_CHAT;
            Jid target_jid = (conversation.type_ == Conversation.Type.GROUPCHAT_PM)
                ? conversation.counterpart
                : conversation.counterpart.bare_jid;
            var mod = stream.get_module(Xep.MessageRetraction.Module.IDENTITY);
            if (mod != null) {
                mod.send_retraction(stream, target_jid, stanza_type, target_id);
            }
        }

        return delete_content_item_locally(conversation, content_item);
    }

    private async void on_received_retraction(Account account, Jid from_jid, string target_id, MessageStanza stanza) {
        Message retract_msg = yield stream_interactor.get_module(MessageProcessor.IDENTITY).parse_message_stanza(account, stanza);
        Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_for_message(retract_msg);
        if (conversation == null) {
            return;
        }

        ContentItem? target_item = find_content_item_for_retraction(conversation, target_id);
        if (target_item == null) {
            // Buffer out-of-order retractions (e.g. during MAM sync) until the original item arrives
            if (!pending_retractions.has_key(target_id)) {
                if (pending_retractions.size >= MAX_PENDING_KEYS) {
                    string? first_key = null;
                    foreach (string k in pending_retractions.keys) {
                        first_key = k;
                        break;
                    }
                    if (first_key != null) {
                        pending_retractions.unset(first_key);
                    }
                }
                pending_retractions[target_id] = new ArrayList<PendingRetraction>();
            }
            pending_retractions[target_id].add(new PendingRetraction() {
                conversation = conversation,
                from_jid = from_jid,
                retract_msg = retract_msg
            });
            return;
        }

        apply_incoming_retraction(conversation, target_item, from_jid, retract_msg);
    }

    private void on_new_item(ContentItem item, Conversation conversation) {
        string? target_id = stream_interactor.get_module(ContentItemStore.IDENTITY).get_message_id_for_content_item(conversation, item);
        if (target_id == null) return;

        Gee.List<PendingRetraction>? pending_list = pending_retractions[target_id];
        if (pending_list == null) return;

        PendingRetraction? matched = null;
        foreach (PendingRetraction pending in pending_list) {
            if (pending.conversation.equals(conversation)) {
                matched = pending;
                break;
            }
        }
        if (matched == null) return;

        pending_list.remove(matched);
        if (pending_list.is_empty) {
            pending_retractions.unset(target_id);
        }

        apply_incoming_retraction(conversation, item, matched.from_jid, matched.retract_msg);
    }

    private void apply_incoming_retraction(Conversation conversation, ContentItem target_item, Jid from_jid, Message retract_msg) {
        if (!is_retraction_authorized(conversation, target_item, from_jid, retract_msg)) {
            warning("Ignoring unauthorized message retraction from %s in conversation %s",
                from_jid.to_string(), conversation.counterpart.to_string());
            return;
        }

        delete_content_item_locally(conversation, target_item);
    }

    public ContentItem? find_content_item_for_retraction(Conversation conversation, string target_id) {
        ContentItemStore store = stream_interactor.get_module(ContentItemStore.IDENTITY);
        int ci_id = store.get_content_item_id_for_message_id(conversation, target_id);
        if (ci_id != -1) {
            return store.get_item_by_id(conversation, ci_id);
        }

        // Also match original pre-edit stanza_id if the message was corrected via XEP-0308
        QueryBuilder corr_query = db.message_correction.select()
            .with(db.message_correction.to_stanza_id, "=", target_id);
        int conv_counterpart_id = db.get_jid_id(conversation.counterpart);
        int conv_msg_type = (int) Util.get_message_type_for_conversation(conversation);

        foreach (Row corr_row in corr_query) {
            int msg_id = corr_row[db.message_correction.message_id];
            RowOption msg_row = db.message.select()
                .with(db.message.id, "=", msg_id)
                .with(db.message.account_id, "=", conversation.account.id)
                .with(db.message.counterpart_id, "=", conv_counterpart_id)
                .with(db.message.type_, "=", conv_msg_type)
                .single()
                .row();
            if (!msg_row.is_present()) continue;

            ContentItem? item = store.get_item_by_foreign(conversation, 1, msg_id);
            if (item != null) return item;

            // Check if a file_transfer references this message_id via info
            RowOption ft_row = db.file_transfer.select()
                .with(db.file_transfer.account_id, "=", conversation.account.id)
                .with(db.file_transfer.counterpart_id, "=", conv_counterpart_id)
                .with(db.file_transfer.info, "=", msg_id.to_string())
                .single()
                .row();
            if (ft_row.is_present()) {
                item = store.get_item_by_foreign(conversation, 2, ft_row[db.file_transfer.id]);
                if (item != null) return item;
            }
        }

        return null;
    }

    public bool is_retraction_authorized(Conversation conversation, ContentItem target_item, Jid from_jid, Message retract_msg) {
        Message? orig_msg = null;
        bool orig_direction;

        if (target_item is MessageItem) {
            orig_msg = ((MessageItem) target_item).message;
            orig_direction = orig_msg.direction;
        } else if (target_item is FileItem) {
            FileTransfer ft = ((FileItem) target_item).file_transfer;
            orig_msg = stream_interactor.get_module(ContentItemStore.IDENTITY).get_message_for_content_item(conversation, target_item);
            orig_direction = (orig_msg != null) ? orig_msg.direction : ft.direction;
        } else {
            return false;
        }

        if (conversation.type_ == Conversation.Type.CHAT) {
            if (orig_direction == Message.DIRECTION_SENT) {
                return retract_msg.direction == Message.DIRECTION_SENT &&
                       from_jid.equals_bare(conversation.account.bare_jid);
            } else {
                return retract_msg.direction == Message.DIRECTION_RECEIVED &&
                       from_jid.equals_bare(conversation.counterpart);
            }
        }

        // GROUPCHAT / GROUPCHAT_PM
        if (orig_msg == null) {
            return false;
        }

        if (orig_msg.real_jid != null) {
            Jid? retract_real_jid = stream_interactor.get_module(MucManager.IDENTITY).get_real_jid(from_jid, conversation.account);
            if (retract_real_jid == null && retract_msg.direction == Message.DIRECTION_SENT) {
                retract_real_jid = conversation.account.bare_jid;
            }
            if (retract_real_jid != null) {
                return orig_msg.real_jid.equals_bare(retract_real_jid);
            }
        }

        if (orig_msg.from != null) {
            return orig_msg.from.equals(from_jid);
        }

        return false;
    }

    public bool delete_content_item_locally(Conversation conversation, ContentItem content_item) {
        int ci_id = content_item.id;
        if (ci_id <= 0) {
            return false;
        }

        DateTime? item_time = content_item.time;
        string? log_entry_key = null;
        string? file_name = null;
        string? candidate_file_path = null;
        int? msg_id = null;
        int? ft_id = null;
        int? extra_msg_id = null;

        if (content_item is MessageItem) {
            msg_id = ((MessageItem) content_item).message.id;
            if (msg_id > 0) {
                log_entry_key = @"msg-$(msg_id)";
            }
        } else if (content_item is FileItem) {
            FileTransfer ft = ((FileItem) content_item).file_transfer;
            ft_id = ft.id;
            if (ft_id > 0) {
                log_entry_key = @"file-$(ft_id)";
            }
            file_name = ft.file_name;
            candidate_file_path = ft.path;

            if ((ft.provider == FileManager.HTTP_PROVIDER_ID || ft.provider == FileManager.SFS_PROVIDER_ID) && ft.info != null) {
                int parsed_id = 0;
                if (int.try_parse(ft.info, out parsed_id) && parsed_id > 0) {
                    extra_msg_id = parsed_id;
                }
            }
        } else {
            return false;
        }

        int fallback_read_up_to_item = -1;
        try {
            db.exec("BEGIN TRANSACTION;");
            try {
                db.exec(@"DELETE FROM reaction WHERE content_item_id = $ci_id;");
                db.exec(@"DELETE FROM reply WHERE quoted_message_id = $ci_id;");
                RowOption latest_opt = db.content_item.select({db.content_item.id})
                    .with(db.content_item.conversation_id, "=", conversation.id)
                    .with(db.content_item.hide, "=", false)
                    .with(db.content_item.id, "!=", ci_id)
                    .order_by(db.content_item.time, "DESC")
                    .order_by(db.content_item.id, "DESC")
                    .limit(1)
                    .row();
                if (latest_opt.is_present()) {
                    fallback_read_up_to_item = latest_opt[db.content_item.id];
                }
                db.exec(@"UPDATE conversation SET read_up_to_item = $fallback_read_up_to_item WHERE read_up_to_item = $ci_id;");
                db.exec(@"DELETE FROM content_item WHERE id = $ci_id;");

                if (extra_msg_id != null && extra_msg_id > 0) {
                    int64 ref_count = db.content_item.select()
                        .with(db.content_item.content_type, "=", 1)
                        .with(db.content_item.foreign_id, "=", extra_msg_id)
                        .count();
                    if (ref_count == 0) {
                        msg_id = extra_msg_id;
                    }
                }

                if (msg_id != null && msg_id > 0) {
                    int mid = msg_id;
                    db.exec(@"UPDATE conversation SET read_up_to = NULL WHERE read_up_to = $mid;");
                    db.exec(@"DELETE FROM body_meta WHERE message_id = $mid;");
                    db.exec(@"DELETE FROM message_correction WHERE message_id = $mid;");
                    db.exec(@"DELETE FROM reply WHERE message_id = $mid;");
                    db.exec(@"DELETE FROM real_jid WHERE message_id = $mid;");
                    // _fts_bd_message BEFORE DELETE trigger removes matching FTS4 row in _fts_message automatically
                    db.exec(@"DELETE FROM message WHERE id = $mid;");
                }

                if (ft_id != null && ft_id > 0) {
                    int fid = ft_id;
                    db.exec(@"DELETE FROM file_hashes WHERE id = $fid;");
                    db.exec(@"DELETE FROM file_thumbnails WHERE id = $fid;");
                    db.exec(@"DELETE FROM sfs_sources WHERE file_transfer_id = $fid;");
                    db.exec(@"DELETE FROM file_transfer WHERE id = $fid;");
                }

                db.exec("COMMIT;");
            } catch (Error tx_err) {
                try {
                    db.exec("ROLLBACK;");
                } catch (Error rb_err) {
                    warning("MessageRetraction rollback failed: %s", rb_err.message);
                }
                throw tx_err;
            }
        } catch (Error e) {
            warning("Failed deleting retracted content_item %d: %s", ci_id, e.message);
            return false;
        }

        MessageStorage? msg_storage = stream_interactor.get_module(MessageStorage.IDENTITY);
        if (msg_storage != null) {
            msg_storage.clear_cache();
        }
        FileTransferStorage? ft_storage = stream_interactor.get_module(FileTransferStorage.IDENTITY);
        if (ft_storage != null) {
            ft_storage.clear_cache();
        }

        if (conversation.read_up_to_item == ci_id) {
            conversation.read_up_to_item = fallback_read_up_to_item;
        }
        if (conversation.read_up_to != null && msg_id != null && conversation.read_up_to.id == msg_id) {
            conversation.read_up_to = null;
        }
        ConversationManager? conv_mgr = stream_interactor.get_module(ConversationManager.IDENTITY);
        if (conv_mgr != null) {
            foreach (Conversation active_conv in conv_mgr.get_active_conversations()) {
                if (active_conv.read_up_to_item == ci_id) {
                    active_conv.read_up_to_item = fallback_read_up_to_item;
                }
                if (active_conv.read_up_to != null && msg_id != null && active_conv.read_up_to.id == msg_id) {
                    active_conv.read_up_to = null;
                }
            }
        }

        if (candidate_file_path != null && candidate_file_path.strip() != "") {
            remove_unreferenced_storage_file(candidate_file_path);
        }

        item_retracted(conversation, ci_id, log_entry_key, item_time, file_name);
        return true;
    }

    private void remove_unreferenced_storage_file(string rel_or_abs) {
        int64 use_count = db.file_transfer.select()
            .with(db.file_transfer.path, "=", rel_or_abs)
            .count();
        if (use_count > 0) return;

        string files_dir = FileManager.get_storage_dir();
        string? canonical_files_dir = canonicalize_path(files_dir);
        string candidate = Path.is_absolute(rel_or_abs) ? rel_or_abs : Path.build_filename(files_dir, rel_or_abs);

        if (!FileUtils.test(candidate, FileTest.IS_REGULAR) || FileUtils.test(candidate, FileTest.IS_SYMLINK)) {
            return;
        }

        string? canonical_target = canonicalize_path(candidate);
        if (canonical_files_dir != null && canonical_target != null &&
                canonical_target.has_prefix(canonical_files_dir + "/")) {
            if (FileUtils.unlink(canonical_target) != 0) {
                warning("Failed unlinking retracted attachment %s", canonical_target);
            }
        }
    }

    private static string? canonicalize_path(string path) {
        return File.new_for_path(path).resolve_relative_path("").get_path();
    }
}

}
