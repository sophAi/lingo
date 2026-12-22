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
    private const uint32 SLOT_CALL_INCOMING = 5;
    private const uint32 SLOT_CALL_OUTGOING = 6;
    private const uint32 SLOT_CALL_BUSY = 7;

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
    private ulong call_incoming_sig = 0;
    private ulong call_outgoing_sig = 0;
    private ulong call_terminated_sig = 0;
    private ulong mute_sounds_sig = 0;
    private ulong call_ringtone_sig = 0;

    private Call? incoming_ring_call = null;
    private CallState? incoming_ring_state = null;
    private uint incoming_ring_timer_id = 0;
    private ulong incoming_state_sig = 0;
    private ulong incoming_term_sig = 0;

    private Call? outgoing_ring_call = null;
    private CallState? outgoing_ring_state = null;
    private uint outgoing_ring_timer_id = 0;
    private ulong outgoing_state_sig = 0;
    private ulong outgoing_term_sig = 0;
    private bool outgoing_busy_played = false;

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
        Calls calls_mod = si.get_module(Calls.IDENTITY);
        call_incoming_sig = calls_mod.call_incoming.connect(on_call_incoming);
        call_outgoing_sig = calls_mod.call_outgoing.connect(on_call_outgoing);
        call_terminated_sig = calls_mod.call_terminated.connect(on_call_terminated);
        mute_sounds_sig = app.settings.notify["mute-sounds"].connect(() => {
            if (app.settings.mute_sounds) {
                stop_incoming_ring();
                stop_outgoing_ring();
            }
        });
        call_ringtone_sig = app.settings.notify["sound-call-ringtone"].connect(() => {
            if (!app.settings.sound_call_ringtone) {
                stop_incoming_ring();
                stop_outgoing_ring();
            }
        });
    }

    public void shutdown() {
        stop_incoming_ring();
        stop_outgoing_ring();
        if (audio_available && sound_context != null) {
            sound_context.cancel(SLOT_CALL_BUSY);
        }
        if (app == null) return;
        StreamInteractor si = app.stream_interactor;
        if (conn_state_sig != 0) si.connection_manager.disconnect(conn_state_sig);
        if (new_item_sig != 0) si.get_module(ContentItemStore.IDENTITY).disconnect(new_item_sig);
        if (show_received_sig != 0) si.get_module(PresenceManager.IDENTITY).disconnect(show_received_sig);
        if (offline_pres_sig != 0) si.get_module(PresenceManager.IDENTITY).disconnect(offline_pres_sig);
        if (attention_sig != 0) si.get_module(CounterpartInteractionManager.IDENTITY).disconnect(attention_sig);
        if (preview_sig != 0) si.get_module(NotificationEvents.IDENTITY).disconnect(preview_sig);
        Calls calls_mod = si.get_module(Calls.IDENTITY);
        if (call_incoming_sig != 0) calls_mod.disconnect(call_incoming_sig);
        if (call_outgoing_sig != 0) calls_mod.disconnect(call_outgoing_sig);
        if (call_terminated_sig != 0) calls_mod.disconnect(call_terminated_sig);
        if (mute_sounds_sig != 0 && SignalHandler.is_connected(app.settings, mute_sounds_sig)) {
            app.settings.disconnect(mute_sounds_sig);
        }
        if (call_ringtone_sig != 0 && SignalHandler.is_connected(app.settings, call_ringtone_sig)) {
            app.settings.disconnect(call_ringtone_sig);
        }

        conn_state_sig = 0;
        new_item_sig = 0;
        show_received_sig = 0;
        offline_pres_sig = 0;
        attention_sig = 0;
        preview_sig = 0;
        call_incoming_sig = 0;
        call_outgoing_sig = 0;
        call_terminated_sig = 0;
        mute_sounds_sig = 0;
        call_ringtone_sig = 0;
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

    private void on_call_incoming(Call call, CallState state, Conversation conversation, bool video, bool multiparty) {
        stop_incoming_ring();
        if (app.settings.mute_sounds || !app.settings.sound_call_ringtone || call.state != Call.State.RINGING) {
            return;
        }
        incoming_ring_call = call;
        incoming_ring_state = state;
        play_call_sound("phone-incoming-call.oga", "phone-incoming-call", "Incoming call ringtone", SLOT_CALL_INCOMING);

        incoming_ring_timer_id = Timeout.add(2800, () => {
            if (app.settings.mute_sounds || !app.settings.sound_call_ringtone || incoming_ring_call == null || incoming_ring_call.state != Call.State.RINGING) {
                incoming_ring_timer_id = 0;
                stop_incoming_ring();
                return Source.REMOVE;
            }
            play_call_sound("phone-incoming-call.oga", "phone-incoming-call", "Incoming call ringtone", SLOT_CALL_INCOMING);
            return Source.CONTINUE;
        });

        incoming_state_sig = call.notify["state"].connect(() => {
            if (incoming_ring_call != null && incoming_ring_call.state != Call.State.RINGING) {
                stop_incoming_ring();
            }
        });
        incoming_term_sig = state.terminated.connect((who, reason_name, reason_text) => {
            stop_incoming_ring();
        });
    }

    private void on_call_outgoing(Call call, CallState state, Conversation conversation) {
        stop_outgoing_ring();
        outgoing_busy_played = false;
        if (app.settings.mute_sounds || !app.settings.sound_call_ringtone || call.state != Call.State.RINGING) {
            return;
        }
        outgoing_ring_call = call;
        outgoing_ring_state = state;
        play_call_sound("phone-outgoing-calling.oga", "phone-outgoing-calling", "Outgoing call ringback", SLOT_CALL_OUTGOING);

        outgoing_ring_timer_id = Timeout.add(3000, () => {
            if (app.settings.mute_sounds || !app.settings.sound_call_ringtone || outgoing_ring_call == null || outgoing_ring_call.state != Call.State.RINGING) {
                outgoing_ring_timer_id = 0;
                stop_outgoing_ring();
                return Source.REMOVE;
            }
            play_call_sound("phone-outgoing-calling.oga", "phone-outgoing-calling", "Outgoing call ringback", SLOT_CALL_OUTGOING);
            return Source.CONTINUE;
        });

        outgoing_state_sig = call.notify["state"].connect(() => {
            if (outgoing_ring_call != null && outgoing_ring_call.state != Call.State.RINGING) {
                bool declined = (outgoing_ring_call.state == Call.State.DECLINED || outgoing_ring_call.state == Call.State.FAILED);
                stop_outgoing_ring();
                if (declined) {
                    play_busy_once();
                }
            }
        });
        outgoing_term_sig = state.terminated.connect((who, reason_name, reason_text) => {
            bool is_busy_or_decline = (reason_name != null && (reason_name.down() == "busy" || reason_name.down() == "decline")) ||
                (outgoing_ring_call != null && outgoing_ring_call.state == Call.State.DECLINED);
            stop_outgoing_ring();
            if (is_busy_or_decline) {
                play_busy_once();
            }
        });
    }

    private void on_call_terminated(Call call, string? reason_name, string? reason_text) {
        if (incoming_ring_call != null && incoming_ring_call.equals(call)) {
            stop_incoming_ring();
        }
        if (outgoing_ring_call != null && outgoing_ring_call.equals(call)) {
            bool is_busy_or_decline = (reason_name != null && (reason_name.down() == "busy" || reason_name.down() == "decline")) ||
                call.state == Call.State.DECLINED;
            stop_outgoing_ring();
            if (is_busy_or_decline) {
                play_busy_once();
            }
        }
    }

    private void play_busy_once() {
        if (outgoing_busy_played || app.settings.mute_sounds || !app.settings.sound_call_ringtone) return;
        outgoing_busy_played = true;
        play_call_sound("phone-outgoing-busy.oga", "phone-outgoing-busy", "Call busy or rejected", SLOT_CALL_BUSY);
    }

    private void stop_incoming_ring() {
        if (incoming_ring_timer_id != 0) {
            Source.remove(incoming_ring_timer_id);
            incoming_ring_timer_id = 0;
        }
        if (incoming_ring_call != null && incoming_state_sig != 0 && SignalHandler.is_connected(incoming_ring_call, incoming_state_sig)) {
            incoming_ring_call.disconnect(incoming_state_sig);
        }
        if (incoming_ring_state != null && incoming_term_sig != 0 && SignalHandler.is_connected(incoming_ring_state, incoming_term_sig)) {
            incoming_ring_state.disconnect(incoming_term_sig);
        }
        incoming_state_sig = 0;
        incoming_term_sig = 0;
        incoming_ring_call = null;
        incoming_ring_state = null;
        if (audio_available && sound_context != null) {
            sound_context.cancel(SLOT_CALL_INCOMING);
        }
    }

    private void stop_outgoing_ring() {
        if (outgoing_ring_timer_id != 0) {
            Source.remove(outgoing_ring_timer_id);
            outgoing_ring_timer_id = 0;
        }
        if (outgoing_ring_call != null && outgoing_state_sig != 0 && SignalHandler.is_connected(outgoing_ring_call, outgoing_state_sig)) {
            outgoing_ring_call.disconnect(outgoing_state_sig);
        }
        if (outgoing_ring_state != null && outgoing_term_sig != 0 && SignalHandler.is_connected(outgoing_ring_state, outgoing_term_sig)) {
            outgoing_ring_state.disconnect(outgoing_term_sig);
        }
        outgoing_state_sig = 0;
        outgoing_term_sig = 0;
        outgoing_ring_call = null;
        outgoing_ring_state = null;
        if (audio_available && sound_context != null) {
            sound_context.cancel(SLOT_CALL_OUTGOING);
        }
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
            case "call-ringtone":
                play_call_sound("phone-incoming-call.oga", "phone-incoming-call", "Preview call ringtone", SLOT_PREVIEW);
                break;
        }
    }

    private void play_call_sound(string filename, string fallback_event_id, string description, uint32 slot_id) {
        if (!audio_available || sound_context == null) return;

        SearchPathGenerator? spg = app.search_path_generator;
        string? sound_path = (spg != null)
            ? spg.find_sound_file(filename, "/usr/share/sounds/freedesktop/stereo", "freedesktop")
            : new SearchPathGenerator(null).find_sound_file(filename, "/usr/share/sounds/freedesktop/stereo", "freedesktop");

        if (sound_path != null) {
            Canberra.Proplist props;
            if (Canberra.Proplist.create(out props) == Canberra.SUCCESS) {
                props.sets(Canberra.PROP_MEDIA_FILENAME, sound_path);
                props.sets(Canberra.PROP_MEDIA_ROLE, "phone");
                props.sets(Canberra.PROP_EVENT_DESCRIPTION, description);
                if (sound_context.play_full(slot_id, props) == Canberra.SUCCESS) {
                    return;
                }
            }
        }

        Canberra.Proplist fallback_props;
        if (Canberra.Proplist.create(out fallback_props) == Canberra.SUCCESS) {
            fallback_props.sets(Canberra.PROP_EVENT_ID, fallback_event_id);
            fallback_props.sets(Canberra.PROP_MEDIA_ROLE, "phone");
            fallback_props.sets(Canberra.PROP_EVENT_DESCRIPTION, description);
            sound_context.play_full(slot_id, fallback_props);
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
