using Gee;

namespace Qlite {

public class KeyProvider {
    private static Mutex mutex = Mutex();
    private static HashMap<string, string>? key_cache = null;

    public static void clear_cache() {
        mutex.lock();
        if (key_cache != null) {
            key_cache.clear();
        }
        mutex.unlock();
    }

    public static string get_pragma_key_sql(string db_path) {
        string? env_key = Environment.get_variable("LINGO_DB_KEY");
        if (env_key != null && env_key.length > 0) {
            return format_pragma_key(env_key);
        }

        string storage_dir = Path.get_dirname(db_path);
        if (storage_dir == "" || storage_dir == ".") {
            storage_dir = Environment.get_current_dir();
        }

        mutex.lock();
        if (key_cache == null) {
            key_cache = new HashMap<string, string>();
        }
        if (key_cache.has_key(storage_dir)) {
            string cached = key_cache[storage_dir];
            mutex.unlock();
            return cached;
        }
        mutex.unlock();

        string raw_key = resolve_or_create_key(storage_dir, db_path);
        string pragma_sql = format_pragma_key(raw_key);

        mutex.lock();
        key_cache[storage_dir] = pragma_sql;
        mutex.unlock();

        return pragma_sql;
    }

    public static string format_pragma_key_sql(string raw_key) {
        return format_pragma_key(raw_key);
    }

    private static string format_pragma_key(string raw_key) {
        if (is_hex64(raw_key)) {
            return @"PRAGMA key = \"x'$(raw_key.down())'\";";
        }
        string escaped = raw_key.replace("'", "''");
        return @"PRAGMA key = '$escaped';";
    }

    private static bool is_hex64(string s) {
        if (s.length != 64) return false;
        for (int i = 0; i < s.length; i++) {
            if (!s[i].isxdigit()) return false;
        }
        return true;
    }

    private static bool is_non_empty_regular_file(string path) {
        if (!FileUtils.test(path, FileTest.IS_REGULAR)) {
            return false;
        }
        try {
            FileInfo info = File.new_for_path(path).query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE, null);
            return info.get_size() > 0;
        } catch (Error e) {
            return false;
        }
    }

    public static bool has_existing_db_files(string storage_dir, string? target_db_path = null) {
        if (target_db_path != null && target_db_path != ":memory:" && !target_db_path.has_prefix("file::memory:")) {
            if (is_non_empty_regular_file(target_db_path)) {
                return true;
            }
        }
        string[] known_dbs = { "dino.db", "omemo.db", "pgp.db" };
        foreach (string name in known_dbs) {
            if (is_non_empty_regular_file(Path.build_filename(storage_dir, name))) {
                return true;
            }
        }
        return false;
    }

    private static string? extract_secret_from_items(Secret.Service svc, GLib.List<Secret.Item> items) {
        foreach (Secret.Item item in items) {
            try {
                if (item.get_locked()) {
                    var to_unlock = new GLib.List<GLib.DBusProxy>();
                    to_unlock.append(item);
                    GLib.List<GLib.DBusProxy>? unlocked = null;
                    svc.unlock_sync(to_unlock, null, out unlocked);
                    if (item.get_locked()) {
                        continue;
                    }
                }
                Secret.Value? val = item.get_secret();
                if (val == null) {
                    item.load_secret_sync(null);
                    val = item.get_secret();
                }
                if (val != null) {
                    unowned string? text = val.get_text();
                    if (text != null && text.length > 0) {
                        return text.dup();
                    }
                }
            } catch (Error e) {
                warning("Failed to load secret from keyring item: %s", e.message);
            }
        }
        return null;
    }

    private static string? lookup_key_in_secret_service(
        Secret.Schema schema,
        HashTable<string, string> attrs,
        out bool keyring_available,
        out bool keyring_locked_or_cancelled
    ) {
        keyring_available = false;
        keyring_locked_or_cancelled = false;

        string? dbus_addr = Environment.get_variable("DBUS_SESSION_BUS_ADDRESS");
        if (dbus_addr == null || dbus_addr.strip().length == 0) {
            return null;
        }

        try {
            Secret.Service svc = Secret.Service.get_sync(
                Secret.ServiceFlags.OPEN_SESSION | Secret.ServiceFlags.LOAD_COLLECTIONS,
                null
            );
            keyring_available = true;

            // Unlock the default collection BEFORE searching so locked keyrings never look "empty"
            Secret.Collection? def_coll = Secret.Collection.for_alias_sync(
                svc,
                Secret.COLLECTION_DEFAULT,
                Secret.CollectionFlags.NONE,
                null
            );
            if (def_coll != null && def_coll.get_locked()) {
                var to_unlock = new GLib.List<GLib.DBusProxy>();
                to_unlock.append(def_coll);
                GLib.List<GLib.DBusProxy>? unlocked = null;
                svc.unlock_sync(to_unlock, null, out unlocked);
                if (def_coll.get_locked()) {
                    keyring_locked_or_cancelled = true;
                    return null;
                }
            }

            if (def_coll != null) {
                GLib.List<Secret.Item> def_items = def_coll.search_sync(
                    schema,
                    attrs,
                    Secret.SearchFlags.ALL | Secret.SearchFlags.UNLOCK | Secret.SearchFlags.LOAD_SECRETS,
                    null
                );
                string? found = extract_secret_from_items(svc, def_items);
                if (found != null) {
                    return found;
                }
            }

            // Fallback: search across all collections (helps if default keyring alias changed)
            GLib.List<Secret.Item> all_items = svc.search_sync(
                schema,
                attrs,
                Secret.SearchFlags.ALL | Secret.SearchFlags.UNLOCK | Secret.SearchFlags.LOAD_SECRETS,
                null
            );
            return extract_secret_from_items(svc, all_items);
        } catch (Error e) {
            warning("Secret Service lookup failed (%s)", e.message);
            return null;
        }
    }

    private static string resolve_or_create_key(string storage_dir, string? db_path) {
        // Default: always prefer per-profile local 0600 .db.key without touching GNOME Keyring
        string? keyfile_key = read_keyfile_if_exists(storage_dir);
        if (keyfile_key != null) {
            return keyfile_key;
        }

        // Existing encrypted DB without .db.key: attempt one-time migration from legacy GNOME Keyring
        if (has_existing_db_files(storage_dir, db_path)) {
            var attr_types = new HashTable<string, Secret.SchemaAttributeType>(str_hash, str_equal);
            attr_types.insert("storage_dir", Secret.SchemaAttributeType.STRING);
            var schema = new Secret.Schema.newv("im.lingo.Lingo.DbKey", Secret.SchemaFlags.NONE, attr_types);

            var attrs = new HashTable<string, string>(str_hash, str_equal);
            attrs.insert("storage_dir", storage_dir);

            bool keyring_available = false;
            bool keyring_locked_or_cancelled = false;
            string? stored = lookup_key_in_secret_service(schema, attrs, out keyring_available, out keyring_locked_or_cancelled);
            if (stored != null && stored.length > 0) {
                // Persist migrated key to .db.key so future launches never need GNOME Keyring
                save_keyfile(storage_dir, stored);
                return stored;
            }

            // CRITICAL SAFETY GUARD: never generate/overwrite a key when encrypted DB files already exist
            if (keyring_locked_or_cancelled) {
                error(@"Keyring unlock was cancelled or remained locked for existing database in '$storage_dir'; refusing to generate a new key.");
            }
            error(@"No SQLCipher key found in .db.key or legacy keyring for existing database in '$storage_dir'; refusing to generate a new key.");
        }

        // Brand-new profile: generate a random 64-hex key directly into 0600 .db.key
        return save_keyfile(storage_dir, generate_random_hex_key());
    }

    private static string? read_keyfile_if_exists(string storage_dir) {
        string keyfile = Path.build_filename(storage_dir, ".db.key");
        if (!FileUtils.test(keyfile, FileTest.EXISTS)) {
            return null;
        }
        try {
            string contents;
            FileUtils.get_contents(keyfile, out contents);
            string trimmed = contents.strip();
            if (trimmed.length > 0) {
                return trimmed;
            }
        } catch (Error e) {
            warning("Failed to read existing keyfile %s: %s", keyfile, e.message);
        }
        return null;
    }

    private static string save_keyfile(string storage_dir, string hex_key) {
        DirUtils.create_with_parents(storage_dir, 0700);
        string keyfile = Path.build_filename(storage_dir, ".db.key");
        try {
            var file = File.new_for_path(keyfile);
            var stream = file.replace(null, false, FileCreateFlags.PRIVATE);
            var dos = new DataOutputStream(stream);
            dos.put_string(hex_key + "\n");
            dos.close();
            FileUtils.chmod(keyfile, 0600);
        } catch (Error e) {
            error("Unable to persist SQLCipher keyfile at %s: %s", keyfile, e.message);
        }
        return hex_key;
    }

    private static string generate_random_hex_key() {
        FileStream? urandom = FileStream.open("/dev/urandom", "rb");
        if (urandom == null) {
            error("Failed to open /dev/urandom for SQLCipher key generation");
        }
        uint8[] buf = new uint8[32];
        size_t n = urandom.read(buf);
        if (n != 32) {
            error("Short read from /dev/urandom (%zu bytes)", n);
        }
        var sb = new StringBuilder.sized(64);
        for (int i = 0; i < 32; i++) {
            sb.append_printf("%02x", buf[i]);
        }
        return sb.str;
    }
}

}
