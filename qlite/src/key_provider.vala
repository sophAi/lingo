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

        string raw_key = resolve_or_create_key(storage_dir);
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

    private static string resolve_or_create_key(string storage_dir) {
        var attr_types = new HashTable<string, Secret.SchemaAttributeType>(str_hash, str_equal);
        attr_types.insert("storage_dir", Secret.SchemaAttributeType.STRING);
        var schema = new Secret.Schema.newv("im.lingo.Lingo.DbKey", Secret.SchemaFlags.NONE, attr_types);

        var attrs = new HashTable<string, string>(str_hash, str_equal);
        attrs.insert("storage_dir", storage_dir);

        try {
            string? stored = Secret.password_lookupv_sync(schema, attrs, null);
            if (stored != null && stored.length > 0) {
                return stored;
            }
        } catch (Error e) {
            warning("Secret Service lookup failed (%s); using local 0600 keyfile fallback", e.message);
            return get_or_create_keyfile(storage_dir);
        }

        string new_key = read_keyfile_if_exists(storage_dir) ?? generate_random_hex_key();
        try {
            bool ok = Secret.password_storev_sync(
                schema,
                attrs,
                Secret.COLLECTION_DEFAULT,
                @"Lingo SQLCipher DB Key ($storage_dir)",
                new_key,
                null
            );
            if (ok) {
                return new_key;
            }
        } catch (Error e) {
            warning("Secret Service store failed (%s); falling back to 0600 keyfile", e.message);
        }

        return save_keyfile(storage_dir, new_key);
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

    private static string get_or_create_keyfile(string storage_dir) {
        string? existing = read_keyfile_if_exists(storage_dir);
        if (existing != null) {
            return existing;
        }
        return save_keyfile(storage_dir, generate_random_hex_key());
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
