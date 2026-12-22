using Gee;

using Xmpp;
using Dino.Entities;

namespace Dino {

public class RosterManager : StreamInteractionModule, Object {
    public static ModuleIdentity<RosterManager> IDENTITY = new ModuleIdentity<RosterManager>("roster_manager");
    public string id { get { return IDENTITY.id; } }

    public signal void removed_roster_item(Account account, Jid jid, Roster.Item roster_item);
    public signal void updated_roster_item(Account account, Jid jid, Roster.Item roster_item);
    public signal void local_alias_changed(Account account, Jid jid, string? alias);
    public signal void mutual_subscription(Account account, Jid jid);

    private const string LOCAL_ALIAS_PREFIX = "local-alias:";

    private StreamInteractor stream_interactor;
    private Database db;
    private Gee.Map<Account, RosterStoreImpl> roster_stores = new HashMap<Account, RosterStoreImpl>(Account.hash_func, Account.equals_func);
    private HashMap<string, string> local_aliases = new HashMap<string, string>();

    public static void start(StreamInteractor stream_interactor, Database db) {
        RosterManager m = new RosterManager(stream_interactor, db);
        stream_interactor.add_module(m);
    }

    public RosterManager(StreamInteractor stream_interactor, Database db) {
        this.stream_interactor = stream_interactor;
        this.db = db;
        preload_local_aliases();
        stream_interactor.account_added.connect(on_account_added);
        stream_interactor.module_manager.initialize_account_modules.connect((account, modules) => {
            if (!roster_stores.has_key(account)) roster_stores[account] = new RosterStoreImpl(account, db);
            modules.add(new Roster.VersioningModule(roster_stores[account]));
        });
    }

    private void preload_local_aliases() {
        local_aliases.clear();
        foreach (Qlite.Row row in db.account_settings.select().with(db.account_settings.key, "LIKE", LOCAL_ALIAS_PREFIX + "%")) {
            string? k = row[db.account_settings.key];
            string? v = row[db.account_settings.value];
            int acc_id = row[db.account_settings.account_id];
            if (k == null || !k.has_prefix(LOCAL_ALIAS_PREFIX) || v == null) continue;
            string clean = v.strip();
            if (clean.length == 0) continue;
            string bare = k.substring(LOCAL_ALIAS_PREFIX.length);
            local_aliases[@"$acc_id|$bare"] = clean;
        }
    }

    public string? get_local_alias(Account account, Jid jid) {
        string cache_key = @"$(account.id)|$(jid.bare_jid)";
        if (local_aliases.has_key(cache_key)) {
            string val = local_aliases[cache_key];
            return val.length > 0 ? val : null;
        }
        return null;
    }

    public void set_local_alias(Account account, Jid jid, string? alias) {
        Jid bare_jid = jid.bare_jid;
        string bare = bare_jid.to_string();
        string db_key = LOCAL_ALIAS_PREFIX + bare;
        string cache_key = @"$(account.id)|$bare";
        string clean = (alias ?? "").strip();

        if (clean.length == 0) {
            db.account_settings.delete()
                .with(db.account_settings.account_id, "=", account.id)
                .with(db.account_settings.key, "=", db_key)
                .perform();
            local_aliases.unset(cache_key);
            local_alias_changed(account, bare_jid, null);
        } else {
            db.account_settings.upsert()
                .value(db.account_settings.account_id, account.id, true)
                .value(db.account_settings.key, db_key, true)
                .value(db.account_settings.value, clean)
                .perform();
            local_aliases[cache_key] = clean;
            local_alias_changed(account, bare_jid, clean);
        }

        Roster.Item item = get_roster_item(account, bare_jid) ?? new Roster.Item() { jid = bare_jid };
        updated_roster_item(account, bare_jid, item);
    }

    public Collection<Roster.Item> get_roster(Account account) {
        if (roster_stores[account] == null) return new ArrayList<Roster.Item>();
        return roster_stores[account].get_roster();
    }

    public Roster.Item? get_roster_item(Account account, Jid jid) {
        if (roster_stores[account] == null) return null;
        return roster_stores[account].get_item(jid);
    }

    public void remove_jid(Account account, Jid jid) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) stream.get_module(Xmpp.Roster.Module.IDENTITY).remove_jid(stream, jid.bare_jid);
    }

    public void add_jid(Account account, Jid jid, string? handle) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) stream.get_module(Xmpp.Roster.Module.IDENTITY).add_jid(stream, jid.bare_jid, handle);
    }

    public void set_jid_handle(Account account, Jid jid, string? handle) {
        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) stream.get_module(Xmpp.Roster.Module.IDENTITY).set_jid_handle(stream, jid.bare_jid, handle);
    }

    private void on_account_added(Account account) {
        stream_interactor.module_manager.get_module(account, Roster.Module.IDENTITY).received_roster.connect_after( (stream, roster) => {
            foreach (Roster.Item roster_item in roster) {
                on_roster_item_updated(account, roster_item);
            }
        });
        stream_interactor.module_manager.get_module(account, Roster.Module.IDENTITY).item_removed.connect_after( (stream, roster_item) => {
            removed_roster_item(account, roster_item.jid, roster_item);
        });
        stream_interactor.module_manager.get_module(account, Roster.Module.IDENTITY).item_updated.connect_after( (stream, roster_item) => {
            on_roster_item_updated(account, roster_item);
        });

        stream_interactor.module_manager.get_module(account, Roster.Module.IDENTITY).mutual_subscription.connect_after( (stream, jid) => {
            mutual_subscription(account, jid);
        });
    }

    private void on_roster_item_updated(Account account, Roster.Item roster_item) {
        updated_roster_item(account, roster_item.jid, roster_item);
    }
}

public class RosterStoreImpl : Roster.Storage, Object {
    private Account account;
    private Database db;

    private HashMap<Jid, Roster.Item> items = new HashMap<Jid, Roster.Item>(Jid.hash_bare_func, Jid.equals_bare_func);

    public RosterStoreImpl(Account account, Database db) {
        this.account = account;
        this.db = db;

        foreach (Qlite.Row row in db.roster.select().with(db.roster.account_id, "=", account.id)) {
            try {
                Roster.Item item = new Roster.Item();
                item.jid = new Jid(row[db.roster.jid]);
                item.name = row[db.roster.handle];
                item.subscription = row[db.roster.subscription];
                items[item.jid] = item;
            } catch (InvalidJidError e) {
                warning("Ignoring roster entry with invalid Jid: %s", e.message);
            }
        }
    }

    public string? get_roster_version() {
        return account.roster_version;
    }

    public Collection<Roster.Item> get_roster() {
        return items.values;
    }

    public Roster.Item? get_item(Jid jid) {
        return items.has_key(jid) ? items[jid] : null;
    }

    public void set_roster_version(string version) {
        account.roster_version = version;
    }

    public void set_roster(Collection<Roster.Item> items) {
        db.roster.delete().with(db.roster.account_id, "=", account.id).perform();
        foreach (Roster.Item item in items) {
            set_item(item);
        }
    }

    public void set_item(Roster.Item item) {
        items[item.jid] = item;
        db.roster.upsert()
            .value(db.roster.account_id, account.id, true)
            .value(db.roster.jid, item.jid.to_string(), true)
            .value(db.roster.handle, item.name)
            .value(db.roster.subscription, item.subscription)
            .value(db.roster.ask, item.ask)
            .perform();
    }

    public void remove_item(Roster.Item item) {
        items.unset(item.jid);
        db.roster.delete()
            .with(db.roster.account_id, "=", account.id)
            .with(db.roster.jid, "=", item.jid.to_string()).perform();
    }
}

}
