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

public class CustomEmojiManager : Object {
    public signal void packs_changed();
    public signal void recent_changed();

    public const int64 MAX_FILE_SIZE_BYTES = 5 * 1024 * 1024;
    public const int MAX_RECENT_COUNT = 24;
    private const string DEFAULT_PACK_NAME = "預設";

    private Dino.Entities.Settings? settings = null;
    private ulong settings_notify_id = 0;
    private FileMonitor? dir_monitor = null;
    private uint reload_debounce_id = 0;
    private ArrayList<CustomEmojiPack> packs = new ArrayList<CustomEmojiPack>();
    private HashMap<string, Gdk.Texture> thumb_cache = new HashMap<string, Gdk.Texture>();

    public CustomEmojiManager(Dino.Entities.Settings? settings_override = null) {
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
            if (path.length == 0 || seen.contains(path)) continue;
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

    public Gdk.Texture? get_thumbnail(CustomEmojiItem item, int size = 48) {
        string key = "%s:%lld:%d".printf(item.file_path, item.mtime, size);
        if (thumb_cache.has_key(key)) {
            return thumb_cache[key];
        }
        try {
            Gdk.Pixbuf pb = new Gdk.Pixbuf.from_file_at_scale(item.file_path, size, size, true);
            Gdk.Texture tex = Gdk.Texture.for_pixbuf(pb);
            thumb_cache[key] = tex;
            return tex;
        } catch (Error e) {
            debug("Failed to load emoji thumbnail %s: %s", item.file_path, e.message);
            return null;
        }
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
    }
}

}
