using Gee;
using Dino.Entities;
using Xmpp;

namespace Dino.Plugins.NotificationSound {

public class Plugin : RootInterface, Object {

    private const int64 LOGIN_GRACE_US = 12 * 1000000;
    private const int64 BUDDY_DEBOUNCE_US = 5 * 1000000;
    private const int64 MSG_DEBOUNCE_US = 400000;

    private const uint32 SLOT_MESSAGE = 1;
    private const uint32 SLOT_BUDDY_ONLINE = 2;
    private const uint32 SLOT_ATTENTION = 3;
    private const uint32 SLOT_PREVIEW = 4;

    public Dino.Application app;
    private Canberra.Context? sound_context = null;
    private bool audio_available = false;

    private HashMap<Account, int64?> account_connected_at_us = new HashMap<Account, int64?>(Account.hash_func, Account.equals_func);
    private HashSet<string> online_buddies = new HashSet<string>();
    private HashMap<string, int64?> last_buddy_chime_us = new HashMap<string, int64?>();
    private int64 last_message_chime_us = 0;

    private ulong new_item_sig = 0;
    private ulong conn_state_sig = 0;
    private ulong show_received_sig = 0;
    private ulong offline_pres_sig = 0;
    private ulong attention_sig = 0;
    private ulong preview_sig = 0;

    public void registered(Dino.Application app) {
        this.app = app;

        if (Canberra.Context.create(out sound_context) == Canberra.SUCCESS && sound_context != null) {
            Canberra.Proplist app_props;
            if (Canberra.Proplist.create(out app_props) == Canberra.SUCCESS) {
                app_props.sets(Canberra.PROP_APPLICATION_NAME, "Lingo");
                app_props.sets(Canberra.PROP_APPLICATION_ID, "im.dino.Dino");
                sound_context.change_props_full(app_props);
            }
            audio_available = true;
        } else {
            warning("notification-sound: failed to initialize libcanberra context");
        }

        StreamInteractor si = app.stream_interactor;
        ConnectionManager cm = si.connection_manager;
        int64 now_us = GLib.get_monotonic_time();
        foreach (Account acc in cm.get_managed_accounts()) {
            if (cm.get_state(acc) == ConnectionManager.ConnectionState.CONNECTED) {
                account_connected_at_us[acc] = now_us;
            }
        }

        conn_state_sig = cm.connection_state_changed.connect(on_connection_state_changed);
        new_item_sig = si.get_module(ContentItemStore.IDENTITY).new_item.connect(on_new_content_item);
        show_received_sig = si.get_module(PresenceManager.IDENTITY).show_received.connect(on_show_received);
        offline_pres_sig = si.get_module(PresenceManager.IDENTITY).received_offline_presence.connect(on_received_offline);
        attention_sig = si.get_module(CounterpartInteractionManager.IDENTITY).received_attention.connect(on_attention_received);
        preview_sig = si.get_module(NotificationEvents.IDENTITY).preview_sound_requested.connect(on_preview_requested);
    }

    public void shutdown() {
        if (app == null) return;
        StreamInteractor si = app.stream_interactor;
        if (conn_state_sig != 0) si.connection_manager.disconnect(conn_state_sig);
        if (new_item_sig != 0) si.get_module(ContentItemStore.IDENTITY).disconnect(new_item_sig);
        if (show_received_sig != 0) si.get_module(PresenceManager.IDENTITY).disconnect(show_received_sig);
        if (offline_pres_sig != 0) si.get_module(PresenceManager.IDENTITY).disconnect(offline_pres_sig);
        if (attention_sig != 0) si.get_module(CounterpartInteractionManager.IDENTITY).disconnect(attention_sig);
        if (preview_sig != 0) si.get_module(NotificationEvents.IDENTITY).disconnect(preview_sig);

        conn_state_sig = 0;
        new_item_sig = 0;
        show_received_sig = 0;
        offline_pres_sig = 0;
        attention_sig = 0;
        preview_sig = 0;
    }

    private void on_connection_state_changed(Account account, ConnectionManager.ConnectionState state) {
        if (state == ConnectionManager.ConnectionState.CONNECTED) {
            account_connected_at_us[account] = GLib.get_monotonic_time();
        } else if (state == ConnectionManager.ConnectionState.DISCONNECTED) {
            account_connected_at_us.unset(account);
            string prefix = @"$(account.id)|";
            var to_remove = new ArrayList<string>();
            foreach (string key in online_buddies) {
                if (key.has_prefix(prefix)) to_remove.add(key);
            }
            foreach (string key in to_remove) {
                online_buddies.remove(key);
                last_buddy_chime_us.unset(key);
            }
        }
    }

    private void on_new_content_item(ContentItem item, Conversation conversation) {
        if (app.settings.mute_sounds || !app.settings.sound_new_message) return;

        StreamInteractor si = app.stream_interactor;
        ContentItem? last_item = si.get_module(ContentItemStore.IDENTITY).get_latest(conversation);
        if (last_item == null || item.id != last_item.id) return;
        if (item.id == conversation.read_up_to_item) return;

        Conversation.NotifySetting notify = conversation.get_notification_setting(si);
        if (notify == Conversation.NotifySetting.OFF) return;

        switch (item.type_) {
            case MessageItem.TYPE:
                Message msg = ((MessageItem) item).message;
                if (msg.direction == Message.DIRECTION_SENT) return;
                if (notify == Conversation.NotifySetting.HIGHLIGHT) {
                    Jid? nick = si.get_module(MucManager.IDENTITY).get_own_jid(conversation.counterpart, conversation.account);
                    if (nick == null || nick.resourcepart == null) return;
                    bool highlight = Regex.match_simple("\\b" + Regex.escape_string(nick.resourcepart) + "\\b", msg.body, RegexCompileFlags.CASELESS);
                    if (!highlight) return;
                }
                break;
            case FileItem.TYPE:
                FileTransfer ft = ((FileItem) item).file_transfer;
                if (notify == Conversation.NotifySetting.HIGHLIGHT) return;
                if (ft.direction == FileTransfer.DIRECTION_SENT) return;
                break;
            default:
                return;
        }

        if (si.get_module(ChatInteraction.IDENTITY).is_active_focus(conversation) && !app.settings.sound_when_focused) {
            return;
        }

        int64 now_us = GLib.get_monotonic_time();
        if ((now_us - last_message_chime_us) < MSG_DEBOUNCE_US) return;
        last_message_chime_us = now_us;

        play_sound("receive.wav", "message-new-instant", "New Lingo message", SLOT_MESSAGE);
    }

    private void on_show_received(Jid jid, Account account) {
        if (jid.equals_bare(account.bare_jid)) return;

        StreamInteractor si = app.stream_interactor;
        Jid bare = jid.bare_jid;
        if (si.get_module(RosterManager.IDENTITY).get_roster_item(account, bare) == null) {
            return;
        }

        string key = @"$(account.id)|$(bare)";
        bool was_online = online_buddies.contains(key);
        online_buddies.add(key);
        if (was_online) return;

        int64 now_us = GLib.get_monotonic_time();
        int64? connected_us = account_connected_at_us.has_key(account) ? account_connected_at_us[account] : null;
        if (connected_us == null || (now_us - connected_us) < LOGIN_GRACE_US) {
            return;
        }

        if (app.settings.mute_sounds || !app.settings.sound_buddy_online) return;

        int64? prev_chime = last_buddy_chime_us.has_key(key) ? last_buddy_chime_us[key] : null;
        if (prev_chime != null && (now_us - prev_chime) < BUDDY_DEBOUNCE_US) {
            return;
        }
        last_buddy_chime_us[key] = now_us;

        play_sound("login.wav", "service-login", "Buddy online", SLOT_BUDDY_ONLINE);
    }

    private void on_received_offline(Jid jid, Account account) {
        StreamInteractor si = app.stream_interactor;
        Jid bare = jid.bare_jid;
        if (si.get_module(PresenceManager.IDENTITY).get_last_show(bare, account) == null) {
            online_buddies.remove(@"$(account.id)|$(bare)");
        }
    }

    private void on_attention_received(Conversation conversation, Jid from, string? body) {
        if (app.settings.mute_sounds || !app.settings.sound_attention) return;
        play_sound("alert.wav", "bell-window-system", "Attention alert", SLOT_ATTENTION);
    }

    private void on_preview_requested(string event_key) {
        switch (event_key) {
            case "message":
                play_sound("receive.wav", "message-new-instant", "Preview new message sound", SLOT_PREVIEW);
                break;
            case "buddy-online":
                play_sound("login.wav", "service-login", "Preview buddy online sound", SLOT_PREVIEW);
                break;
            case "attention":
                play_sound("alert.wav", "bell-window-system", "Preview attention sound", SLOT_PREVIEW);
                break;
        }
    }

    private void play_sound(string wav_filename, string fallback_event_id, string description, uint32 slot_id) {
        if (!audio_available || sound_context == null) return;

        SearchPathGenerator? spg = app.search_path_generator;
        string? wav_path = (spg != null)
            ? spg.find_sound_file(wav_filename)
            : new SearchPathGenerator(null).find_sound_file(wav_filename);

        if (wav_path != null) {
            Canberra.Proplist props;
            if (Canberra.Proplist.create(out props) == Canberra.SUCCESS) {
                props.sets(Canberra.PROP_MEDIA_FILENAME, wav_path);
                props.sets(Canberra.PROP_MEDIA_ROLE, "event");
                props.sets(Canberra.PROP_EVENT_DESCRIPTION, description);
                if (sound_context.play_full(slot_id, props) == Canberra.SUCCESS) {
                    return;
                }
            }
        }

        Canberra.Proplist fallback_props;
        if (Canberra.Proplist.create(out fallback_props) == Canberra.SUCCESS) {
            fallback_props.sets(Canberra.PROP_EVENT_ID, fallback_event_id);
            fallback_props.sets(Canberra.PROP_MEDIA_ROLE, "event");
            fallback_props.sets(Canberra.PROP_EVENT_DESCRIPTION, description);
            sound_context.play_full(slot_id, fallback_props);
        }
    }
}

}
