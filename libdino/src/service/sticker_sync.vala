using Gee;
using Gdk;
using Xmpp;
using Xmpp.Xep;
using Dino.Entities;

namespace Dino {

public class StickerSyncManager : StreamInteractionModule, Object {
    public static ModuleIdentity<StickerSyncManager> IDENTITY = new ModuleIdentity<StickerSyncManager>("sticker_sync");
    public string id { get { return IDENTITY.id; } }

    public const int64 MAX_EMOJI_FILE_SIZE = 5 * 1024 * 1024;
    public const uint PROBE_TIMEOUT_MS = 1200;

    private StreamInteractor stream_interactor;
    private Database db;
    private Dino.Entities.Settings settings;

    public static void start(StreamInteractor stream_interactor, Database db, Dino.Entities.Settings settings) {
        StickerSyncManager m = new StickerSyncManager(stream_interactor, db, settings);
        stream_interactor.add_module(m);
    }

    private StickerSyncManager(StreamInteractor stream_interactor, Database db, Dino.Entities.Settings settings) {
        this.stream_interactor = stream_interactor;
        this.db = db;
        this.settings = settings;

        stream_interactor.account_added.connect(on_account_added);
        stream_interactor.get_module(MessageProcessor.IDENTITY).build_message_stanza.connect(on_build_message_stanza);
        stream_interactor.get_module(MessageProcessor.IDENTITY).received_pipeline.connect(new ReceivedMessageListener(this));
    }

    private void on_account_added(Account account) {
        var ref_mod = stream_interactor.module_manager.get_module(account, Xep.LingoStickerRef.Module.IDENTITY);
        if (ref_mod != null) {
            ref_mod.local_check_handler = (pack, filename) => {
                return resolve_local_emoji(pack, filename) != null;
            };
        }
    }

    private void on_build_message_stanza(Entities.Message message, Xmpp.MessageStanza message_stanza, Conversation conversation) {
        if (message.encryption != Encryption.NONE) return;
        string pack, filename;
        if (Xep.LingoStickerRef.parse_sticker_ref_uri(message.body, out pack, out filename)) {
            Xep.LingoStickerRef.set_sticker_ref(message_stanza, pack, filename);
            Xep.Stickers.set_sticker(message_stanza, pack);
            Xep.MessageProcessingHints.set_message_hint(message_stanza, Xep.MessageProcessingHints.HINT_STORE);
        }
    }

    private static bool is_supported_image_filename(string filename) {
        string lower = filename.down();
        return lower.has_suffix(".png") ||
               lower.has_suffix(".webp") ||
               lower.has_suffix(".jpg") ||
               lower.has_suffix(".jpeg") ||
               lower.has_suffix(".gif");
    }

    public static string strip_sticker_prefix(string raw_filename) {
        string name = Path.get_basename(raw_filename);
        if (name.has_prefix("sticker_")) {
            return name.substring("sticker_".length);
        }
        return name;
    }

    public string get_effective_emoji_dir() {
        string custom = settings.custom_emoji_dir.strip();
        if (custom.length > 0) {
            return custom;
        }
        return Path.build_filename(Dino.get_storage_dir(), "custom_emojis");
    }

    private string? find_file_in_dir(string dir_path, string filename) {
        if (!FileUtils.test(dir_path, FileTest.IS_DIR)) {
            return null;
        }

        string direct_path = Path.build_filename(dir_path, filename);
        if (is_valid_emoji_file(direct_path)) {
            return direct_path;
        }

        string target_down = filename.down();
        try {
            Dir? dir = Dir.open(dir_path, 0);
            if (dir == null) return null;
            string? entry;
            while ((entry = dir.read_name()) != null) {
                if (entry.has_prefix(".")) continue;
                if (entry.down() == target_down) {
                    string full = Path.build_filename(dir_path, entry);
                    if (is_valid_emoji_file(full)) {
                        return full;
                    }
                }
            }
        } catch (FileError e) {
            return null;
        }
        return null;
    }

    private static bool is_valid_emoji_file(string path) {
        if (!FileUtils.test(path, FileTest.IS_REGULAR)) return false;
        try {
            FileInfo info = File.new_for_path(path).query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE, null);
            int64 sz = info.get_size();
            return sz > 0 && sz <= MAX_EMOJI_FILE_SIZE;
        } catch (Error e) {
            return false;
        }
    }

    public string? resolve_local_emoji(string? pack, string? raw_filename) {
        if (raw_filename == null) return null;
        string filename = strip_sticker_prefix(raw_filename.strip());
        if (!Xep.LingoStickerRef.is_safe_segment(filename, false)) return null;
        if (!is_supported_image_filename(filename)) return null;

        string root = get_effective_emoji_dir();
        if (!FileUtils.test(root, FileTest.IS_DIR)) return null;

        string p = (pack ?? "").strip();
        var candidates = new ArrayList<string>();
        if (p == "" || p == "預設" || p == "default" || p == "custom") {
            string default_sub = Path.build_filename(root, "預設");
            if (FileUtils.test(default_sub, FileTest.IS_DIR)) {
                candidates.add(default_sub);
            }
            candidates.add(root);
        } else if (Xep.LingoStickerRef.is_safe_segment(p, false)) {
            candidates.add(Path.build_filename(root, p));
        } else {
            return null;
        }

        foreach (string dir in candidates) {
            string? matched = find_file_in_dir(dir, filename);
            if (matched != null) {
                return matched;
            }
        }
        return null;
    }

    public bool populate_file_transfer_from_local_path(FileTransfer ft, string local_path, string? pack, string orig_filename) {
        if (!is_valid_emoji_file(local_path)) return false;

        string clean_name = strip_sticker_prefix(orig_filename.strip());
        if (!Xep.LingoStickerRef.is_safe_segment(clean_name, false)) return false;
        string stored_name = "sticker_" + clean_name;

        try {
            DirUtils.create_with_parents(FileManager.get_storage_dir(), 0700);
            string dest_name = Random.next_int().to_string("%x") + "_" + stored_name;
            File src_file = File.new_for_path(local_path);
            File dest_file = File.new_for_path(Path.build_filename(FileManager.get_storage_dir(), dest_name));
            src_file.copy(dest_file, FileCopyFlags.OVERWRITE, null, null);

            FileInfo info = dest_file.query_info(
                FileAttribute.STANDARD_SIZE + "," + FileAttribute.STANDARD_CONTENT_TYPE,
                FileQueryInfoFlags.NONE,
                null
            );

            ft.is_sticker_flag = true;
            ft.sticker_pack = (pack != null && pack.strip().length > 0) ? pack.strip() : "預設";
            ft.file_name = stored_name;
            ft.server_file_name = stored_name;
            ft.path = dest_name;
            ft.size = info.get_size();
            ft.mime_type = info.get_content_type();

            int w = -1, h = -1;
            if (Gdk.Pixbuf.get_file_info(local_path, out w, out h) != null) {
                ft.width = w;
                ft.height = h;
            }
            ft.state = FileTransfer.State.COMPLETE;
            return true;
        } catch (Error e) {
            warning("StickerSyncManager: failed to materialize local emoji %s: %s", local_path, e.message);
            return false;
        }
    }

    public bool try_fulfill_file_transfer_locally(FileTransfer ft, string? pack, string? raw_filename) {
        if (raw_filename == null) return false;
        string? local_path = resolve_local_emoji(pack, raw_filename);
        if (local_path == null) return false;
        string clean_name = strip_sticker_prefix(raw_filename.strip());
        return populate_file_transfer_from_local_path(ft, local_path, pack, clean_name);
    }

    public async bool try_send_sticker_by_ref(File file, Conversation conversation, string? sticker_pack) {
        // Only use 2-way IQ probe for 1-on-1 chats with exactly 1 online device supporting LingoStickerRef
        if (conversation.type_ != Conversation.Type.CHAT) return false;

        XmppStream? stream = stream_interactor.get_stream(conversation.account);
        if (stream == null) return false;

        Gee.List<Jid>? full_jids = stream_interactor.get_module(PresenceManager.IDENTITY).get_full_jids(conversation.counterpart, conversation.account);
        if (full_jids == null || full_jids.size != 1) return false;

        Jid target_full_jid = full_jids[0];
        bool supported = yield stream_interactor.get_module(EntityInfo.IDENTITY).has_feature(conversation.account, target_full_jid, Xep.LingoStickerRef.NS_URI);
        if (!supported) return false;

        var ref_mod = stream.get_module(Xep.LingoStickerRef.Module.IDENTITY);
        if (ref_mod == null) return false;

        string? local_path = file.get_path();
        if (local_path == null) return false;

        string norm_pack = (sticker_pack != null && sticker_pack.strip().length > 0) ? sticker_pack.strip() : "預設";
        string orig_filename = strip_sticker_prefix(file.get_basename());
        if (!Xep.LingoStickerRef.is_safe_segment(norm_pack, true) || !Xep.LingoStickerRef.is_safe_segment(orig_filename, false)) {
            return false;
        }

        bool hit = yield ref_mod.probe_remote(stream, target_full_jid, norm_pack, orig_filename, PROBE_TIMEOUT_MS);
        if (!hit) return false;

        string ref_uri = Xep.LingoStickerRef.build_sticker_ref_uri(norm_pack, orig_filename);
        Entities.Message msg = stream_interactor.get_module(MessageProcessor.IDENTITY).create_out_message(ref_uri, conversation);

        FileTransfer ft = new FileTransfer();
        ft.account = conversation.account;
        ft.counterpart = conversation.counterpart;
        ft.ourpart = conversation.account.full_jid;
        ft.direction = FileTransfer.DIRECTION_SENT;
        ft.time = msg.time;
        ft.local_time = msg.local_time;
        ft.encryption = conversation.encryption;
        ft.provider = FileManager.HTTP_PROVIDER_ID;
        ft.info = msg.id.to_string();

        if (!populate_file_transfer_from_local_path(ft, local_path, norm_pack, orig_filename)) {
            return false;
        }

        stream_interactor.get_module(FileTransferStorage.IDENTITY).add_file(ft);
        conversation.last_active = ft.time;
        stream_interactor.get_module(FileManager.IDENTITY).received_file(ft, conversation);
        stream_interactor.get_module(MessageProcessor.IDENTITY).send_xmpp_message(msg, conversation);
        return true;
    }

    private class ReceivedMessageListener : MessageListener {
        public string[] after_actions_const = new string[]{ "STORE" };
        public override string action_group { get { return "MESSAGE_REINTERPRETING"; } }
        public override string[] after_actions { get { return after_actions_const; } }

        private StickerSyncManager outer;

        public ReceivedMessageListener(StickerSyncManager outer) {
            this.outer = outer;
        }

        public override async bool run(Entities.Message message, Xmpp.MessageStanza stanza, Conversation conversation) {
            string pack, filename;
            bool matched = Xep.LingoStickerRef.parse_sticker_ref_uri(message.body, out pack, out filename);
            if (!matched) {
                matched = Xep.LingoStickerRef.get_sticker_ref(stanza, out pack, out filename);
            }
            if (!matched) return false;

            var ft_store = outer.stream_interactor.get_module(FileTransferStorage.IDENTITY);
            if (ft_store.get_file_by_message_id(message.id, conversation) != null) {
                return true;
            }

            string? local_path = outer.resolve_local_emoji(pack, filename);
            if (local_path != null) {
                FileTransfer ft = new FileTransfer();
                ft.account = message.account;
                ft.counterpart = message.counterpart;
                ft.ourpart = message.ourpart;
                ft.direction = message.direction;
                ft.time = message.time;
                ft.local_time = message.local_time;
                ft.encryption = message.encryption;
                ft.provider = FileManager.HTTP_PROVIDER_ID;
                ft.info = message.id.to_string();

                if (outer.populate_file_transfer_from_local_path(ft, local_path, pack, filename)) {
                    ft_store.add_file(ft);
                    conversation.last_active = ft.time;
                    outer.stream_interactor.get_module(FileManager.IDENTITY).received_file(ft, conversation);
                    return true;
                }
            }

            string display_pack = (pack.strip().length > 0) ? pack.strip() : "預設";
            message.body = @"[表情: $display_pack/$filename]";
            return false;
        }
    }
}

}
