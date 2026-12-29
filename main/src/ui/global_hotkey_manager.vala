using Gee;
using Gtk;

namespace Dino.Ui {

public enum HotkeyBindStatus {
    OK = 0,
    DISABLED = 1,
    INVALID = 2,
    CONFLICT = 3,
    UNSUPPORTED = 4
}

[CCode (has_target = false)]
private delegate void NativeHotkeyCallback(string id, uint32 timestamp, void* user_data);

[CCode (cname = "lingo_x11_hotkey_new")]
private extern void* lingo_x11_hotkey_new();

[CCode (cname = "lingo_x11_hotkey_free")]
private extern void lingo_x11_hotkey_free(void* ctx);

[CCode (cname = "lingo_x11_hotkey_bind")]
private extern int lingo_x11_hotkey_bind(void* ctx, string id, string accel, NativeHotkeyCallback cb, void* user_data);

[CCode (cname = "lingo_x11_hotkey_unbind")]
private extern void lingo_x11_hotkey_unbind(void* ctx, string id);

[CCode (cname = "lingo_x11_is_window_active")]
private extern bool lingo_x11_is_window_active(Gtk.Window window);

[CCode (cname = "lingo_x11_activate_window")]
private extern void lingo_x11_activate_window(Gtk.Window window, uint32 timestamp);

public class GlobalHotkeyManager : Object {
    public delegate void HotkeyActivated(uint32 timestamp);

    public signal void bindings_changed();

    public bool is_supported { get { return x11_ctx != null; } }

    private void* x11_ctx = null;
    private HashMap<string, HotkeyBindStatus> statuses = new HashMap<string, HotkeyBindStatus>();
    private HashMap<string, HotkeyCallbackWrapper> callbacks = new HashMap<string, HotkeyCallbackWrapper>();

    private class HotkeyCallbackWrapper {
        public HotkeyActivated cb;
        public HotkeyCallbackWrapper(owned HotkeyActivated cb) {
            this.cb = (owned) cb;
        }
    }

    public GlobalHotkeyManager() {
        x11_ctx = lingo_x11_hotkey_new();
    }

    ~GlobalHotkeyManager() {
        dispose_all();
    }

    private static void on_native_activated(string id, uint32 timestamp, void* user_data) {
        GlobalHotkeyManager* self_ptr = (GlobalHotkeyManager*) user_data;
        if (self_ptr == null) return;
        HotkeyCallbackWrapper? wrapper = self_ptr->callbacks[id];
        if (wrapper != null && wrapper.cb != null) {
            wrapper.cb(timestamp);
        }
    }

    public HotkeyBindStatus bind(string id, string accel, owned HotkeyActivated cb) {
        string clean_accel = accel.strip();
        if (x11_ctx == null) {
            statuses[id] = HotkeyBindStatus.UNSUPPORTED;
            bindings_changed();
            return HotkeyBindStatus.UNSUPPORTED;
        }

        if (clean_accel.length == 0) {
            lingo_x11_hotkey_unbind(x11_ctx, id);
            callbacks.unset(id);
            statuses[id] = HotkeyBindStatus.DISABLED;
            bindings_changed();
            return HotkeyBindStatus.DISABLED;
        }

        callbacks[id] = new HotkeyCallbackWrapper((owned) cb);
        HotkeyBindStatus st = (HotkeyBindStatus) lingo_x11_hotkey_bind(x11_ctx, id, clean_accel, on_native_activated, this);
        if (st != HotkeyBindStatus.OK) {
            callbacks.unset(id);
            warning("Global hotkey '%s' (%s) bind failed with status=%d", id, clean_accel, (int) st);
        }
        statuses[id] = st;
        bindings_changed();
        return st;
    }

    public void unbind(string id) {
        if (x11_ctx != null) {
            lingo_x11_hotkey_unbind(x11_ctx, id);
        }
        callbacks.unset(id);
        statuses[id] = HotkeyBindStatus.DISABLED;
        bindings_changed();
    }

    public HotkeyBindStatus get_status(string id) {
        if (x11_ctx == null) return HotkeyBindStatus.UNSUPPORTED;
        if (statuses.has_key(id)) return statuses[id];
        return HotkeyBindStatus.DISABLED;
    }

    public void dispose_all() {
        callbacks.clear();
        if (x11_ctx != null) {
            lingo_x11_hotkey_free(x11_ctx);
            x11_ctx = null;
        }
    }

    public static bool is_window_active(Gtk.Window window) {
        return lingo_x11_is_window_active(window);
    }

    public static void activate_window(Gtk.Window window, uint32 timestamp = 0) {
        lingo_x11_activate_window(window, timestamp);
    }

    public static string format_accel_label(string accel) {
        string trimmed = accel.strip();
        if (trimmed.length == 0) return "未設定";
        uint keyval;
        Gdk.ModifierType mods;
        if (Gtk.accelerator_parse(trimmed, out keyval, out mods) && keyval != 0) {
            return Gtk.accelerator_get_label(keyval, mods);
        }
        return trimmed;
    }
}

}
