using Gdk;
using Gee;
using Qlite;

using Xmpp;
using Dino.Entities;

namespace Dino {

public class AvatarManager : StreamInteractionModule, Object {
    public static ModuleIdentity<AvatarManager> IDENTITY = new ModuleIdentity<AvatarManager>("avatar_manager");
    public string id { get { return IDENTITY.id; } }

    public signal void received_avatar(Jid jid, Account account);
    public signal void fetched_avatar(Jid jid, Account account);

    private enum Source {
        USER_AVATARS,
        VCARD,
        CUSTOM
    }

    private StreamInteractor stream_interactor;
    private Database db;
    private string folder = null;
    private string custom_folder = null;
    private HashMap<Jid, string> user_avatars = new HashMap<Jid, string>(Jid.hash_func, Jid.equals_func);
    private HashMap<Jid, string> vcard_avatars = new HashMap<Jid, string>(Jid.hash_func, Jid.equals_func);
    private HashMap<Account, HashMap<Jid, string>> custom_avatars = new HashMap<Account, HashMap<Jid, string>>(Account.hash_func, Account.equals_func);
    private HashMap<string, Pixbuf> cached_pixbuf = new HashMap<string, Pixbuf>();
    private HashMap<string, Gee.List<SourceFuncWrapper>> pending_pixbuf = new HashMap<string, Gee.List<SourceFuncWrapper>>();
    private HashSet<string> pending_fetch = new HashSet<string>();
    private const int MAX_PIXEL = 192;

    public static void start(StreamInteractor stream_interactor, Database db) {
        AvatarManager m = new AvatarManager(stream_interactor, db);
        stream_interactor.add_module(m);
    }

    private AvatarManager(StreamInteractor stream_interactor, Database db) {
        this.stream_interactor = stream_interactor;
        this.db = db;

        File old_avatars = File.new_build_filename(Dino.get_storage_dir(), "avatars");
        File new_avatars = File.new_build_filename(Dino.get_cache_dir(), "avatars");
        this.folder = new_avatars.get_path();
        this.custom_folder = Path.build_filename(Dino.get_storage_dir(), "custom_avatars");
        DirUtils.create_with_parents(this.custom_folder, 0700);

        // Move old avatar location to new one
        if (old_avatars.query_exists()) {
            if (!new_avatars.query_exists()) {
                // Move old avatars folder (~/.local/share/dino) to new location (~/.cache/dino)
                try {
                    new_avatars.get_parent().make_directory_with_parents();
                } catch (Error e) { }
                try {
                    old_avatars.move(new_avatars, FileCopyFlags.NONE);
                    debug("Avatars directory %s moved to %s", old_avatars.get_path(), new_avatars.get_path());
                } catch (Error e) { }
            } else {
                // If both old and new folders exist, remove the old one
                try {
                    FileEnumerator enumerator = old_avatars.enumerate_children("standard::*", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                    FileInfo info = null;
                    while ((info = enumerator.next_file()) != null) {
                        FileUtils.remove(old_avatars.get_path() + "/" + info.get_name());
                    }
                    DirUtils.remove(old_avatars.get_path());
                } catch (Error e) { }
            }
        }

        // Create avatar folder
        try {
            new_avatars.make_directory_with_parents();
        } catch (Error e) { }

        stream_interactor.account_added.connect(on_account_added);
        stream_interactor.module_manager.initialize_account_modules.connect((_, modules) => {
            modules.add(new Xep.UserAvatars.Module());
            modules.add(new Xep.VCard.Module());
        });
    }

    public File? get_avatar_file(Account account, Jid jid_) {
        string? custom_hash = get_custom_avatar_hash(account, jid_);
        if (custom_hash != null) {
            File custom_file = File.new_for_path(Path.build_filename(custom_folder, custom_hash));
            if (custom_file.query_exists()) {
                return custom_file;
            }
        }
        string? hash = get_avatar_hash(account, jid_);
        if (hash == null) return null;
        File file = File.new_for_path(Path.build_filename(folder, hash));
        if (!file.query_exists()) {
            fetch_and_store_for_jid.begin(account, jid_);
            return null;
        } else {
            return file;
        }
    }

    private string? get_custom_avatar_hash(Account account, Jid jid_) {
        if (stream_interactor.get_module(MucManager.IDENTITY).is_groupchat_occupant(jid_, account)) {
            return null;
        }
        if (custom_avatars.has_key(account) && custom_avatars[account].has_key(jid_.bare_jid)) {
            return custom_avatars[account][jid_.bare_jid];
        }
        return null;
    }

    public bool has_custom_avatar(Account account, Jid jid) {
        return get_custom_avatar_hash(account, jid) != null;
    }

    private string? get_avatar_hash(Account account, Jid jid_) {
        Jid jid = jid_;
        if (!stream_interactor.get_module(MucManager.IDENTITY).is_groupchat_occupant(jid_, account)) {
            jid = jid_.bare_jid;
        }
        if (user_avatars.has_key(jid)) {
            return user_avatars[jid];
        } else if (vcard_avatars.has_key(jid)) {
            return vcard_avatars[jid];
        } else {
            return null;
        }
    }

    [Version (deprecated = true)]
    public bool has_avatar_cached(Account account, Jid jid) {
        string? hash = get_avatar_hash(account, jid);
        return hash != null && cached_pixbuf.has_key(hash);
    }

    public bool has_avatar(Account account, Jid jid) {
        return has_custom_avatar(account, jid) || get_avatar_hash(account, jid) != null;
    }

    [Version (deprecated = true)]
    public Pixbuf? get_cached_avatar(Account account, Jid jid_) {
        string? hash = get_avatar_hash(account, jid_);
        if (hash == null) return null;
        if (cached_pixbuf.has_key(hash)) return cached_pixbuf[hash];
        return null;
    }

    [Version (deprecated = true)]
    public async Pixbuf? get_avatar(Account account, Jid jid_) {
        Jid jid = jid_;
        if (!stream_interactor.get_module(MucManager.IDENTITY).is_groupchat_occupant(jid_, account)) {
            jid = jid_.bare_jid;
        }

        int source = -1;
        string? hash = null;
        if (user_avatars.has_key(jid)) {
            hash = user_avatars[jid];
            source = 1;
        } else if (vcard_avatars.has_key(jid)) {
            hash = vcard_avatars[jid];
            source = 2;
        }

        if (hash == null) return null;

        if (cached_pixbuf.has_key(hash)) {
            return cached_pixbuf[hash];
        }

        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream == null || !stream.negotiation_complete) return null;

        if (pending_pixbuf.has_key(hash)) {
            pending_pixbuf[hash].add(new SourceFuncWrapper(get_avatar.callback));
            yield;
            return cached_pixbuf[hash];
        }

        pending_pixbuf[hash] = new ArrayList<SourceFuncWrapper>();
        Pixbuf? image = yield get_image(hash);
        if (image != null) {
            cached_pixbuf[hash] = image;
        } else {
            if (yield fetch_and_store(stream, account, jid, source, hash)) {
                image = yield get_image(hash);
            }
            cached_pixbuf[hash] = image;
        }
        foreach (SourceFuncWrapper sfw in pending_pixbuf[hash]) {
            sfw.sfun();
        }
        return image;
    }

    private static uint8[]? encode_avatar_png(string file, out int out_width, out int out_height) {
        out_width = 0;
        out_height = 0;
        try {
            Pixbuf pixbuf = new Pixbuf.from_file(file);
            Pixbuf? oriented = pixbuf.apply_embedded_orientation();
            if (oriented != null) pixbuf = oriented;
            if (pixbuf.width >= pixbuf.height && pixbuf.width > MAX_PIXEL) {
                int dest_height = int.max(1, (int) ((float) MAX_PIXEL / pixbuf.width * pixbuf.height));
                pixbuf = pixbuf.scale_simple(MAX_PIXEL, dest_height, InterpType.BILINEAR);
            } else if (pixbuf.height > pixbuf.width && pixbuf.height > MAX_PIXEL) {
                int dest_width = int.max(1, (int) ((float) MAX_PIXEL / pixbuf.height * pixbuf.width));
                pixbuf = pixbuf.scale_simple(dest_width, MAX_PIXEL, InterpType.BILINEAR);
            }
            uint8[] buffer;
            pixbuf.save_to_buffer(out buffer, "png");
            out_width = pixbuf.width;
            out_height = pixbuf.height;
            return buffer;
        } catch (GLib.Error e) {
            warning("Failed encoding avatar image %s: %s", file, e.message);
            return null;
        }
    }

    public void publish(Account account, string file) {
        int width;
        int height;
        uint8[]? buffer = encode_avatar_png(file, out width, out height);
        if (buffer == null) return;

        string sha1 = Checksum.compute_for_data(ChecksumType.SHA1, buffer);
        string local_path = Path.build_filename(folder, sha1);
        try {
            FileUtils.set_data(local_path, buffer);
        } catch (GLib.FileError e) {
            warning("Failed caching own avatar locally: %s", e.message);
        }

        cached_pixbuf.unset(sha1);
        user_avatars[account.bare_jid] = sha1;
        set_avatar_hash(account, account.bare_jid, sha1, Source.USER_AVATARS);
        fetched_avatar(account.bare_jid, account);
        received_avatar(account.bare_jid, account);

        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream != null) {
            PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
            Xmpp.Xep.UserAvatars.publish_png(stream, buffer, width, height);
            Xmpp.Xep.VCard.publish_png(stream, buffer, pm.get_own_show(), pm.get_own_status_message());
        }
    }

    public void unset_avatar(Account account) {
        user_avatars.unset(account.bare_jid);
        remove_avatar_hash(account, account.bare_jid, Source.USER_AVATARS);
        received_avatar(account.bare_jid, account);
        fetched_avatar(account.bare_jid, account);

        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream == null) return;
        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        Xmpp.Xep.UserAvatars.unset_avatar(stream);
        Xmpp.Xep.VCard.unset_avatar(stream, pm.get_own_show(), pm.get_own_status_message());
    }

    public bool set_custom_avatar(Account account, Jid jid_, string file_path) {
        int width;
        int height;
        uint8[]? buffer = encode_avatar_png(file_path, out width, out height);
        if (buffer == null) return false;

        Jid jid = jid_.bare_jid;
        string sha1 = Checksum.compute_for_data(ChecksumType.SHA1, buffer);
        string dest_path = Path.build_filename(custom_folder, sha1);
        try {
            FileUtils.set_data(dest_path, buffer);
        } catch (GLib.FileError e) {
            warning("Failed saving custom buddy avatar %s: %s", dest_path, e.message);
            return false;
        }

        if (!custom_avatars.has_key(account)) {
            custom_avatars[account] = new HashMap<Jid, string>(Jid.hash_func, Jid.equals_func);
        }
        cached_pixbuf.unset(sha1);
        custom_avatars[account][jid] = sha1;
        set_avatar_hash(account, jid, sha1, Source.CUSTOM);
        fetched_avatar(jid, account);
        received_avatar(jid, account);
        return true;
    }

    public void remove_custom_avatar(Account account, Jid jid_) {
        Jid jid = jid_.bare_jid;
        if (custom_avatars.has_key(account)) {
            custom_avatars[account].unset(jid);
        }
        remove_avatar_hash(account, jid, Source.CUSTOM);
        received_avatar(jid, account);
        fetched_avatar(jid, account);
    }

    public bool save_avatar_to_file(Account account, Jid jid_, string dest_path) {
        File? src = get_avatar_file(account, jid_);
        if (src == null || !src.query_exists()) return false;
        try {
            File dest = File.new_for_path(dest_path);
            src.copy(dest, FileCopyFlags.OVERWRITE);
            return true;
        } catch (GLib.Error e) {
            warning("Failed exporting avatar to %s: %s", dest_path, e.message);
            return false;
        }
    }

    private void on_account_added(Account account) {
        stream_interactor.module_manager.get_module(account, Xep.UserAvatars.Module.IDENTITY).received_avatar_hash.connect((stream, jid, id) =>
            on_user_avatar_received(account, jid, id)
        );
        stream_interactor.module_manager.get_module(account, Xep.UserAvatars.Module.IDENTITY).avatar_removed.connect((stream, jid) => {
            on_user_avatar_removed(account, jid);
        });
        stream_interactor.module_manager.get_module(account, Xep.VCard.Module.IDENTITY).received_avatar_hash.connect((stream, jid, id) =>
            on_vcard_avatar_received(account, jid, id)
        );

        foreach (var entry in get_avatar_hashes(account, Source.USER_AVATARS).entries) {
            on_user_avatar_received(account, entry.key, entry.value);
        }
        foreach (var entry in get_avatar_hashes(account, Source.VCARD).entries) {
            on_vcard_avatar_received(account, entry.key, entry.value);
        }
        custom_avatars[account] = get_avatar_hashes(account, Source.CUSTOM);
    }

    private void on_user_avatar_received(Account account, Jid jid_, string id) {
        Jid jid = jid_.bare_jid;

        if (!user_avatars.has_key(jid) || user_avatars[jid] != id) {
            user_avatars[jid] = id;
            set_avatar_hash(account, jid, id, Source.USER_AVATARS);
        }
        received_avatar(jid, account);
    }

    private void on_user_avatar_removed(Account account, Jid jid_) {
        Jid jid = jid_.bare_jid;
        user_avatars.unset(jid);
        remove_avatar_hash(account, jid, Source.USER_AVATARS);
        received_avatar(jid, account);
    }

    private void on_vcard_avatar_received(Account account, Jid jid_, string id) {
        bool is_gc = stream_interactor.get_module(MucManager.IDENTITY).might_be_groupchat(jid_.bare_jid, account);
        Jid jid = is_gc ? jid_ : jid_.bare_jid;

        if (!vcard_avatars.has_key(jid) || vcard_avatars[jid] != id) {
            vcard_avatars[jid] = id;
            if (jid.is_bare()) { // don't save MUC occupant avatars
                set_avatar_hash(account, jid, id, Source.VCARD);
            }
        }
        received_avatar(jid, account);
    }

    public void set_avatar_hash(Account account, Jid jid, string hash, int type) {
        db.avatar.insert()
            .value(db.avatar.jid_id, db.get_jid_id(jid))
            .value(db.avatar.account_id, account.id)
            .value(db.avatar.hash, hash)
            .value(db.avatar.type_, type)
            .perform();
    }

    public void remove_avatar_hash(Account account, Jid jid, int type) {
        db.avatar.delete()
            .with(db.avatar.jid_id, "=", db.get_jid_id(jid))
            .with(db.avatar.account_id, "=", account.id)
            .with(db.avatar.type_, "=", type)
            .perform();
    }

    public HashMap<Jid, string> get_avatar_hashes(Account account, int type) {
        HashMap<Jid, string> ret = new HashMap<Jid, string>(Jid.hash_func, Jid.equals_func);
        foreach (Row row in db.avatar.select({db.avatar.jid_id, db.avatar.hash})
                .with(db.avatar.type_, "=", type)
                .with(db.avatar.account_id, "=", account.id)) {
            ret[db.get_jid_by_id(row[db.avatar.jid_id])] = row[db.avatar.hash];
        }
        return ret;
    }

    public async bool fetch_and_store_for_jid(Account account, Jid jid) {
        int source = -1;
        string? hash = null;
        if (user_avatars.has_key(jid)) {
            hash = user_avatars[jid];
            source = 1;
        } else if (vcard_avatars.has_key(jid)) {
            hash = vcard_avatars[jid];
            source = 2;
        } else {
            return false;
        }

        XmppStream? stream = stream_interactor.get_stream(account);
        if (stream == null || !stream.negotiation_complete) return false;

        return yield fetch_and_store(stream, account, jid, source, hash);
    }

    private async bool fetch_and_store(XmppStream stream, Account account, Jid jid, int source, string? hash) {
        if (hash == null || pending_fetch.contains(hash)) return false;

        pending_fetch.add(hash);
        Bytes? bytes = null;
        if (source == 1) {
            bytes = yield Xmpp.Xep.UserAvatars.fetch_image(stream, jid, hash);
        } else if (source == 2) {
            bytes = yield Xmpp.Xep.VCard.fetch_image(stream, jid, hash);
            if (bytes == null && jid.is_bare()) {
                db.avatar.delete().with(db.avatar.jid_id, "=", db.get_jid_id(jid)).perform();
            }
        }

        if (bytes != null) {
            yield store_image(hash, bytes);
            fetched_avatar(jid, account);
        }
        pending_fetch.remove(hash);
        return bytes != null;
    }

    private async void store_image(string id, Bytes data) {
        File file = File.new_for_path(Path.build_filename(folder, id));
        try {
            if (file.query_exists()) file.delete(); //TODO y?
            DataOutputStream fos = new DataOutputStream(file.create(FileCreateFlags.REPLACE_DESTINATION));
            yield fos.write_bytes_async(data);
        } catch (Error e) {
            // Ignore: we failed in storing, so we refuse to display later...
        }
    }

    public bool has_image(string id) {
        File file = File.new_for_path(Path.build_filename(folder, id));
        return file.query_exists();
    }

    public async Pixbuf? get_image(string id) {
        try {
            File file = File.new_for_path(Path.build_filename(folder, id));
            FileInputStream stream = yield file.read_async(Priority.LOW);

            uint8 fbuf[1024];
            size_t size;

            Checksum checksum = new Checksum (ChecksumType.SHA1);
            while ((size = yield stream.read_async(fbuf, Priority.LOW)) > 0) {
                checksum.update(fbuf, size);
            }

            if (checksum.get_string() != id) {
                FileUtils.remove(file.get_path());
            }
            stream.seek(0, SeekType.SET);
            return yield new Pixbuf.from_stream_async(stream, null);
        } catch (Error e) {
            return null;
        }
    }
}

}
