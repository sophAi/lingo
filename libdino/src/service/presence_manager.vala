using Gee;

using Xmpp;
using Dino.Entities;

namespace Dino {

public class SubscriptionRequest : Object {
    public Account account { get; private set; }
    public Jid jid { get; private set; }
    public string? message { get; set; }
    public DateTime received_at { get; private set; }

    public SubscriptionRequest(Account account, Jid jid, string? message = null) {
        this.account = account;
        this.jid = jid.bare_jid;
        this.message = (message != null && message.strip().length > 0) ? message.strip() : null;
        this.received_at = new DateTime.now_local();
    }
}

public class PresenceManager : StreamInteractionModule, Object {
    public static ModuleIdentity<PresenceManager> IDENTITY = new ModuleIdentity<PresenceManager>("presence_manager");
    public string id { get { return IDENTITY.id; } }

    public signal void show_received(Jid jid, Account account);
    public signal void received_offline_presence(Jid jid, Account account);
    public signal void received_subscription_request(Jid jid, Account account);
    public signal void received_subscription_approval(Jid jid, Account account);
    public signal void subscription_requests_changed();
    public signal void own_presence_changed(string show, string? status_message);

    private StreamInteractor stream_interactor;
    private HashMap<Jid, ArrayList<Jid>> resources = new HashMap<Jid, ArrayList<Jid>>(Jid.hash_bare_func, Jid.equals_bare_func);
    private Gee.List<SubscriptionRequest> pending_requests = new ArrayList<SubscriptionRequest>();
    private string own_show = Xmpp.Presence.Stanza.SHOW_ONLINE;
    private string? own_status_message = null;

    public static void start(StreamInteractor stream_interactor) {
        PresenceManager m = new PresenceManager(stream_interactor);
        stream_interactor.add_module(m);
    }

    private PresenceManager(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;
        stream_interactor.account_added.connect(on_account_added);
    }

    public string? get_last_show(Jid jid, Account account) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream == null) return null;

        Xmpp.Presence.Flag? flag = stream.get_flag(Presence.Flag.IDENTITY);
        if (flag == null) return null;

        Xmpp.Presence.Stanza? presence = flag.get_presence(jid);
        if (presence != null) return presence.show;

        Gee.List<Xmpp.Presence.Stanza> presences = flag.get_presences(jid.bare_jid);
        if (presences.size == 0) return null;

        string? best = null;
        int best_rank = 99;
        foreach (Xmpp.Presence.Stanza p in presences) {
            int rank = show_rank(p.show);
            if (rank < best_rank) {
                best_rank = rank;
                best = p.show;
            }
        }
        return best;
    }

    public string? get_last_status_message(Jid jid, Account account) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream == null) return null;

        Xmpp.Presence.Flag? flag = stream.get_flag(Presence.Flag.IDENTITY);
        if (flag == null) return null;

        Xmpp.Presence.Stanza? presence = flag.get_presence(jid);
        if (presence != null && presence.status != null && presence.status.strip().length > 0) {
            return presence.status.strip();
        }

        Gee.List<Xmpp.Presence.Stanza> presences = flag.get_presences(jid.bare_jid);
        foreach (Xmpp.Presence.Stanza p in presences) {
            if (p.status != null && p.status.strip().length > 0) {
                return p.status.strip();
            }
        }
        return null;
    }

    public string get_own_show() {
        return own_show;
    }

    public string? get_own_status_message() {
        return own_status_message;
    }

    public void set_own_presence(string show, string? status_message) {
        own_show = show;
        own_status_message = (status_message != null && status_message.strip().length > 0) ? status_message.strip() : null;

        foreach (Account account in stream_interactor.get_accounts()) {
            XmppStream? stream = stream_interactor.get_stream(account);
            if (stream != null) {
                send_own_presence_on_stream(stream);
            }
        }
        own_presence_changed(own_show, own_status_message);
    }

    private void send_own_presence_on_stream(XmppStream stream) {
        var presence = new Xmpp.Presence.Stanza();
        if (own_show == "offline") {
            presence.type_ = Xmpp.Presence.Stanza.TYPE_UNAVAILABLE;
        } else {
            presence.show = own_show;
            if (own_status_message != null) {
                presence.status = own_status_message;
            }
        }
        stream.get_module(Xmpp.Presence.Module.IDENTITY).send_presence(stream, presence);
    }

    private static int show_rank(string? show) {
        switch (show) {
            case Xmpp.Presence.Stanza.SHOW_CHAT: return 0;
            case Xmpp.Presence.Stanza.SHOW_ONLINE: return 1;
            case Xmpp.Presence.Stanza.SHOW_AWAY: return 2;
            case Xmpp.Presence.Stanza.SHOW_DND: return 3;
            case Xmpp.Presence.Stanza.SHOW_XA: return 4;
            default: return 5;
        }
    }

    public Gee.List<Jid>? get_full_jids(Jid jid, Account account) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) {
            Xmpp.Presence.Flag flag = stream.get_flag(Presence.Flag.IDENTITY);
            if (flag == null) return null;
            return flag.get_resources(jid.bare_jid);
        }
        return null;
    }

    public bool exists_subscription_request(Account account, Jid jid) {
        return get_subscription_request(account, jid) != null;
    }

    public SubscriptionRequest? get_subscription_request(Account account, Jid jid) {
        foreach (SubscriptionRequest req in pending_requests) {
            if (req.account.equals(account) && req.jid.equals_bare(jid)) {
                return req;
            }
        }
        return null;
    }

    public Gee.List<SubscriptionRequest> get_pending_subscription_requests() {
        var copy = new ArrayList<SubscriptionRequest>();
        foreach (SubscriptionRequest req in pending_requests) {
            copy.add(req);
        }
        return copy;
    }

    public int get_pending_subscription_request_count() {
        return pending_requests.size;
    }

    public void request_subscription(Account account, Jid jid, string? status_message = null) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) stream.get_module(Xmpp.Presence.Module.IDENTITY).request_subscription(stream, jid.bare_jid, status_message);
    }

    public void approve_subscription(Account account, Jid jid) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) {
            stream.get_module(Xmpp.Presence.Module.IDENTITY).approve_subscription(stream, jid.bare_jid);
        }
        if (remove_pending_request(account, jid)) {
            subscription_requests_changed();
        }
    }

    public void deny_subscription(Account account, Jid jid) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) {
            stream.get_module(Xmpp.Presence.Module.IDENTITY).deny_subscription(stream, jid.bare_jid);
        }
        if (remove_pending_request(account, jid)) {
            subscription_requests_changed();
        }
    }

    public void approve_and_add_friend(Account account, Jid jid, string? alias = null, string? greeting = null) {
        Jid bare = jid.bare_jid;
        string? clean_alias = (alias != null && alias.strip().length > 0) ? alias.strip() : null;
        RosterManager roster_manager = stream_interactor.get_module(RosterManager.IDENTITY);
        Roster.Item? roster_item = roster_manager.get_roster_item(account, bare);

        if (roster_item == null) {
            roster_manager.add_jid(account, bare, clean_alias);
        } else if (clean_alias != null) {
            roster_manager.set_jid_handle(account, bare, clean_alias);
        }

        approve_subscription(account, bare);

        if (roster_item == null ||
                (roster_item.subscription != Roster.Item.SUBSCRIPTION_BOTH &&
                 roster_item.subscription != Roster.Item.SUBSCRIPTION_TO &&
                 !roster_item.subscription_requested)) {
            request_subscription(account, bare, greeting);
        }
    }

    public void deny_and_block(Account account, Jid jid) {
        Jid bare = jid.bare_jid;
        deny_subscription(account, bare);
        BlockingManager blocking_manager = stream_interactor.get_module(BlockingManager.IDENTITY);
        if (blocking_manager != null && blocking_manager.is_supported(account)) {
            blocking_manager.block(account, bare);
        }
    }

    public void cancel_outgoing_request(Account account, Jid jid) {
        Jid bare = jid.bare_jid;
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) {
            stream.get_module(Xmpp.Presence.Module.IDENTITY).unsubscribe(stream, bare);
        }
        RosterManager roster_manager = stream_interactor.get_module(RosterManager.IDENTITY);
        Roster.Item? item = roster_manager.get_roster_item(account, bare);
        if (item != null && (item.subscription == null || item.subscription == Roster.Item.SUBSCRIPTION_NONE)) {
            roster_manager.remove_jid(account, bare);
        }
    }

    private bool remove_pending_request(Account account, Jid jid) {
        SubscriptionRequest? existing = get_subscription_request(account, jid);
        if (existing != null) {
            pending_requests.remove(existing);
            return true;
        }
        return false;
    }

    public void cancel_subscription(Account account, Jid jid) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) stream.get_module(Xmpp.Presence.Module.IDENTITY).cancel_subscription(stream, jid.bare_jid);
    }

    private void on_account_added(Account account) {
        stream_interactor.module_manager.get_module(account, Presence.Module.IDENTITY).received_available_show.connect((stream, jid, show) =>
            on_received_available_show(account, jid, show)
        );
        stream_interactor.module_manager.get_module(account, Presence.Module.IDENTITY).received_unavailable.connect((stream, presence) =>
            on_received_unavailable(account, presence.from)
        );
        stream_interactor.module_manager.get_module(account, Presence.Module.IDENTITY).received_subscription_request_with_status.connect((stream, jid, status_msg) => {
            SubscriptionRequest? existing = get_subscription_request(account, jid);
            if (existing == null) {
                pending_requests.add(new SubscriptionRequest(account, jid, status_msg));
            } else if (status_msg != null && status_msg.strip().length > 0) {
                existing.message = status_msg.strip();
            }
            received_subscription_request(jid.bare_jid, account);
            subscription_requests_changed();
        });
        stream_interactor.module_manager.get_module(account, Presence.Module.IDENTITY).received_subscription_approval.connect((stream, jid) => {
            received_subscription_approval(jid, account);
        });
        stream_interactor.module_manager.get_module(account, Presence.Module.IDENTITY).initial_presence_sent.connect((stream, presence) => {
            if (own_show != Xmpp.Presence.Stanza.SHOW_ONLINE || own_status_message != null) {
                send_own_presence_on_stream(stream);
            }
        });
    }

    private void on_received_available_show(Account account, Jid jid, string show) {
        lock (resources) {
            if (!resources.has_key(jid)){
                resources[jid] = new ArrayList<Jid>(Jid.equals_func);
            }
            if (!resources[jid].contains(jid)) {
                resources[jid].add(jid);
            }
        }
        show_received(jid, account);
    }

    private void on_received_unavailable(Account account, Jid jid) {
        lock (resources) {
            if (resources.has_key(jid)) {
                resources[jid].remove(jid);
                if (resources[jid].size == 0 || jid.is_bare()) {
                    resources.unset(jid);
                }
            }
        }
        received_offline_presence(jid, account);
    }
}
}
