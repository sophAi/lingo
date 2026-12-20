using Gtk;

public class Dino.Ui.ViewModel.GeneralPreferencesPage : Object {
    public bool send_typing { get; set; }
    public bool send_marker { get; set; }
    public bool notifications { get; set; }
    public bool notif_custom_popup { get; set; default = true; }
    public string notif_bg_color { get; set; default = "#2b303a"; }
    public int notif_bg_opacity { get; set; default = 90; }
    public string notif_font_family { get; set; default = ""; }
    public int notif_font_size { get; set; default = 0; }
    public int notif_max_count { get; set; default = 3; }
    public int notif_duration_sec { get; set; default = 6; }
    public CustomPopupNotifier? custom_notifier { get; set; }
    public bool convert_emojis { get; set; }
    public string custom_emoji_dir { get; set; default = ""; }
    public CustomEmojiManager? custom_emoji_manager { get; set; }
    public bool tray_icon { get; set; }
    public bool tray_blink_new_message { get; set; }
    public bool mute_sounds { get; set; }
    public bool sound_new_message { get; set; default = true; }
    public bool sound_when_focused { get; set; default = false; }
    public bool sound_buddy_online { get; set; default = true; }
    public bool sound_attention { get; set; default = true; }
    public NotificationEvents? notification_events { get; set; }
    public bool ui_classic_3d { get; set; default = true; }
    public string hotkey_chatbox { get; set; default = "<Super>p"; }
    public string hotkey_buddy_list { get; set; default = "<Super>b"; }
    public GlobalHotkeyManager? hotkey_manager { get; set; }
    public string buddy_list_font_family { get; set; default = ""; }
    public int buddy_list_font_size { get; set; default = 0; }
    public string chatbox_font_family { get; set; default = ""; }
    public int chatbox_font_size { get; set; default = 0; }
    public int chatbox_message_spacing { get; set; default = 2; }
    public int chatbox_display_days { get; set; default = 0; }
    public bool backup_enabled { get; set; default = false; }
    public int backup_interval_days { get; set; default = 7; }
    public int backup_retention_count { get; set; default = 5; }
    public string backup_dir { get; set; default = ""; }
    public string history_logs_dir { get; set; default = ""; }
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
    [GtkChild] private unowned Switch notif_custom_popup_switch;
    [GtkChild] private unowned Adw.ActionRow notif_bg_color_row;
    [GtkChild] private unowned ColorDialogButton notif_bg_color_button;
    [GtkChild] private unowned Button notif_style_reset_button;
    [GtkChild] private unowned Adw.ActionRow notif_bg_opacity_row;
    [GtkChild] private unowned Scale notif_bg_opacity_scale;
    [GtkChild] private unowned SpinButton notif_bg_opacity_spin;
    [GtkChild] private unowned Adw.ActionRow notif_font_row;
    [GtkChild] private unowned DropDown notif_font_dropdown;
    [GtkChild] private unowned Button notif_font_reset_button;
    [GtkChild] private unowned Adw.ActionRow notif_font_size_row;
    [GtkChild] private unowned SpinButton notif_font_size_spin;
    [GtkChild] private unowned SpinButton notif_max_count_spin;
    [GtkChild] private unowned SpinButton notif_duration_sec_spin;
    [GtkChild] private unowned Button notif_preview_button;
    [GtkChild] private unowned Switch emoji_switch;
    [GtkChild] private unowned Adw.ActionRow custom_emoji_dir_row;
    [GtkChild] private unowned Button custom_emoji_dir_open_button;
    [GtkChild] private unowned Button custom_emoji_dir_choose_button;
    [GtkChild] private unowned Button custom_emoji_dir_rescan_button;
    [GtkChild] private unowned Button custom_emoji_dir_reset_button;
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
    [GtkChild] private unowned Switch classic_3d_switch;
    [GtkChild] private unowned DropDown buddy_font_dropdown;
    [GtkChild] private unowned Button buddy_font_reset_button;
    [GtkChild] private unowned SpinButton buddy_font_size_spin;
    [GtkChild] private unowned DropDown chatbox_font_dropdown;
    [GtkChild] private unowned Button chatbox_font_reset_button;
    [GtkChild] private unowned SpinButton chatbox_font_size_spin;
    [GtkChild] private unowned SpinButton chatbox_message_spacing_spin;
    [GtkChild] private unowned SpinButton chatbox_display_days_spin;
    [GtkChild] private unowned Adw.ActionRow hotkey_chatbox_row;
    [GtkChild] private unowned Button hotkey_chatbox_button;
    [GtkChild] private unowned Button hotkey_chatbox_clear_button;
    [GtkChild] private unowned Button hotkey_chatbox_reset_button;
    [GtkChild] private unowned Adw.ActionRow hotkey_buddy_list_row;
    [GtkChild] private unowned Button hotkey_buddy_list_button;
    [GtkChild] private unowned Button hotkey_buddy_list_clear_button;
    [GtkChild] private unowned Button hotkey_buddy_list_reset_button;
    [GtkChild] private unowned Switch backup_enabled_switch;
    [GtkChild] private unowned SpinButton backup_interval_spin;
    [GtkChild] private unowned SpinButton backup_retention_spin;
    [GtkChild] private unowned Switch backup_include_files_switch;
    [GtkChild] private unowned Adw.ActionRow history_logs_dir_row;
    [GtkChild] private unowned Button history_logs_dir_open_button;
    [GtkChild] private unowned Button history_logs_dir_choose_button;
    [GtkChild] private unowned Button history_logs_dir_reset_button;
    [GtkChild] private unowned Adw.ActionRow backup_dir_row;
    [GtkChild] private unowned Button backup_dir_open_button;
    [GtkChild] private unowned Button backup_dir_choose_button;
    [GtkChild] private unowned Button backup_dir_reset_button;
    [GtkChild] private unowned Adw.ActionRow backup_now_row;
    [GtkChild] private unowned Button backup_now_button;
    [GtkChild] private unowned Adw.ActionRow restore_now_row;
    [GtkChild] private unowned Button restore_now_button;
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
    private ulong hotkey_changed_sig_id = 0;
    private ulong emoji_packs_changed_sig_id = 0;
    private MaintenanceManager? bound_mgr = null;
    private GlobalHotkeyManager? bound_hotkey_mgr = null;
    private CustomEmojiManager? bound_emoji_mgr = null;
    private ViewModel.GeneralPreferencesPage? bound_model = null;
    private bool updating_font_ui = false;
    private bool updating_notif_ui = false;
    private int last_buddy_size = 0;
    private int last_chatbox_size = 0;
    private int last_notif_font_size = 0;
    private Gee.ArrayList<string> font_families = new Gee.ArrayList<string>();

    construct {
        load_system_font_families();
        configure_font_dropdown(buddy_font_dropdown);
        configure_font_dropdown(chatbox_font_dropdown);
        configure_font_dropdown(notif_font_dropdown);

        notif_bg_color_button.dialog = new ColorDialog() {
            title = "選擇快顯背景顏色",
            with_alpha = false
        };
        var opacity_adj = new Adjustment(90, 15, 100, 1, 5, 0);
        notif_bg_opacity_scale.adjustment = opacity_adj;
        notif_bg_opacity_spin.adjustment = opacity_adj;
        notif_font_size_spin.adjustment = new Adjustment(0, 0, 32, 1, 2, 0);
        notif_max_count_spin.adjustment = new Adjustment(3, 1, 10, 1, 1, 0);
        notif_duration_sec_spin.adjustment = new Adjustment(6, 1, 60, 1, 5, 0);

        notif_bg_color_button.notify["rgba"].connect(() => {
            if (updating_notif_ui || model == null) return;
            Gdk.RGBA? rgba = notif_bg_color_button.get_rgba();
            if (rgba != null) {
                model.notif_bg_color = CustomPopupNotifier.format_rgba_hex(rgba);
            }
        });

        notif_style_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.notif_bg_color = "#2b303a";
            model.notif_bg_opacity = 90;
            sync_notif_widgets_from_model();
        });

        notif_font_dropdown.notify["selected"].connect(() => {
            if (updating_notif_ui || model == null) return;
            uint sel = notif_font_dropdown.selected;
            model.notif_font_family = (sel > 0 && sel < font_families.size) ? font_families[(int) sel] : "";
        });

        notif_font_size_spin.value_changed.connect(() => {
            if (updating_notif_ui || model == null) return;
            int raw = notif_font_size_spin.get_value_as_int();
            int next = normalize_font_size(raw, last_notif_font_size);
            updating_notif_ui = true;
            if (next != raw) {
                notif_font_size_spin.value = next;
            }
            last_notif_font_size = next;
            model.notif_font_size = next;
            updating_notif_ui = false;
        });

        notif_font_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.notif_font_family = "";
            model.notif_font_size = 0;
            sync_notif_widgets_from_model();
        });

        notif_preview_button.clicked.connect(() => {
            model?.custom_notifier?.show_preview_notification();
        });

        custom_emoji_dir_open_button.clicked.connect(() => {
            if (bound_emoji_mgr != null) {
                bound_emoji_mgr.open_emoji_folder();
            } else {
                open_folder_in_system(get_current_effective_custom_emoji_dir());
            }
        });
        custom_emoji_dir_choose_button.clicked.connect(on_choose_custom_emoji_dir);
        custom_emoji_dir_rescan_button.clicked.connect(() => {
            if (bound_emoji_mgr != null) {
                bound_emoji_mgr.reload();
                refresh_custom_emoji_label();
                show_toast("已重新掃描自訂表情包目錄");
            }
        });
        custom_emoji_dir_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.custom_emoji_dir = "";
            refresh_custom_emoji_label();
            show_toast("已恢復預設自訂表情包目錄");
        });

        buddy_font_size_spin.adjustment = new Adjustment(0, 0, 32, 1, 2, 0);
        chatbox_font_size_spin.adjustment = new Adjustment(0, 0, 32, 1, 2, 0);
        chatbox_message_spacing_spin.adjustment = new Adjustment(2, 0, 24, 1, 2, 0);
        chatbox_display_days_spin.adjustment = new Adjustment(0, 0, 3650, 1, 7, 0);
        backup_interval_spin.adjustment = new Adjustment(7, 1, 365, 1, 7, 0);
        backup_retention_spin.adjustment = new Adjustment(5, 1, 100, 1, 5, 0);
        cleanup_retention_spin.adjustment = new Adjustment(90, 1, 3650, 1, 30, 0);

        buddy_font_dropdown.notify["selected"].connect(() => {
            if (updating_font_ui || model == null) return;
            uint sel = buddy_font_dropdown.selected;
            model.buddy_list_font_family = (sel > 0 && sel < font_families.size) ? font_families[(int) sel] : "";
        });

        chatbox_font_dropdown.notify["selected"].connect(() => {
            if (updating_font_ui || model == null) return;
            uint sel = chatbox_font_dropdown.selected;
            model.chatbox_font_family = (sel > 0 && sel < font_families.size) ? font_families[(int) sel] : "";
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
            model.chatbox_message_spacing = 2;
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

        history_logs_dir_open_button.clicked.connect(() => {
            open_folder_in_system(get_current_effective_logs_dir());
        });
        history_logs_dir_choose_button.clicked.connect(on_choose_history_logs_dir);
        history_logs_dir_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.history_logs_dir = "";
            refresh_maintenance_labels();
        });
        backup_dir_open_button.clicked.connect(() => {
            open_folder_in_system(get_current_effective_backup_dir());
        });
        backup_dir_choose_button.clicked.connect(on_choose_backup_dir);
        backup_dir_reset_button.clicked.connect(() => {
            if (model == null) return;
            model.backup_dir = "";
            refresh_maintenance_labels();
        });
        backup_now_button.clicked.connect(on_backup_now_clicked);
        restore_now_button.clicked.connect(on_restore_now_clicked);
        cleanup_now_button.clicked.connect(on_cleanup_now_clicked);

        hotkey_chatbox_button.clicked.connect(() => {
            if (model == null) return;
            prompt_capture_hotkey("設定呼叫對話視窗快捷鍵", model.hotkey_chatbox, model.hotkey_buddy_list, (accel) => {
                model.hotkey_chatbox = accel;
                refresh_hotkey_widgets();
            });
        });
        hotkey_chatbox_clear_button.clicked.connect(() => {
            if (model == null) return;
            model.hotkey_chatbox = "";
            refresh_hotkey_widgets();
        });
        hotkey_chatbox_reset_button.clicked.connect(() => {
            if (model == null) return;
            if (model.hotkey_buddy_list.down() == "<super>p") {
                show_toast("好友清單已佔用 <Super>p，請先變更後再重設");
                return;
            }
            model.hotkey_chatbox = "<Super>p";
            refresh_hotkey_widgets();
        });

        hotkey_buddy_list_button.clicked.connect(() => {
            if (model == null) return;
            prompt_capture_hotkey("設定呼叫好友清單快捷鍵", model.hotkey_buddy_list, model.hotkey_chatbox, (accel) => {
                model.hotkey_buddy_list = accel;
                refresh_hotkey_widgets();
            });
        });
        hotkey_buddy_list_clear_button.clicked.connect(() => {
            if (model == null) return;
            model.hotkey_buddy_list = "";
            refresh_hotkey_widgets();
        });
        hotkey_buddy_list_reset_button.clicked.connect(() => {
            if (model == null) return;
            if (model.hotkey_chatbox.down() == "<super>b") {
                show_toast("對話視窗已佔用 <Super>b，請先變更後再重設");
                return;
            }
            model.hotkey_buddy_list = "<Super>b";
            refresh_hotkey_widgets();
        });

        this.notify["model"].connect(on_model_changed);
    }

    private static int normalize_font_size(int raw, int prev) {
        if (raw <= 0) return 0;
        if (prev == 0 && raw < 8) return 10;
        if (raw < 8) return 0;
        return raw.clamp(8, 32);
    }

    private void load_system_font_families() {
        font_families.clear();
        font_families.add("");

        var seen = new Gee.HashSet<string>();
        var sorted = new Gee.ArrayList<string>();

        Pango.FontMap? font_map = this.get_pango_context().get_font_map();
        if (font_map == null) {
            font_map = Pango.CairoFontMap.get_default();
        }
        if (font_map != null) {
            Pango.FontFamily[] families;
            font_map.list_families(out families);
            foreach (Pango.FontFamily fam in families) {
                string? fname = fam.get_name();
                if (fname == null) continue;
                string clean = fname.strip();
                if (clean.length > 0 && !seen.contains(clean)) {
                    seen.add(clean);
                    sorted.add(clean);
                }
            }
        }
        sorted.sort((a, b) => a.collate(b));
        foreach (string fname in sorted) {
            font_families.add(fname);
        }
    }

    private void configure_font_dropdown(DropDown dropdown) {
        var str_list = new StringList(null);
        foreach (string fname in font_families) {
            str_list.append(fname == "" ? "系統預設" : fname);
        }
        dropdown.model = str_list;
        dropdown.expression = new PropertyExpression(typeof(StringObject), null, "string");
        dropdown.enable_search = true;
        dropdown.search_match_mode = StringFilterMatchMode.SUBSTRING;

        var selected_factory = new SignalListItemFactory();
        selected_factory.setup.connect((obj) => {
            var item = obj as ListItem;
            if (item == null) return;
            item.child = new Label("") { xalign = 0, ellipsize = Pango.EllipsizeMode.END, max_width_chars = 22 };
        });
        selected_factory.bind.connect((obj) => {
            var item = obj as ListItem;
            var str_obj = item?.item as StringObject;
            var lbl = item?.child as Label;
            if (lbl == null || str_obj == null) return;
            string text = str_obj.get_string();
            lbl.label = text;
            lbl.attributes = null;
        });
        dropdown.factory = selected_factory;

        var popup_factory = new SignalListItemFactory();
        popup_factory.setup.connect((obj) => {
            var item = obj as ListItem;
            if (item == null) return;
            item.child = new Label("") { xalign = 0, ellipsize = Pango.EllipsizeMode.END, margin_start = 4, margin_end = 4 };
        });
        popup_factory.bind.connect((obj) => {
            var item = obj as ListItem;
            var str_obj = item?.item as StringObject;
            var lbl = item?.child as Label;
            if (lbl == null || str_obj == null) return;
            string text = str_obj.get_string();
            lbl.label = text;
            if (text != "系統預設") {
                var attrs = new Pango.AttrList();
                attrs.insert(Pango.attr_family_new(text));
                lbl.attributes = attrs;
            } else {
                lbl.attributes = null;
            }
        });
        dropdown.list_factory = popup_factory;
    }

    private uint index_for_font_family(string? family) {
        string target = (family ?? "").strip();
        if (target == "") return 0;
        for (int i = 1; i < font_families.size; i++) {
            if (font_families[i] == target) return (uint) i;
        }
        string target_down = target.down();
        for (int i = 1; i < font_families.size; i++) {
            if (font_families[i].down() == target_down) return (uint) i;
        }
        return 0;
    }

    private void sync_font_widgets_from_model() {
        if (model == null) return;
        updating_font_ui = true;
        last_buddy_size = model.buddy_list_font_size;
        last_chatbox_size = model.chatbox_font_size;
        buddy_font_size_spin.value = model.buddy_list_font_size;
        chatbox_font_size_spin.value = model.chatbox_font_size;
        buddy_font_dropdown.selected = index_for_font_family(model.buddy_list_font_family);
        chatbox_font_dropdown.selected = index_for_font_family(model.chatbox_font_family);
        updating_font_ui = false;
    }

    private void sync_notif_widgets_from_model() {
        if (model == null) return;
        updating_notif_ui = true;
        Gdk.RGBA rgba = Gdk.RGBA();
        if (!rgba.parse(model.notif_bg_color.strip())) {
            rgba.parse("#2b303a");
        }
        rgba.alpha = 1.0f;
        notif_bg_color_button.set_rgba(rgba);
        notif_bg_opacity_spin.value = model.notif_bg_opacity.clamp(15, 100);
        last_notif_font_size = model.notif_font_size;
        notif_font_size_spin.value = model.notif_font_size;
        notif_font_dropdown.selected = index_for_font_family(model.notif_font_family);
        updating_notif_ui = false;
    }

    private void update_notif_style_sensitivity() {
        bool custom_on = (model != null && model.notif_custom_popup);
        notif_bg_color_row.sensitive = custom_on;
        notif_bg_opacity_row.sensitive = custom_on;
        notif_font_row.sensitive = custom_on;
        notif_font_size_row.sensitive = custom_on;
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
        if (bound_hotkey_mgr != null) {
            if (hotkey_changed_sig_id != 0) bound_hotkey_mgr.disconnect(hotkey_changed_sig_id);
            hotkey_changed_sig_id = 0;
            bound_hotkey_mgr = null;
        }
        if (bound_emoji_mgr != null) {
            if (emoji_packs_changed_sig_id != 0) bound_emoji_mgr.disconnect(emoji_packs_changed_sig_id);
            emoji_packs_changed_sig_id = 0;
            bound_emoji_mgr = null;
        }
        if (model != null) {
            model_bindings = new Binding[] {
                model.bind_property("send-typing", typing_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("send-marker", marker_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("notifications", notification_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("notif-custom-popup", notif_custom_popup_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("notif-bg-opacity", notif_bg_opacity_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("notif-max-count", notif_max_count_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("notif-duration-sec", notif_duration_sec_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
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
                model.bind_property("cleanup-backup-before", cleanup_backup_before_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("chatbox-message-spacing", chatbox_message_spacing_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("chatbox-display-days", chatbox_display_days_spin, "value", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL),
                model.bind_property("ui-classic-3d", classic_3d_switch, "active", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL)
            };
            bound_model = model;
            model_notify_id = model.notify.connect((pspec) => {
                if (!updating_font_ui && (pspec.name.has_suffix("-font-family") || pspec.name.has_suffix("-font-size"))) {
                    sync_font_widgets_from_model();
                } else if (pspec.name == "backup-dir" || pspec.name == "history-logs-dir" || pspec.name == "last-backup-time" || pspec.name == "last-cleanup-time") {
                    refresh_maintenance_labels();
                } else if (pspec.name == "mute-sounds") {
                    update_sound_sensitivity();
                } else if (pspec.name == "hotkey-chatbox" || pspec.name == "hotkey-buddy-list") {
                    refresh_hotkey_widgets();
                } else if (pspec.name == "notif-custom-popup") {
                    update_notif_style_sensitivity();
                } else if (!updating_notif_ui && (pspec.name == "notif-bg-color" || pspec.name == "notif-bg-opacity" ||
                           pspec.name == "notif-font-family" || pspec.name == "notif-font-size")) {
                    sync_notif_widgets_from_model();
                } else if (pspec.name == "custom-emoji-dir") {
                    refresh_custom_emoji_label();
                }
            });
            if (model.hotkey_manager != null) {
                bound_hotkey_mgr = model.hotkey_manager;
                hotkey_changed_sig_id = bound_hotkey_mgr.bindings_changed.connect(refresh_hotkey_widgets);
            }
            if (model.custom_emoji_manager != null) {
                bound_emoji_mgr = model.custom_emoji_manager;
                emoji_packs_changed_sig_id = bound_emoji_mgr.packs_changed.connect(refresh_custom_emoji_label);
            }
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
            sync_notif_widgets_from_model();
            update_notif_style_sensitivity();
            refresh_custom_emoji_label();
            refresh_maintenance_labels();
            refresh_hotkey_widgets();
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
        restore_now_button.sensitive = !busy;
        cleanup_now_button.sensitive = !busy;
    }

    private string get_current_effective_backup_dir() {
        if (model != null && model.backup_dir.strip() != "") {
            return model.backup_dir.strip();
        }
        return bound_mgr != null ? bound_mgr.get_effective_backup_dir() : Path.build_filename(Dino.get_storage_dir(), "backups");
    }

    private string get_current_effective_logs_dir() {
        if (model != null && model.history_logs_dir.strip() != "") {
            return model.history_logs_dir.strip();
        }
        return bound_mgr != null ? bound_mgr.get_effective_logs_dir() : Path.build_filename(Dino.get_storage_dir(), "logs");
    }

    private void open_folder_in_system(string dir_path) {
        if (dir_path.strip() == "") return;
        DirUtils.create_with_parents(dir_path, 0700);
        try {
            string uri = File.new_for_path(dir_path).get_uri();
            AppInfo.launch_default_for_uri(uri, null);
        } catch (Error e) {
            show_toast(@"無法開啟資料夾：$(e.message)");
        }
    }

    private void refresh_maintenance_labels() {
        if (model == null) return;
        history_logs_dir_row.subtitle = Markup.escape_text(get_current_effective_logs_dir());
        backup_dir_row.subtitle = Markup.escape_text(get_current_effective_backup_dir());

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

    private void refresh_hotkey_widgets() {
        if (model == null) return;
        hotkey_chatbox_button.label = GlobalHotkeyManager.format_accel_label(model.hotkey_chatbox);
        hotkey_buddy_list_button.label = GlobalHotkeyManager.format_accel_label(model.hotkey_buddy_list);
        hotkey_chatbox_row.subtitle = Markup.escape_text(describe_hotkey_status("chatbox", model.hotkey_chatbox));
        hotkey_buddy_list_row.subtitle = Markup.escape_text(describe_hotkey_status("buddy_list", model.hotkey_buddy_list));
    }

    private string describe_hotkey_status(string id, string accel) {
        if (bound_hotkey_mgr != null) {
            HotkeyBindStatus st = bound_hotkey_mgr.get_status(id);
            switch (st) {
                case HotkeyBindStatus.OK:
                    return @"已啟用 ($accel)";
                case HotkeyBindStatus.DISABLED:
                    return "已停用";
                case HotkeyBindStatus.INVALID:
                    return @"無效的快捷鍵格式：$accel";
                case HotkeyBindStatus.CONFLICT:
                    return @"衝突：$accel 已被系統或其他程式佔用";
                case HotkeyBindStatus.UNSUPPORTED:
                    return "目前顯示環境不支援 X11 全域快捷鍵";
            }
        }
        return accel.strip().length > 0 ? @"已設定 ($accel)" : "已停用";
    }

    private delegate void HotkeyPickedCallback(string accel);

    private void prompt_capture_hotkey(string heading, string current_accel, string other_accel, owned HotkeyPickedCallback on_picked) {
        string current_label = GlobalHotkeyManager.format_accel_label(current_accel);
        var dialog = new Adw.MessageDialog(
            this.get_root() as Window,
            heading,
            @"目前設定：$current_label\n請直接按下新的快捷鍵組合（需含 Super / Ctrl / Alt 修飾鍵）。\n按 Esc 取消，按 BackSpace 停用。"
        );
        dialog.add_response("cancel", "取消");
        dialog.set_close_response("cancel");

        var key_ctrl = new EventControllerKey();
        key_ctrl.propagation_phase = PropagationPhase.CAPTURE;
        key_ctrl.key_pressed.connect((keyval, keycode, state) => {
            if (is_modifier_keyval(keyval)) {
                return true;
            }
            Gdk.ModifierType mods = state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK);
            if (mods == 0 && keyval == Gdk.Key.Escape) {
                dialog.close();
                return true;
            }
            if (mods == 0 && (keyval == Gdk.Key.BackSpace || keyval == Gdk.Key.Delete)) {
                dialog.close();
                on_picked("");
                return true;
            }
            if (mods == 0) {
                show_toast("全域快捷鍵需至少包含一個修飾鍵（Super / Ctrl / Alt）");
                return true;
            }
            uint lower_kv = Gdk.keyval_to_lower(keyval);
            string accel = Gtk.accelerator_name(lower_kv, mods);
            if (accel.length == 0) {
                show_toast("無法識別此按鍵組合，請再試一次");
                return true;
            }
            if (other_accel.strip().length > 0 && accel.down() == other_accel.strip().down()) {
                show_toast(@"此快捷鍵 ($accel) 已指派給另一個視窗");
                return true;
            }
            dialog.close();
            on_picked(accel);
            return true;
        });
        ((Gtk.Widget) dialog).add_controller(key_ctrl);
        dialog.present();
    }

    private static bool is_modifier_keyval(uint keyval) {
        switch (keyval) {
            case Gdk.Key.Shift_L:
            case Gdk.Key.Shift_R:
            case Gdk.Key.Control_L:
            case Gdk.Key.Control_R:
            case Gdk.Key.Alt_L:
            case Gdk.Key.Alt_R:
            case Gdk.Key.Super_L:
            case Gdk.Key.Super_R:
            case Gdk.Key.Meta_L:
            case Gdk.Key.Meta_R:
            case Gdk.Key.Hyper_L:
            case Gdk.Key.Hyper_R:
            case Gdk.Key.Caps_Lock:
            case Gdk.Key.Num_Lock:
            case Gdk.Key.Scroll_Lock:
                return true;
            default:
                return false;
        }
    }

    private string get_current_effective_custom_emoji_dir() {
        if (model != null && model.custom_emoji_dir.strip() != "") {
            return model.custom_emoji_dir.strip();
        }
        return bound_emoji_mgr != null
            ? bound_emoji_mgr.get_effective_dir()
            : Path.build_filename(Dino.get_storage_dir(), "custom_emojis");
    }

    private void refresh_custom_emoji_label() {
        string dir_path = get_current_effective_custom_emoji_dir();
        if (bound_emoji_mgr != null) {
            int pack_count = bound_emoji_mgr.get_packs().size;
            int total = bound_emoji_mgr.get_total_emoji_count();
            custom_emoji_dir_row.subtitle = @"$dir_path（$pack_count 個分類，$total 張表情）";
        } else {
            custom_emoji_dir_row.subtitle = dir_path;
        }
    }

    private void on_choose_custom_emoji_dir() {
        if (model == null) return;
        var dialog = new FileDialog() {
            title = "選擇自訂表情包目錄",
            modal = true
        };
        string current_dir = get_current_effective_custom_emoji_dir();
        if (FileUtils.test(current_dir, FileTest.IS_DIR)) {
            dialog.initial_folder = File.new_for_path(current_dir);
        }
        dialog.select_folder.begin(this.get_root() as Window, null, (obj, res) => {
            try {
                File? folder = dialog.select_folder.end(res);
                string? path = folder?.get_path();
                if (path != null && path.strip().length > 0) {
                    model.custom_emoji_dir = path.strip();
                    refresh_custom_emoji_label();
                    show_toast("已更新自訂表情包目錄");
                }
            } catch (Error e) {
                // User cancelled
            }
        });
    }

    private void show_toast(string message) {
        Adw.PreferencesWindow? pref_win = this.get_root() as Adw.PreferencesWindow;
        if (pref_win != null) {
            pref_win.add_toast(new Adw.Toast(message));
        }
    }

    private void on_choose_history_logs_dir() {
        if (model == null) return;
        string old_dir = get_current_effective_logs_dir();
        FileChooserNative chooser = new FileChooserNative(
            "選擇對話歷史 (XHTML) 存放資料夾",
            this.get_root() as Window,
            FileChooserAction.SELECT_FOLDER,
            _("Select"),
            _("Cancel")
        );
        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT && chooser.get_file() != null) {
                string? new_dir = chooser.get_file().get_path();
                if (new_dir != null && new_dir.strip() != "" && new_dir.strip() != old_dir) {
                    apply_new_history_logs_dir(old_dir, new_dir.strip());
                }
            }
            chooser.destroy();
        });
        chooser.show();
    }

    private void apply_new_history_logs_dir(string old_dir, string new_dir) {
        if (model == null) return;
        bool old_has_content = dir_has_entries(old_dir);
        if (!old_has_content || model.maintenance_manager == null) {
            model.history_logs_dir = new_dir;
            refresh_maintenance_labels();
            show_toast("已更新對話歷史 (XHTML) 存放資料夾");
            return;
        }

        var dialog = new Adw.MessageDialog(
            this.get_root() as Window,
            "搬移現有 XHTML 對話紀錄？",
            @"偵測到舊資料夾內已有對話紀錄：\n$old_dir\n\n是否將缺少的舊紀錄複製到新資料夾？\n$new_dir"
        );
        dialog.add_response("switch_only", "僅切換路徑");
        dialog.add_response("copy_and_switch", "複製舊紀錄並切換");
        dialog.set_response_appearance("copy_and_switch", Adw.ResponseAppearance.SUGGESTED);
        dialog.set_default_response("copy_and_switch");
        dialog.set_close_response("switch_only");
        dialog.response.connect((resp) => {
            if (resp == "copy_and_switch") {
                model.maintenance_manager.migrate_logs_directory.begin(old_dir, new_dir, (obj, res) => {
                    try {
                        int copied = model.maintenance_manager.migrate_logs_directory.end(res);
                        model.history_logs_dir = new_dir;
                        refresh_maintenance_labels();
                        show_toast(@"已複製 $copied 個檔案並切換紀錄資料夾");
                    } catch (Error e) {
                        show_toast(@"複製紀錄失敗：$(e.message)");
                    }
                });
            } else {
                model.history_logs_dir = new_dir;
                refresh_maintenance_labels();
                show_toast("已更新對話歷史 (XHTML) 存放資料夾");
            }
        });
        dialog.present();
    }

    private static bool dir_has_entries(string dir_path) {
        if (!FileUtils.test(dir_path, FileTest.IS_DIR)) return false;
        try {
            Dir d = Dir.open(dir_path);
            return d.read_name() != null;
        } catch (Error e) {
            return false;
        }
    }

    private void on_restore_now_clicked() {
        if (model == null || model.maintenance_manager == null) return;
        FileChooserNative chooser = new FileChooserNative(
            "選擇 Lingo 備份檔 (.tar.gz) 或 XHTML 紀錄檔",
            this.get_root() as Window,
            FileChooserAction.OPEN,
            _("Select"),
            _("Cancel")
        );

        var filter = new FileFilter();
        filter.set_filter_name("Lingo 備份與紀錄 (*.tar.gz, *.xhtml)");
        filter.add_pattern("*.tar.gz");
        filter.add_pattern("*.xhtml");
        chooser.add_filter(filter);

        var all_filter = new FileFilter();
        all_filter.set_filter_name("所有檔案");
        all_filter.add_pattern("*");
        chooser.add_filter(all_filter);

        string eff_backup = get_current_effective_backup_dir();
        if (FileUtils.test(eff_backup, FileTest.IS_DIR)) {
            try {
                chooser.set_current_folder(File.new_for_path(eff_backup));
            } catch (Error e) { }
        }

        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT && chooser.get_file() != null) {
                string? path = chooser.get_file().get_path();
                if (path != null) {
                    confirm_and_run_restore(path);
                }
            }
            chooser.destroy();
        });
        chooser.show();
    }

    private void confirm_and_run_restore(string path) {
        string fname = Path.get_basename(path);
        bool is_xhtml = path.down().has_suffix(".xhtml");
        string body = is_xhtml
            ? @"即將從 XHTML 紀錄檔「$fname」非破壞性匯入對話訊息與附件，不會刪除現有資料或影響加密金鑰。"
            : @"即將從備份檔「$fname」非破壞性合併恢復對話紀錄、附件與 XHTML 文字紀錄。\n現有新訊息、帳號密碼與 OMEMO/OpenPGP 金鑰狀態會完整保留。";

        var dialog = new Adw.MessageDialog(this.get_root() as Window, "確認恢復對話紀錄？", body);
        dialog.add_response("cancel", "取消");
        dialog.add_response("confirm", "開始恢復");
        dialog.set_response_appearance("confirm", Adw.ResponseAppearance.SUGGESTED);
        dialog.set_default_response("confirm");
        dialog.set_close_response("cancel");
        dialog.response.connect((resp) => {
            if (resp == "confirm") {
                if (is_xhtml) {
                    run_xhtml_restore(path);
                } else {
                    run_archive_restore(path, null, false);
                }
            }
        });
        dialog.present();
    }

    private void run_archive_restore(string archive_path, string? custom_key, bool force_xhtml) {
        if (model == null || model.maintenance_manager == null) return;
        restore_now_row.subtitle = "正在合併恢復對話紀錄…";
        model.maintenance_manager.restore_from_backup_archive.begin(archive_path, custom_key, force_xhtml, (obj, res) => {
            try {
                RestoreStats st = model.maintenance_manager.restore_from_backup_archive.end(res);
                show_restore_summary(st);
            } catch (RestoreError.DB_KEY_REQUIRED e) {
                restore_now_row.subtitle = "非破壞性合併還原，保留現有新訊息與加密金鑰狀態";
                prompt_backup_key_or_fallback(archive_path);
            } catch (Error e) {
                restore_now_row.subtitle = "非破壞性合併還原，保留現有新訊息與加密金鑰狀態";
                show_toast(@"恢復失敗：$(e.message)");
            }
        });
    }

    private void run_xhtml_restore(string xhtml_path) {
        if (model == null || model.maintenance_manager == null) return;
        restore_now_row.subtitle = "正在從 XHTML 紀錄匯入…";
        model.maintenance_manager.restore_from_xhtml_file.begin(xhtml_path, null, null, (obj, res) => {
            try {
                RestoreStats st = model.maintenance_manager.restore_from_xhtml_file.end(res);
                show_restore_summary(st);
            } catch (Error e) {
                restore_now_row.subtitle = "非破壞性合併還原，保留現有新訊息與加密金鑰狀態";
                show_toast(@"匯入失敗：$(e.message)");
            }
        });
    }

    private void prompt_backup_key_or_fallback(string archive_path) {
        var dialog = new Adw.MessageDialog(
            this.get_root() as Window,
            "備份資料庫金鑰不符",
            "無法以目前設定檔的 SQLCipher 金鑰開啟此備份內的 db/dino.db。\n您可輸入原資料庫金鑰（64 位 hex 或密碼），或直接改從備份內的明文 XHTML 紀錄匯入。"
        );
        var key_entry = new PasswordEntry() { show_peek_icon = true, placeholder_text = "輸入原 SQLCipher 金鑰…" };
        dialog.set_extra_child(key_entry);
        dialog.add_response("cancel", "取消");
        dialog.add_response("xhtml", "改從 XHTML 紀錄匯入");
        dialog.add_response("unlock", "使用金鑰恢復");
        dialog.set_response_appearance("unlock", Adw.ResponseAppearance.SUGGESTED);
        dialog.set_default_response("unlock");
        dialog.set_close_response("cancel");
        dialog.response.connect((resp) => {
            if (resp == "unlock") {
                string key_text = key_entry.text.strip();
                if (key_text.length > 0) {
                    run_archive_restore(archive_path, key_text, false);
                } else {
                    show_toast("請輸入非空白的金鑰");
                }
            } else if (resp == "xhtml") {
                run_archive_restore(archive_path, null, true);
            }
        });
        dialog.present();
    }

    private void show_restore_summary(RestoreStats st) {
        string mode_label = (st.source_mode == "db_merge") ? "加密資料庫合併" : "XHTML 紀錄匯入";
        string summary = @"[$mode_label] 已恢復 $(st.restored_messages) 則訊息、$(st.restored_files) 個檔案項目、$(st.restored_attachments) 個附件（略過 $(st.skipped_duplicates) 筆重複）";
        restore_now_row.subtitle = summary;
        show_toast(summary);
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
