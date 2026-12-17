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
        tray_blink_new_message_ = col_to_bool_or_default("tray_blink_new_message", true);
        mute_sounds_ = col_to_bool_or_default("mute_sounds", false);
        buddy_list_font_family_ = col_to_string_or_default("buddy_list_font_family", "");
        buddy_list_font_size_ = col_to_int_or_default("buddy_list_font_size", 0);
        chatbox_font_family_ = col_to_string_or_default("chatbox_font_family", "");
        chatbox_font_size_ = col_to_int_or_default("chatbox_font_size", 0);
        backup_enabled_ = col_to_bool_or_default("backup_enabled", false);
        backup_interval_days_ = col_to_int_or_default("backup_interval_days", 7);
        backup_retention_count_ = col_to_int_or_default("backup_retention_count", 5);
        backup_dir_ = col_to_string_or_default("backup_dir", "");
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
        sound_when_focused_ = col_to_bool_or_default("sound_when_focused", false);
        omemo_auto_fallback_ = col_to_bool_or_default("omemo_auto_fallback", true);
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
}

}
