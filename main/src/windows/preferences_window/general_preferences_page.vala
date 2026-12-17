using Gtk;

public class Dino.Ui.ViewModel.GeneralPreferencesPage : Object {
    public bool send_typing { get; set; }
    public bool send_marker { get; set; }
    public bool notifications { get; set; }
    public bool convert_emojis { get; set; }
    public bool tray_icon { get; set; }
    public bool tray_blink_new_message { get; set; }
    public bool mute_sounds { get; set; }
    public bool sound_new_message { get; set; default = true; }
    public bool sound_when_focused { get; set; default = false; }
    public bool sound_buddy_online { get; set; default = true; }
    public bool sound_attention { get; set; default = true; }
    public NotificationEvents? notification_events { get; set; }
    public string buddy_list_font_family { get; set; default = ""; }
    public int buddy_list_font_size { get; set; default = 0; }
    public string chatbox_font_family { get; set; default = ""; }
    public int chatbox_font_size { get; set; default = 0; }
    public bool backup_enabled { get; set; default = false; }
    public int backup_interval_days { get; set; default = 7; }
    public int backup_retention_count { get; set; default = 5; }
    public string backup_dir { get; set; default = ""; }
    public bool backup_include_files { get; set; default = true; }
    public int64 last_backup_time { get; set; default = 0; }
    public bool cleanup_auto_enabled { get; set; default = false; }
    public int cleanup_retention_days { get; set; default = 90; }
    public bool cleanup_delete_files { get; set; default = true; }
    public bool cleanup_delete_logs { get; set; default = false; }
    public bool cleanup_backup_before { get; set; default = true; }
    public int64 last_cleanup_time { get; set; default = 0; }
    public MaintenanceManager? maintenance_manager { get; set; }
}

[GtkTemplate (ui = "/im/dino/Dino/preferences_window/general_preferences_page.ui")]
public class Dino.Ui.GeneralPreferencesPage : Adw.PreferencesPage {
    [GtkChild] private unowned Switch typing_switch;
    [GtkChild] private unowned Switch marker_switch;
    [GtkChild] private unowned Switch notification_switch;
    [GtkChild] private unowned Switch emoji_switch;
    [GtkChild] private unowned Switch tray_icon_switch;
    [GtkChild] private unowned Switch tray_blink_switch;
    [GtkChild] private unowned Switch mute_sounds_switch;
    [GtkChild] private unowned Switch sound_new_message_switch;
    [GtkChild] private unowned Button sound_new_message_preview_button;
    [GtkChild] private unowned Switch sound_when_focused_switch;
    [GtkChild] private unowned Switch sound_buddy_online_switch;
    [GtkChild] private unowned Button sound_buddy_online_preview_button;
    [GtkChild] private unowned Switch sound_attention_switch;
    [GtkChild] private unowned Button sound_attention_preview_button;
    [GtkChild] private unowned FontDialogButton buddy_font_button;
    [GtkChild] private unowned Button buddy_font_reset_button;
    [GtkChild] private unowned SpinButton buddy_font_size_spin;
    [GtkChild] private unowned FontDialogButton chatbox_font_button;
    [GtkChild] private unowned Button chatbox_font_reset_button;
    [GtkChild] private unowned SpinButton chatbox_font_size_spin;
    [GtkChild] private unowned Switch backup_enabled_switch;
    [GtkChild] private unowned SpinButton backup_interval_spin;
    [GtkChild] private unowned SpinButton backup_retention_spin;
    [GtkChild] private unowned Switch backup_include_files_switch;
    [GtkChild] private unowned Adw.ActionRow backup_dir_row;
    [GtkChild] private unowned Button backup_dir_choose_button;
    [GtkChild] private unowned Button backup_dir_reset_button;
    [GtkChild] private unowned Adw.ActionRow backup_now_row;
    [GtkChild] private unowned Button backup_now_button;
    [GtkChild] private unowned Switch cleanup_auto_switch;
    [GtkChild] private unowned SpinButton cleanup_retention_spin;
    [GtkChild] private unowned Switch cleanup_delete_files_switch;
    [GtkChild] private unowned Switch cleanup_delete_logs_switch;
    [GtkChild] private unowned Switch cleanup_backup_before_switch;
    [GtkChild] private unowned Adw.ActionRow cleanup_now_row;
    [GtkChild] private unowned Button cleanup_now_button;

    public ViewModel.GeneralPreferencesPage model { get; set; default = new ViewModel.GeneralPreferencesPage(); }
    private Binding[] model_bindings = new Binding[0];
    private ulong model_notify_id = 0;
    private ulong mgr_backup_sig_id = 0;
    private ulong mgr_cleanup_sig_id = 0;
    private ulong mgr_busy_sig_id = 0;
    private MaintenanceManager? bound_mgr = null;
    private ViewModel.GeneralPreferencesPage? bound_model = null;
    private bool updating_font_ui = false;
    private int last_buddy_size = 0;
    private int last_chatbox_size = 0;

    construct {
        buddy_font_button.dialog = new FontDialog() { title = "選擇好友清單字型" };
        buddy_font_button.use_font = true;
        buddy_font_button.use_size = false;
        buddy_font_button.level = FontLevel.FONT;

        chatbox_font_button.dialog = new FontDialog() { title = "選擇對話框字型" };
        chatbox_font_button.use_font = true;
        chatbox_font_button.use_size = false;
        chatbox_font_button.level = FontLevel.FONT;

        buddy_font_size_spin.adjustment = new Adjustment(0, 0, 32, 1, 2, 0);
        chatbox_font_size_spin.adjustment = new Adjustment(0, 0, 32, 1, 2, 0);
        backup_interval_spin.adjustment = new Adjustment(7, 1, 365, 1, 7, 0);
        backup_retention_spin.adjustment = new Adjustment(5, 1, 100, 1, 5, 0);
        cleanup_retention_spin.adjustment = new Adjustment(90, 1, 3650, 1, 30, 0);

        buddy_font_button.notify["font-desc"].connect(() => {
            if (updating_font_ui || model == null) return;
            Pango.FontDescription? desc = buddy_font_button.font_desc;
            updating_font_ui = true;
            if (desc != null) {
                model.buddy_list_font_family = desc.get_family() ?? "";
                if (desc.get_size() > 0) {
                    int pt = (int) Math.round((double) desc.get_size() / Pango.SCALE);
                    pt = pt.clamp(8, 32);
                    model.buddy_list_font_size = pt;
                    last_buddy_size = pt;
                    buddy_font_size_spin.value = pt;
                }
            }
            updating_font_ui = false;
        });

        chatbox_font_button.notify["font-desc"].connect(() => {
            if (updating_font_ui || model == null) return;
            Pango.FontDescription? desc = chatbox_font_button.font_desc;
            updating_font_ui = true;
            if (desc != null) {
                model.chatbox_font_family = desc.get_family() ?? "";
                if (desc.get_size() > 0) {
                    int pt = (int) Math.round((double) desc.get_size() / Pango.SCALE);
                    pt = pt.clamp(8, 32);
                    model.chatbox_font_size = pt;
                    last_chatbox_size = pt;
                    chatbox_font_size_spin.value = pt;
                }
            }
            updating_font_ui = false;
        });

        buddy_font_size_spin.value_changed.connect(() => {
            if (updating_font_ui || model == null) return;
            int raw = buddy_font_size_spin.get_value_as_int();
            int next = normalize_font_size(raw, last_buddy_size);
            updating_font_ui = true;
            if (next != raw) {
                buddy_font_size_spin.value = next;
            }
            last_buddy_size = next;
            model.buddy_list_font_size = next;
            sync_button_from_values(buddy_font_button, model.buddy_list_font_family, next);
            updating_font_ui = false;
        });

        chatbox_font_size_spin.value_changed.connect(() => {
            if (updating_font_ui || model == null) return;
            int raw = chatbox_font_size_spin.get_value_as_int();
            int next = normalize_font_size(raw, last_chatbox_size);
            updating_font_ui = true;
            if (next != raw) {
                chatbox_font_size_spin.value = next;
            }
            last_chatbox_size = next;
            model.chatbox_font_size = next;
            sync_button_from_values(chatbox_font_button, model.chatbox_font_family, next);
            updating_font_ui = false;
        });

        buddy_font_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.buddy_list_font_family = "";
            model.buddy_list_font_size = 0;
            sync_font_widgets_from_model();
        });

        chatbox_font_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.chatbox_font_family = "";
            model.chatbox_font_size = 0;
            sync_font_widgets_from_model();
        });

        sound_new_message_preview_button.clicked.connect(() => {
            model?.notification_events?.request_sound_preview("message");
        });
        sound_buddy_online_preview_button.clicked.connect(() => {
            model?.notification_events?.request_sound_preview("buddy-online");
        });
        sound_attention_preview_button.clicked.connect(() => {
            model?.notification_events?.request_sound_preview("attention");
        });

        backup_dir_choose_button.clicked.connect(on_choose_backup_dir);
        backup_dir_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.backup_dir = "";
            refresh_maintenance_labels();
        });
        backup_now_button.clicked.connect(on_backup_now_clicked);
        cleanup_now_button.clicked.connect(on_cleanup_now_clicked);

        this.notify["model"].connect(on_model_changed);
    }

    private static int normalize_font_size(int raw, int prev) {
        if (raw <= 0) return 0;
        if (prev == 0 && raw < 8) return 10;
        if (raw < 8) return 0;
        return raw.clamp(8, 32);
    }

    private static void sync_button_from_values(FontDialogButton btn, string? family, int size_pt) {
        var desc = new Pango.FontDescription();
        if (family != null && family.strip().length > 0) {
            desc.set_family(family.strip());
        }
        if (size_pt >= 8) {
            desc.set_size(size_pt * Pango.SCALE);
        }
        btn.font_desc = desc;
    }

    private void sync_font_widgets_from_model() {
        if (model == null) return;
        updating_font_ui = true;
        last_buddy_size = model.buddy_list_font_size;
        last_chatbox_size = model.chatbox_font_size;
        buddy_font_size_spin.value = model.buddy_list_font_size;
        chatbox_font_size_spin.value = model.chatbox_font_size;
        sync_button_from_values(buddy_font_button, model.buddy_list_font_family, model.buddy_list_font_size);
        sync_button_from_values(chatbox_font_button, model.chatbox_font_family, model.chatbox_font_size);
        updating_font_ui = false;
    }

    private void on_model_changed() {
        foreach (Binding binding in model_bindings) {
            binding.unbind();
        }
        if (bound_model != null && model_notify_id != 0) {
            bound_model.disconnect(model_notify_id);
            model_notify_id = 0;
            bound_model = null;
        }
        if (bound_mgr != null) {
            if (mgr_backup_sig_id != 0) bound_mgr.disconnect(mgr_backup_sig_id);
            if (mgr_cleanup_sig_id != 0) bound_mgr.disconnect(mgr_cleanup_sig_id);
            if (mgr_busy_sig_id != 0) bound_mgr.disconnect(mgr_busy_sig_id);
            mgr_backup_sig_id = 0;
            mgr_cleanup_sig_id = 0;
            mgr_busy_sig_id = 0;
            bound_mgr = null;
        }
        if (model != null) {
            model_bindings = new Binding[] {
                model.bind_property("send-typing", typing_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("send-marker", marker_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("notifications", notification_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("convert-emojis", emoji_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("tray-icon", tray_icon_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("tray-blink-new-message", tray_blink_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("mute-sounds", mute_sounds_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("sound-new-message", sound_new_message_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("sound-when-focused", sound_when_focused_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("sound-buddy-online", sound_buddy_online_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("sound-attention", sound_attention_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("backup-enabled", backup_enabled_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("backup-interval-days", backup_interval_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("backup-retention-count", backup_retention_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("backup-include-files", backup_include_files_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("cleanup-auto-enabled", cleanup_auto_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("cleanup-retention-days", cleanup_retention_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("cleanup-delete-files", cleanup_delete_files_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("cleanup-delete-logs", cleanup_delete_logs_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("cleanup-backup-before", cleanup_backup_before_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL)
            };
            bound_model = model;
            model_notify_id = model.notify.connect((pspec) => {
                if (!updating_font_ui && (pspec.name.has_suffix("-font-family") || pspec.name.has_suffix("-font-size"))) {
                    sync_font_widgets_from_model();
                } else if (pspec.name == "backup-dir" || pspec.name == "last-backup-time" || pspec.name == "last-cleanup-time") {
                    refresh_maintenance_labels();
                } else if (pspec.name == "mute-sounds") {
                    update_sound_sensitivity();
                }
            });
            if (model.maintenance_manager != null) {
                bound_mgr = model.maintenance_manager;
                mgr_backup_sig_id = bound_mgr.backup_completed.connect((res) => {
                    model.last_backup_time = res.timestamp.to_unix();
                    refresh_maintenance_labels();
                });
                mgr_cleanup_sig_id = bound_mgr.history_cleaned.connect(() => {
                    refresh_maintenance_labels();
                });
                mgr_busy_sig_id = bound_mgr.notify["is-busy"].connect(update_busy_sensitivity);
            }
            sync_font_widgets_from_model();
            refresh_maintenance_labels();
            update_busy_sensitivity();
            update_sound_sensitivity();
        } else {
            model_bindings = new Binding[0];
        }
    }

    private void update_sound_sensitivity() {
        bool enabled = (model != null && !model.mute_sounds);
        sound_new_message_switch.sensitive = enabled;
        sound_when_focused_switch.sensitive = enabled;
        sound_buddy_online_switch.sensitive = enabled;
        sound_attention_switch.sensitive = enabled;
    }

    private void update_busy_sensitivity() {
        bool busy = bound_mgr != null && bound_mgr.is_busy;
        backup_now_button.sensitive = !busy;
        cleanup_now_button.sensitive = !busy;
    }

    private void refresh_maintenance_labels() {
        if (model == null) return;
        string eff_dir = (model.backup_dir.strip() != "")
            ? model.backup_dir.strip()
            : (bound_mgr != null ? bound_mgr.get_effective_backup_dir() : "預設資料夾");
        backup_dir_row.subtitle = Markup.escape_text(eff_dir);

        if (model.last_backup_time > 0) {
            string formatted = new DateTime.from_unix_local(model.last_backup_time).format("%Y-%m-%d %H:%M");
            backup_now_row.subtitle = @"上次備份：$formatted";
        } else {
            backup_now_row.subtitle = "上次備份：尚未建立";
        }

        if (model.last_cleanup_time > 0) {
            string formatted = new DateTime.from_unix_local(model.last_cleanup_time).format("%Y-%m-%d %H:%M");
            cleanup_now_row.subtitle = @"上次清理：$formatted";
        } else {
            cleanup_now_row.subtitle = "上次清理：尚未執行";
        }
    }

    private void show_toast(string message) {
        Adw.PreferencesWindow? pref_win = this.get_root() as Adw.PreferencesWindow;
        if (pref_win != null) {
            pref_win.add_toast(new Adw.Toast(message));
        }
    }

    private void on_choose_backup_dir() {
        if (model == null) return;
        FileChooserNative chooser = new FileChooserNative(
            "選擇備份儲存資料夾",
            this.get_root() as Window,
            FileChooserAction.SELECT_FOLDER,
            _("Select"),
            _("Cancel")
        );
        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT && chooser.get_file() != null) {
                string? path = chooser.get_file().get_path();
                if (path != null) {
                    model.backup_dir = path;
                    refresh_maintenance_labels();
                }
            }
            chooser.destroy();
        });
        chooser.show();
    }

    private void on_backup_now_clicked() {
        if (model == null || model.maintenance_manager == null) return;
        backup_now_row.subtitle = "正在建立加密備份…";
        model.maintenance_manager.run_backup.begin(null, null, (obj, res) => {
            try {
                BackupResult bres = model.maintenance_manager.run_backup.end(res);
                string size_str = GLib.format_size((uint64) bres.size_bytes);
                string fname = Path.get_basename(bres.archive_path);
                show_toast(@"備份完成：$fname ($size_str)");
                refresh_maintenance_labels();
            } catch (Error e) {
                refresh_maintenance_labels();
                show_toast(@"備份失敗：$(e.message)");
            }
        });
    }

    private void on_cleanup_now_clicked() {
        if (model == null || model.maintenance_manager == null) return;
        int days = model.cleanup_retention_days.clamp(1, 3650);
        string extra = model.cleanup_backup_before ? "系統會在清理前先建立完整備份。" : "未啟用清理前自動備份。";
        string body = @"確定要刪除早於 $days 天前的所有對話訊息與紀錄嗎？此動作無法復原。\n$extra";

        var dialog = new Adw.MessageDialog(this.get_root() as Window, "清理過期對話紀錄", body);
        dialog.add_response("cancel", "取消");
        dialog.add_response("confirm", "立即清理");
        dialog.set_response_appearance("confirm", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.set_default_response("cancel");
        dialog.set_close_response("cancel");
        dialog.response.connect((resp) => {
            if (resp == "confirm") {
                cleanup_now_row.subtitle = "正在清理過期對話…";
                model.maintenance_manager.cleanup_older_than_days.begin(
                    days,
                    model.cleanup_delete_files,
                    model.cleanup_delete_logs,
                    model.cleanup_backup_before,
                    (obj, res) => {
                        try {
                            CleanupStats st = model.maintenance_manager.cleanup_older_than_days.end(res);
                            model.last_cleanup_time = new DateTime.now_utc().to_unix();
                            refresh_maintenance_labels();
                            show_toast(@"已清理 $(st.deleted_items) 筆項目、$(st.deleted_files) 個附件、$(st.deleted_logs) 份紀錄");
                        } catch (Error e) {
                            refresh_maintenance_labels();
                            show_toast(@"清理失敗：$(e.message)");
                        }
                    }
                );
            }
        });
        dialog.present();
    }
}
