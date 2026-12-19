using Gee;
using Qlite;

using Dino.Entities;

namespace Dino {

public class BackupResult : Object {
    public string archive_path { get; set; }
    public int64 size_bytes { get; set; }
    public DateTime timestamp { get; set; }
}

public errordomain RestoreError {
    INVALID_ARCHIVE,
    UNSAFE_ARCHIVE_PATH,
    DB_KEY_REQUIRED,
    NO_MATCHING_ACCOUNT,
    FAILED
}

public class CleanupStats : Object {
    public int deleted_items { get; set; }
    public int deleted_messages { get; set; }
    public int deleted_files { get; set; }
    public int64 deleted_file_bytes { get; set; }
    public int deleted_logs { get; set; }
    public string? backup_archive_path { get; set; }
}

public class RestoreStats : Object {
    public string source_mode { get; set; default = ""; }
    public int restored_messages { get; set; }
    public int restored_files { get; set; }
    public int skipped_duplicates { get; set; }
    public int restored_attachments { get; set; }
    public int restored_logs { get; set; }
}

public class MaintenanceManager : StreamInteractionModule, Object {
    public static ModuleIdentity<MaintenanceManager> IDENTITY = new ModuleIdentity<MaintenanceManager>("maintenance");
    public string id { get { return IDENTITY.id; } }

    private const int SQL_CHUNK_SIZE = 400;

    public signal void backup_completed(BackupResult result);
    public signal void history_cleaned(Conversation? conversation, CleanupStats stats);
    public signal void history_restored(RestoreStats stats);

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

    public string get_effective_logs_dir() {
        string configured = settings.history_logs_dir.strip();
        if (configured != "") {
            return configured;
        }
        return Path.build_filename(Dino.get_storage_dir(), "logs");
    }

    public async int migrate_logs_directory(string src_dir, string dst_dir) throws Error {
        string src = src_dir.strip();
        string dst = dst_dir.strip();
        if (src == "" || dst == "" || !FileUtils.test(src, FileTest.IS_DIR)) {
            return 0;
        }
        string? canon_src = canonicalize_existing(src);
        string? canon_dst = canonicalize_existing(dst);
        if (canon_src != null && canon_dst != null) {
            if (canon_src == canon_dst) return 0;
            if (canon_dst.has_prefix(canon_src + "/")) {
                throw new IOError.INVALID_ARGUMENT("目標資料夾不可位於原本的對話紀錄資料夾內");
            }
        }

        int copied = 0;
        Error? worker_err = null;
        SourceFunc resume_cb = migrate_logs_directory.callback;
        new Thread<void>("lingo-logs-migrate", () => {
            try {
                copied = copy_missing_dir_recursive(src, dst);
            } catch (Error e) {
                worker_err = e;
            } finally {
                Idle.add((owned) resume_cb);
            }
        });
        yield;
        if (worker_err != null) {
            throw worker_err;
        }
        return copied;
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
        string logs_dir = get_effective_logs_dir();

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
        string logs_root = get_effective_logs_dir();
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
        string logs_root = get_effective_logs_dir();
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

    private static int copy_missing_dir_recursive(string src, string dst) throws Error {
        int copied = 0;
        DirUtils.create_with_parents(dst, 0700);
        Dir dir = Dir.open(src);
        string? name;
        while ((name = dir.read_name()) != null) {
            if (name == "." || name == "..") continue;
            string src_child = Path.build_filename(src, name);
            string dst_child = Path.build_filename(dst, name);
            if (FileUtils.test(src_child, FileTest.IS_SYMLINK)) continue;
            if (FileUtils.test(src_child, FileTest.IS_DIR)) {
                copied += copy_missing_dir_recursive(src_child, dst_child);
            } else if (FileUtils.test(src_child, FileTest.IS_REGULAR) && !FileUtils.test(dst_child, FileTest.EXISTS)) {
                File.new_for_path(src_child).copy(File.new_for_path(dst_child), FileCopyFlags.NONE);
                copied++;
            }
        }
        return copied;
    }

    public async RestoreStats restore_from_backup_archive(
        string archive_path,
        string? custom_db_key = null,
        bool force_xhtml_fallback = false
    ) throws Error {
        if (is_busy) {
            throw new IOError.BUSY("維護工作正在進行中");
        }
        is_busy = true;
        string? staging_dir = null;
        try {
            if (!FileUtils.test(archive_path, FileTest.IS_REGULAR)) {
                throw new RestoreError.INVALID_ARCHIVE("找不到備份檔案：%s", archive_path);
            }

            Error? extract_err = null;
            SourceFunc resume_cb = restore_from_backup_archive.callback;
            new Thread<void>("lingo-restore-extract", () => {
                try {
                    string list_out, list_err;
                    int list_rc;
                    string[] list_argv = {"tar", "-tzf", archive_path};
                    Process.spawn_sync(null, list_argv, null, SpawnFlags.SEARCH_PATH, null, out list_out, out list_err, out list_rc);
                    if (list_rc != 0) {
                        throw new RestoreError.INVALID_ARCHIVE("無法讀取備份壓縮檔 (exit=%d): %s", list_rc, list_err.strip());
                    }

                    foreach (string raw_line in list_out.split("\n")) {
                        string entry = raw_line.strip();
                        if (entry.length == 0) continue;
                        if (entry.has_prefix("/") || entry.has_prefix("\\")) {
                            throw new RestoreError.UNSAFE_ARCHIVE_PATH("備份檔包含不安全的絕對路徑：%s", entry);
                        }
                        foreach (string seg in entry.split("/")) {
                            if (seg == "..") {
                                throw new RestoreError.UNSAFE_ARCHIVE_PATH("備份檔包含不安全的上層目錄路徑：%s", entry);
                            }
                        }
                    }

                    staging_dir = DirUtils.make_tmp("lingo-restore-XXXXXX");
                    string ext_out, ext_err;
                    int ext_rc;
                    string[] ext_argv = {"tar", "-xzf", archive_path, "-C", staging_dir, "--no-same-owner", "--no-same-permissions"};
                    Process.spawn_sync(null, ext_argv, null, SpawnFlags.SEARCH_PATH, null, out ext_out, out ext_err, out ext_rc);
                    if (ext_rc != 0) {
                        throw new RestoreError.INVALID_ARCHIVE("解壓縮備份檔失敗 (exit=%d): %s", ext_rc, ext_err.strip());
                    }
                } catch (Error e) {
                    extract_err = e;
                } finally {
                    Idle.add((owned) resume_cb);
                }
            });
            yield;

            if (extract_err != null) {
                throw extract_err;
            }

            string backup_db_path = Path.build_filename(staging_dir, "db", "dino.db");
            string backup_logs_dir = Path.build_filename(staging_dir, "logs");
            string backup_files_dir = Path.build_filename(staging_dir, "files");
            bool has_db = FileUtils.test(backup_db_path, FileTest.IS_REGULAR);
            bool has_logs = FileUtils.test(backup_logs_dir, FileTest.IS_DIR);

            if (!has_db && !has_logs) {
                throw new RestoreError.INVALID_ARCHIVE("此壓縮檔不包含 db/dino.db 或 logs/ 對話紀錄");
            }

            RestoreStats stats = new RestoreStats();
            if (!force_xhtml_fallback && has_db) {
                merge_from_backup_db(backup_db_path, custom_db_key, stats);
                if (FileUtils.test(backup_files_dir, FileTest.IS_DIR)) {
                    stats.restored_attachments += copy_missing_dir_recursive(backup_files_dir, FileManager.get_storage_dir());
                }
                if (has_logs) {
                    stats.restored_logs += copy_missing_dir_recursive(backup_logs_dir, get_effective_logs_dir());
                }
                stats.source_mode = "db_merge";
            } else if (has_logs) {
                import_xhtml_tree_internal(backup_logs_dir, stats);
                stats.restored_logs += copy_missing_dir_recursive(backup_logs_dir, get_effective_logs_dir());
                stats.source_mode = "xhtml_import";
            } else {
                throw new RestoreError.INVALID_ARCHIVE("此備份不包含可用的 XHTML 文字紀錄可供匯入");
            }

            clear_runtime_caches();
            history_restored(stats);
            return stats;
        } finally {
            if (staging_dir != null && FileUtils.test(staging_dir, FileTest.IS_DIR)) {
                remove_dir_recursive(staging_dir);
            }
            is_busy = false;
        }
    }

    public async RestoreStats restore_from_xhtml_file(
        string xhtml_path,
        Account? target_account = null,
        Xmpp.Jid? target_peer = null
    ) throws Error {
        if (is_busy) {
            throw new IOError.BUSY("維護工作正在進行中");
        }
        is_busy = true;
        try {
            if (!FileUtils.test(xhtml_path, FileTest.IS_REGULAR)) {
                throw new RestoreError.INVALID_ARCHIVE("找不到 XHTML 紀錄檔：%s", xhtml_path);
            }
            RestoreStats stats = new RestoreStats() { source_mode = "xhtml_import" };
            import_xhtml_file_internal(xhtml_path, target_account, target_peer, stats);
            clear_runtime_caches();
            history_restored(stats);
            return stats;
        } finally {
            is_busy = false;
        }
    }

    private void clear_runtime_caches() {
        MessageStorage? msg_storage = stream_interactor.get_module(MessageStorage.IDENTITY);
        if (msg_storage != null) {
            msg_storage.clear_cache();
        }
        FileTransferStorage? ft_storage = stream_interactor.get_module(FileTransferStorage.IDENTITY);
        if (ft_storage != null) {
            ft_storage.clear_cache();
        }
    }

    private HashSet<string> list_sqlite_tables(Qlite.Database qdb) {
        var tables = new HashSet<string>();
        RowIterator it = qdb.query_sql("SELECT name FROM sqlite_master WHERE type='table'");
        while (it.next()) {
            string? tname = it.get().get_text("name", "sqlite_master");
            if (tname != null) tables.add(tname);
        }
        return tables;
    }

    private void merge_from_backup_db(string backup_db_path, string? custom_db_key, RestoreStats stats) throws Error {
        var backup_db = new Qlite.Database(backup_db_path, 0);
        try {
            backup_db.open_readonly_with_key(custom_db_key, Dino.get_storage_dir());
        } catch (Qlite.DatabaseError.KEY_FAILED e) {
            throw new RestoreError.DB_KEY_REQUIRED("無法使用目前金鑰解密備份資料庫，請輸入原資料庫金鑰或改從 XHTML 紀錄匯入");
        } catch (Qlite.DatabaseError e) {
            throw new RestoreError.INVALID_ARCHIVE("無法開啟備份資料庫：%s", e.message);
        }

        var tables = list_sqlite_tables(backup_db);
        if (!tables.contains("account") || !tables.contains("jid") || !tables.contains("message")) {
            throw new RestoreError.INVALID_ARCHIVE("備份資料庫缺少必要資料表");
        }

        // Map backup account IDs to existing live accounts by bare_jid (never overwrite credentials/OMEMO/PGP)
        var live_accounts_by_jid = new HashMap<string, Account>();
        foreach (Account acc in db.get_accounts()) {
            live_accounts_by_jid[acc.bare_jid.to_string().down()] = acc;
        }
        var acct_map = new HashMap<int, Account>();
        RowIterator acc_it = backup_db.query_sql("SELECT id, bare_jid FROM account");
        while (acc_it.next()) {
            Row r = acc_it.get();
            int old_id = (int) r.get_integer("id", "account");
            string? bjid = r.get_text("bare_jid", "account");
            if (bjid == null) continue;
            Account? live_acc = live_accounts_by_jid[bjid.down()];
            if (live_acc != null) {
                acct_map[old_id] = live_acc;
            }
        }
        if (acct_map.size == 0) {
            throw new RestoreError.NO_MATCHING_ACCOUNT("備份中的帳號尚未在目前設定檔登入，請先新增對應帳號後再恢復");
        }

        // Map backup JID IDs to live JID IDs
        var jid_map = new HashMap<int, int>();
        RowIterator jid_it = backup_db.query_sql("SELECT id, bare_jid FROM jid");
        while (jid_it.next()) {
            Row r = jid_it.get();
            int old_id = (int) r.get_integer("id", "jid");
            string? bare = r.get_text("bare_jid", "jid");
            if (bare == null || bare.length == 0) continue;
            try {
                jid_map[old_id] = db.get_jid_id(new Xmpp.Jid(bare));
            } catch (Xmpp.InvalidJidError e) {
                continue;
            }
        }

        ConversationManager? conv_mgr = stream_interactor.get_module(ConversationManager.IDENTITY);
        var conv_id_map = new HashMap<int, int>();
        var msg_id_map = new HashMap<int, int>();
        var inserted_msg_ids = new HashSet<int>();
        var ft_id_map = new HashMap<int, int>();
        var inserted_ft_ids = new HashSet<int>();
        var ci_id_map = new HashMap<int, int>();

        db.exec("BEGIN TRANSACTION;");
        try {
            // 1. Conversations
            if (tables.contains("conversation")) {
                RowIterator conv_it = backup_db.query_sql("SELECT id, account_id, jid_id, resource, type, encryption FROM conversation");
                while (conv_it.next()) {
                    Row r = conv_it.get();
                    int old_cid = (int) r.get_integer("id", "conversation");
                    int old_aid = (int) r.get_integer("account_id", "conversation");
                    int old_jid = (int) r.get_integer("jid_id", "conversation");
                    if (!acct_map.has_key(old_aid) || !jid_map.has_key(old_jid)) continue;

                    Account live_acc = acct_map[old_aid];
                    int live_jid_id = jid_map[old_jid];
                    int ctype = (int) r.get_integer("type", "conversation");
                    string? res = r.get_text("resource", "conversation");
                    int enc = r.has_integer("encryption", "conversation") ? (int) r.get_integer("encryption", "conversation") : (int) Encryption.NONE;

                    Conversation? live_conv = null;
                    if (conv_mgr != null) {
                        try {
                            Xmpp.Jid peer_jid = db.get_jid_by_id(live_jid_id);
                            if (res != null && res.length > 0 && ctype == (int) Conversation.Type.GROUPCHAT_PM) {
                                peer_jid = peer_jid.with_resource(res);
                            }
                            live_conv = conv_mgr.get_conversation(peer_jid, live_acc, (Conversation.Type) ctype);
                            if (live_conv == null) {
                                live_conv = conv_mgr.create_conversation(peer_jid, live_acc, (Conversation.Type) ctype);
                            }
                        } catch (Error e) {
                            live_conv = null;
                        }
                    }

                    if (live_conv != null && live_conv.id > 0) {
                        conv_id_map[old_cid] = live_conv.id;
                    } else {
                        QueryBuilder q = db.conversation.select({db.conversation.id})
                            .with(db.conversation.account_id, "=", live_acc.id)
                            .with(db.conversation.jid_id, "=", live_jid_id)
                            .with(db.conversation.type_, "=", ctype);
                        if (res != null && res.length > 0) {
                            q.with(db.conversation.resource, "=", res);
                        }
                        RowOption existing = q.single().row();
                        if (existing.is_present()) {
                            conv_id_map[old_cid] = existing[db.conversation.id];
                        } else {
                            var ib = db.conversation.insert()
                                .value(db.conversation.account_id, live_acc.id)
                                .value(db.conversation.jid_id, live_jid_id)
                                .value(db.conversation.type_, ctype)
                                .value(db.conversation.active, false)
                                .value(db.conversation.encryption, enc);
                            if (res != null) ib.value(db.conversation.resource, res);
                            conv_id_map[old_cid] = (int) ib.perform();
                        }
                    }
                }
            }

            // 2. Messages (dedup by stanza_id / server_id or content tuple)
            RowIterator msg_it = backup_db.query_sql(
                "SELECT id, stanza_id, server_id, account_id, counterpart_id, counterpart_resource, our_resource, direction, type, time, local_time, body, encryption, marked FROM message"
            );
            while (msg_it.next()) {
                Row r = msg_it.get();
                int old_mid = (int) r.get_integer("id", "message");
                int old_aid = (int) r.get_integer("account_id", "message");
                int old_cpid = (int) r.get_integer("counterpart_id", "message");
                if (!acct_map.has_key(old_aid) || !jid_map.has_key(old_cpid)) continue;

                Account live_acc = acct_map[old_aid];
                int live_cpid = jid_map[old_cpid];
                string? stanza_id = r.get_text("stanza_id", "message");
                string? server_id = r.get_text("server_id", "message");
                string? cp_res = r.get_text("counterpart_resource", "message");
                string? our_res = r.get_text("our_resource", "message");
                bool dir = r.get_integer("direction", "message") != 0;
                int mtype = (int) r.get_integer("type", "message");
                long mtime = r.get_integer("time", "message");
                long mlocal = r.has_integer("local_time", "message") ? r.get_integer("local_time", "message") : mtime;
                string? body = r.get_text("body", "message");
                int enc = r.has_integer("encryption", "message") ? (int) r.get_integer("encryption", "message") : 0;
                int marked = r.has_integer("marked", "message") ? (int) r.get_integer("marked", "message") : 0;

                int existing_id = find_existing_message_id(live_acc.id, live_cpid, stanza_id, server_id, dir, mtype, mtime, body);
                if (existing_id > 0) {
                    msg_id_map[old_mid] = existing_id;
                    stats.skipped_duplicates++;
                    continue;
                }

                var ib = db.message.insert()
                    .value(db.message.account_id, live_acc.id)
                    .value(db.message.counterpart_id, live_cpid)
                    .value(db.message.direction, dir)
                    .value(db.message.type_, mtype)
                    .value(db.message.time, mtime)
                    .value(db.message.local_time, mlocal)
                    .value(db.message.encryption, enc)
                    .value(db.message.marked, marked);
                if (stanza_id != null) ib.value(db.message.stanza_id, stanza_id);
                if (server_id != null) ib.value(db.message.server_id, server_id);
                if (cp_res != null) ib.value(db.message.counterpart_resource, cp_res);
                if (our_res != null) ib.value(db.message.our_resource, our_res);
                if (body != null) ib.value(db.message.body, body);

                int live_mid = (int) ib.perform();
                msg_id_map[old_mid] = live_mid;
                inserted_msg_ids.add(old_mid);
                stats.restored_messages++;
            }

            // 3. Message satellite tables for newly inserted messages
            if (tables.contains("body_meta")) {
                RowIterator bm_it = backup_db.query_sql("SELECT message_id, from_char, to_char, info_type, info FROM body_meta");
                while (bm_it.next()) {
                    Row r = bm_it.get();
                    int old_mid = (int) r.get_integer("message_id", "body_meta");
                    if (!inserted_msg_ids.contains(old_mid)) continue;
                    var ib = db.body_meta.insert()
                        .value(db.body_meta.message_id, msg_id_map[old_mid])
                        .value(db.body_meta.from_char, (int) r.get_integer("from_char", "body_meta"))
                        .value(db.body_meta.to_char, (int) r.get_integer("to_char", "body_meta"));
                    string? info_type = r.get_text("info_type", "body_meta");
                    string? info = r.get_text("info", "body_meta");
                    if (info_type != null) ib.value(db.body_meta.info_type, info_type);
                    if (info != null) ib.value(db.body_meta.info, info);
                    ib.perform();
                }
            }
            if (tables.contains("message_correction")) {
                RowIterator mc_it = backup_db.query_sql("SELECT message_id, to_stanza_id FROM message_correction");
                while (mc_it.next()) {
                    Row r = mc_it.get();
                    int old_mid = (int) r.get_integer("message_id", "message_correction");
                    if (!inserted_msg_ids.contains(old_mid)) continue;
                    string? to_sid = r.get_text("to_stanza_id", "message_correction");
                    if (to_sid == null) continue;
                    db.message_correction.insert().or("IGNORE")
                        .value(db.message_correction.message_id, msg_id_map[old_mid])
                        .value(db.message_correction.to_stanza_id, to_sid)
                        .perform();
                }
            }
            if (tables.contains("real_jid")) {
                RowIterator rj_it = backup_db.query_sql("SELECT message_id, real_jid FROM real_jid");
                while (rj_it.next()) {
                    Row r = rj_it.get();
                    int old_mid = (int) r.get_integer("message_id", "real_jid");
                    if (!inserted_msg_ids.contains(old_mid)) continue;
                    string? rjid = r.get_text("real_jid", "real_jid");
                    if (rjid == null) continue;
                    db.real_jid.insert().or("IGNORE")
                        .value(db.real_jid.message_id, msg_id_map[old_mid])
                        .value(db.real_jid.real_jid, rjid)
                        .perform();
                }
            }

            // 4. File transfers
            if (tables.contains("file_transfer")) {
                RowIterator ft_it = backup_db.query_sql(
                    "SELECT id, file_sharing_id, account_id, counterpart_id, counterpart_resource, our_resource, direction, time, local_time, encryption, file_name, path, mime_type, size, state, provider, info, modification_date, width, height, length FROM file_transfer"
                );
                while (ft_it.next()) {
                    Row r = ft_it.get();
                    int old_fid = (int) r.get_integer("id", "file_transfer");
                    int old_aid = (int) r.get_integer("account_id", "file_transfer");
                    int old_cpid = (int) r.get_integer("counterpart_id", "file_transfer");
                    if (!acct_map.has_key(old_aid) || !jid_map.has_key(old_cpid)) continue;

                    Account live_acc = acct_map[old_aid];
                    int live_cpid = jid_map[old_cpid];
                    bool dir = r.get_integer("direction", "file_transfer") != 0;
                    long ftime = r.get_integer("time", "file_transfer");
                    long flocal = r.has_integer("local_time", "file_transfer") ? r.get_integer("local_time", "file_transfer") : ftime;
                    string? fname = r.get_text("file_name", "file_transfer");
                    string? fpath = r.get_text("path", "file_transfer");
                    string? mime = r.get_text("mime_type", "file_transfer");
                    long fsize = r.get_integer("size", "file_transfer");
                    int provider = (int) r.get_integer("provider", "file_transfer");
                    string? info = r.get_text("info", "file_transfer");
                    if (provider == 0 && info != null) {
                        int old_ref_mid = 0;
                        if (int.try_parse(info, out old_ref_mid) && msg_id_map.has_key(old_ref_mid)) {
                            info = msg_id_map[old_ref_mid].to_string();
                        }
                    }

                    int existing_fid = find_existing_file_transfer_id(live_acc.id, live_cpid, dir, ftime, fname, fsize, provider, info);
                    if (existing_fid > 0) {
                        ft_id_map[old_fid] = existing_fid;
                        stats.skipped_duplicates++;
                        continue;
                    }

                    var ib = db.file_transfer.insert()
                        .value(db.file_transfer.account_id, live_acc.id)
                        .value(db.file_transfer.counterpart_id, live_cpid)
                        .value(db.file_transfer.direction, dir)
                        .value(db.file_transfer.time, ftime)
                        .value(db.file_transfer.local_time, flocal)
                        .value(db.file_transfer.encryption, r.has_integer("encryption", "file_transfer") ? (int) r.get_integer("encryption", "file_transfer") : 0)
                        .value(db.file_transfer.size, fsize)
                        .value(db.file_transfer.state, (int) r.get_integer("state", "file_transfer"))
                        .value(db.file_transfer.provider, provider);
                    string? fsid = r.get_text("file_sharing_id", "file_transfer");
                    string? cp_res = r.get_text("counterpart_resource", "file_transfer");
                    string? our_res = r.get_text("our_resource", "file_transfer");
                    if (fsid != null) ib.value(db.file_transfer.file_sharing_id, fsid);
                    if (cp_res != null) ib.value(db.file_transfer.counterpart_resource, cp_res);
                    if (our_res != null) ib.value(db.file_transfer.our_resource, our_res);
                    if (fname != null) ib.value(db.file_transfer.file_name, fname);
                    if (fpath != null) ib.value(db.file_transfer.path, fpath);
                    if (mime != null) ib.value(db.file_transfer.mime_type, mime);
                    if (info != null) ib.value(db.file_transfer.info, info);
                    if (r.has_integer("modification_date", "file_transfer")) ib.value(db.file_transfer.modification_date, r.get_integer("modification_date", "file_transfer"));
                    if (r.has_integer("width", "file_transfer")) ib.value(db.file_transfer.width, (int) r.get_integer("width", "file_transfer"));
                    if (r.has_integer("height", "file_transfer")) ib.value(db.file_transfer.height, (int) r.get_integer("height", "file_transfer"));
                    if (r.has_integer("length", "file_transfer")) ib.value(db.file_transfer.length, r.get_integer("length", "file_transfer"));

                    int live_fid = (int) ib.perform();
                    ft_id_map[old_fid] = live_fid;
                    inserted_ft_ids.add(old_fid);
                    stats.restored_files++;
                }
            }

            // 5. File transfer satellite tables
            if (tables.contains("file_hashes")) {
                RowIterator fh_it = backup_db.query_sql("SELECT id, algo, value FROM file_hashes");
                while (fh_it.next()) {
                    Row r = fh_it.get();
                    int old_fid = (int) r.get_integer("id", "file_hashes");
                    if (!inserted_ft_ids.contains(old_fid)) continue;
                    string? algo = r.get_text("algo", "file_hashes");
                    string? val = r.get_text("value", "file_hashes");
                    if (algo == null || val == null) continue;
                    db.file_hashes.insert().or("REPLACE")
                        .value(db.file_hashes.id, ft_id_map[old_fid])
                        .value(db.file_hashes.algo, algo)
                        .value(db.file_hashes.value, val)
                        .perform();
                }
            }
            if (tables.contains("file_thumbnails")) {
                RowIterator th_it = backup_db.query_sql("SELECT id, uri, mime_type, width, height FROM file_thumbnails");
                while (th_it.next()) {
                    Row r = th_it.get();
                    int old_fid = (int) r.get_integer("id", "file_thumbnails");
                    if (!inserted_ft_ids.contains(old_fid)) continue;
                    string? uri = r.get_text("uri", "file_thumbnails");
                    if (uri == null) continue;
                    var ib = db.file_thumbnails.insert()
                        .value(db.file_thumbnails.id, ft_id_map[old_fid])
                        .value(db.file_thumbnails.uri, uri);
                    string? mime = r.get_text("mime_type", "file_thumbnails");
                    if (mime != null) ib.value(db.file_thumbnails.mime_type, mime);
                    if (r.has_integer("width", "file_thumbnails")) ib.value(db.file_thumbnails.width, (int) r.get_integer("width", "file_thumbnails"));
                    if (r.has_integer("height", "file_thumbnails")) ib.value(db.file_thumbnails.height, (int) r.get_integer("height", "file_thumbnails"));
                    ib.perform();
                }
            }
            if (tables.contains("sfs_sources")) {
                RowIterator ss_it = backup_db.query_sql("SELECT file_transfer_id, type, data FROM sfs_sources");
                while (ss_it.next()) {
                    Row r = ss_it.get();
                    int old_fid = (int) r.get_integer("file_transfer_id", "sfs_sources");
                    if (!inserted_ft_ids.contains(old_fid)) continue;
                    string? stype = r.get_text("type", "sfs_sources");
                    string? sdata = r.get_text("data", "sfs_sources");
                    if (stype == null || sdata == null) continue;
                    db.sfs_sources.insert()
                        .value(db.sfs_sources.file_transfer_id, ft_id_map[old_fid])
                        .value(db.sfs_sources.type, stype)
                        .value(db.sfs_sources.data, sdata)
                        .perform();
                }
            }

            // 6. Content items (types 1 = message, 2 = file_transfer)
            if (tables.contains("content_item")) {
                RowIterator ci_it = backup_db.query_sql("SELECT id, conversation_id, time, local_time, content_type, foreign_id, hide FROM content_item");
                while (ci_it.next()) {
                    Row r = ci_it.get();
                    int old_ci_id = (int) r.get_integer("id", "content_item");
                    int old_cid = (int) r.get_integer("conversation_id", "content_item");
                    int ctype = (int) r.get_integer("content_type", "content_item");
                    int old_foreign = (int) r.get_integer("foreign_id", "content_item");
                    if (!conv_id_map.has_key(old_cid)) continue;

                    int live_foreign = -1;
                    if (ctype == 1 && msg_id_map.has_key(old_foreign)) {
                        live_foreign = msg_id_map[old_foreign];
                    } else if (ctype == 2 && ft_id_map.has_key(old_foreign)) {
                        live_foreign = ft_id_map[old_foreign];
                    } else {
                        continue;
                    }

                    RowOption existing_ci = db.content_item.select({db.content_item.id})
                        .with(db.content_item.content_type, "=", ctype)
                        .with(db.content_item.foreign_id, "=", live_foreign)
                        .single().row();
                    if (existing_ci.is_present()) {
                        ci_id_map[old_ci_id] = existing_ci[db.content_item.id];
                        continue;
                    }

                    long ctime = r.get_integer("time", "content_item");
                    long clocal = r.has_integer("local_time", "content_item") ? r.get_integer("local_time", "content_item") : ctime;
                    bool hide = r.has_integer("hide", "content_item") ? (r.get_integer("hide", "content_item") != 0) : false;

                    int live_ci_id = (int) db.content_item.insert().or("IGNORE")
                        .value(db.content_item.conversation_id, conv_id_map[old_cid])
                        .value(db.content_item.time, ctime)
                        .value(db.content_item.local_time, clocal)
                        .value(db.content_item.content_type, ctype)
                        .value(db.content_item.foreign_id, live_foreign)
                        .value(db.content_item.hide, hide)
                        .perform();
                    if (live_ci_id > 0) {
                        ci_id_map[old_ci_id] = live_ci_id;
                    }
                }
            }

            // 7. Replies & reactions
            if (tables.contains("reply")) {
                RowIterator rep_it = backup_db.query_sql("SELECT message_id, quoted_message_id, quoted_message_stanza_id, quoted_message_from FROM reply");
                while (rep_it.next()) {
                    Row r = rep_it.get();
                    int old_mid = (int) r.get_integer("message_id", "reply");
                    int old_qci = (int) r.get_integer("quoted_message_id", "reply");
                    if (!inserted_msg_ids.contains(old_mid)) continue;
                    int live_qci = ci_id_map.has_key(old_qci) ? ci_id_map[old_qci] : -1;
                    var ib = db.reply.insert().or("IGNORE")
                        .value(db.reply.message_id, msg_id_map[old_mid]);
                    if (live_qci > 0) ib.value(db.reply.quoted_content_item_id, live_qci);
                    string? qsid = r.get_text("quoted_message_stanza_id", "reply");
                    string? qfrom = r.get_text("quoted_message_from", "reply");
                    if (qsid != null) ib.value(db.reply.quoted_message_stanza_id, qsid);
                    if (qfrom != null) ib.value(db.reply.quoted_message_from, qfrom);
                    ib.perform();
                }
            }
            if (tables.contains("reaction")) {
                RowIterator rx_it = backup_db.query_sql("SELECT account_id, content_item_id, time, jid_id, emojis FROM reaction");
                while (rx_it.next()) {
                    Row r = rx_it.get();
                    int old_aid = (int) r.get_integer("account_id", "reaction");
                    int old_ci = (int) r.get_integer("content_item_id", "reaction");
                    int old_jid = r.has_integer("jid_id", "reaction") ? (int) r.get_integer("jid_id", "reaction") : -1;
                    if (!acct_map.has_key(old_aid) || !ci_id_map.has_key(old_ci) || old_jid <= 0 || !jid_map.has_key(old_jid)) continue;
                    string? emojis = r.get_text("emojis", "reaction");
                    if (emojis == null) continue;
                    int live_aid = acct_map[old_aid].id;
                    int live_ci = ci_id_map[old_ci];
                    int live_jid = jid_map[old_jid];

                    int64 exists = db.reaction.select()
                        .with(db.reaction.account_id, "=", live_aid)
                        .with(db.reaction.content_item_id, "=", live_ci)
                        .with(db.reaction.jid_id, "=", live_jid)
                        .count();
                    if (exists > 0) continue;

                    db.reaction.insert().or("IGNORE")
                        .value(db.reaction.account_id, live_aid)
                        .value(db.reaction.content_item_id, live_ci)
                        .value(db.reaction.time, r.get_integer("time", "reaction"))
                        .value(db.reaction.jid_id, live_jid)
                        .value(db.reaction.emojis, emojis)
                        .perform();
                }
            }

            db.exec("COMMIT;");
        } catch (Error e) {
            try {
                db.exec("ROLLBACK;");
            } catch (Error rb_err) {
                warning("Restore rollback failed: %s", rb_err.message);
            }
            throw e;
        }
    }

    private int find_existing_message_id(
        int account_id,
        int counterpart_id,
        string? stanza_id,
        string? server_id,
        bool direction,
        int type_,
        long time,
        string? body
    ) {
        if (stanza_id != null && stanza_id.length > 0) {
            RowOption opt = db.message.select({db.message.id})
                .with(db.message.account_id, "=", account_id)
                .with(db.message.counterpart_id, "=", counterpart_id)
                .with(db.message.stanza_id, "=", stanza_id)
                .single().row();
            if (opt.is_present()) return opt[db.message.id];
        }
        if (server_id != null && server_id.length > 0) {
            RowOption opt = db.message.select({db.message.id})
                .with(db.message.account_id, "=", account_id)
                .with(db.message.counterpart_id, "=", counterpart_id)
                .with(db.message.server_id, "=", server_id)
                .single().row();
            if (opt.is_present()) return opt[db.message.id];
        }
        QueryBuilder q = db.message.select({db.message.id})
            .with(db.message.account_id, "=", account_id)
            .with(db.message.counterpart_id, "=", counterpart_id)
            .with(db.message.direction, "=", direction)
            .with(db.message.type_, "=", type_)
            .with(db.message.time, "=", time);
        if (body != null) {
            q.with(db.message.body, "=", body);
        } else {
            q.with_null(db.message.body);
        }
        RowOption opt2 = q.single().row();
        return opt2.is_present() ? opt2[db.message.id] : -1;
    }

    private int find_existing_file_transfer_id(
        int account_id,
        int counterpart_id,
        bool direction,
        long time,
        string? file_name,
        long size,
        int provider,
        string? info
    ) {
        if (provider == 0 && info != null && info.length > 0) {
            RowOption opt = db.file_transfer.select({db.file_transfer.id})
                .with(db.file_transfer.account_id, "=", account_id)
                .with(db.file_transfer.counterpart_id, "=", counterpart_id)
                .with(db.file_transfer.provider, "=", provider)
                .with(db.file_transfer.info, "=", info)
                .single().row();
            if (opt.is_present()) return opt[db.file_transfer.id];
        }
        QueryBuilder q = db.file_transfer.select({db.file_transfer.id})
            .with(db.file_transfer.account_id, "=", account_id)
            .with(db.file_transfer.counterpart_id, "=", counterpart_id)
            .with(db.file_transfer.direction, "=", direction)
            .with(db.file_transfer.time, "=", time)
            .with(db.file_transfer.size, "=", size);
        if (file_name != null) {
            q.with(db.file_transfer.file_name, "=", file_name);
        }
        RowOption opt2 = q.single().row();
        return opt2.is_present() ? opt2[db.file_transfer.id] : -1;
    }

    private void import_xhtml_tree_internal(string logs_root, RestoreStats stats) throws Error {
        Dir acct_dir = Dir.open(logs_root);
        string? acct_name;
        while ((acct_name = acct_dir.read_name()) != null) {
            string acct_path = Path.build_filename(logs_root, acct_name);
            if (!FileUtils.test(acct_path, FileTest.IS_DIR) || FileUtils.test(acct_path, FileTest.IS_SYMLINK)) continue;

            Dir peer_dir = Dir.open(acct_path);
            string? peer_name;
            while ((peer_name = peer_dir.read_name()) != null) {
                string peer_path = Path.build_filename(acct_path, peer_name);
                if (!FileUtils.test(peer_path, FileTest.IS_DIR) || FileUtils.test(peer_path, FileTest.IS_SYMLINK)) continue;

                Dir entry_dir = Dir.open(peer_path);
                string? fname;
                while ((fname = entry_dir.read_name()) != null) {
                    if (!fname.has_suffix(".xhtml")) continue;
                    string xhtml_path = Path.build_filename(peer_path, fname);
                    if (!FileUtils.test(xhtml_path, FileTest.IS_REGULAR) || FileUtils.test(xhtml_path, FileTest.IS_SYMLINK)) continue;
                    try {
                        import_xhtml_file_internal(xhtml_path, null, null, stats);
                    } catch (RestoreError.NO_MATCHING_ACCOUNT e) {
                        // Skip logs belonging to accounts not configured in this profile
                    }
                }
            }
        }
    }

    private class ParsedXhtmlEntry {
        public string kind = "";
        public bool retracted = false;
        public bool sent = false;
        public string? stanza_id = null;
        public string? timestamp_iso = null;
        public string? encryption_label = null;
        public string? mime_type = null;
        public int64 file_size = 0;
        public string? media_href = null;
        public string? file_name = null;
        public string body = "";
    }

    private class XhtmlLogParseState {
        public string? account_jid = null;
        public string? peer_jid = null;
        public Gee.List<ParsedXhtmlEntry> entries = new ArrayList<ParsedXhtmlEntry>();

        public bool in_h1 = false;
        public bool in_header_p = false;
        public bool in_body = false;
        public bool in_figcaption = false;
        public bool in_attachment_link = false;
        public bool just_saw_br = false;
        public ParsedXhtmlEntry? current = null;
        public StringBuilder text_buf = new StringBuilder();

        public void start_element(MarkupParseContext ctx, string element_name, string[] attr_names, string[] attr_values) throws MarkupError {
            string? cls = get_attr(attr_names, attr_values, "class");
            if (element_name == "h1") {
                in_h1 = true;
                text_buf.truncate(0);
            } else if (element_name == "p" && current == null) {
                in_header_p = true;
                text_buf.truncate(0);
            } else if (element_name == "article" && cls != null && cls.contains("entry")) {
                var e = new ParsedXhtmlEntry();
                e.retracted = cls.contains("retracted");
                e.sent = cls.contains("sent");
                if (cls.contains("message")) e.kind = "message";
                else if (cls.contains("file")) e.kind = "file";
                else if (cls.contains("call")) e.kind = "call";
                e.stanza_id = get_attr(attr_names, attr_values, "data-stanza-id");
                e.timestamp_iso = get_attr(attr_names, attr_values, "data-timestamp");
                e.encryption_label = get_attr(attr_names, attr_values, "data-encryption");
                e.mime_type = get_attr(attr_names, attr_values, "data-mime");
                string? sz = get_attr(attr_names, attr_values, "data-size");
                if (sz != null) int64.try_parse(sz, out e.file_size);
                current = e;
            } else if (current != null) {
                if (element_name == "p" && cls != null && cls.contains("body")) {
                    if (cls.contains("retracted")) {
                        current.retracted = true;
                    }
                    in_body = true;
                    just_saw_br = false;
                    text_buf.truncate(0);
                } else if (element_name == "br" && in_body) {
                    text_buf.append_c('\n');
                    just_saw_br = true;
                } else if (element_name == "img" && current.kind == "file") {
                    current.media_href = get_attr(attr_names, attr_values, "src");
                    current.file_name = get_attr(attr_names, attr_values, "alt");
                } else if (element_name == "a" && current.kind == "file") {
                    string? href = get_attr(attr_names, attr_values, "href");
                    if (href != null && current.media_href == null) {
                        current.media_href = href;
                    }
                    if (cls != null && cls.contains("attachment")) {
                        in_attachment_link = true;
                        text_buf.truncate(0);
                    }
                } else if (element_name == "figcaption" && current.kind == "file") {
                    in_figcaption = true;
                    text_buf.truncate(0);
                }
            }
        }

        public void end_element(MarkupParseContext ctx, string element_name) throws MarkupError {
            if (element_name == "h1" && in_h1) {
                in_h1 = false;
                string txt = text_buf.str.strip();
                if (txt.has_prefix("Conversation with ")) {
                    peer_jid = txt.substring("Conversation with ".length).strip();
                }
            } else if (element_name == "p" && in_header_p) {
                in_header_p = false;
                string txt = text_buf.str.strip();
                if (txt.has_prefix("Account: ")) {
                    string rest = txt.substring("Account: ".length);
                    int bar = rest.index_of(" | ");
                    account_jid = (bar >= 0 ? rest.substring(0, bar) : rest).strip();
                }
            } else if (element_name == "p" && in_body && current != null) {
                in_body = false;
                current.body = text_buf.str;
            } else if (element_name == "figcaption" && in_figcaption && current != null) {
                in_figcaption = false;
                if (current.file_name == null || current.file_name.length == 0) {
                    string txt = text_buf.str.strip();
                    int paren = txt.last_index_of(" (");
                    current.file_name = (paren > 0) ? txt.substring(0, paren) : txt;
                }
            } else if (element_name == "a" && in_attachment_link && current != null) {
                in_attachment_link = false;
                if (current.file_name == null || current.file_name.length == 0) {
                    string txt = text_buf.str.strip();
                    if (txt.has_prefix("[File] ")) txt = txt.substring("[File] ".length);
                    int paren = txt.last_index_of(" (");
                    current.file_name = (paren > 0) ? txt.substring(0, paren) : txt;
                }
            } else if (element_name == "article" && current != null) {
                if (!current.retracted && (current.kind == "message" || current.kind == "file")) {
                    entries.add(current);
                }
                current = null;
                in_body = false;
                in_figcaption = false;
                in_attachment_link = false;
            }
        }

        public void text(MarkupParseContext ctx, string text, size_t text_len) throws MarkupError {
            string chunk = text.substring(0, (long) text_len);
            if (in_h1 || in_header_p || in_figcaption || in_attachment_link) {
                text_buf.append(chunk);
            } else if (in_body) {
                if (just_saw_br) {
                    just_saw_br = false;
                    if (chunk.has_prefix("\n")) {
                        chunk = chunk.substring(1);
                    }
                }
                text_buf.append(chunk);
            }
        }

        private static string? get_attr(string[] names, string[] values, string target) {
            for (int i = 0; i < names.length && i < values.length; i++) {
                if (names[i] == target) return values[i];
            }
            return null;
        }
    }

    private static Encryption encryption_from_log_label(string? label) {
        if (label == "OMEMO") return Encryption.OMEMO;
        if (label == "OpenPGP") return Encryption.PGP;
        if (label == "DTLS-SRTP") return Encryption.DTLS_SRTP;
        if (label == "SRTP") return Encryption.SRTP;
        return Encryption.NONE;
    }

    private void import_xhtml_file_internal(
        string xhtml_path,
        Account? target_account,
        Xmpp.Jid? target_peer,
        RestoreStats stats
    ) throws Error {
        string raw;
        FileUtils.get_contents(xhtml_path, out raw);

        // GLib MarkupParser does not accept <!DOCTYPE ...> declarations
        string sanitized = raw;
        try {
            var doctype_re = new Regex("<!DOCTYPE[^>]*>", RegexCompileFlags.CASELESS);
            sanitized = doctype_re.replace(raw, -1, 0, "");
        } catch (RegexError e) {
            sanitized = raw;
        }

        var state = new XhtmlLogParseState();
        MarkupParser parser = {
            state.start_element,
            state.end_element,
            state.text,
            null,
            null
        };
        var ctx = new MarkupParseContext(parser, (MarkupParseFlags) 0, state, null);
        ctx.parse(sanitized, sanitized.length);
        ctx.end_parse();

        Account? acc = target_account;
        if (acc == null && state.account_jid != null && state.account_jid.length > 0) {
            string target_down = state.account_jid.down();
            foreach (Account a in db.get_accounts()) {
                if (a.bare_jid.to_string().down() == target_down) {
                    acc = a;
                    break;
                }
            }
        }
        if (acc == null) {
            throw new RestoreError.NO_MATCHING_ACCOUNT("XHTML 紀錄所屬帳號尚未在目前設定檔登入：%s", state.account_jid ?? "未知");
        }

        Xmpp.Jid? peer = target_peer;
        if (peer == null) {
            string? peer_str = state.peer_jid;
            if (peer_str == null || peer_str.length == 0) {
                peer_str = Path.get_basename(Path.get_dirname(xhtml_path));
            }
            peer = new Xmpp.Jid(peer_str).bare_jid;
        }

        int live_cpid = db.get_jid_id(peer);
        ConversationManager? conv_mgr = stream_interactor.get_module(ConversationManager.IDENTITY);
        Conversation? conv = conv_mgr != null ? conv_mgr.get_conversation(peer, acc, Conversation.Type.CHAT) : null;
        if (conv == null && conv_mgr != null) {
            conv = conv_mgr.create_conversation(peer, acc, Conversation.Type.CHAT);
        }
        int conv_id = (conv != null && conv.id > 0) ? conv.id : -1;
        if (conv_id <= 0) {
            RowOption existing_c = db.conversation.select({db.conversation.id})
                .with(db.conversation.account_id, "=", acc.id)
                .with(db.conversation.jid_id, "=", live_cpid)
                .with(db.conversation.type_, "=", (int) Conversation.Type.CHAT)
                .single().row();
            if (existing_c.is_present()) {
                conv_id = existing_c[db.conversation.id];
            } else {
                conv_id = (int) db.conversation.insert()
                    .value(db.conversation.account_id, acc.id)
                    .value(db.conversation.jid_id, live_cpid)
                    .value(db.conversation.type_, (int) Conversation.Type.CHAT)
                    .value(db.conversation.active, false)
                    .value(db.conversation.encryption, (int) Encryption.NONE)
                    .perform();
            }
        }

        string xhtml_dir = Path.get_dirname(xhtml_path);
        string files_dir = FileManager.get_storage_dir();
        DirUtils.create_with_parents(files_dir, 0700);

        db.exec("BEGIN TRANSACTION;");
        try {
            foreach (ParsedXhtmlEntry entry in state.entries) {
                DateTime? dt = (entry.timestamp_iso != null && entry.timestamp_iso.length > 0)
                    ? new DateTime.from_iso8601(entry.timestamp_iso, new TimeZone.utc())
                    : null;
                long ts = (long) ((dt != null) ? dt.to_unix() : new DateTime.now_utc().to_unix());
                Encryption enc = encryption_from_log_label(entry.encryption_label);
                string? sid = (entry.stanza_id != null && entry.stanza_id.length > 0) ? entry.stanza_id : null;

                if (entry.kind == "message") {
                    int existing_mid = find_existing_message_id(acc.id, live_cpid, sid, null, entry.sent, (int) Message.Type.CHAT, ts, entry.body);
                    if (existing_mid > 0) {
                        stats.skipped_duplicates++;
                        continue;
                    }
                    var ib = db.message.insert()
                        .value(db.message.account_id, acc.id)
                        .value(db.message.counterpart_id, live_cpid)
                        .value(db.message.direction, entry.sent)
                        .value(db.message.type_, (int) Message.Type.CHAT)
                        .value(db.message.time, ts)
                        .value(db.message.local_time, ts)
                        .value(db.message.body, entry.body)
                        .value(db.message.encryption, (int) enc)
                        .value(db.message.marked, entry.sent ? (int) Message.Marked.SENT : (int) Message.Marked.RECEIVED);
                    if (sid != null) ib.value(db.message.stanza_id, sid);
                    int mid = (int) ib.perform();

                    db.content_item.insert().or("IGNORE")
                        .value(db.content_item.conversation_id, conv_id)
                        .value(db.content_item.time, ts)
                        .value(db.content_item.local_time, ts)
                        .value(db.content_item.content_type, 1)
                        .value(db.content_item.foreign_id, mid)
                        .value(db.content_item.hide, false)
                        .perform();
                    stats.restored_messages++;
                } else if (entry.kind == "file") {
                    string fname = (entry.file_name != null && entry.file_name.length > 0) ? entry.file_name : "attachment";
                    int existing_fid = find_existing_file_transfer_id(acc.id, live_cpid, entry.sent, ts, fname, (long) entry.file_size, FileManager.HTTP_PROVIDER_ID, null);
                    if (existing_fid > 0) {
                        stats.skipped_duplicates++;
                        continue;
                    }

                    string? stored_rel = null;
                    if (entry.media_href != null && entry.media_href.has_prefix("media/") && !entry.media_href.contains("..")) {
                        string src_media = Path.build_filename(xhtml_dir, entry.media_href);
                        if (FileUtils.test(src_media, FileTest.IS_REGULAR) && !FileUtils.test(src_media, FileTest.IS_SYMLINK)) {
                            string safe_dest_name = sanitize_path_segment(Path.get_basename(entry.media_href));
                            string dst_media = Path.build_filename(files_dir, safe_dest_name);
                            if (!FileUtils.test(dst_media, FileTest.EXISTS)) {
                                File.new_for_path(src_media).copy(File.new_for_path(dst_media), FileCopyFlags.NONE);
                                stats.restored_attachments++;
                            }
                            stored_rel = safe_dest_name;
                        }
                    }

                    var ib = db.file_transfer.insert()
                        .value(db.file_transfer.account_id, acc.id)
                        .value(db.file_transfer.counterpart_id, live_cpid)
                        .value(db.file_transfer.direction, entry.sent)
                        .value(db.file_transfer.time, ts)
                        .value(db.file_transfer.local_time, ts)
                        .value(db.file_transfer.encryption, (int) enc)
                        .value(db.file_transfer.file_name, fname)
                        .value(db.file_transfer.size, (long) entry.file_size)
                        .value(db.file_transfer.state, stored_rel != null ? (int) FileTransfer.State.COMPLETE : (int) FileTransfer.State.NOT_STARTED)
                        .value(db.file_transfer.provider, FileManager.HTTP_PROVIDER_ID);
                    if (entry.mime_type != null) ib.value(db.file_transfer.mime_type, entry.mime_type);
                    if (stored_rel != null) ib.value(db.file_transfer.path, stored_rel);
                    int fid = (int) ib.perform();

                    db.content_item.insert().or("IGNORE")
                        .value(db.content_item.conversation_id, conv_id)
                        .value(db.content_item.time, ts)
                        .value(db.content_item.local_time, ts)
                        .value(db.content_item.content_type, 2)
                        .value(db.content_item.foreign_id, fid)
                        .value(db.content_item.hide, false)
                        .perform();
                    stats.restored_files++;
                }
            }
            db.exec("COMMIT;");
        } catch (Error e) {
            try {
                db.exec("ROLLBACK;");
            } catch (Error rb_err) {
                warning("XHTML import rollback failed: %s", rb_err.message);
            }
            throw e;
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
