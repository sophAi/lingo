using Gee;
using GLib;
using Gdk;
using Dino.Entities;
using Xmpp;

namespace Dino.Ui {

public struct SniPixmap {
    public int width;
    public int height;
    public uint8[] data;
}

public struct SniToolTip {
    public string icon_name;
    public SniPixmap[] icon_pixmap;
    public string title;
    public string description;
}

[DBus (name = "org.kde.StatusNotifierWatcher")]
public interface StatusNotifierWatcherProxy : Object {
    public abstract async void register_status_notifier_item(string service) throws GLib.Error;
}

[DBus (name = "org.kde.StatusNotifierItem")]
public class StatusNotifierItemObject : Object {
    public string category { get; default = "Communications"; }
    public string id { get; set; default = "lingo"; }
    public string title { get; set; default = "Lingo"; }
    public string status { get; set; default = "Active"; }
    public int window_id { get; default = 0; }
    public string icon_theme_path { get; set; default = ""; }
    public string icon_name { get; set; default = "pidgin"; }
    public SniPixmap[] icon_pixmap { get; set; }
    public string overlay_icon_name { get; default = ""; }
    public SniPixmap[] overlay_icon_pixmap { get; set; }
    public string attention_icon_name { get; set; default = "pidgin-tray-pending"; }
    public SniPixmap[] attention_icon_pixmap { get; set; }
    public string attention_movie_name { get; default = ""; }
    public SniToolTip tool_tip { get; set; }
    public bool item_is_menu { get; default = false; }
    public GLib.ObjectPath menu { get; default = new GLib.ObjectPath("/LingoTrayMenu"); }

    public signal void new_title();
    public signal void new_icon();
    public signal void new_attention_icon();
    public signal void new_overlay_icon();
    public signal void new_tool_tip();
    public signal void new_status(string status);

    [DBus (visible = false)]
    public signal void activated();
    [DBus (visible = false)]
    public signal void secondary_activated();

    public StatusNotifierItemObject() {
        icon_pixmap = new SniPixmap[0];
        overlay_icon_pixmap = new SniPixmap[0];
        attention_icon_pixmap = new SniPixmap[0];
        tool_tip = SniToolTip() {
            icon_name = "",
            icon_pixmap = new SniPixmap[0],
            title = "Lingo",
            description = ""
        };
    }

    public void activate(int x, int y) throws GLib.Error {
        activated();
    }

    public void secondary_activate(int x, int y) throws GLib.Error {
        secondary_activated();
    }

    public void context_menu(int x, int y) throws GLib.Error {
        // Handled via DBusMenu on /LingoTrayMenu
    }

    public void scroll(int delta, string orientation) throws GLib.Error {
    }
}

public class TrayIconManager : Object {
    private const string PIDGIN_TRAY_THEME_DIR = "/usr/share/pixmaps/pidgin/tray";
    private const string MENU_PATH = "/LingoTrayMenu";
    private static int instance_seq = 0;

    public bool is_active { get; private set; default = false; }

    private Application app;
    private StreamInteractor stream_interactor;
    private DBusConnection? conn = null;
    private StatusNotifierItemObject? sni = null;
    private uint sni_reg_id = 0;
    private uint bus_owner_id = 0;
    private uint watcher_watch_id = 0;
    private string bus_name = "";

    private Dbusmenu.Server? menu_server = null;
    private Dbusmenu.Menuitem? root_menu = null;
    private Dbusmenu.Menuitem? item_show_buddy = null;
    private Dbusmenu.Menuitem? item_change_status = null;
    private Dbusmenu.Menuitem? item_accounts = null;
    private Dbusmenu.Menuitem? item_blink = null;
    private Dbusmenu.Menuitem? item_preferences = null;
    private Dbusmenu.Menuitem? item_mute = null;
    private Dbusmenu.Menuitem? item_restart = null;
    private Dbusmenu.Menuitem? item_quit = null;
    private HashMap<string, Dbusmenu.Menuitem> status_radio_items = new HashMap<string, Dbusmenu.Menuitem>();
    private Gee.List<Dbusmenu.Menuitem> kept_items = new ArrayList<Dbusmenu.Menuitem>();

    private HashMap<string, SniPixmap?> pixmap_cache = new HashMap<string, SniPixmap?>();
    private uint blink_timeout_id = 0;
    private bool blink_phase = false;
    private bool suppress_toggle_callbacks = false;

    private struct StatusChoice {
        public string show;
        public string label;
    }

    private const StatusChoice[] STATUS_CHOICES = {
        { "online", "在線上" },
        { "chat", "歡迎聊天" },
        { "away", "離開" },
        { "dnd", "忙碌" },
        { "xa", "長時間離開" },
        { "offline", "離線" }
    };

    public TrayIconManager(Application app, StreamInteractor stream_interactor) {
        this.app = app;
        this.stream_interactor = stream_interactor;

        connect_app_signals();

        if (app.settings.tray_icon) {
            enable();
        }
    }

    private void connect_app_signals() {
        app.settings.notify["tray-icon"].connect(() => {
            if (app.settings.tray_icon) {
                enable();
            } else {
                disable();
                if (app.buddy_list_window != null && !app.buddy_list_window.visible) {
                    app.buddy_list_window.present();
                }
            }
        });
        app.settings.notify["tray-blink-new-message"].connect(() => {
            sync_menu_toggles();
            update_tray_state();
        });
        app.settings.notify["mute-sounds"].connect(() => {
            sync_menu_toggles();
        });

        if (app.buddy_list_window != null) {
            app.buddy_list_window.notify["visible"].connect(() => {
                sync_menu_toggles();
            });
        }

        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        pm.own_presence_changed.connect(() => {
            sync_menu_toggles();
            update_tray_state();
        });

        ContentItemStore cis = stream_interactor.get_module(ContentItemStore.IDENTITY);
        cis.new_item.connect(() => {
            update_tray_state();
        });

        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);
        ci.focused_in.connect(() => {
            update_tray_state();
        });

        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        cm.conversation_activated.connect(() => {
            update_tray_state();
        });
        cm.conversation_deactivated.connect(() => {
            update_tray_state();
        });
    }

    public void enable() {
        if (is_active) return;

        try {
            conn = Bus.get_sync(BusType.SESSION);
        } catch (IOError e) {
            warning("Could not connect to session D-Bus for tray icon: %s", e.message);
            return;
        }

        build_dbus_menu();

        string? profile = Dino.get_profile();
        string app_title = (profile != null && profile.length > 0) ? @"Lingo ($profile)" : "Lingo";
        string app_id = (profile != null && profile.length > 0) ? @"lingo-$profile" : "lingo";

        sni = new StatusNotifierItemObject();
        sni.id = app_id;
        sni.title = app_title;
        sni.icon_theme_path = FileUtils.test(PIDGIN_TRAY_THEME_DIR, FileTest.IS_DIR) ? PIDGIN_TRAY_THEME_DIR : "";
        sni.attention_icon_name = "pidgin-tray-pending";
        sni.attention_icon_pixmap = get_icon_pixmaps("pidgin-tray-pending");
        sni.activated.connect(() => {
            app.toggle_buddy_list_window();
            sync_menu_toggles();
        });
        sni.secondary_activated.connect(() => {
            app.toggle_buddy_list_window();
            sync_menu_toggles();
        });

        try {
            sni_reg_id = conn.register_object("/StatusNotifierItem", sni);
        } catch (IOError e) {
            warning("Failed to export StatusNotifierItem: %s", e.message);
            sni = null;
            return;
        }

        instance_seq++;
        bus_name = @"org.kde.StatusNotifierItem-$((int) Posix.getpid())-$instance_seq";
        bus_owner_id = Bus.own_name_on_connection(
            conn,
            bus_name,
            BusNameOwnerFlags.NONE,
            () => { register_with_watcher(); },
            () => {}
        );

        watcher_watch_id = Bus.watch_name_on_connection(
            conn,
            "org.kde.StatusNotifierWatcher",
            BusNameWatcherFlags.NONE,
            () => { register_with_watcher(); },
            () => {}
        );

        is_active = true;
        sync_menu_toggles();
        update_tray_state();
    }

    public void disable() {
        stop_blink();

        if (sni != null) {
            sni.status = "Passive";
            sni.new_status("Passive");
        }
        if (watcher_watch_id != 0) {
            Bus.unwatch_name(watcher_watch_id);
            watcher_watch_id = 0;
        }
        if (sni_reg_id != 0 && conn != null) {
            conn.unregister_object(sni_reg_id);
            sni_reg_id = 0;
        }
        if (bus_owner_id != 0) {
            Bus.unown_name(bus_owner_id);
            bus_owner_id = 0;
        }
        sni = null;
        is_active = false;
    }

    private void register_with_watcher() {
        if (!is_active || conn == null || bus_name.length == 0) return;
        conn.get_proxy.begin<StatusNotifierWatcherProxy>(
            "org.kde.StatusNotifierWatcher",
            "/StatusNotifierWatcher",
            DBusProxyFlags.NONE,
            null,
            (obj, res) => {
                try {
                    StatusNotifierWatcherProxy watcher = conn.get_proxy.end<StatusNotifierWatcherProxy>(res);
                    watcher.register_status_notifier_item.begin(bus_name, (wobj, wres) => {
                        try {
                            watcher.register_status_notifier_item.end(wres);
                        } catch (GLib.Error e) {
                            debug("StatusNotifierWatcher registration note: %s", e.message);
                        }
                    });
                } catch (GLib.Error e) {
                    debug("No StatusNotifierWatcher available: %s", e.message);
                }
            }
        );
    }

    private void build_dbus_menu() {
        if (menu_server != null) return;

        menu_server = new Dbusmenu.Server(MENU_PATH);
        root_menu = new Dbusmenu.Menuitem();
        kept_items.clear();
        status_radio_items.clear();

        item_show_buddy = new Dbusmenu.Menuitem();
        item_show_buddy.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "顯示好友清單");
        item_show_buddy.property_set(Dbusmenu.MENUITEM_PROP_TOGGLE_TYPE, Dbusmenu.MENUITEM_TOGGLE_CHECK);
        item_show_buddy.item_activated.connect(() => {
            if (suppress_toggle_callbacks) return;
            bool target = (app.buddy_list_window == null || !app.buddy_list_window.visible);
            app.set_buddy_list_visible(target);
            sync_menu_toggles();
        });
        root_menu.child_append(item_show_buddy);
        kept_items.add(item_show_buddy);

        item_change_status = new Dbusmenu.Menuitem();
        item_change_status.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "變更狀態");
        item_change_status.property_set(Dbusmenu.MENUITEM_PROP_CHILD_DISPLAY, Dbusmenu.MENUITEM_CHILD_DISPLAY_SUBMENU);
        foreach (StatusChoice choice in STATUS_CHOICES) {
            string choice_show = choice.show;
            var radio = new Dbusmenu.Menuitem();
            radio.property_set(Dbusmenu.MENUITEM_PROP_LABEL, choice.label);
            radio.property_set(Dbusmenu.MENUITEM_PROP_TOGGLE_TYPE, Dbusmenu.MENUITEM_TOGGLE_RADIO);
            radio.item_activated.connect(() => {
                if (suppress_toggle_callbacks) return;
                PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
                pm.set_own_presence(choice_show, pm.get_own_status_message());
                sync_menu_toggles();
            });
            item_change_status.child_append(radio);
            status_radio_items[choice_show] = radio;
            kept_items.add(radio);
        }
        root_menu.child_append(item_change_status);
        kept_items.add(item_change_status);

        item_accounts = new Dbusmenu.Menuitem();
        item_accounts.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "帳號設定");
        item_accounts.item_activated.connect(() => {
            app.show_accounts_preferences_window();
        });
        root_menu.child_append(item_accounts);
        kept_items.add(item_accounts);

        var sep1 = new Dbusmenu.Menuitem();
        sep1.property_set(Dbusmenu.MENUITEM_PROP_TYPE, Dbusmenu.CLIENT_TYPES_SEPARATOR);
        root_menu.child_append(sep1);
        kept_items.add(sep1);

        item_blink = new Dbusmenu.Menuitem();
        item_blink.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "有新訊息時閃動");
        item_blink.property_set(Dbusmenu.MENUITEM_PROP_TOGGLE_TYPE, Dbusmenu.MENUITEM_TOGGLE_CHECK);
        item_blink.item_activated.connect(() => {
            if (suppress_toggle_callbacks) return;
            app.settings.tray_blink_new_message = !app.settings.tray_blink_new_message;
        });
        root_menu.child_append(item_blink);
        kept_items.add(item_blink);

        item_preferences = new Dbusmenu.Menuitem();
        item_preferences.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "偏好設定");
        item_preferences.item_activated.connect(() => {
            app.show_general_preferences_window();
        });
        root_menu.child_append(item_preferences);
        kept_items.add(item_preferences);

        item_mute = new Dbusmenu.Menuitem();
        item_mute.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "靜音");
        item_mute.property_set(Dbusmenu.MENUITEM_PROP_TOGGLE_TYPE, Dbusmenu.MENUITEM_TOGGLE_CHECK);
        item_mute.item_activated.connect(() => {
            if (suppress_toggle_callbacks) return;
            app.settings.mute_sounds = !app.settings.mute_sounds;
        });
        root_menu.child_append(item_mute);
        kept_items.add(item_mute);

        var sep2 = new Dbusmenu.Menuitem();
        sep2.property_set(Dbusmenu.MENUITEM_PROP_TYPE, Dbusmenu.CLIENT_TYPES_SEPARATOR);
        root_menu.child_append(sep2);
        kept_items.add(sep2);

        string? profile = Dino.get_profile();
        string restart_label = (profile != null && profile.length > 0)
            ? @"重新啟動 Profile ($profile)"
            : "重新啟動 Profile (預設)";
        item_restart = new Dbusmenu.Menuitem();
        item_restart.property_set(Dbusmenu.MENUITEM_PROP_LABEL, restart_label);
        item_restart.item_activated.connect(() => {
            app.request_restart();
        });
        root_menu.child_append(item_restart);
        kept_items.add(item_restart);

        item_quit = new Dbusmenu.Menuitem();
        item_quit.property_set(Dbusmenu.MENUITEM_PROP_LABEL, "結束");
        item_quit.item_activated.connect(() => {
            app.quit();
        });
        root_menu.child_append(item_quit);
        kept_items.add(item_quit);

        menu_server.set_root(root_menu);
    }

    private void sync_menu_toggles() {
        if (root_menu == null) return;
        suppress_toggle_callbacks = true;

        bool buddy_visible = (app.buddy_list_window != null && app.buddy_list_window.visible);
        item_show_buddy.property_set_int(
            Dbusmenu.MENUITEM_PROP_TOGGLE_STATE,
            buddy_visible ? Dbusmenu.MENUITEM_TOGGLE_STATE_CHECKED : Dbusmenu.MENUITEM_TOGGLE_STATE_UNCHECKED
        );

        string own_show = stream_interactor.get_module(PresenceManager.IDENTITY).get_own_show();
        foreach (var entry in status_radio_items.entries) {
            entry.value.property_set_int(
                Dbusmenu.MENUITEM_PROP_TOGGLE_STATE,
                (entry.key == own_show) ? Dbusmenu.MENUITEM_TOGGLE_STATE_CHECKED : Dbusmenu.MENUITEM_TOGGLE_STATE_UNCHECKED
            );
        }

        item_blink.property_set_int(
            Dbusmenu.MENUITEM_PROP_TOGGLE_STATE,
            app.settings.tray_blink_new_message ? Dbusmenu.MENUITEM_TOGGLE_STATE_CHECKED : Dbusmenu.MENUITEM_TOGGLE_STATE_UNCHECKED
        );

        item_mute.property_set_int(
            Dbusmenu.MENUITEM_PROP_TOGGLE_STATE,
            app.settings.mute_sounds ? Dbusmenu.MENUITEM_TOGGLE_STATE_CHECKED : Dbusmenu.MENUITEM_TOGGLE_STATE_UNCHECKED
        );

        suppress_toggle_callbacks = false;
    }

    private int get_total_unread() {
        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);
        int total = 0;
        foreach (Conversation conv in cm.get_active_conversations()) {
            total += ci.get_num_unread(conv);
        }
        return total;
    }

    private string tray_icon_for_show(string show) {
        switch (show) {
            case Xmpp.Presence.Stanza.SHOW_ONLINE:
            case Xmpp.Presence.Stanza.SHOW_CHAT:
                return "pidgin-tray-available";
            case Xmpp.Presence.Stanza.SHOW_AWAY:
                return "pidgin-tray-away";
            case Xmpp.Presence.Stanza.SHOW_DND:
                return "pidgin-tray-busy";
            case Xmpp.Presence.Stanza.SHOW_XA:
                return "pidgin-tray-xa";
            case "offline":
                return "pidgin-tray-offline";
            default:
                return "pidgin-tray-available";
        }
    }

    private string status_label_for_show(string show) {
        foreach (StatusChoice choice in STATUS_CHOICES) {
            if (choice.show == show) return choice.label;
        }
        return "在線上";
    }

    private void apply_sni_icon(string icon_name) {
        if (sni == null) return;
        sni.icon_name = icon_name;
        sni.icon_pixmap = get_icon_pixmaps(icon_name);
        sni.new_icon();
    }

    private void update_tray_state() {
        if (!is_active || sni == null) return;

        string own_show = stream_interactor.get_module(PresenceManager.IDENTITY).get_own_show();
        string base_icon = tray_icon_for_show(own_show);
        int unread = get_total_unread();

        string? profile = Dino.get_profile();
        string app_title = (profile != null && profile.length > 0) ? @"Lingo ($profile)" : "Lingo";
        string tooltip_desc = (unread > 0)
            ? @"有 $unread 則未讀訊息"
            : @"狀態：$(status_label_for_show(own_show))";

        sni.tool_tip = SniToolTip() {
            icon_name = base_icon,
            icon_pixmap = get_icon_pixmaps(base_icon),
            title = app_title,
            description = tooltip_desc
        };
        sni.new_tool_tip();

        if (unread > 0 && app.settings.tray_blink_new_message) {
            sni.status = "NeedsAttention";
            sni.new_status("NeedsAttention");
            if (blink_timeout_id == 0) {
                blink_phase = true;
                apply_sni_icon("pidgin-tray-pending");
                blink_timeout_id = Timeout.add(600, () => {
                    if (!is_active || sni == null || !app.settings.tray_blink_new_message || get_total_unread() <= 0) {
                        blink_timeout_id = 0;
                        return false;
                    }
                    blink_phase = !blink_phase;
                    string current_show = stream_interactor.get_module(PresenceManager.IDENTITY).get_own_show();
                    apply_sni_icon(blink_phase ? "pidgin-tray-pending" : tray_icon_for_show(current_show));
                    return true;
                });
            }
        } else {
            stop_blink();
            string steady_icon = (unread > 0) ? "pidgin-tray-pending" : base_icon;
            apply_sni_icon(steady_icon);
            sni.status = "Active";
            sni.new_status("Active");
        }
    }

    private void stop_blink() {
        if (blink_timeout_id != 0) {
            Source.remove(blink_timeout_id);
            blink_timeout_id = 0;
        }
        blink_phase = false;
    }

    private SniPixmap[] get_icon_pixmaps(string icon_name) {
        if (pixmap_cache.has_key(icon_name)) {
            SniPixmap? cached = pixmap_cache[icon_name];
            if (cached != null) return { (!) cached };
        }

        string[] candidates = {
            @"/usr/share/pixmaps/pidgin/tray/hicolor/22x22/status/$icon_name.png",
            @"/usr/share/pixmaps/pidgin/tray/hicolor/32x32/status/$icon_name.png",
            "/usr/share/icons/hicolor/24x24/apps/pidgin.png",
            "/usr/share/icons/hicolor/48x48/apps/pidgin.png"
        };

        foreach (string path in candidates) {
            if (!FileUtils.test(path, FileTest.EXISTS)) continue;
            try {
                var pixbuf = new Pixbuf.from_file(path);
                int w = pixbuf.get_width();
                int h = pixbuf.get_height();
                int rowstride = pixbuf.get_rowstride();
                int n_channels = pixbuf.get_n_channels();
                unowned uint8[] pixels = pixbuf.get_pixels();

                uint8[] argb = new uint8[w * h * 4];
                for (int y = 0; y < h; y++) {
                    int src_row = y * rowstride;
                    int dst_row = y * w * 4;
                    for (int x = 0; x < w; x++) {
                        int si = src_row + x * n_channels;
                        int di = dst_row + x * 4;
                        uint8 r = pixels[si];
                        uint8 g = pixels[si + 1];
                        uint8 b = pixels[si + 2];
                        uint8 a = (n_channels >= 4) ? pixels[si + 3] : 0xff;
                        argb[di]     = a;
                        argb[di + 1] = r;
                        argb[di + 2] = g;
                        argb[di + 3] = b;
                    }
                }

                SniPixmap pix = SniPixmap() { width = w, height = h, data = argb };
                pixmap_cache[icon_name] = pix;
                return { pix };
            } catch (GLib.Error e) {
                warning("Failed loading tray icon %s: %s", path, e.message);
            }
        }

        return new SniPixmap[0];
    }
}

}
