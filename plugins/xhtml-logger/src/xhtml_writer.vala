namespace Dino.Plugins.XhtmlLogger {

public class XhtmlLogWriter : Object {
    private const string END_MARKER = "<!-- ENTRIES_END -->";

    public string base_dir { get; private set; }
    private Mutex write_mutex = Mutex();

    public XhtmlLogWriter(string base_dir) {
        this.base_dir = base_dir;
    }

    public void update_base_dir(string new_dir) {
        write_mutex.lock();
        this.base_dir = new_dir;
        write_mutex.unlock();
    }

    public string get_daily_log_path(string account_jid, string peer_jid, DateTime time) {
        DateTime local = time.to_local();
        string date_str = local.format("%Y-%m-%d");
        return Path.build_filename(
            base_dir,
            sanitize_path_segment(account_jid),
            sanitize_path_segment(peer_jid),
            @"$date_str.xhtml"
        );
    }

    public string get_media_dir(string account_jid, string peer_jid) {
        return Path.build_filename(
            base_dir,
            sanitize_path_segment(account_jid),
            sanitize_path_segment(peer_jid),
            "media"
        );
    }

    public bool log_message(
        string account_jid,
        string peer_jid,
        string entry_key,
        string? stanza_id,
        bool sent,
        string sender,
        DateTime time,
        string encryption_name,
        string body
    ) {
        DateTime local = time.to_local();
        string dir_class = sent ? "sent" : "received";
        string time_iso = local.format_iso8601();
        string time_hms = local.format("%H:%M:%S");
        string safe_key = escape_xml(entry_key);
        string safe_stanza = escape_xml(stanza_id ?? "");
        string safe_sender = escape_xml(sender);
        string safe_enc = escape_xml(encryption_name);
        string safe_body = format_body_html(body);

        var sb = new StringBuilder();
        sb.append(@"  <article class=\"entry message $dir_class\" data-entry-key=\"$safe_key\" data-stanza-id=\"$safe_stanza\" data-timestamp=\"$time_iso\" data-encryption=\"$safe_enc\">\n");
        sb.append(@"    <header class=\"meta\"><span class=\"sender\">$safe_sender</span> <time datetime=\"$time_iso\">$time_hms</time> <span class=\"enc\">[$safe_enc]</span></header>\n");
        sb.append(@"    <p class=\"body\">$safe_body</p>\n");
        sb.append("  </article>\n");

        return append_entry(account_jid, peer_jid, time, entry_key, sb.str);
    }

    public bool log_file(
        string account_jid,
        string peer_jid,
        string entry_key,
        bool sent,
        string sender,
        DateTime time,
        string encryption_name,
        string file_name,
        string? mime_type,
        int64 size,
        string? source_local_path
    ) {
        DateTime local = time.to_local();
        string dir_class = sent ? "sent" : "received";
        string time_iso = local.format_iso8601();
        string time_hms = local.format("%H:%M:%S");
        string safe_key = escape_xml(entry_key);
        string safe_sender = escape_xml(sender);
        string safe_enc = escape_xml(encryption_name);
        string display_name = (file_name.length > 0) ? file_name : "attachment";
        string safe_filename = escape_xml(display_name);
        string effective_mime = mime_type ?? "application/octet-stream";
        string safe_mime = escape_xml(effective_mime);

        string? rel_media_href = copy_media_if_available(
            account_jid,
            peer_jid,
            entry_key,
            display_name,
            source_local_path
        );

        var sb = new StringBuilder();
        sb.append(@"  <article class=\"entry file $dir_class\" data-entry-key=\"$safe_key\" data-timestamp=\"$time_iso\" data-encryption=\"$safe_enc\" data-mime=\"$safe_mime\" data-size=\"$size\">\n");
        sb.append(@"    <header class=\"meta\"><span class=\"sender\">$safe_sender</span> <time datetime=\"$time_iso\">$time_hms</time> <span class=\"enc\">[$safe_enc]</span></header>\n");

        if (rel_media_href != null) {
            string safe_href = escape_xml(rel_media_href);
            if (is_image_mime(effective_mime, display_name)) {
                sb.append("    <figure class=\"media-image\">\n");
                sb.append(@"      <a href=\"$safe_href\"><img src=\"$safe_href\" alt=\"$safe_filename\" /></a>\n");
                sb.append(@"      <figcaption>$safe_filename ($size bytes, $safe_mime)</figcaption>\n");
                sb.append("    </figure>\n");
            } else {
                sb.append(@"    <p class=\"body\"><a class=\"attachment\" href=\"$safe_href\">[File] $safe_filename ($size bytes, $safe_mime)</a></p>\n");
            }
        } else {
            sb.append(@"    <p class=\"body\">[File] $safe_filename ($size bytes, $safe_mime)</p>\n");
        }

        sb.append("  </article>\n");
        return append_entry(account_jid, peer_jid, time, entry_key, sb.str);
    }

    public bool log_call(
        string account_jid,
        string peer_jid,
        string entry_key,
        bool outgoing,
        string proposer,
        DateTime time,
        string encryption_name
    ) {
        DateTime local = time.to_local();
        string dir_class = outgoing ? "sent" : "received";
        string label = outgoing ? "Outgoing call" : "Incoming call";
        string time_iso = local.format_iso8601();
        string time_hms = local.format("%H:%M:%S");
        string safe_key = escape_xml(entry_key);
        string safe_proposer = escape_xml(proposer);
        string safe_enc = escape_xml(encryption_name);

        var sb = new StringBuilder();
        sb.append(@"  <article class=\"entry call $dir_class\" data-entry-key=\"$safe_key\" data-timestamp=\"$time_iso\" data-encryption=\"$safe_enc\">\n");
        sb.append(@"    <header class=\"meta\"><span class=\"sender\">$safe_proposer</span> <time datetime=\"$time_iso\">$time_hms</time> <span class=\"enc\">[$safe_enc]</span></header>\n");
        sb.append(@"    <p class=\"body\">[$label]</p>\n");
        sb.append("  </article>\n");

        return append_entry(account_jid, peer_jid, time, entry_key, sb.str);
    }

    private string? copy_media_if_available(
        string account_jid,
        string peer_jid,
        string entry_key,
        string file_name,
        string? source_local_path
    ) {
        if (source_local_path == null || source_local_path.length == 0) {
            return null;
        }
        if (!FileUtils.test(source_local_path, FileTest.EXISTS)) {
            return null;
        }

        string media_dir = get_media_dir(account_jid, peer_jid);
        DirUtils.create_with_parents(media_dir, 0700);

        string safe_prefix = sanitize_path_segment(entry_key);
        string safe_name = sanitize_path_segment(Path.get_basename(file_name));
        string target_name = @"$(safe_prefix)_$(safe_name)";
        string target_path = Path.build_filename(media_dir, target_name);

        if (!FileUtils.test(target_path, FileTest.EXISTS)) {
            try {
                File src = File.new_for_path(source_local_path);
                File dst = File.new_for_path(target_path);
                src.copy(dst, FileCopyFlags.NONE);
            } catch (Error e) {
                warning("xhtml-logger: failed to cache media %s -> %s: %s", source_local_path, target_path, e.message);
                return null;
            }
        }
        return "media/" + target_name;
    }

    private bool append_entry(string account_jid, string peer_jid, DateTime time, string entry_key, string article_xml) {
        write_mutex.lock();
        try {
            string path = get_daily_log_path(account_jid, peer_jid, time);
            string? parent_dir = Path.get_dirname(path);
            if (parent_dir != null) {
                DirUtils.create_with_parents(parent_dir, 0700);
            }

            string doc;
            if (FileUtils.test(path, FileTest.EXISTS)) {
                FileUtils.get_contents(path, out doc);
            } else {
                doc = build_skeleton(account_jid, peer_jid, time);
            }

            string key_marker = @"data-entry-key=\"$(escape_xml(entry_key))\"";
            if (doc.contains(key_marker)) {
                return false;
            }

            string updated;
            int marker_pos = doc.index_of(END_MARKER);
            if (marker_pos >= 0) {
                updated = doc.substring(0, marker_pos) + article_xml + doc.substring(marker_pos);
            } else {
                int main_close = doc.last_index_of("</main>");
                if (main_close >= 0) {
                    updated = doc.substring(0, main_close) + article_xml + "  " + END_MARKER + "\n" + doc.substring(main_close);
                } else {
                    warning("xhtml-logger: malformed log document at %s", path);
                    return false;
                }
            }

            string tmp_path = path + ".tmp";
            FileUtils.set_contents(tmp_path, updated);
            if (FileUtils.rename(tmp_path, path) != 0) {
                warning("xhtml-logger: failed to rename %s -> %s", tmp_path, path);
                return false;
            }
            return true;
        } catch (Error e) {
            warning("xhtml-logger: failed writing log entry: %s", e.message);
            return false;
        } finally {
            write_mutex.unlock();
        }
    }

    public bool redact_entry(
        string account_jid,
        string peer_jid,
        DateTime time,
        string entry_key,
        string? file_name = null
    ) {
        write_mutex.lock();
        try {
            if (file_name != null && file_name.strip().length > 0) {
                string media_dir = get_media_dir(account_jid, peer_jid);
                string safe_prefix = sanitize_path_segment(entry_key);
                string safe_name = sanitize_path_segment(Path.get_basename(file_name));
                string dest_path = Path.build_filename(media_dir, @"$(safe_prefix)_$(safe_name)");
                if (FileUtils.test(dest_path, FileTest.IS_REGULAR)) {
                    if (FileUtils.unlink(dest_path) != 0) {
                        warning("xhtml-logger: failed to unlink retracted media %s", dest_path);
                    }
                }
            }

            string path = get_daily_log_path(account_jid, peer_jid, time);
            if (!FileUtils.test(path, FileTest.IS_REGULAR)) {
                return false;
            }

            string doc;
            FileUtils.get_contents(path, out doc);

            string safe_key = escape_xml(entry_key);
            string marker = @"data-entry-key=\"$safe_key\"";
            int marker_pos = doc.index_of(marker);
            if (marker_pos < 0) {
                return false;
            }

            int article_start = doc.substring(0, marker_pos).last_index_of("<article");
            int article_open_end = doc.index_of(">", marker_pos);
            int header_end = (article_open_end >= 0) ? doc.index_of("</header>", article_open_end) : -1;
            int article_close = (header_end >= 0) ? doc.index_of("</article>", header_end) : -1;
            if (article_start < 0 || article_start >= marker_pos || article_open_end < 0 ||
                    header_end < 0 || article_close < 0 || header_end >= article_close || article_open_end >= header_end) {
                warning("xhtml-logger: cannot locate article structure for key %s in %s", entry_key, path);
                return false;
            }

            string article_open_tag = doc.substring(article_start, article_open_end - article_start + 1);
            if (!article_open_tag.contains("class=\"entry retracted ")) {
                article_open_tag = article_open_tag.replace("class=\"entry ", "class=\"entry retracted ");
            }
            string header_section = doc.substring(article_open_end + 1, (header_end + "</header>".length) - (article_open_end + 1));

            string redacted_article = article_open_tag + header_section + "\n    <p class=\"body retracted\"><em>[此訊息已被收回]</em></p>\n  ";
            string updated = doc.substring(0, article_start) + redacted_article + doc.substring(article_close);

            string tmp_path = path + ".tmp";
            FileUtils.set_contents(tmp_path, updated);
            if (FileUtils.rename(tmp_path, path) != 0) {
                warning("xhtml-logger: failed to rename %s -> %s", tmp_path, path);
                return false;
            }
            return true;
        } catch (Error e) {
            warning("xhtml-logger: failed redacting log entry %s: %s", entry_key, e.message);
            return false;
        } finally {
            write_mutex.unlock();
        }
    }

    private static string build_skeleton(string account_jid, string peer_jid, DateTime time) {
        string date_str = time.to_local().format("%Y-%m-%d");
        string safe_acc = escape_xml(account_jid);
        string safe_peer = escape_xml(peer_jid);
        string safe_date = escape_xml(date_str);

        return @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE html>
<html xmlns=\"http://www.w3.org/1999/xhtml\" lang=\"zh-Hant\">
<head>
  <meta charset=\"UTF-8\" />
  <title>Lingo Chat Log - $safe_peer ($safe_date)</title>
  <style type=\"text/css\">
    body { font-family: system-ui, -apple-system, sans-serif; max-width: 860px; margin: 24px auto; padding: 0 16px; background: #fafafa; color: #1f2328; }
    header h1 { font-size: 1.25rem; margin-bottom: 4px; }
    header p { color: #57606a; font-size: 0.9rem; margin-top: 0; }
    article.entry { margin: 10px 0; padding: 10px 14px; border-radius: 8px; background: #ffffff; border: 1px solid #d0d7de; }
    article.sent { background: #eef6ff; border-color: #b6d4fe; }
    .meta { font-size: 0.8rem; color: #57606a; margin-bottom: 4px; }
    .sender { font-weight: 600; color: #0969da; }
    .body { margin: 0; white-space: pre-wrap; word-break: break-word; }
    figure.media-image { margin: 6px 0 0 0; }
    figure.media-image img { max-width: 480px; max-height: 360px; border-radius: 6px; border: 1px solid #d0d7de; }
    figure.media-image figcaption { font-size: 0.8rem; color: #57606a; margin-top: 4px; }
  </style>
</head>
<body>
  <header>
    <h1>Conversation with $safe_peer</h1>
    <p>Account: $safe_acc | Date: $safe_date</p>
  </header>
  <main id=\"messages\">
  $END_MARKER
  </main>
</body>
</html>
";
    }

    private static bool is_image_mime(string mime_type, string file_name) {
        string lower_mime = mime_type.down();
        if (lower_mime.has_prefix("image/")) return true;
        string lower_name = file_name.down();
        return lower_name.has_suffix(".png") || lower_name.has_suffix(".jpg") ||
               lower_name.has_suffix(".jpeg") || lower_name.has_suffix(".gif") ||
               lower_name.has_suffix(".webp") || lower_name.has_suffix(".svg");
    }

    public static string sanitize_path_segment(string raw) {
        if (raw.length == 0) return "_";
        var sb = new StringBuilder.sized(raw.length);
        for (int i = 0; i < raw.length; i++) {
            char c = raw[i];
            if (c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' ||
                c == '"' || c == '<' || c == '>' || c == '|' || c < 0x20) {
                sb.append_c('_');
            } else {
                sb.append_c(c);
            }
        }
        string cleaned = sb.str.replace("..", "_");
        if (cleaned == "." || cleaned.length == 0) return "_";
        return cleaned;
    }

    private static string strip_invalid_xml_chars(string input) {
        var sb = new StringBuilder.sized(input.length);
        unichar uc;
        for (int i = 0; input.get_next_char(ref i, out uc); ) {
            if (uc == 0x9 || uc == 0xA || uc == 0xD ||
                (uc >= 0x20 && uc <= 0xD7FF) ||
                (uc >= 0xE000 && uc <= 0xFFFD) ||
                (uc >= 0x10000 && uc <= 0x10FFFF)) {
                sb.append_unichar(uc);
            }
        }
        return sb.str;
    }

    private static string escape_xml(string input) {
        return Markup.escape_text(strip_invalid_xml_chars(input));
    }

    private static string format_body_html(string body) {
        string normalized = body.replace("\r\n", "\n").replace("\r", "\n");
        string escaped = escape_xml(normalized);
        return escaped.replace("\n", "<br />\n");
    }
}

}
