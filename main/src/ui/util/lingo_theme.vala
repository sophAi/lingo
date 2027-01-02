using Gtk;
using Xmpp;

namespace Dino.Ui {

public class LingoTheme {
    private const string SYSTEM_PIDGIN_PIXMAPS_DIR = "/usr/share/pixmaps/pidgin";
    private const string RESOURCE_PIDGIN_PREFIX = "/im/dino/Dino/icons/pidgin";

    public static bool is_classic_3d() {
        Dino.Application? app = GLib.Application.get_default() as Dino.Application;
        if (app != null && app.settings != null) {
            return app.settings.ui_classic_3d;
        }
        return true;
    }

    public static string pidgin_status_name_for_show(string? show) {
        switch (show) {
            case Presence.Stanza.SHOW_ONLINE: return "available";
            case Presence.Stanza.SHOW_CHAT: return "chat";
            case Presence.Stanza.SHOW_AWAY: return "away";
            case Presence.Stanza.SHOW_XA: return "extended-away";
            case Presence.Stanza.SHOW_DND: return "busy";
            default: return "offline";
        }
    }

    public static void apply_pidgin_icon(
        Gtk.Image image,
        string category,
        string pidgin_name,
        string fallback_icon_name,
        int pixel_size = 16
    ) {
        if (is_classic_3d()) {
            string sys_path = Path.build_filename(SYSTEM_PIDGIN_PIXMAPS_DIR, category, "16", pidgin_name + ".png");
            if (FileUtils.test(sys_path, FileTest.IS_REGULAR)) {
                image.set_from_file(sys_path);
                image.pixel_size = pixel_size;
                return;
            }
            string res_path = @"$RESOURCE_PIDGIN_PREFIX/$category/16/$pidgin_name.png";
            if (resource_exists(res_path)) {
                image.set_from_resource(res_path);
                image.pixel_size = pixel_size;
                return;
            }
        }
        image.set_from_icon_name(fallback_icon_name);
        image.pixel_size = pixel_size;
    }

    public static void apply_presence_icon(Gtk.Image image, string? show, int pixel_size = 16) {
        apply_pidgin_icon(
            image,
            "status",
            pidgin_status_name_for_show(show),
            BuddyListWindow.icon_for_show(show),
            pixel_size
        );
    }

    public static bool is_dark_active() {
        return Adw.StyleManager.get_default().dark;
    }

    public static void apply_window_class(Gtk.Window window) {
        if (is_classic_3d()) {
            window.add_css_class("lingo-classic-3d");
        } else {
            window.remove_css_class("lingo-classic-3d");
        }
        if (is_dark_active()) {
            window.add_css_class("lingo-dark");
        } else {
            window.remove_css_class("lingo-dark");
        }
    }

    private static bool resource_exists(string res_path) {
        try {
            size_t sz;
            uint32 flags;
            return resources_get_info(res_path, ResourceLookupFlags.NONE, out sz, out flags);
        } catch (Error e) {
            return false;
        }
    }
}

}
