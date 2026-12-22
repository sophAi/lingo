using Qlite;

namespace Qlite.Test {

class SampleDb : Qlite.Database {
    private const int VERSION = 1;

    public class NoteTable : Table {
        public Column<int> id = new Column.Integer("id") { primary_key = true, auto_increment = true };
        public Column<string> body = new Column.Text("body") { not_null = true };

        internal NoteTable(SampleDb db) {
            base(db, "notes");
            init({id, body});
        }
    }

    public NoteTable notes { get; private set; }

    public SampleDb(string filename) {
        base(filename, VERSION);
        notes = new NoteTable(this);
        init({notes});
    }
}

private void assert_not_plaintext_header(string db_path) {
    FileStream? fs = FileStream.open(db_path, "rb");
    assert(fs != null);
    uint8[] buf = new uint8[16];
    size_t n = fs.read(buf);
    assert(n == 16);

    const string MAGIC = "SQLite format 3";
    bool matches_sqlite_header = (buf[15] == 0);
    if (matches_sqlite_header) {
        for (int i = 0; i < 15; i++) {
            if (buf[i] != (uint8) MAGIC[i]) {
                matches_sqlite_header = false;
                break;
            }
        }
    }
    assert(!matches_sqlite_header);
}

private void test_sqlcipher_roundtrip() {
    string tmp_dir = DirUtils.make_tmp("qlite-sqlcipher-XXXXXX");
    string db_path = Path.build_filename(tmp_dir, "test.db");
    string right_key = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    Environment.set_variable("LINGO_DB_KEY", right_key, true);
    KeyProvider.clear_cache();

    {
        var db = new SampleDb(db_path);
        db.notes.insert().value(db.notes.body, "hello encrypted lingo").perform();
    }

    assert_not_plaintext_header(db_path);

    // Reopen with same key and verify persisted row
    {
        var db2 = new SampleDb(db_path);
        string? body = db2.notes.select({db2.notes.body}).single().row()[db2.notes.body];
        assert(body == "hello encrypted lingo");
    }

    // Verify opening with wrong key directly via SQLCipher fails
    Sqlite.Database raw_db;
    int ec = Sqlite.Database.open_v2(db_path, out raw_db, Sqlite.OPEN_READWRITE);
    assert(ec == Sqlite.OK);
    assert(raw_db.exec("PRAGMA key = \"x'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff'\";") == Sqlite.OK);
    assert(raw_db.exec("PRAGMA cipher_compatibility = 4;") == Sqlite.OK);
    assert(raw_db.exec("SELECT count(*) FROM sqlite_master;") != Sqlite.OK);

    // Verify open_readonly_with_key succeeds with matching key and throws KEY_FAILED on wrong key
    try {
        var ro_ok = new Qlite.Database(db_path, 0);
        ro_ok.open_readonly_with_key(right_key);
        RowIterator it = ro_ok.query_sql("SELECT body FROM notes");
        assert(it.next());
        assert(it.get().get_text("body", "notes") == "hello encrypted lingo");
    } catch (Qlite.DatabaseError e) {
        assert_not_reached();
    }

    bool got_key_failed = false;
    try {
        var ro_bad = new Qlite.Database(db_path, 0);
        ro_bad.open_readonly_with_key("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff");
    } catch (Qlite.DatabaseError.KEY_FAILED e) {
        got_key_failed = true;
    } catch (Qlite.DatabaseError e) {
        assert_not_reached();
    }
    assert(got_key_failed);

    // Clean up
    FileUtils.unlink(db_path);
    DirUtils.remove(tmp_dir);
    Environment.unset_variable("LINGO_DB_KEY");
    KeyProvider.clear_cache();
}

private void test_existing_db_detection() {
    string tmp_dir = DirUtils.make_tmp("qlite-detect-XXXXXX");
    string dino_path = Path.build_filename(tmp_dir, "dino.db");
    string omemo_path = Path.build_filename(tmp_dir, "omemo.db");
    string keyfile_path = Path.build_filename(tmp_dir, ".db.key");

    assert(!KeyProvider.has_existing_db_files(tmp_dir, dino_path));

    // Empty 0-byte placeholder should not be treated as an existing encrypted DB
    try {
        FileUtils.set_contents(dino_path, "");
    } catch (FileError e) {
        assert_not_reached();
    }
    assert(!KeyProvider.has_existing_db_files(tmp_dir, dino_path));

    // Non-empty DB should be detected
    try {
        FileUtils.set_contents(dino_path, "dummy-encrypted-bytes");
    } catch (FileError e) {
        assert_not_reached();
    }
    assert(KeyProvider.has_existing_db_files(tmp_dir, dino_path));

    FileUtils.unlink(dino_path);
    assert(!KeyProvider.has_existing_db_files(tmp_dir, dino_path));

    try {
        FileUtils.set_contents(omemo_path, "dummy-omemo-bytes");
    } catch (FileError e) {
        assert_not_reached();
    }
    assert(KeyProvider.has_existing_db_files(tmp_dir, dino_path));

    FileUtils.unlink(omemo_path);
    FileUtils.unlink(keyfile_path);
    DirUtils.remove(tmp_dir);
}

private void test_refuse_overwrite_existing_db_without_key() {
    if (GLib.Test.subprocess()) {
        string tmp_dir = DirUtils.make_tmp("qlite-nokey-XXXXXX");
        string db_path = Path.build_filename(tmp_dir, "dino.db");
        try {
            FileUtils.set_contents(db_path, "existing-encrypted-database-content");
        } catch (FileError e) {
            assert_not_reached();
        }
        Environment.unset_variable("LINGO_DB_KEY");
        Environment.set_variable("DBUS_SESSION_BUS_ADDRESS", "", true);
        KeyProvider.clear_cache();

        // Should abort with clear refusal message and never create .db.key
        KeyProvider.get_pragma_key_sql(db_path);
        return;
    }

    GLib.Test.trap_subprocess(null, 0, 0);
    GLib.Test.trap_assert_failed();
    GLib.Test.trap_assert_stderr("*refusing to generate a new key*");
}

private void test_keyfile_fallback_opens_existing_db() {
    string tmp_dir = DirUtils.make_tmp("qlite-keyfile-XXXXXX");
    string db_path = Path.build_filename(tmp_dir, "dino.db");
    string keyfile_path = Path.build_filename(tmp_dir, ".db.key");
    string key_hex = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";

    Environment.unset_variable("LINGO_DB_KEY");
    Environment.set_variable("DBUS_SESSION_BUS_ADDRESS", "", true);
    KeyProvider.clear_cache();

    try {
        FileUtils.set_contents(keyfile_path, key_hex + "\n");
    } catch (FileError e) {
        assert_not_reached();
    }

    {
        var db = new SampleDb(db_path);
        db.notes.insert().value(db.notes.body, "keyfile ok").perform();
    }

    KeyProvider.clear_cache();
    {
        var db2 = new SampleDb(db_path);
        string? body = db2.notes.select({db2.notes.body}).single().row()[db2.notes.body];
        assert(body == "keyfile ok");
    }

    FileUtils.unlink(db_path);
    FileUtils.unlink(keyfile_path);
    DirUtils.remove(tmp_dir);
    KeyProvider.clear_cache();
}

private void test_new_profile_creates_default_keyfile() {
    string tmp_dir;
    try {
        tmp_dir = DirUtils.make_tmp("qlite-newprof-XXXXXX");
    } catch (FileError e) {
        assert_not_reached();
    }
    string db_path = Path.build_filename(tmp_dir, "dino.db");
    string keyfile_path = Path.build_filename(tmp_dir, ".db.key");

    Environment.unset_variable("LINGO_DB_KEY");
    KeyProvider.clear_cache();

    {
        var db = new SampleDb(db_path);
        db.notes.insert().value(db.notes.body, "default keyfile").perform();
    }

    assert(FileUtils.test(keyfile_path, FileTest.IS_REGULAR));
    try {
        string contents;
        FileUtils.get_contents(keyfile_path, out contents);
        string hex = contents.strip();
        assert(hex.length == 64);
        for (int i = 0; i < hex.length; i++) {
            assert(hex[i].isxdigit());
        }
        FileInfo info = File.new_for_path(keyfile_path).query_info(FileAttribute.UNIX_MODE, FileQueryInfoFlags.NONE, null);
        uint32 mode = info.get_attribute_uint32(FileAttribute.UNIX_MODE) & 0777;
        assert(mode == 0600);
    } catch (Error e) {
        assert_not_reached();
    }

    KeyProvider.clear_cache();
    {
        var db2 = new SampleDb(db_path);
        string? body = db2.notes.select({db2.notes.body}).single().row()[db2.notes.body];
        assert(body == "default keyfile");
    }

    FileUtils.unlink(db_path);
    FileUtils.unlink(keyfile_path);
    DirUtils.remove(tmp_dir);
    KeyProvider.clear_cache();
}

public static int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/qlite/sqlcipher_roundtrip", test_sqlcipher_roundtrip);
    GLib.Test.add_func("/qlite/existing_db_detection", test_existing_db_detection);
    GLib.Test.add_func("/qlite/refuse_overwrite_existing_db_without_key", test_refuse_overwrite_existing_db_without_key);
    GLib.Test.add_func("/qlite/keyfile_fallback_opens_existing_db", test_keyfile_fallback_opens_existing_db);
    GLib.Test.add_func("/qlite/new_profile_creates_default_keyfile", test_new_profile_creates_default_keyfile);
    return GLib.Test.run();
}

}
