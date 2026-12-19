namespace Dino.Plugins.XhtmlLogger.Test {

private void cleanup_recursive(string path) {
    if (FileUtils.test(path, FileTest.IS_DIR)) {
        try {
            Dir dir = Dir.open(path);
            string? name;
            while ((name = dir.read_name()) != null) {
                cleanup_recursive(Path.build_filename(path, name));
            }
        } catch (Error e) { }
        DirUtils.remove(path);
    } else if (FileUtils.test(path, FileTest.EXISTS)) {
        FileUtils.unlink(path);
    }
}

private void test_xhtml_log_and_xmllint() {
    string tmp_dir = DirUtils.make_tmp("lingo-xhtml-test-XXXXXX");
    var writer = new XhtmlLogWriter(tmp_dir);

    var dt = new DateTime.utc(2026, 12, 16, 7, 30, 0);
    string acc = "alice@chatterboxtown.us";
    string peer = "bob@chatterboxtown.us";

    // 1. Message with XML special characters & newlines
    bool wrote1 = writer.log_message(
        acc, peer, "msg-1", "stanza-1", true, acc, dt, "OMEMO",
        "Hello <script>alert(\"xss\")</script> & 'quotes'\nLine 2 > <"
    );
    assert(wrote1);

    // 2. Duplicate entry_key should be deduplicated
    bool wrote_dup = writer.log_message(
        acc, peer, "msg-1", "stanza-1", true, acc, dt, "OMEMO",
        "Duplicate body should not appear"
    );
    assert(!wrote_dup);

    // 3. Create temp fake image file and log it
    string src_img = Path.build_filename(tmp_dir, "sample.png");
    try {
        FileUtils.set_contents(src_img, "PNG-FAKE-BYTES");
    } catch (Error e) {
        assert_not_reached();
    }
    bool wrote_img = writer.log_file(
        acc, peer, "file-2", false, peer, dt, "OMEMO",
        "screenshot & test.png", "image/png", 14, src_img
    );
    assert(wrote_img);

    // 4. Create temp non-image file and log it
    string src_doc = Path.build_filename(tmp_dir, "report.pdf");
    try {
        FileUtils.set_contents(src_doc, "PDF-FAKE-BYTES");
    } catch (Error e) {
        assert_not_reached();
    }
    bool wrote_doc = writer.log_file(
        acc, peer, "file-3", true, acc, dt, "Plaintext",
        "report.pdf", "application/pdf", 14, src_doc
    );
    assert(wrote_doc);

    // 5. Log a call
    bool wrote_call = writer.log_call(acc, peer, "call-4", true, acc, dt, "DTLS-SRTP");
    assert(wrote_call);

    string log_path = writer.get_daily_log_path(acc, peer, dt);
    assert(FileUtils.test(log_path, FileTest.EXISTS));

    string content;
    try {
        FileUtils.get_contents(log_path, out content);
    } catch (Error e) {
        assert_not_reached();
    }

    assert(content.contains("data-entry-key=\"msg-1\""));
    assert(!content.contains("Duplicate body should not appear"));
    assert(!content.contains("<script>alert"));
    assert(content.contains("&lt;script&gt;"));
    assert(content.contains("<br />"));
    assert(content.contains("<img src=\"media/file-2_screenshot &amp; test.png\""));
    assert(content.contains("<a class=\"attachment\" href=\"media/file-3_report.pdf\""));
    assert(content.contains("[Outgoing call]"));

    string cached_img = Path.build_filename(writer.get_media_dir(acc, peer), "file-2_screenshot & test.png");
    assert(FileUtils.test(cached_img, FileTest.EXISTS));

    // 6. Validate strictly well-formed XML via xmllint --noout
    int exit_status = -1;
    string stdout_str = "";
    string stderr_str = "";
    try {
        Process.spawn_sync(
            null,
            { "xmllint", "--noout", log_path },
            null,
            SpawnFlags.SEARCH_PATH,
            null,
            out stdout_str,
            out stderr_str,
            out exit_status
        );
    } catch (Error e) {
        assert_not_reached();
    }
    if (exit_status != 0) {
        printerr("xmllint failed: %s\n%s\n", stderr_str, content);
    }
    assert(exit_status == 0);

    cleanup_recursive(tmp_dir);
}

private void test_redact_entry_and_xmllint() {
    string tmp_dir = DirUtils.make_tmp("lingo-xhtml-redact-test-XXXXXX");
    var writer = new XhtmlLogWriter(tmp_dir);

    var dt = new DateTime.utc(2026, 12, 18, 9, 15, 0);
    string acc = "alice@chatterboxtown.us";
    string peer = "bob@chatterboxtown.us";

    assert(writer.log_message(acc, peer, "msg-1", "s-1", true, acc, dt, "OMEMO", "Secret text to retract & scrub"));

    string src_img = Path.build_filename(tmp_dir, "secret.png");
    try {
        FileUtils.set_contents(src_img, "SECRET-IMAGE-DATA");
    } catch (Error e) {
        assert_not_reached();
    }
    assert(writer.log_file(acc, peer, "file-2", true, acc, dt, "OMEMO", "secret & photo.png", "image/png", 17, src_img));
    assert(writer.log_message(acc, peer, "msg-3", "s-3", false, peer, dt, "OMEMO", "Kept neighbor message"));

    string cached_img = Path.build_filename(writer.get_media_dir(acc, peer), "file-2_secret & photo.png");
    assert(FileUtils.test(cached_img, FileTest.EXISTS));

    assert(writer.redact_entry(acc, peer, dt, "msg-1", null));
    assert(writer.redact_entry(acc, peer, dt, "file-2", "secret & photo.png"));
    assert(!writer.redact_entry(acc, peer, dt, "msg-missing", null));

    assert(!FileUtils.test(cached_img, FileTest.EXISTS));

    string log_path = writer.get_daily_log_path(acc, peer, dt);
    string content;
    try {
        FileUtils.get_contents(log_path, out content);
    } catch (Error e) {
        assert_not_reached();
    }

    assert(!content.contains("Secret text to retract"));
    assert(!content.contains("secret &amp; photo.png"));
    assert(!content.contains("<img "));
    assert(content.contains("Kept neighbor message"));
    assert(content.contains("[此訊息已被收回]"));
    assert(content.contains("entry retracted message sent"));
    assert(content.contains("entry retracted file sent"));

    int exit_status = -1;
    string stdout_str = "";
    string stderr_str = "";
    try {
        Process.spawn_sync(
            null,
            { "xmllint", "--noout", log_path },
            null,
            SpawnFlags.SEARCH_PATH,
            null,
            out stdout_str,
            out stderr_str,
            out exit_status
        );
    } catch (Error e) {
        assert_not_reached();
    }
    assert(exit_status == 0);

    cleanup_recursive(tmp_dir);
}

public static int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/xhtml_logger/writer_and_xmllint", test_xhtml_log_and_xmllint);
    GLib.Test.add_func("/xhtml_logger/redact_entry_and_xmllint", test_redact_entry_and_xmllint);
    return GLib.Test.run();
}

}
