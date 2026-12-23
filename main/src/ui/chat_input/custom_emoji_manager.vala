using Gdk;
using Gee;

namespace Dino.Ui {

public class CustomEmojiItem : Object {
    public string file_path { get; set; }
    public string name { get; set; }
    public string pack_name { get; set; }
    public bool is_gif { get; set; }
    public int64 mtime { get; set; }

    public CustomEmojiItem(string file_path, string name, string pack_name, bool is_gif, int64 mtime) {
        this.file_path = file_path;
        this.name = name;
        this.pack_name = pack_name;
        this.is_gif = is_gif;
        this.mtime = mtime;
    }
}

public class CustomEmojiPack : Object {
    public string name { get; set; }
    public string pack_id { get; set; }
    public ArrayList<CustomEmojiItem> items { get; default = new ArrayList<CustomEmojiItem>(); }

    public CustomEmojiPack(string name, string pack_id) {
        this.name = name;
        this.pack_id = pack_id;
    }
}

public class RecentEmojiEntry : Object {
    public bool is_unicode { get; set; }
    public string? unicode_emoji { get; set; }
    public CustomEmojiItem? custom_item { get; set; }

    public RecentEmojiEntry.for_unicode(string emoji) {
        this.is_unicode = true;
        this.unicode_emoji = emoji;
    }

    public RecentEmojiEntry.for_custom(CustomEmojiItem item) {
        this.is_unicode = false;
        this.custom_item = item;
    }
}

public delegate void ThumbReadyCallback(Gdk.Texture? texture);

public class OptimizeResult : Object {
    public int optimized_count { get; set; default = 0; }
    public int skipped_small_count { get; set; default = 0; }
    public int skipped_gif_count { get; set; default = 0; }
    public int error_count { get; set; default = 0; }
    public int64 bytes_saved { get; set; default = 0; }
    public string? backup_dir { get; set; default = null; }
}

public class CustomEmojiManager : Object {
    public signal void packs_changed();
    public signal void recent_changed();
    public signal void preview_size_changed(int size);

    public const int64 MAX_FILE_SIZE_BYTES = 5 * 1024 * 1024;
    public const int MAX_RECENT_COUNT = 24;
    private const string DEFAULT_PACK_NAME = "預設";
    private const string UNICODE_RECENT_PREFIX = "unicode:";

    private class ThumbRequest {
        public string key;
        public string file_path;
        public int size;
        public string cache_path;

        public ThumbRequest(string key, string file_path, int size, string cache_path) {
            this.key = key;
            this.file_path = file_path;
            this.size = size;
            this.cache_path = cache_path;
        }
    }

    private class ThumbCallbackBox {
        public ThumbReadyCallback cb;
        public ThumbCallbackBox(owned ThumbReadyCallback cb) {
            this.cb = (owned) cb;
        }
    }

    private Dino.Entities.Settings? settings = null;
    private ulong settings_notify_id = 0;
    private ulong preview_size_notify_id = 0;
    private FileMonitor? dir_monitor = null;
    private uint reload_debounce_id = 0;
    private ArrayList<CustomEmojiPack> packs = new ArrayList<CustomEmojiPack>();
    private HashMap<string, Gdk.Texture> thumb_cache = new HashMap<string, Gdk.Texture>();
    private ThreadPool<ThumbRequest>? thumb_pool = null;
    private HashSet<string> in_flight_thumbs = new HashSet<string>();
    private HashMap<string, ArrayList<ThumbCallbackBox>> pending_callbacks = new HashMap<string, ArrayList<ThumbCallbackBox>>();
    private int prewarm_generation = 0;
    private bool disposed = false;

    public CustomEmojiManager(Dino.Entities.Settings? settings_override = null) {
        try {
            thumb_pool = new ThreadPool<ThumbRequest>.with_owned_data((req) => {
                Gdk.Pixbuf? pb = load_or_create_thumb_pixbuf(req.file_path, req.cache_path, req.size);
                Idle.add_full(Priority.DEFAULT, () => {
                    on_thumb_decoded(req.key, pb);
                    return Source.REMOVE;
                });
            }, 3, false);
        } catch (ThreadError e) {
            warning("Failed to create emoji thumbnail thread pool: %s", e.message);
        }

        if (settings_override != null) {
            this.settings = settings_override;
        } else {
            var app = Dino.Application.get_default();
            if (app != null) {
                this.settings = app.settings;
            }
        }
        if (this.settings != null) {
            settings_notify_id = this.settings.notify["custom-emoji-dir"].connect(() => {
                thumb_cache.clear();
                setup_monitor();
                reload();
            });
            preview_size_notify_id = this.settings.notify["custom-emoji-preview-size"].connect(() => {
                preview_size_changed(get_preview_size());
                start_prewarm_background();
            });
        }
        ensure_effective_dir();
        setup_monitor();
        reload();
    }

    ~CustomEmojiManager() {
        dispose_monitor();
    }

    public string get_effective_dir() {
        if (settings != null) {
            string custom = settings.custom_emoji_dir.strip();
            if (custom.length > 0) {
                return custom;
            }
        }
        return Path.build_filename(Dino.get_storage_dir(), "custom_emojis");
    }

    public int get_preview_size() {
        if (settings != null) {
            return settings.custom_emoji_preview_size.clamp(40, 160);
        }
        return 128;
    }

    public void ensure_effective_dir() {
        string dir = get_effective_dir();
        DirUtils.create_with_parents(dir, 0755);
    }

    public static bool is_supported_image_filename(string filename) {
        string lower = filename.down();
        return lower.has_suffix(".png") ||
               lower.has_suffix(".webp") ||
               lower.has_suffix(".jpg") ||
               lower.has_suffix(".jpeg") ||
               lower.has_suffix(".gif");
    }

    private static string strip_extension(string filename) {
        int dot = filename.last_index_of_char('.');
        if (dot > 0) {
            return filename.substring(0, dot);
        }
        return filename;
    }

    private void setup_monitor() {
        if (dir_monitor != null) {
            dir_monitor.cancel();
            dir_monitor = null;
        }
        string dir_path = get_effective_dir();
        if (!FileUtils.test(dir_path, FileTest.IS_DIR)) {
            return;
        }
        try {
            File dir_file = File.new_for_path(dir_path);
            dir_monitor = dir_file.monitor_directory(FileMonitorFlags.NONE, null);
            dir_monitor.changed.connect(() => {
                schedule_reload();
            });
        } catch (Error e) {
            debug("Failed to monitor custom emoji dir %s: %s", dir_path, e.message);
        }
    }

    private void schedule_reload() {
        if (reload_debounce_id != 0) {
            Source.remove(reload_debounce_id);
        }
        reload_debounce_id = Timeout.add(350, () => {
            reload_debounce_id = 0;
            reload();
            return Source.REMOVE;
        });
    }

    private CustomEmojiItem? try_build_item(string dir_path, string filename, string pack_name) {
        if (filename.has_prefix(".") || !is_supported_image_filename(filename)) {
            return null;
        }
        string full_path = Path.build_filename(dir_path, filename);
        if (!FileUtils.test(full_path, FileTest.IS_REGULAR)) {
            return null;
        }
        try {
            File f = File.new_for_path(full_path);
            FileInfo info = f.query_info(
                FileAttribute.STANDARD_SIZE + "," + FileAttribute.TIME_MODIFIED,
                FileQueryInfoFlags.NONE,
                null
            );
            int64 size = info.get_size();
            if (size <= 0 || size > MAX_FILE_SIZE_BYTES) {
                return null;
            }
            DateTime? mod = info.get_modification_date_time();
            int64 mtime = mod != null ? mod.to_unix() : 0;
            bool is_gif = filename.down().has_suffix(".gif");
            string name = strip_extension(filename);
            return new CustomEmojiItem(full_path, name, pack_name, is_gif, mtime);
        } catch (Error e) {
            return null;
        }
    }

    private void scan_dir_into_pack(string dir_path, CustomEmojiPack pack) {
        var filenames = new ArrayList<string>();
        try {
            Dir? dir = Dir.open(dir_path, 0);
            if (dir == null) return;
            string? entry;
            while ((entry = dir.read_name()) != null) {
                if (entry.has_prefix(".")) continue;
                string full = Path.build_filename(dir_path, entry);
                if (FileUtils.test(full, FileTest.IS_REGULAR) && is_supported_image_filename(entry)) {
                    filenames.add(entry);
                }
            }
        } catch (FileError e) {
            return;
        }
        filenames.sort((a, b) => a.collate(b));
        foreach (string fname in filenames) {
            CustomEmojiItem? item = try_build_item(dir_path, fname, pack.name);
            if (item != null) {
                pack.items.add(item);
            }
        }
    }

    public void reload() {
        packs.clear();
        string root_path = get_effective_dir();
        if (!FileUtils.test(root_path, FileTest.IS_DIR)) {
            packs_changed();
            return;
        }

        // Root images -> "預設" pack
        var default_pack = new CustomEmojiPack(DEFAULT_PACK_NAME, "default");
        scan_dir_into_pack(root_path, default_pack);
        if (default_pack.items.size > 0) {
            packs.add(default_pack);
        }

        // Immediate subdirectories -> category packs
        var subdirs = new ArrayList<string>();
        try {
            Dir? root = Dir.open(root_path, 0);
            if (root != null) {
                string? entry;
                while ((entry = root.read_name()) != null) {
                    if (entry.has_prefix(".")) continue;
                    string full = Path.build_filename(root_path, entry);
                    if (FileUtils.test(full, FileTest.IS_DIR)) {
                        subdirs.add(entry);
                    }
                }
            }
        } catch (FileError e) {
            debug("Failed to open custom emoji dir %s: %s", root_path, e.message);
        }
        subdirs.sort((a, b) => a.collate(b));
        foreach (string sub in subdirs) {
            var pack = new CustomEmojiPack(sub, sub);
            scan_dir_into_pack(Path.build_filename(root_path, sub), pack);
            if (pack.items.size > 0) {
                packs.add(pack);
            }
        }

        packs_changed();
        start_prewarm_background();
    }

    public Gee.List<CustomEmojiPack> get_packs() {
        var result = new ArrayList<CustomEmojiPack>();
        foreach (var p in packs) {
            result.add(p);
        }
        return result;
    }

    public int get_total_emoji_count() {
        int total = 0;
        foreach (var p in packs) {
            total += p.items.size;
        }
        return total;
    }

    private CustomEmojiItem? find_loaded_item(string file_path) {
        foreach (var p in packs) {
            foreach (var it in p.items) {
                if (it.file_path == file_path) {
                    return it;
                }
            }
        }
        return null;
    }

    public Gee.List<CustomEmojiItem> get_recent_items() {
        var result = new ArrayList<CustomEmojiItem>();
        if (settings == null) return result;
        string raw = settings.custom_emoji_recent;
        if (raw.strip().length == 0) return result;

        var seen = new HashSet<string>();
        foreach (string line in raw.split("\n")) {
            string path = line.strip();
            if (path.length == 0 || path.has_prefix(UNICODE_RECENT_PREFIX) || seen.contains(path)) continue;
            seen.add(path);

            CustomEmojiItem? loaded = find_loaded_item(path);
            if (loaded != null) {
                result.add(loaded);
            } else if (FileUtils.test(path, FileTest.IS_REGULAR)) {
                string base_name = Path.get_basename(path);
                if (is_supported_image_filename(base_name)) {
                    CustomEmojiItem? fallback = try_build_item(Path.get_dirname(path), base_name, "自訂");
                    if (fallback != null) {
                        result.add(fallback);
                    }
                }
            }
            if (result.size >= MAX_RECENT_COUNT) break;
        }
        return result;
    }

    public Gee.List<RecentEmojiEntry> get_recent_entries(bool include_custom = true) {
        var result = new ArrayList<RecentEmojiEntry>();
        if (settings == null) return result;
        string raw = settings.custom_emoji_recent;
        if (raw.strip().length == 0) return result;

        var seen = new HashSet<string>();
        foreach (string line in raw.split("\n")) {
            string entry = line.strip();
            if (entry.length == 0 || seen.contains(entry)) continue;
            seen.add(entry);

            if (entry.has_prefix(UNICODE_RECENT_PREFIX)) {
                string emoji = entry.substring(UNICODE_RECENT_PREFIX.length);
                if (emoji.length > 0) {
                    result.add(new RecentEmojiEntry.for_unicode(emoji));
                }
            } else if (include_custom) {
                CustomEmojiItem? loaded = find_loaded_item(entry);
                if (loaded != null) {
                    result.add(new RecentEmojiEntry.for_custom(loaded));
                } else if (FileUtils.test(entry, FileTest.IS_REGULAR)) {
                    string base_name = Path.get_basename(entry);
                    if (is_supported_image_filename(base_name)) {
                        CustomEmojiItem? fallback = try_build_item(Path.get_dirname(entry), base_name, "自訂");
                        if (fallback != null) {
                            result.add(new RecentEmojiEntry.for_custom(fallback));
                        }
                    }
                }
            }
            if (result.size >= MAX_RECENT_COUNT) break;
        }
        return result;
    }

    public void record_recent_unicode(string emoji) {
        if (settings == null) return;
        string clean = emoji.strip();
        if (clean.length == 0) return;
        string target = UNICODE_RECENT_PREFIX + clean;
        var ordered = new ArrayList<string>();
        ordered.add(target);

        string raw = settings.custom_emoji_recent;
        if (raw.strip().length > 0) {
            foreach (string line in raw.split("\n")) {
                string p = line.strip();
                if (p.length == 0 || p == target || ordered.contains(p)) continue;
                ordered.add(p);
                if (ordered.size >= MAX_RECENT_COUNT) break;
            }
        }
        settings.custom_emoji_recent = string.joinv("\n", ordered.to_array());
        recent_changed();
    }

    public void record_recent(string file_path) {
        if (settings == null || file_path.strip().length == 0) return;
        string target = file_path.strip();
        var ordered = new ArrayList<string>();
        ordered.add(target);

        string raw = settings.custom_emoji_recent;
        if (raw.strip().length > 0) {
            foreach (string line in raw.split("\n")) {
                string p = line.strip();
                if (p.length == 0 || p == target || ordered.contains(p)) continue;
                ordered.add(p);
                if (ordered.size >= MAX_RECENT_COUNT) break;
            }
        }
        settings.custom_emoji_recent = string.joinv("\n", ordered.to_array());
        recent_changed();
    }

    public string get_thumb_cache_dir() {
        string dir = Path.build_filename(Environment.get_user_cache_dir(), "lingo", "emoji_thumbs");
        DirUtils.create_with_parents(dir, 0755);
        return dir;
    }

    private string get_thumb_cache_key(CustomEmojiItem item, int size) {
        return "%s:%lld:%d".printf(item.file_path, item.mtime, size);
    }

    private string get_thumb_cache_path(string key) {
        string hash = Checksum.compute_for_string(ChecksumType.SHA256, key);
        return Path.build_filename(get_thumb_cache_dir(), hash + ".png");
    }

    private static Gdk.Pixbuf? load_or_create_thumb_pixbuf(string file_path, string cache_path, int size) {
        if (FileUtils.test(cache_path, FileTest.IS_REGULAR)) {
            try {
                return new Gdk.Pixbuf.from_file(cache_path);
            } catch (Error e) {
                // Corrupt cache entry: regenerate below
            }
        }
        try {
            Gdk.Pixbuf pb = new Gdk.Pixbuf.from_file_at_scale(file_path, size, size, true);
            string tmp = "%s.%lld.tmp".printf(cache_path, get_monotonic_time());
            try {
                pb.save(tmp, "png");
                FileUtils.rename(tmp, cache_path);
            } catch (Error save_err) {
                FileUtils.unlink(tmp);
            }
            return pb;
        } catch (Error e) {
            debug("Failed to load emoji thumbnail %s: %s", file_path, e.message);
            return null;
        }
    }

    private void on_thumb_decoded(string key, Gdk.Pixbuf? pb) {
        if (disposed) return;
        Gdk.Texture? tex = (pb != null) ? Gdk.Texture.for_pixbuf(pb) : null;
        if (tex != null) {
            thumb_cache[key] = tex;
        }
        in_flight_thumbs.remove(key);
        ArrayList<ThumbCallbackBox>? cbs = pending_callbacks[key];
        pending_callbacks.unset(key);
        if (cbs != null) {
            foreach (ThumbCallbackBox box in cbs) {
                box.cb(tex);
            }
        }
    }

    public Gdk.Texture? get_cached_thumbnail(CustomEmojiItem item, int size = 48) {
        string key = get_thumb_cache_key(item, size);
        if (thumb_cache.has_key(key)) {
            return thumb_cache[key];
        }
        return null;
    }

    public void get_thumbnail_async(CustomEmojiItem item, int size, owned ThumbReadyCallback cb) {
        if (disposed) {
            cb(null);
            return;
        }
        string key = get_thumb_cache_key(item, size);
        if (thumb_cache.has_key(key)) {
            cb(thumb_cache[key]);
            return;
        }
        if (!pending_callbacks.has_key(key)) {
            pending_callbacks[key] = new ArrayList<ThumbCallbackBox>();
        }
        pending_callbacks[key].add(new ThumbCallbackBox((owned) cb));

        if (!in_flight_thumbs.contains(key)) {
            if (thumb_pool == null) {
                Gdk.Pixbuf? pb = load_or_create_thumb_pixbuf(item.file_path, get_thumb_cache_path(key), size);
                on_thumb_decoded(key, pb);
                return;
            }
            in_flight_thumbs.add(key);
            var req = new ThumbRequest(key, item.file_path, size, get_thumb_cache_path(key));
            try {
                thumb_pool.add(req);
            } catch (ThreadError e) {
                in_flight_thumbs.remove(key);
                pending_callbacks.unset(key);
                debug("Failed to enqueue emoji thumb request: %s", e.message);
            }
        }
    }

    public Gdk.Texture? get_thumbnail(CustomEmojiItem item, int size = 48) {
        string key = get_thumb_cache_key(item, size);
        if (thumb_cache.has_key(key)) {
            return thumb_cache[key];
        }
        Gdk.Pixbuf? pb = load_or_create_thumb_pixbuf(item.file_path, get_thumb_cache_path(key), size);
        if (pb == null) return null;
        Gdk.Texture tex = Gdk.Texture.for_pixbuf(pb);
        thumb_cache[key] = tex;
        return tex;
    }

    private void start_prewarm_background() {
        if (disposed) return;
        int thumb_size = get_preview_size();
        var missing = new ArrayList<ThumbRequest>();
        foreach (var p in packs) {
            foreach (var it in p.items) {
                string key = get_thumb_cache_key(it, thumb_size);
                string cache_path = get_thumb_cache_path(key);
                if (!FileUtils.test(cache_path, FileTest.IS_REGULAR)) {
                    missing.add(new ThumbRequest(key, it.file_path, thumb_size, cache_path));
                }
            }
        }
        if (missing.size == 0) return;

        AtomicInt.inc(ref prewarm_generation);
        int my_gen = AtomicInt.get(ref prewarm_generation);
        new Thread<void*>("lingo-emoji-prewarm", () => {
            foreach (var req in missing) {
                if (disposed || AtomicInt.get(ref prewarm_generation) != my_gen) {
                    break;
                }
                load_or_create_thumb_pixbuf(req.file_path, req.cache_path, req.size);
            }
            return null;
        });
    }

    private static int64 get_file_size_bytes(string path) {
        try {
            FileInfo info = File.new_for_path(path).query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE, null);
            return info.get_size();
        } catch (Error e) {
            return 0;
        }
    }

    private static void copy_file_with_parents(string src_path, string dst_path) throws Error {
        DirUtils.create_with_parents(Path.get_dirname(dst_path), 0755);
        File src = File.new_for_path(src_path);
        File dst = File.new_for_path(dst_path);
        src.copy(dst, FileCopyFlags.OVERWRITE, null, null);
    }

    private static void collect_candidate_files(string root_dir, Gee.List<string> out_rel_paths) {
        try {
            Dir? root = Dir.open(root_dir, 0);
            if (root == null) return;
            string? entry;
            while ((entry = root.read_name()) != null) {
                if (entry.has_prefix(".")) continue;
                string full = Path.build_filename(root_dir, entry);
                if (FileUtils.test(full, FileTest.IS_REGULAR) && is_supported_image_filename(entry)) {
                    out_rel_paths.add(entry);
                } else if (FileUtils.test(full, FileTest.IS_DIR)) {
                    try {
                        Dir? sub = Dir.open(full, 0);
                        if (sub != null) {
                            string? sub_entry;
                            while ((sub_entry = sub.read_name()) != null) {
                                if (sub_entry.has_prefix(".")) continue;
                                string sub_full = Path.build_filename(full, sub_entry);
                                if (FileUtils.test(sub_full, FileTest.IS_REGULAR) && is_supported_image_filename(sub_entry)) {
                                    out_rel_paths.add(Path.build_filename(entry, sub_entry));
                                }
                            }
                        }
                    } catch (FileError e) { }
                }
            }
        } catch (FileError e) { }
    }

    public async OptimizeResult optimize_static_images_async(int max_dim = 256, bool create_backup = true) {
        var result = new OptimizeResult();
        string root_dir = get_effective_dir();
        if (!FileUtils.test(root_dir, FileTest.IS_DIR)) {
            return result;
        }

        string backup_root = Path.build_filename(
            Dino.get_storage_dir(),
            "custom_emoji_backups",
            new DateTime.now_local().format("%Y%m%d_%H%M%S")
        );

        var writable_formats = new HashSet<string>();
        foreach (Gdk.PixbufFormat fmt in Gdk.Pixbuf.get_formats()) {
            if (fmt.is_writable()) {
                string? fname = fmt.get_name();
                if (fname != null) {
                    writable_formats.add(fname.down());
                }
            }
        }

        var rel_paths = new ArrayList<string>();
        collect_candidate_files(root_dir, rel_paths);

        bool done = false;
        new Thread<void*>("lingo-emoji-optimize", () => {
            foreach (string rel in rel_paths) {
                string full_path = Path.build_filename(root_dir, rel);
                string lower = rel.down();
                if (lower.has_suffix(".gif")) {
                    result.skipped_gif_count++;
                    continue;
                }

                string save_fmt = "";
                if (lower.has_suffix(".png")) {
                    save_fmt = "png";
                } else if (lower.has_suffix(".jpg") || lower.has_suffix(".jpeg")) {
                    save_fmt = "jpeg";
                } else if (lower.has_suffix(".webp")) {
                    save_fmt = "webp";
                } else {
                    continue;
                }
                if (!writable_formats.contains(save_fmt)) {
                    result.skipped_small_count++;
                    continue;
                }

                int w = 0, h = 0;
                unowned Gdk.PixbufFormat? info = Gdk.Pixbuf.get_file_info(full_path, out w, out h);
                if (info == null || w <= 0 || h <= 0) {
                    result.error_count++;
                    continue;
                }
                if (w <= max_dim && h <= max_dim) {
                    result.skipped_small_count++;
                    continue;
                }

                int64 old_size = get_file_size_bytes(full_path);
                if (create_backup) {
                    try {
                        string dst_backup = Path.build_filename(backup_root, rel);
                        copy_file_with_parents(full_path, dst_backup);
                        result.backup_dir = backup_root;
                    } catch (Error e) {
                        result.error_count++;
                        continue;
                    }
                }

                string tmp_path = full_path + ".lingo_opt.tmp";
                try {
                    Gdk.Pixbuf scaled = new Gdk.Pixbuf.from_file_at_scale(full_path, max_dim, max_dim, true);
                    if (save_fmt == "jpeg") {
                        scaled.save(tmp_path, "jpeg", "quality", "88", null);
                    } else if (save_fmt == "png") {
                        scaled.save(tmp_path, "png", "compression", "9", null);
                    } else {
                        scaled.save(tmp_path, save_fmt, null);
                    }
                    int64 new_size = get_file_size_bytes(tmp_path);
                    if (FileUtils.rename(tmp_path, full_path) != 0) {
                        FileUtils.unlink(tmp_path);
                        result.error_count++;
                        continue;
                    }
                    if (old_size > new_size) {
                        result.bytes_saved += (old_size - new_size);
                    }
                    result.optimized_count++;
                } catch (Error e) {
                    FileUtils.unlink(tmp_path);
                    result.error_count++;
                }
            }

            Idle.add_full(Priority.DEFAULT, () => {
                done = true;
                optimize_static_images_async.callback();
                return Source.REMOVE;
            });
            return null;
        });

        if (!done) {
            yield;
        }
        thumb_cache.clear();
        reload();
        return result;
    }

    public void open_emoji_folder() {
        ensure_effective_dir();
        string dir_path = get_effective_dir();
        try {
            string uri = File.new_for_path(dir_path).get_uri();
            AppInfo.launch_default_for_uri(uri, null);
        } catch (Error e) {
            warning("Failed to open custom emoji folder %s: %s", dir_path, e.message);
        }
    }

    public void dispose_monitor() {
        disposed = true;
        AtomicInt.inc(ref prewarm_generation);
        in_flight_thumbs.clear();
        pending_callbacks.clear();
        if (reload_debounce_id != 0) {
            Source.remove(reload_debounce_id);
            reload_debounce_id = 0;
        }
        if (dir_monitor != null) {
            dir_monitor.cancel();
            dir_monitor = null;
        }
        if (settings != null && settings_notify_id != 0) {
            settings.disconnect(settings_notify_id);
            settings_notify_id = 0;
        }
        if (settings != null && preview_size_notify_id != 0) {
            settings.disconnect(preview_size_notify_id);
            preview_size_notify_id = 0;
        }
    }
}

}
