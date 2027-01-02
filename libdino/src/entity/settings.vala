namespace Dino.Entities {

public class Settings : Object {

    private Database db;

    public Settings.from_db(Database db) {
        this.db = db;

        send_typing_ = col_to_bool_or_default("send_typing", true);
        send_marker_ = col_to_bool_or_default("send_marker", true);
        notifications_ = col_to_bool_or_default("notifications", true);
        convert_utf8_smileys_ = col_to_bool_or_default("convert_utf8_smileys", true);
        check_spelling = col_to_bool_or_default("check_spelling", true);
        tray_icon_ = col_to_bool_or_default("tray_icon", true);
        start_minimized_to_tray_ = col_to_bool_or_default("start_minimized_to_tray", true);
        tray_blink_new_message_ = col_to_bool_or_default("tray_blink_new_message", true);
        mute_sounds_ = col_to_bool_or_default("mute_sounds", false);
        buddy_list_font_family_ = col_to_string_or_default("buddy_list_font_family", "");
        buddy_list_font_size_ = col_to_int_or_default("buddy_list_font_size", 16);
        chatbox_font_family_ = col_to_string_or_default("chatbox_font_family", "");
        chatbox_font_size_ = col_to_int_or_default("chatbox_font_size", 15);
        backup_enabled_ = col_to_bool_or_default("backup_enabled", false);
        backup_interval_days_ = col_to_int_or_default("backup_interval_days", 7);
        backup_retention_count_ = col_to_int_or_default("backup_retention_count", 6);
        backup_dir_ = col_to_string_or_default("backup_dir", "");
        history_logs_dir_ = col_to_string_or_default("history_logs_dir", "");
        backup_include_files_ = col_to_bool_or_default("backup_include_files", true);
        last_backup_time_ = col_to_int64_or_default("last_backup_time", 0);
        cleanup_auto_enabled_ = col_to_bool_or_default("cleanup_auto_enabled", false);
        cleanup_retention_days_ = col_to_int_or_default("cleanup_retention_days", 90);
        cleanup_delete_files_ = col_to_bool_or_default("cleanup_delete_files", true);
        cleanup_delete_logs_ = col_to_bool_or_default("cleanup_delete_logs", false);
        cleanup_backup_before_ = col_to_bool_or_default("cleanup_backup_before", true);
        last_cleanup_time_ = col_to_int64_or_default("last_cleanup_time", 0);
        sound_new_message_ = col_to_bool_or_default("sound_new_message", true);
        sound_buddy_online_ = col_to_bool_or_default("sound_buddy_online", true);
        sound_attention_ = col_to_bool_or_default("sound_attention", true);
        sound_call_ringtone_ = col_to_bool_or_default("sound_call_ringtone", true);
        sound_when_focused_ = col_to_bool_or_default("sound_when_focused", false);
        omemo_auto_fallback_ = col_to_bool_or_default("omemo_auto_fallback", true);
        hide_offline_buddies_ = col_to_bool_or_default("hide_offline_buddies", false);
        chatbox_message_spacing_ = col_to_int_or_default("chatbox_message_spacing", 4);
        chatbox_message_style_ = normalize_chatbox_message_style(col_to_string_or_default("chatbox_message_style", "line_bubble"));
        chatbox_bubble_meta_font_size_ = col_to_int_or_default("chatbox_bubble_meta_font_size", 10).clamp(6, 20);
        chatbox_zoom_percent_ = col_to_int_or_default("chatbox_zoom_percent", 100).clamp(50, 250);
        chatbox_display_days_ = col_to_int_or_default("chatbox_display_days", 2);
        ui_classic_3d_ = col_to_bool_or_default("ui_classic_3d", true);
        ui_color_scheme_ = normalize_ui_color_scheme(col_to_string_or_default("ui_color_scheme", "light"));
        hotkey_chatbox_ = col_to_string_or_default("hotkey_chatbox", "<Super>p");
        hotkey_buddy_list_ = col_to_string_or_default("hotkey_buddy_list", "<Super>b");
        notif_custom_popup_ = col_to_bool_or_default("notif_custom_popup", true);
        notif_bg_color_ = col_to_string_or_default("notif_bg_color", "#fffde1");
        notif_bg_opacity_ = col_to_int_or_default("notif_bg_opacity", 89).clamp(15, 100);
        notif_font_family_ = col_to_string_or_default("notif_font_family", "");
        int loaded_notif_size = col_to_int_or_default("notif_font_size", 11);
        notif_font_size_ = loaded_notif_size <= 0 ? 0 : loaded_notif_size.clamp(8, 32);
        notif_max_count_ = col_to_int_or_default("notif_max_count", 3).clamp(1, 10);
        notif_duration_sec_ = col_to_int_or_default("notif_duration_sec", 6).clamp(1, 60);
        notif_position_ = normalize_notif_position(col_to_string_or_default("notif_position", "top-right"));
        notif_monitor_ = col_to_string_or_default("notif_monitor", "");
        buddy_list_bg_color_ = col_to_string_or_default("buddy_list_bg_color", "");
        buddy_list_opacity_ = col_to_int_or_default("buddy_list_opacity", 100).clamp(20, 100);
        chatbox_bg_color_ = col_to_string_or_default("chatbox_bg_color", "");
        chatbox_bg_image_ = col_to_string_or_default("chatbox_bg_image", "");
        chatbox_bg_image_mode_ = normalize_chatbox_bg_image_mode(col_to_string_or_default("chatbox_bg_image_mode", "cover"));
        chatbox_opacity_ = col_to_int_or_default("chatbox_opacity", 100).clamp(20, 100);
        chatbox_input_bg_color_ = col_to_string_or_default("chatbox_input_bg_color", "");
        chatbox_input_opacity_ = col_to_int_or_default("chatbox_input_opacity", 90).clamp(20, 100);
        chatbox_input_rows_ = col_to_int_or_default("chatbox_input_rows", 2).clamp(1, 10);
        custom_emoji_dir_ = col_to_string_or_default("custom_emoji_dir", "");
        custom_emoji_recent_ = col_to_string_or_default("custom_emoji_recent", "");
        custom_emoji_preview_size_ = col_to_int_or_default("custom_emoji_preview_size", 128).clamp(40, 160);
    }

    private bool col_to_bool_or_default(string key, bool def) {
        string? val = db.settings.select({db.settings.value}).with(db.settings.key, "=", key)[db.settings.value];
        return val != null ? bool.parse(val) : def;
    }

    private string col_to_string_or_default(string key, string def) {
        string? val = db.settings.select({db.settings.value}).with(db.settings.key, "=", key)[db.settings.value];
        return val != null ? val : def;
    }

    private int col_to_int_or_default(string key, int def) {
        string? val = db.settings.select({db.settings.value}).with(db.settings.key, "=", key)[db.settings.value];
        return val != null ? int.parse(val) : def;
    }

    private int64 col_to_int64_or_default(string key, int64 def) {
        string? val = db.settings.select({db.settings.value}).with(db.settings.key, "=", key)[db.settings.value];
        return val != null ? int64.parse(val) : def;
    }

    private void upsert_setting(string key, string val) {
        db.settings.upsert()
                .value(db.settings.key, key, true)
                .value(db.settings.value, val)
                .perform();
    }

    private bool send_typing_;
    public bool send_typing {
        get { return send_typing_; }
        set {
            db.settings.upsert()
                    .value(db.settings.key, "send_typing", true)
                    .value(db.settings.value, value.to_string())
                    .perform();
            send_typing_ = value;
        }
    }

    private bool send_marker_;
    public bool send_marker {
        get { return send_marker_; }
        set {
            db.settings.upsert()
                    .value(db.settings.key, "send_marker", true)
                    .value(db.settings.value, value.to_string())
                    .perform();
            send_marker_ = value;
        }
    }

    private bool notifications_;
    public bool notifications {
        get { return notifications_; }
        set {
            db.settings.upsert()
                    .value(db.settings.key, "notifications", true)
                    .value(db.settings.value, value.to_string())
                    .perform();
            notifications_ = value;
        }
    }

    private bool convert_utf8_smileys_;
    public bool convert_utf8_smileys {
        get { return convert_utf8_smileys_; }
        set {
            db.settings.upsert()
                    .value(db.settings.key, "convert_utf8_smileys", true)
                    .value(db.settings.value, value.to_string())
                    .perform();
            convert_utf8_smileys_ = value;
        }
    }

    // There is currently no spell checking for GTK4, thus there is currently no UI for this setting.
    private bool check_spelling_;
    public bool check_spelling {
        get { return check_spelling_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "check_spelling", true)
                .value(db.settings.value, value.to_string())
                .perform();
            check_spelling_ = value;
        }
    }

    private bool tray_icon_;
    public bool tray_icon {
        get { return tray_icon_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "tray_icon", true)
                .value(db.settings.value, value.to_string())
                .perform();
            tray_icon_ = value;
        }
    }

    private bool start_minimized_to_tray_;
    public bool start_minimized_to_tray {
        get { return start_minimized_to_tray_; }
        set { upsert_setting("start_minimized_to_tray", value.to_string()); start_minimized_to_tray_ = value; }
    }

    private bool tray_blink_new_message_;
    public bool tray_blink_new_message {
        get { return tray_blink_new_message_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "tray_blink_new_message", true)
                .value(db.settings.value, value.to_string())
                .perform();
            tray_blink_new_message_ = value;
        }
    }

    private bool mute_sounds_;
    public bool mute_sounds {
        get { return mute_sounds_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "mute_sounds", true)
                .value(db.settings.value, value.to_string())
                .perform();
            mute_sounds_ = value;
        }
    }

    private string buddy_list_font_family_;
    public string buddy_list_font_family {
        get { return buddy_list_font_family_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "buddy_list_font_family", true)
                .value(db.settings.value, value ?? "")
                .perform();
            buddy_list_font_family_ = value ?? "";
        }
    }

    private int buddy_list_font_size_;
    public int buddy_list_font_size {
        get { return buddy_list_font_size_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "buddy_list_font_size", true)
                .value(db.settings.value, value.to_string())
                .perform();
            buddy_list_font_size_ = value;
        }
    }

    private string chatbox_font_family_;
    public string chatbox_font_family {
        get { return chatbox_font_family_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "chatbox_font_family", true)
                .value(db.settings.value, value ?? "")
                .perform();
            chatbox_font_family_ = value ?? "";
        }
    }

    private int chatbox_font_size_;
    public int chatbox_font_size {
        get { return chatbox_font_size_; }
        set {
            db.settings.upsert()
                .value(db.settings.key, "chatbox_font_size", true)
                .value(db.settings.value, value.to_string())
                .perform();
            chatbox_font_size_ = value;
        }
    }

    private bool backup_enabled_;
    public bool backup_enabled {
        get { return backup_enabled_; }
        set { upsert_setting("backup_enabled", value.to_string()); backup_enabled_ = value; }
    }

    private int backup_interval_days_;
    public int backup_interval_days {
        get { return backup_interval_days_; }
        set { upsert_setting("backup_interval_days", value.to_string()); backup_interval_days_ = value; }
    }

    private int backup_retention_count_;
    public int backup_retention_count {
        get { return backup_retention_count_; }
        set { upsert_setting("backup_retention_count", value.to_string()); backup_retention_count_ = value; }
    }

    private string backup_dir_;
    public string backup_dir {
        get { return backup_dir_; }
        set { upsert_setting("backup_dir", value); backup_dir_ = value; }
    }

    private string history_logs_dir_;
    public string history_logs_dir {
        get { return history_logs_dir_; }
        set { upsert_setting("history_logs_dir", value ?? ""); history_logs_dir_ = value ?? ""; }
    }

    private bool backup_include_files_;
    public bool backup_include_files {
        get { return backup_include_files_; }
        set { upsert_setting("backup_include_files", value.to_string()); backup_include_files_ = value; }
    }

    private int64 last_backup_time_;
    public int64 last_backup_time {
        get { return last_backup_time_; }
        set { upsert_setting("last_backup_time", value.to_string()); last_backup_time_ = value; }
    }

    private bool cleanup_auto_enabled_;
    public bool cleanup_auto_enabled {
        get { return cleanup_auto_enabled_; }
        set { upsert_setting("cleanup_auto_enabled", value.to_string()); cleanup_auto_enabled_ = value; }
    }

    private int cleanup_retention_days_;
    public int cleanup_retention_days {
        get { return cleanup_retention_days_; }
        set { upsert_setting("cleanup_retention_days", value.to_string()); cleanup_retention_days_ = value; }
    }

    private bool cleanup_delete_files_;
    public bool cleanup_delete_files {
        get { return cleanup_delete_files_; }
        set { upsert_setting("cleanup_delete_files", value.to_string()); cleanup_delete_files_ = value; }
    }

    private bool cleanup_delete_logs_;
    public bool cleanup_delete_logs {
        get { return cleanup_delete_logs_; }
        set { upsert_setting("cleanup_delete_logs", value.to_string()); cleanup_delete_logs_ = value; }
    }

    private bool cleanup_backup_before_;
    public bool cleanup_backup_before {
        get { return cleanup_backup_before_; }
        set { upsert_setting("cleanup_backup_before", value.to_string()); cleanup_backup_before_ = value; }
    }

    private int64 last_cleanup_time_;
    public int64 last_cleanup_time {
        get { return last_cleanup_time_; }
        set { upsert_setting("last_cleanup_time", value.to_string()); last_cleanup_time_ = value; }
    }

    private bool sound_new_message_;
    public bool sound_new_message {
        get { return sound_new_message_; }
        set { upsert_setting("sound_new_message", value.to_string()); sound_new_message_ = value; }
    }

    private bool sound_buddy_online_;
    public bool sound_buddy_online {
        get { return sound_buddy_online_; }
        set { upsert_setting("sound_buddy_online", value.to_string()); sound_buddy_online_ = value; }
    }

    private bool sound_attention_;
    public bool sound_attention {
        get { return sound_attention_; }
        set { upsert_setting("sound_attention", value.to_string()); sound_attention_ = value; }
    }

    private bool sound_call_ringtone_;
    public bool sound_call_ringtone {
        get { return sound_call_ringtone_; }
        set { upsert_setting("sound_call_ringtone", value.to_string()); sound_call_ringtone_ = value; }
    }

    private bool sound_when_focused_;
    public bool sound_when_focused {
        get { return sound_when_focused_; }
        set { upsert_setting("sound_when_focused", value.to_string()); sound_when_focused_ = value; }
    }

    private bool omemo_auto_fallback_;
    public bool omemo_auto_fallback {
        get { return omemo_auto_fallback_; }
        set { upsert_setting("omemo_auto_fallback", value.to_string()); omemo_auto_fallback_ = value; }
    }

    private bool hide_offline_buddies_;
    public bool hide_offline_buddies {
        get { return hide_offline_buddies_; }
        set { upsert_setting("hide_offline_buddies", value.to_string()); hide_offline_buddies_ = value; }
    }

    public static string normalize_chatbox_message_style(string? raw) {
        if (raw != null && raw.strip().down() == "pidgin") {
            return "pidgin";
        }
        return "line_bubble";
    }

    private string chatbox_message_style_;
    public string chatbox_message_style {
        get { return chatbox_message_style_; }
        set {
            string v = normalize_chatbox_message_style(value);
            upsert_setting("chatbox_message_style", v);
            chatbox_message_style_ = v;
        }
    }

    private int chatbox_bubble_meta_font_size_;
    public int chatbox_bubble_meta_font_size {
        get { return chatbox_bubble_meta_font_size_; }
        set {
            int v = value.clamp(6, 20);
            upsert_setting("chatbox_bubble_meta_font_size", v.to_string());
            chatbox_bubble_meta_font_size_ = v;
        }
    }

    private int chatbox_zoom_percent_;
    private uint zoom_persist_timeout_id = 0;
    public int chatbox_zoom_percent {
        get { return chatbox_zoom_percent_; }
        set {
            int v = value.clamp(50, 250);
            if (v == chatbox_zoom_percent_) return;
            chatbox_zoom_percent_ = v;
            if (zoom_persist_timeout_id != 0) {
                Source.remove(zoom_persist_timeout_id);
            }
            zoom_persist_timeout_id = Timeout.add(250, () => {
                zoom_persist_timeout_id = 0;
                upsert_setting("chatbox_zoom_percent", chatbox_zoom_percent_.to_string());
                return Source.REMOVE;
            });
        }
    }

    private int chatbox_message_spacing_;
    public int chatbox_message_spacing {
        get { return chatbox_message_spacing_; }
        set { upsert_setting("chatbox_message_spacing", value.to_string()); chatbox_message_spacing_ = value; }
    }

    private int chatbox_display_days_;
    public int chatbox_display_days {
        get { return chatbox_display_days_; }
        set { upsert_setting("chatbox_display_days", value.to_string()); chatbox_display_days_ = value; }
    }

    private bool ui_classic_3d_;
    public bool ui_classic_3d {
        get { return ui_classic_3d_; }
        set { upsert_setting("ui_classic_3d", value.to_string()); ui_classic_3d_ = value; }
    }

    public static string normalize_ui_color_scheme(string? v) {
        string norm = (v ?? "").strip().down();
        if (norm == "dark" || norm == "system") return norm;
        return "light";
    }

    private string ui_color_scheme_;
    public string ui_color_scheme {
        get { return ui_color_scheme_; }
        set {
            string v = normalize_ui_color_scheme(value);
            upsert_setting("ui_color_scheme", v);
            ui_color_scheme_ = v;
        }
    }

    private string hotkey_chatbox_;
    public string hotkey_chatbox {
        get { return hotkey_chatbox_; }
        set { upsert_setting("hotkey_chatbox", value ?? ""); hotkey_chatbox_ = value ?? ""; }
    }

    private string hotkey_buddy_list_;
    public string hotkey_buddy_list {
        get { return hotkey_buddy_list_; }
        set { upsert_setting("hotkey_buddy_list", value ?? ""); hotkey_buddy_list_ = value ?? ""; }
    }

    private bool notif_custom_popup_;
    public bool notif_custom_popup {
        get { return notif_custom_popup_; }
        set { upsert_setting("notif_custom_popup", value.to_string()); notif_custom_popup_ = value; }
    }

    private string notif_bg_color_;
    public string notif_bg_color {
        get { return notif_bg_color_; }
        set {
            string v = (value != null && value.strip().length > 0) ? value.strip() : "#fffde1";
            upsert_setting("notif_bg_color", v);
            notif_bg_color_ = v;
        }
    }

    private int notif_bg_opacity_;
    public int notif_bg_opacity {
        get { return notif_bg_opacity_; }
        set {
            int v = value.clamp(15, 100);
            upsert_setting("notif_bg_opacity", v.to_string());
            notif_bg_opacity_ = v;
        }
    }

    private string notif_font_family_;
    public string notif_font_family {
        get { return notif_font_family_; }
        set {
            string v = value ?? "";
            upsert_setting("notif_font_family", v);
            notif_font_family_ = v;
        }
    }

    private int notif_font_size_;
    public int notif_font_size {
        get { return notif_font_size_; }
        set {
            int v = value <= 0 ? 0 : value.clamp(8, 32);
            upsert_setting("notif_font_size", v.to_string());
            notif_font_size_ = v;
        }
    }

    private int notif_max_count_;
    public int notif_max_count {
        get { return notif_max_count_; }
        set {
            int v = value.clamp(1, 10);
            upsert_setting("notif_max_count", v.to_string());
            notif_max_count_ = v;
        }
    }

    public static string normalize_notif_position(string? raw) {
        if (raw == null) return "top-right";
        switch (raw.strip().down()) {
            case "top-left":
            case "top-center":
            case "top-right":
            case "bottom-left":
            case "bottom-center":
            case "bottom-right":
                return raw.strip().down();
            default:
                return "top-right";
        }
    }

    private int notif_duration_sec_;
    public int notif_duration_sec {
        get { return notif_duration_sec_; }
        set {
            int v = value.clamp(1, 60);
            upsert_setting("notif_duration_sec", v.to_string());
            notif_duration_sec_ = v;
        }
    }

    private string notif_position_;
    public string notif_position {
        get { return notif_position_; }
        set {
            string v = normalize_notif_position(value);
            upsert_setting("notif_position", v);
            notif_position_ = v;
        }
    }

    private string notif_monitor_;
    public string notif_monitor {
        get { return notif_monitor_; }
        set {
            string v = value ?? "";
            upsert_setting("notif_monitor", v);
            notif_monitor_ = v;
        }
    }

    private string buddy_list_bg_color_;
    public string buddy_list_bg_color {
        get { return buddy_list_bg_color_; }
        set {
            string v = (value ?? "").strip();
            upsert_setting("buddy_list_bg_color", v);
            buddy_list_bg_color_ = v;
        }
    }

    private int buddy_list_opacity_;
    public int buddy_list_opacity {
        get { return buddy_list_opacity_; }
        set {
            int v = value.clamp(20, 100);
            upsert_setting("buddy_list_opacity", v.to_string());
            buddy_list_opacity_ = v;
        }
    }

    private string chatbox_bg_color_;
    public string chatbox_bg_color {
        get { return chatbox_bg_color_; }
        set {
            string v = (value ?? "").strip();
            upsert_setting("chatbox_bg_color", v);
            chatbox_bg_color_ = v;
        }
    }

    public static string normalize_chatbox_bg_image_mode(string? raw) {
        if (raw == null) return "cover";
        switch (raw.strip().down()) {
            case "contain":
            case "repeat":
            case "cover":
                return raw.strip().down();
            default:
                return "cover";
        }
    }

    private string chatbox_bg_image_;
    public string chatbox_bg_image {
        get { return chatbox_bg_image_; }
        set {
            string v = (value ?? "").strip();
            upsert_setting("chatbox_bg_image", v);
            chatbox_bg_image_ = v;
        }
    }

    private string chatbox_bg_image_mode_;
    public string chatbox_bg_image_mode {
        get { return chatbox_bg_image_mode_; }
        set {
            string v = normalize_chatbox_bg_image_mode(value);
            upsert_setting("chatbox_bg_image_mode", v);
            chatbox_bg_image_mode_ = v;
        }
    }

    private int chatbox_opacity_;
    public int chatbox_opacity {
        get { return chatbox_opacity_; }
        set {
            int v = value.clamp(20, 100);
            upsert_setting("chatbox_opacity", v.to_string());
            chatbox_opacity_ = v;
        }
    }

    private string chatbox_input_bg_color_;
    public string chatbox_input_bg_color {
        get { return chatbox_input_bg_color_; }
        set {
            string v = (value ?? "").strip();
            upsert_setting("chatbox_input_bg_color", v);
            chatbox_input_bg_color_ = v;
        }
    }

    private int chatbox_input_opacity_;
    public int chatbox_input_opacity {
        get { return chatbox_input_opacity_; }
        set {
            int v = value.clamp(20, 100);
            upsert_setting("chatbox_input_opacity", v.to_string());
            chatbox_input_opacity_ = v;
        }
    }

    private int chatbox_input_rows_;
    public int chatbox_input_rows {
        get { return chatbox_input_rows_; }
        set {
            int v = value.clamp(1, 10);
            upsert_setting("chatbox_input_rows", v.to_string());
            chatbox_input_rows_ = v;
        }
    }

    private string custom_emoji_dir_;
    public string custom_emoji_dir {
        get { return custom_emoji_dir_; }
        set {
            string v = value ?? "";
            upsert_setting("custom_emoji_dir", v);
            custom_emoji_dir_ = v;
        }
    }

    private string custom_emoji_recent_;
    public string custom_emoji_recent {
        get { return custom_emoji_recent_; }
        set {
            string v = value ?? "";
            upsert_setting("custom_emoji_recent", v);
            custom_emoji_recent_ = v;
        }
    }

    private int custom_emoji_preview_size_;
    public int custom_emoji_preview_size {
        get { return custom_emoji_preview_size_; }
        set {
            int v = value.clamp(40, 160);
            upsert_setting("custom_emoji_preview_size", v.to_string());
            custom_emoji_preview_size_ = v;
        }
    }

    public Encryption get_default_encryption(Account account) {
        string? setting = db.account_settings.get_value(account.id, "default-encryption");
        if (setting != null) {
            return (Encryption) int.parse(setting);
        }
        return Encryption.OMEMO;
    }

    public void set_default_encryption(Account account, Encryption encryption) {
        db.account_settings.upsert()
                .value(db.account_settings.key, "default-encryption", true)
                .value(db.account_settings.account_id, account.id, true)
                .value(db.account_settings.value, ((int)encryption).to_string())
                .perform();


    }

    public override void dispose() {
        if (zoom_persist_timeout_id != 0) {
            Source.remove(zoom_persist_timeout_id);
            zoom_persist_timeout_id = 0;
            upsert_setting("chatbox_zoom_percent", chatbox_zoom_percent_.to_string());
        }
        base.dispose();
    }
}

}
