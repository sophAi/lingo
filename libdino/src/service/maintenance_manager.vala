using Gee;
using Qlite;

using Dino.Entities;

namespace Dino {

public class BackupResult : Object {
    public string archive_path { get; set; }
    public int64 size_bytes { get; set; }
    public DateTime timestamp { get; set; }
}

public class CleanupStats : Object {
    public int deleted_items { get; set; }
    public int deleted_messages { get; set; }
    public int deleted_files { get; set; }
    public int64 deleted_file_bytes { get; set; }
    public int deleted_logs { get; set; }
    public string? backup_archive_path { get; set; }
}

public class MaintenanceManager : StreamInteractionModule, Object {
    public static ModuleIdentity<MaintenanceManager> IDENTITY = new ModuleIdentity<MaintenanceManager>("maintenance");
    public string id { get { return IDENTITY.id; } }

    private const int SQL_CHUNK_SIZE = 400;

    public signal void backup_completed(BackupResult result);
    public signal void history_cleaned(Conversation? conversation, CleanupStats stats);

    public bool is_busy { get; private set; default = false; }

    private StreamInteractor stream_interactor;
    private Database db;
    private Entities.Settings settings;
    private uint startup_timer_id = 0;
    private uint periodic_timer_id = 0;

    public static void start(StreamInteractor stream_interactor, Database db, Entities.Settings settings) {
        MaintenanceManager m = new MaintenanceManager(stream_interactor, db, settings);
        stream_interactor.add_module(m);
    }

    private MaintenanceManager(StreamInteractor stream_interactor, Database db, Entities.Settings settings) {
        this.stream_interactor = stream_interactor;
        this.db = db;
        this.settings = settings;

        startup_timer_id = Timeout.add_seconds(10, () => {
            startup_timer_id = 0;
            run_due_auto_tasks();
            return Source.REMOVE;
        });

        periodic_timer_id = Timeout.add_seconds(3600, () => {
            run_due_auto_tasks();
            return Source.CONTINUE;
        });
    }

    ~MaintenanceManager() {
        if (startup_timer_id != 0) {
            Source.remove(startup_timer_id);
            startup_timer_id = 0;
        }
        if (periodic_timer_id != 0) {
            Source.remove(periodic_timer_id);
            periodic_timer_id = 0;
        }
    }

    public string get_effective_backup_dir() {
        string configured = settings.backup_dir.strip();
        if (configured != "") {
            return configured;
        }
        return Path.build_filename(Dino.get_storage_dir(), "backups");
    }

    private void run_due_auto_tasks() {
        if (is_busy) return;
        run_due_auto_tasks_async.begin();
    }

    private async void run_due_auto_tasks_async() {
        int64 now = new DateTime.now_utc().to_unix();

        if (settings.cleanup_auto_enabled && (now - settings.last_cleanup_time) >= 86400) {
            try {
                yield cleanup_older_than_days(
                    settings.cleanup_retention_days,
                    settings.cleanup_delete_files,
                    settings.cleanup_delete_logs,
                    settings.cleanup_backup_before
                );
            } catch (Error e) {
                warning("Auto cleanup failed: %s", e.message);
            }
            now = new DateTime.now_utc().to_unix();
        }

        if (settings.backup_enabled && !is_busy) {
            int interval_days = settings.backup_interval_days.clamp(1, 365);
            int64 interval_secs = (int64) interval_days * 86400;
            if ((now - settings.last_backup_time) >= interval_secs) {
                try {
                    yield run_backup();
                } catch (Error e) {
                    warning("Scheduled backup failed: %s", e.message);
                }
            }
        }
    }

    public async BackupResult run_backup(string? custom_dir = null, bool? include_files_override = null) throws Error {
        if (is_busy) {
            throw new IOError.BUSY("維護工作正在進行中");
        }
        is_busy = true;
        try {
            return yield run_backup_internal(custom_dir, include_files_override);
        } finally {
            is_busy = false;
        }
    }

    private async BackupResult run_backup_internal(string? custom_dir, bool? include_files_override) throws Error {
        string dest_dir = (custom_dir != null && custom_dir.strip() != "") ? custom_dir.strip() : get_effective_backup_dir();
        bool include_files = include_files_override != null ? include_files_override : settings.backup_include_files;
        int retention_count = settings.backup_retention_count.clamp(1, 100);

        if (DirUtils.create_with_parents(dest_dir, 0700) != 0) {
            throw new IOError.FAILED("無法建立備份目錄: %s", dest_dir);
        }

        // Flush WAL into encrypted DB files on main thread before copying
        try {
            db.exec("PRAGMA wal_checkpoint(TRUNCATE);");
        } catch (Error e) {
            warning("WAL checkpoint warning before backup: %s", e.message);
        }

        DateTime now_local = new DateTime.now_local();
        string base_stamp = now_local.format("%Y%m%d-%H%M%S");
        string final_path = Path.build_filename(dest_dir, @"lingo-backup-$base_stamp.tar.gz");
        int collision = 1;
        while (FileUtils.test(final_path, FileTest.EXISTS) && collision < 100) {
            final_path = Path.build_filename(dest_dir, @"lingo-backup-$base_stamp-$(collision.to_string()).tar.gz");
            collision++;
        }

        string tmp_archive = final_path + ".tmp";
        string storage_dir = Dino.get_storage_dir();
        string files_dir = FileManager.get_storage_dir();
        string logs_dir = Path.build_filename(storage_dir, "logs");

        // Summarize account count cleanly on main thread for manifest
        int64 active_accounts = db.account.select().with(db.account.enabled, "=", true).count();
        int64 total_accounts = db.account.select().count();

        Error? worker_err = null;
        int64 archive_size = 0;

        SourceFunc resume_cb = run_backup_internal.callback;
        new Thread<void>("lingo-backup-worker", () => {
            string? staging_dir = null;
            try {
                staging_dir = DirUtils.make_tmp("lingo-backup-XXXXXX");
                string stage_db = Path.build_filename(staging_dir, "db");
                DirUtils.create_with_parents(stage_db, 0700);

                bool copied_main_db = false;
                string[] db_names = {"dino.db", "omemo.db", "pgp.db"};
                string[] db_suffixes = {"", "-wal", "-shm"};
                foreach (string db_name in db_names) {
                    foreach (string suffix in db_suffixes) {
                        string fname = db_name + suffix;
                        string src_path = Path.build_filename(storage_dir, fname);
                        if (FileUtils.test(src_path, FileTest.IS_REGULAR)) {
                            File src_f = File.new_for_path(src_path);
                            File dst_f = File.new_for_path(Path.build_filename(stage_db, fname));
                            src_f.copy(dst_f, FileCopyFlags.OVERWRITE);
                            if (fname == "dino.db") {
                                copied_main_db = true;
                            }
                        }
                    }
                }

                if (!copied_main_db) {
                    throw new IOError.NOT_FOUND("找不到主要資料庫 dino.db");
                }

                bool has_logs = false;
                if (FileUtils.test(logs_dir, FileTest.IS_DIR)) {
                    string stage_logs = Path.build_filename(staging_dir, "logs");
                    copy_dir_recursive(logs_dir, stage_logs);
                    has_logs = true;
                }

                bool has_files = false;
                if (include_files && FileUtils.test(files_dir, FileTest.IS_DIR)) {
                    string stage_files = Path.build_filename(staging_dir, "files");
                    copy_dir_recursive(files_dir, stage_files);
                    has_files = true;
                }

                string manifest = @"format=lingo-backup-v1\n"
                    + @"timestamp_iso=$(now_local.format_iso8601())\n"
                    + "encrypted_databases=true\n"
                    + @"includes_logs=$(has_logs)\n"
                    + @"includes_files=$(has_files)\n"
                    + @"accounts_total=$(total_accounts)\n"
                    + @"accounts_enabled=$(active_accounts)\n";
                FileUtils.set_contents(Path.build_filename(staging_dir, "backup-manifest.txt"), manifest);

                string stdout_str;
                string stderr_str;
                int exit_status;
                string[] argv = {"tar", "-czf", tmp_archive, "-C", staging_dir, "."};
                Process.spawn_sync(
                    null,
                    argv,
                    null,
                    SpawnFlags.SEARCH_PATH,
                    null,
                    out stdout_str,
                    out stderr_str,
                    out exit_status
                );
                if (exit_status != 0) {
                    throw new IOError.FAILED("tar 打包失敗 (exit=%d): %s", exit_status, stderr_str.strip());
                }

                if (FileUtils.rename(tmp_archive, final_path) != 0) {
                    throw new IOError.FAILED("無法移動暫存備份檔至目標位置");
                }

                File archive_file = File.new_for_path(final_path);
                FileInfo info = archive_file.query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE);
                archive_size = info.get_size();
            } catch (Error e) {
                worker_err = e;
                if (FileUtils.test(tmp_archive, FileTest.EXISTS)) {
                    FileUtils.unlink(tmp_archive);
                }
            } finally {
                if (staging_dir != null && FileUtils.test(staging_dir, FileTest.IS_DIR)) {
                    remove_dir_recursive(staging_dir);
                }
                Idle.add((owned) resume_cb);
            }
        });
        yield;

        if (worker_err != null) {
            throw worker_err;
        }

        rotate_backups(dest_dir, retention_count);
        settings.last_backup_time = now_local.to_unix();

        BackupResult result = new BackupResult() {
            archive_path = final_path,
            size_bytes = archive_size,
            timestamp = now_local
        };
        backup_completed(result);
        return result;
    }

    public async CleanupStats cleanup_older_than_days(int days, bool delete_files, bool delete_logs, bool backup_first) throws Error {
        if (is_busy) {
            throw new IOError.BUSY("維護工作正在進行中");
        }
        is_busy = true;
        try {
            string? backup_path = null;
            if (backup_first) {
                BackupResult bres = yield run_backup_internal(null, null);
                backup_path = bres.archive_path;
            }

            int clamped_days = days.clamp(1, 3650);
            DateTime now_utc = new DateTime.now_utc();
            DateTime cutoff_utc = now_utc.add_days(-clamped_days);
            long cutoff_unix = (long) cutoff_utc.to_unix();

            Gee.List<int> ci_ids = new ArrayList<int>();
            Gee.List<int> msg_ids = new ArrayList<int>();
            Gee.List<int> ft_ids = new ArrayList<int>();
            Gee.List<int> call_ids = new ArrayList<int>();

            foreach (Row row in db.content_item.select({db.content_item.id, db.content_item.content_type, db.content_item.foreign_id})
                    .with(db.content_item.time, "<", cutoff_unix)) {
                collect_content_item_row(row, ci_ids, msg_ids, ft_ids, call_ids);
            }

            CleanupStats stats = execute_db_cleanup(ci_ids, msg_ids, ft_ids, call_ids, delete_files, -1);
            stats.backup_archive_path = backup_path;

            if (delete_logs) {
                DateTime cutoff_local = cutoff_utc.to_local();
                stats.deleted_logs = prune_logs_before_date(cutoff_local);
            }

            settings.last_cleanup_time = now_utc.to_unix();
            history_cleaned(null, stats);
            return stats;
        } finally {
            is_busy = false;
        }
    }

    public async CleanupStats cleanup_conversation(Conversation conversation, bool delete_files, bool delete_logs, bool backup_first) throws Error {
        if (is_busy) {
            throw new IOError.BUSY("維護工作正在進行中");
        }
        is_busy = true;
        try {
            string? backup_path = null;
            if (backup_first) {
                BackupResult bres = yield run_backup_internal(null, null);
                backup_path = bres.archive_path;
            }

            Gee.List<int> ci_ids = new ArrayList<int>();
            Gee.List<int> msg_ids = new ArrayList<int>();
            Gee.List<int> ft_ids = new ArrayList<int>();
            Gee.List<int> call_ids = new ArrayList<int>();

            foreach (Row row in db.content_item.select({db.content_item.id, db.content_item.content_type, db.content_item.foreign_id})
                    .with(db.content_item.conversation_id, "=", conversation.id)) {
                collect_content_item_row(row, ci_ids, msg_ids, ft_ids, call_ids);
            }

            CleanupStats stats = execute_db_cleanup(ci_ids, msg_ids, ft_ids, call_ids, delete_files, conversation.id);
            stats.backup_archive_path = backup_path;

            conversation.read_up_to = null;
            conversation.read_up_to_item = -1;

            if (delete_logs) {
                stats.deleted_logs = remove_conversation_logs(
                    conversation.account.bare_jid.to_string(),
                    conversation.counterpart.bare_jid.to_string(),
                    delete_files
                );
            }

            history_cleaned(conversation, stats);
            return stats;
        } finally {
            is_busy = false;
        }
    }

    private void collect_content_item_row(Row row, Gee.List<int> ci_ids, Gee.List<int> msg_ids, Gee.List<int> ft_ids, Gee.List<int> call_ids) {
        int id = row[db.content_item.id];
        int ctype = row[db.content_item.content_type];
        int foreign_id = row[db.content_item.foreign_id];
        ci_ids.add(id);
        switch (ctype) {
            case 1:
                if (foreign_id > 0) msg_ids.add(foreign_id);
                break;
            case 2:
                if (foreign_id > 0) ft_ids.add(foreign_id);
                break;
            case 3:
                if (foreign_id > 0) call_ids.add(foreign_id);
                break;
        }
    }

    private CleanupStats execute_db_cleanup(
        Gee.List<int> ci_ids,
        Gee.List<int> msg_ids,
        Gee.List<int> ft_ids,
        Gee.List<int> call_ids,
        bool delete_files,
        int target_conversation_id
    ) throws Error {
        CleanupStats stats = new CleanupStats();
        if (ci_ids.size == 0) {
            return stats;
        }

        // Collect candidate physical file paths and HTTP-linked companion message IDs before deleting DB rows
        Gee.List<string> candidate_file_paths = new ArrayList<string>();
        Gee.List<int> extra_msg_ids = new ArrayList<int>();

        for (int start = 0; start < ft_ids.size; start += SQL_CHUNK_SIZE) {
            string csv = build_int_csv(ft_ids, start, SQL_CHUNK_SIZE);
            RowIterator it = db.query_sql(@"SELECT path, provider, info FROM file_transfer WHERE id IN ($csv)");
            while (it.next()) {
                Row row = it.get();
                string? p = row[db.file_transfer.path];
                if (p != null && p.strip() != "" && !candidate_file_paths.contains(p)) {
                    candidate_file_paths.add(p);
                }
                int provider = row[db.file_transfer.provider];
                string? info = row[db.file_transfer.info];
                int parsed_msg_id = 0;
                if (provider == 0 && info != null && int.try_parse(info, out parsed_msg_id) && parsed_msg_id > 0) {
                    if (!msg_ids.contains(parsed_msg_id) && !extra_msg_ids.contains(parsed_msg_id)) {
                        extra_msg_ids.add(parsed_msg_id);
                    }
                }
            }
        }

        db.exec("BEGIN TRANSACTION;");
        try {
            exec_chunked_in("DELETE FROM reaction WHERE content_item_id IN", ci_ids);
            exec_chunked_in("DELETE FROM reply WHERE quoted_message_id IN", ci_ids);

            if (target_conversation_id > 0) {
                db.exec(@"UPDATE conversation SET read_up_to = NULL, read_up_to_item = -1 WHERE id = $target_conversation_id;");
            } else {
                exec_chunked_in("UPDATE conversation SET read_up_to_item = -1 WHERE read_up_to_item IN", ci_ids);
            }

            exec_chunked_in("DELETE FROM content_item WHERE id IN", ci_ids);

            // Include companion HTTP-transfer messages if no remaining content_item references them
            foreach (int extra_id in extra_msg_ids) {
                int64 ref_count = db.content_item.select()
                        .with(db.content_item.content_type, "=", 1)
                        .with(db.content_item.foreign_id, "=", extra_id)
                        .count();
                if (ref_count == 0) {
                    msg_ids.add(extra_id);
                }
            }

            if (msg_ids.size > 0) {
                if (target_conversation_id <= 0) {
                    exec_chunked_in("UPDATE conversation SET read_up_to = NULL WHERE read_up_to IN", msg_ids);
                }
                exec_chunked_in("DELETE FROM body_meta WHERE message_id IN", msg_ids);
                exec_chunked_in("DELETE FROM message_correction WHERE message_id IN", msg_ids);
                exec_chunked_in("DELETE FROM reply WHERE message_id IN", msg_ids);
                exec_chunked_in("DELETE FROM real_jid WHERE message_id IN", msg_ids);
                // BEFORE DELETE trigger _fts_bd_message automatically removes FTS4 rows from _fts_message
                exec_chunked_in("DELETE FROM message WHERE id IN", msg_ids);
            }

            if (ft_ids.size > 0) {
                exec_chunked_in("DELETE FROM file_hashes WHERE id IN", ft_ids);
                exec_chunked_in("DELETE FROM file_thumbnails WHERE id IN", ft_ids);
                exec_chunked_in("DELETE FROM sfs_sources WHERE file_transfer_id IN", ft_ids);
                exec_chunked_in("DELETE FROM file_transfer WHERE id IN", ft_ids);
            }

            if (call_ids.size > 0) {
                exec_chunked_in("DELETE FROM call_counterpart WHERE call_id IN", call_ids);
                exec_chunked_in("DELETE FROM call WHERE id IN", call_ids);
            }

            db.exec("COMMIT;");
        } catch (Error e) {
            try {
                db.exec("ROLLBACK;");
            } catch (Error rb_err) {
                warning("Cleanup rollback failed: %s", rb_err.message);
            }
            throw e;
        }

        // Reset in-memory caches and active conversation read pointers that were deleted
        MessageStorage? msg_storage = stream_interactor.get_module(MessageStorage.IDENTITY);
        if (msg_storage != null) {
            msg_storage.clear_cache();
        }
        ConversationManager? conv_mgr = stream_interactor.get_module(ConversationManager.IDENTITY);
        if (conv_mgr != null) {
            foreach (Conversation active_conv in conv_mgr.get_active_conversations()) {
                if (target_conversation_id > 0) {
                    if (active_conv.id == target_conversation_id) {
                        active_conv.read_up_to = null;
                        active_conv.read_up_to_item = -1;
                    }
                } else {
                    if (active_conv.read_up_to_item > 0 && ci_ids.contains(active_conv.read_up_to_item)) {
                        active_conv.read_up_to_item = -1;
                    }
                    if (active_conv.read_up_to != null && msg_ids.contains(active_conv.read_up_to.id)) {
                        active_conv.read_up_to = null;
                    }
                }
            }
        }

        try {
            db.exec("VACUUM;");
        } catch (Error e) {
            warning("VACUUM after cleanup failed: %s", e.message);
        }

        if (delete_files && candidate_file_paths.size > 0) {
            string files_dir = FileManager.get_storage_dir();
            string? canonical_files_dir = canonicalize_existing(files_dir);
            foreach (string rel_or_abs in candidate_file_paths) {
                int64 use_count = db.file_transfer.select().with(db.file_transfer.path, "=", rel_or_abs).count();
                if (use_count > 0) continue;

                string candidate = Path.is_absolute(rel_or_abs) ? rel_or_abs : Path.build_filename(files_dir, rel_or_abs);
                if (!FileUtils.test(candidate, FileTest.IS_REGULAR)) continue;

                // Safety check: only delete regular files residing within FileManager storage directory
                string? canonical_target = canonicalize_existing(candidate);
                if (canonical_files_dir != null && canonical_target != null && canonical_target.has_prefix(canonical_files_dir + "/")) {
                    try {
                        File f = File.new_for_path(canonical_target);
                        FileInfo fi = f.query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE);
                        int64 fsize = fi.get_size();
                        if (FileUtils.unlink(canonical_target) == 0) {
                            stats.deleted_files++;
                            stats.deleted_file_bytes += fsize;
                        }
                    } catch (Error e) {
                        warning("Failed removing attachment %s: %s", canonical_target, e.message);
                    }
                }
            }
        }

        stats.deleted_items = ci_ids.size;
        stats.deleted_messages = msg_ids.size;
        return stats;
    }

    private void exec_chunked_in(string sql_prefix, Gee.List<int> ids) throws Error {
        for (int start = 0; start < ids.size; start += SQL_CHUNK_SIZE) {
            string csv = build_int_csv(ids, start, SQL_CHUNK_SIZE);
            if (csv != "") {
                db.exec(@"$sql_prefix ($csv);");
            }
        }
    }

    private string build_int_csv(Gee.List<int> ids, int start, int limit) {
        StringBuilder sb = new StringBuilder();
        int end = int.min(ids.size, start + limit);
        for (int i = start; i < end; i++) {
            if (i > start) sb.append_c(',');
            sb.append(ids[i].to_string());
        }
        return sb.str;
    }

    private void rotate_backups(string dest_dir, int keep_count) {
        try {
            Dir dir = Dir.open(dest_dir);
            Gee.List<string> backups = new ArrayList<string>();
            string? name;
            while ((name = dir.read_name()) != null) {
                if (name.has_prefix("lingo-backup-") && name.has_suffix(".tar.gz")) {
                    string full = Path.build_filename(dest_dir, name);
                    if (FileUtils.test(full, FileTest.IS_REGULAR)) {
                        backups.add(full);
                    }
                }
            }
            if (backups.size <= keep_count) return;

            // Sort newest first by modification time, breaking ties by filename descending
            backups.sort((a, b) => {
                int64 ma = get_mtime_unix(a);
                int64 mb = get_mtime_unix(b);
                if (ma != mb) return (mb > ma) ? 1 : -1;
                return strcmp(b, a);
            });

            for (int i = keep_count; i < backups.size; i++) {
                FileUtils.unlink(backups[i]);
            }
        } catch (Error e) {
            warning("Failed rotating backups in %s: %s", dest_dir, e.message);
        }
    }

    private int64 get_mtime_unix(string path) {
        try {
            FileInfo info = File.new_for_path(path).query_info(FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
            DateTime? dt = info.get_modification_date_time();
            return dt != null ? dt.to_unix() : 0;
        } catch (Error e) {
            return 0;
        }
    }

    private int prune_logs_before_date(DateTime cutoff_local) {
        int removed = 0;
        string logs_root = Path.build_filename(Dino.get_storage_dir(), "logs");
        if (!FileUtils.test(logs_root, FileTest.IS_DIR)) return 0;

        string cutoff_ymd = cutoff_local.format("%Y-%m-%d");
        try {
            Dir acct_dir = Dir.open(logs_root);
            string? acct_name;
            while ((acct_name = acct_dir.read_name()) != null) {
                string acct_path = Path.build_filename(logs_root, acct_name);
                if (!FileUtils.test(acct_path, FileTest.IS_DIR)) continue;

                Dir peer_dir = Dir.open(acct_path);
                string? peer_name;
                while ((peer_name = peer_dir.read_name()) != null) {
                    string peer_path = Path.build_filename(acct_path, peer_name);
                    if (!FileUtils.test(peer_path, FileTest.IS_DIR)) continue;

                    Dir entry_dir = Dir.open(peer_path);
                    string? fname;
                    while ((fname = entry_dir.read_name()) != null) {
                        if (fname.length == 16 && fname.has_suffix(".xhtml") && is_ymd_prefix(fname)) {
                            string ymd = fname.substring(0, 10);
                            if (strcmp(ymd, cutoff_ymd) < 0) {
                                string fpath = Path.build_filename(peer_path, fname);
                                if (FileUtils.test(fpath, FileTest.IS_REGULAR) && FileUtils.unlink(fpath) == 0) {
                                    removed++;
                                }
                            }
                        }
                    }
                    DirUtils.remove(peer_path);
                }
                DirUtils.remove(acct_path);
            }
        } catch (Error e) {
            warning("Failed pruning XHTML logs: %s", e.message);
        }
        return removed;
    }

    private int remove_conversation_logs(string account_jid, string peer_jid, bool delete_media) {
        int removed = 0;
        string logs_root = Path.build_filename(Dino.get_storage_dir(), "logs");
        string peer_dir_path = Path.build_filename(logs_root, sanitize_path_segment(account_jid), sanitize_path_segment(peer_jid));
        if (!FileUtils.test(peer_dir_path, FileTest.IS_DIR)) return 0;

        try {
            Dir d = Dir.open(peer_dir_path);
            string? fname;
            while ((fname = d.read_name()) != null) {
                if (fname.has_suffix(".xhtml")) {
                    string full = Path.build_filename(peer_dir_path, fname);
                    if (FileUtils.test(full, FileTest.IS_REGULAR) && FileUtils.unlink(full) == 0) {
                        removed++;
                    }
                }
            }
            if (delete_media) {
                string media_dir = Path.build_filename(peer_dir_path, "media");
                if (FileUtils.test(media_dir, FileTest.IS_DIR)) {
                    remove_dir_recursive(media_dir);
                }
            }
            DirUtils.remove(peer_dir_path);
        } catch (Error e) {
            warning("Failed removing conversation logs in %s: %s", peer_dir_path, e.message);
        }
        return removed;
    }

    private static bool is_ymd_prefix(string fname) {
        if (fname.length < 10) return false;
        return fname[4] == '-' && fname[7] == '-'
            && fname[0].isdigit() && fname[1].isdigit() && fname[2].isdigit() && fname[3].isdigit()
            && fname[5].isdigit() && fname[6].isdigit() && fname[8].isdigit() && fname[9].isdigit();
    }

    private static string sanitize_path_segment(string raw) {
        if (raw.length == 0 || raw == "." || raw == "..") {
            return "_";
        }
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < raw.length; i++) {
            char c = raw[i];
            if (c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|' || c < 0x20) {
                sb.append_c('_');
            } else {
                sb.append_c(c);
            }
        }
        string cleaned = sb.str.replace("..", "_");
        return (cleaned.length == 0 || cleaned == ".") ? "_" : cleaned;
    }

    private static string? canonicalize_existing(string path) {
        try {
            return File.new_for_path(path).resolve_relative_path("").get_path();
        } catch (Error e) {
            return Path.is_absolute(path) ? path : null;
        }
    }

    private static void copy_dir_recursive(string src, string dst) throws Error {
        DirUtils.create_with_parents(dst, 0700);
        Dir dir = Dir.open(src);
        string? name;
        while ((name = dir.read_name()) != null) {
            string src_child = Path.build_filename(src, name);
            string dst_child = Path.build_filename(dst, name);
            if (FileUtils.test(src_child, FileTest.IS_DIR)) {
                copy_dir_recursive(src_child, dst_child);
            } else if (FileUtils.test(src_child, FileTest.IS_REGULAR)) {
                File.new_for_path(src_child).copy(File.new_for_path(dst_child), FileCopyFlags.OVERWRITE);
            }
        }
    }

    private static void remove_dir_recursive(string path) {
        try {
            Dir dir = Dir.open(path);
            string? name;
            while ((name = dir.read_name()) != null) {
                string child = Path.build_filename(path, name);
                if (FileUtils.test(child, FileTest.IS_DIR)) {
                    remove_dir_recursive(child);
                } else {
                    FileUtils.unlink(child);
                }
            }
            DirUtils.remove(path);
        } catch (Error e) {
            warning("Failed removing directory %s: %s", path, e.message);
        }
    }
}

}
