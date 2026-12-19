using Gee;
using Gdk;
using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public class ConversationViewController : Object {

    public new string? conversation_display_name { get; set; }
    public string? conversation_topic { get; set; }

    private Application app;
    private ConversationView view;
    private Widget? overlay_dialog;
    private ConversationTitlebar titlebar;
    public SearchMenuEntry search_menu_entry = new SearchMenuEntry();
    public ListView list_view = new ListView(null, null);
    private DropTarget drop_event_controller = new DropTarget(typeof(File), DragAction.COPY );

    private ChatInputController chat_input_controller;
    private StreamInteractor stream_interactor;
    private Conversation? conversation;
    private uint attention_nudge_timeout_id = 0;

    private const string[] KEY_COMBINATION_CLOSE_CONVERSATION = {"<Ctrl>W", null};

    public ConversationViewController(ConversationView view, ConversationTitlebar titlebar, StreamInteractor stream_interactor) {
        this.view = view;
        this.titlebar = titlebar;
        this.stream_interactor = stream_interactor;
        this.app = GLib.Application.get_default() as Application;

        this.chat_input_controller = new ChatInputController(view.chat_input, stream_interactor);
        chat_input_controller.activate_last_message_correction.connect(view.conversation_frame.activate_last_message_correction);
        chat_input_controller.file_picker_selected.connect(open_file_picker);
        chat_input_controller.image_picker_selected.connect(open_image_picker);
        chat_input_controller.clipboard_pasted.connect(on_clipboard_paste);

        view.conversation_frame.init(stream_interactor);

        // drag 'n drop file upload (single or multiple files)
        drop_event_controller.set_gtypes({ typeof(Gdk.FileList), typeof(File) });
        drop_event_controller.on_drop.connect(this.on_drag_data_received);

        // forward key presses
        var key_controller = new EventControllerKey() { name = "dino-forward-to-input-key-events-1" };
        key_controller.key_pressed.connect(forward_key_press_to_chat_input);
        view.conversation_frame.add_controller(key_controller);

        var key_controller2 = new EventControllerKey() { name = "dino-forward-to-input-key-events-2" };
        key_controller2.key_pressed.connect(forward_key_press_to_chat_input);
        view.chat_input.add_controller(key_controller2);

        var key_controller3 = new EventControllerKey() { name = "dino-forward-to-input-key-events-3" };
        key_controller3.key_pressed.connect(forward_key_press_to_chat_input);
        titlebar.get_widget().add_controller(key_controller3);

//      goto-end floating button
        var vadjustment = view.conversation_frame.scrolled.vadjustment;
        vadjustment.notify["value"].connect(() => {
            bool button_active = vadjustment.value <  vadjustment.upper - vadjustment.page_size;
            view.goto_end_revealer.reveal_child = button_active;
            view.goto_end_revealer.visible = button_active;
        });
        view.goto_end_button.clicked.connect(() => {
            view.conversation_frame.initialize_for_conversation(conversation);
        });

        stream_interactor.get_module(CounterpartInteractionManager.IDENTITY).received_attention.connect((conv, from, body) => {
            if (conversation != null && conversation.equals(conv)) {
                string time_str = new DateTime.now_local().format("(%H時%M分%S秒)");
                string name = Util.get_conversation_display_name(stream_interactor, conv);
                string extra = (body != null && body.strip().length > 0) ? @" ($(body.strip()))" : "";
                show_attention_banner(@"$time_str $name 正在要求你注意！$extra", true);
                trigger_attention_nudge();
            }
        });
        stream_interactor.get_module(CounterpartInteractionManager.IDENTITY).sent_attention.connect((conv) => {
            if (conversation != null && conversation.equals(conv)) {
                string time_str = new DateTime.now_local().format("(%H時%M分%S秒)");
                string name = Util.get_conversation_display_name(stream_interactor, conv);
                show_attention_banner(@"$time_str 你正在要求 $name 注意！", false);
            }
        });

        titlebar.avatar_clicked.connect(show_header_avatar_menu);

        // Update conversation display name & topic
        this.bind_property("conversation-display-name", titlebar, "title");
        this.bind_property("conversation-topic", titlebar, "subtitle");
        stream_interactor.get_module(MucManager.IDENTITY).room_info_updated.connect((account, jid) => {
            if (conversation != null && conversation.counterpart.equals_bare(jid) && conversation.account.equals(account)) {
                update_conversation_display_name();
            }
        });
        stream_interactor.get_module(MucManager.IDENTITY).private_room_occupant_updated.connect((account, room, occupant) => {
            if (conversation != null && conversation.counterpart.equals_bare(room.bare_jid) && conversation.account.equals(account)) {
                update_conversation_display_name();
            }
        });
        stream_interactor.get_module(MucManager.IDENTITY).subject_set.connect((account, jid, subject) => {
            if (conversation != null && conversation.counterpart.equals_bare(jid) && conversation.account.equals(account)) {
                update_conversation_topic(subject);
            }
        });
        stream_interactor.get_module(RosterManager.IDENTITY).updated_roster_item.connect((account, jid, roster_item) => {
            if (conversation != null && conversation.account.equals(account) && conversation.counterpart.equals(jid)) {
                update_conversation_display_name();
            }
        });
        stream_interactor.get_module(PresenceManager.IDENTITY).show_received.connect((jid, account) => {
            if (conversation != null && conversation.account.equals(account) && conversation.counterpart.equals_bare(jid)) {
                update_conversation_presence();
            }
        });
        stream_interactor.get_module(PresenceManager.IDENTITY).received_offline_presence.connect((jid, account) => {
            if (conversation != null && conversation.account.equals(account) && conversation.counterpart.equals_bare(jid)) {
                update_conversation_presence();
            }
        });
        if (app != null && app.settings != null) {
            app.settings.notify["ui-classic-3d"].connect(() => {
                if (conversation != null) update_conversation_presence();
            });
        }

        stream_interactor.get_module(FileManager.IDENTITY).upload_available.connect(update_file_upload_status);

        // Headerbar plugins
        app.plugin_registry.register_contact_titlebar_entry(new MenuEntry(stream_interactor));
        app.plugin_registry.register_contact_titlebar_entry(search_menu_entry);
        app.plugin_registry.register_contact_titlebar_entry(new OccupantsEntry(stream_interactor));
        app.plugin_registry.register_contact_titlebar_entry(new CallTitlebarEntry(stream_interactor));
        foreach(var entry in app.plugin_registry.conversation_titlebar_entries) {
            Widget? button = entry.get_widget(Plugins.WidgetType.GTK4) as Widget;
            if (button == null) {
                continue;
            }
            titlebar.insert_button(button);
        }

        Shortcut shortcut = new Shortcut(new KeyvalTrigger(Key.U, ModifierType.CONTROL_MASK), new CallbackAction(() => {
            if (conversation == null) return false;
            stream_interactor.get_module(FileManager.IDENTITY).is_upload_available.begin(conversation, (_, res) => {
                if (stream_interactor.get_module(FileManager.IDENTITY).is_upload_available.end(res)) {
                    open_file_picker();
                }
            });
            return false;
        }));
        ((Gtk.Window)view.get_root()).add_shortcut(shortcut);

        SimpleAction close_conversation_action = new SimpleAction("close-current-conversation", null);
        close_conversation_action.activate.connect(() => {
            stream_interactor.get_module(ConversationManager.IDENTITY).close_conversation(conversation);
        });
        app.add_action(close_conversation_action);
        app.set_accels_for_action("app.close-current-conversation", KEY_COMBINATION_CLOSE_CONVERSATION);
    }

    public void select_conversation(Conversation? conversation, bool default_initialize_conversation) {
        if (this.conversation != null) {
            conversation.notify["encryption"].disconnect(update_file_upload_status);
        }
        if (overlay_dialog != null) {
            overlay_dialog.destroy();
        }

        this.conversation = conversation;

        // Set list model onto list view
//        Dino.Application app = GLib.Application.get_default() as Dino.Application;
//        var map_list_model = get_conversation_content_model(new ContentItemMetaModel(app.db, conversation, stream_interactor), stream_interactor);
//        NoSelection selection_model = new NoSelection(map_list_model);
//        view.list_view.set_model(selection_model);
//        view.at_current_content = true;

        conversation.notify["encryption"].connect(update_file_upload_status);

        chat_input_controller.set_conversation(conversation);

        update_conversation_display_name();
        update_conversation_topic();
        update_conversation_presence();
        titlebar.set_avatar_model(new ViewModel.CompatAvatarPictureModel(stream_interactor).set_conversation(conversation));

        foreach(Plugins.ConversationTitlebarEntry e in this.app.plugin_registry.conversation_titlebar_entries) {
            e.set_conversation(conversation);
        }

        if (default_initialize_conversation) {
            view.conversation_frame.initialize_for_conversation(conversation);
        }

        update_file_upload_status.begin();
    }

    public void unset_conversation() {
        conversation_display_name = null;
        conversation_topic = null;
        titlebar.set_presence_icon(null);
        titlebar.set_avatar_model(null);
    }

    private void show_header_avatar_menu() {
        if (conversation == null || conversation.type_ != Conversation.Type.CHAT) return;

        AvatarManager am = stream_interactor.get_module(AvatarManager.IDENTITY);
        Account account = conversation.account;
        Xmpp.Jid bare_jid = conversation.counterpart.bare_jid;
        Gtk.Window? parent_win = view.get_root() as Gtk.Window;

        var pop = new Popover();
        pop.set_parent(titlebar.get_avatar_anchor());
        pop.closed.connect(() => {
            if (pop.get_parent() != null) pop.unparent();
        });

        var box = new Box(Orientation.VERTICAL, 2);
        box.margin_top = 4;
        box.margin_bottom = 4;
        box.margin_start = 4;
        box.margin_end = 4;

        var change_btn = new Button.with_label("更改好友頭像…") { has_frame = false };
        change_btn.clicked.connect(() => {
            pop.popdown();
            BuddyListWindow.prompt_select_image("選擇好友頭像", parent_win, (path) => {
                am.set_custom_avatar(account, bare_jid, path);
            });
        });
        box.append(change_btn);

        var restore_btn = new Button.with_label("恢復預設頭像") { has_frame = false };
        restore_btn.sensitive = am.has_custom_avatar(account, bare_jid);
        restore_btn.clicked.connect(() => {
            pop.popdown();
            am.remove_custom_avatar(account, bare_jid);
        });
        box.append(restore_btn);

        var save_btn = new Button.with_label("儲存好友頭像…") { has_frame = false };
        save_btn.sensitive = (am.get_avatar_file(account, bare_jid) != null);
        save_btn.clicked.connect(() => {
            pop.popdown();
            BuddyListWindow.prompt_save_avatar("儲存好友頭像", bare_jid.localpart + ".png", parent_win, (dest) => {
                am.save_avatar_to_file(account, bare_jid, dest);
            });
        });
        box.append(save_btn);

        pop.set_child(box);
        pop.popup();
    }

    private void update_conversation_presence() {
        if (conversation == null) {
            titlebar.set_presence_icon(null);
            return;
        }
        if (conversation.type_ == Conversation.Type.GROUPCHAT) {
            titlebar.set_presence_icon("dino-status-chat");
            return;
        }
        string? show = stream_interactor.get_module(PresenceManager.IDENTITY).get_last_show(conversation.counterpart.bare_jid, conversation.account);
        titlebar.set_presence_show(show);
    }

    private async void update_file_upload_status() {
        if (conversation == null) return;

        bool upload_available = yield stream_interactor.get_module(FileManager.IDENTITY).is_upload_available(conversation);
        chat_input_controller.set_file_upload_active(upload_available);

        if (upload_available && overlay_dialog == null) {
            if (drop_event_controller.widget == null) {
                view.add_controller(drop_event_controller);
            }
        } else {
            if (drop_event_controller.widget != null) {
                view.remove_controller(drop_event_controller);
            }
        }
    }

    private void update_conversation_display_name() {
        conversation_display_name = Util.get_conversation_display_name(stream_interactor, conversation);
    }

    private void update_conversation_topic(string? subtitle = null) {
        if (subtitle != null) {
            string summarized_topic = Util.summarize_whitespaces_to_space(subtitle);
            conversation_topic = Util.parse_add_markup(summarized_topic, null, true, true);
        } else if (conversation.type_ == Conversation.Type.GROUPCHAT) {
            string? subject = stream_interactor.get_module(MucManager.IDENTITY).get_groupchat_subject(conversation.counterpart, conversation.account);
            if (subject != null) {
                string summarized_topic = Util.summarize_whitespaces_to_space(subject);
                conversation_topic = Util.parse_add_markup(summarized_topic, null, true, true);
            } else {
                conversation_topic = null;
            }
        } else {
            conversation_topic = null;
        }
    }

    private async void on_clipboard_paste() {
        try {
            Clipboard clipboard = view.get_clipboard();
            Gdk.Texture? texture = yield clipboard.read_texture_async(null); // TODO critical
            var file_name = Path.build_filename(FileManager.get_storage_dir(), Xmpp.random_uuid() + ".png");
            texture.save_to_png(file_name);
            open_send_file_overlay(File.new_for_path(file_name));
        } catch (IOError.NOT_SUPPORTED e) {
            // Format not supported, ignore
        }
    }

    private bool on_drag_data_received(DropTarget target, Value val, double x, double y) {
        if (overlay_dialog != null) {
            return false;
        }
        var dropped_files = new ArrayList<File>();
        if (val.type() == typeof(Gdk.FileList)) {
            GLib.SList<weak File> list = ((Gdk.FileList) val).get_files();
            foreach (weak File f in list) {
                dropped_files.add(f);
            }
        } else if (val.type() == typeof(File)) {
            dropped_files.add((File) val);
        }
        if (dropped_files.size > 0) {
            Idle.add(() => {
                open_send_files_overlay(dropped_files);
                return Source.REMOVE;
            });
            return true;
        }
        return false;
    }

    private void open_file_picker() {
        FileChooserNative chooser = new FileChooserNative(_("Select file"), view.get_root() as Gtk.Window, FileChooserAction.OPEN, _("Select"), _("Cancel"));
        chooser.select_multiple = true;
        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT) {
                var picked = new ArrayList<File>();
                GLib.ListModel model = chooser.get_files();
                uint n = model.get_n_items();
                for (uint i = 0; i < n; i++) {
                    File? f = model.get_item(i) as File;
                    if (f != null) picked.add(f);
                }
                if (picked.size > 0) {
                    open_send_files_overlay(picked);
                }
            }
            chooser.destroy();
        });
        chooser.show();
    }

    private void open_image_picker() {
        FileChooserNative chooser = new FileChooserNative("選擇圖片（可多選建立相簿）", view.get_root() as Gtk.Window, FileChooserAction.OPEN, _("Select"), _("Cancel"));
        chooser.select_multiple = true;

        var img_filter = new FileFilter();
        img_filter.set_filter_name("圖片檔案");
        foreach (Gdk.PixbufFormat fmt in Gdk.Pixbuf.get_formats()) {
            foreach (string mime in fmt.get_mime_types()) {
                img_filter.add_mime_type(mime);
            }
        }
        chooser.add_filter(img_filter);

        var all_filter = new FileFilter();
        all_filter.set_filter_name("所有檔案");
        all_filter.add_pattern("*");
        chooser.add_filter(all_filter);

        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT) {
                var picked = new ArrayList<File>();
                GLib.ListModel model = chooser.get_files();
                uint n = model.get_n_items();
                for (uint i = 0; i < n; i++) {
                    File? f = model.get_item(i) as File;
                    if (f != null) picked.add(f);
                }
                if (picked.size > 0) {
                    open_send_files_overlay(picked);
                }
            }
            chooser.destroy();
        });
        chooser.show();
    }

    private void open_send_file_overlay(File file) {
        var list = new ArrayList<File>();
        list.add(file);
        open_send_files_overlay(list);
    }

    private void open_send_files_overlay(Gee.List<File> raw_files) {
        if (overlay_dialog != null) return;

        var files = new ArrayList<File>();
        var file_infos = new ArrayList<FileInfo>();
        int64 max_size = 0;

        foreach (File file in raw_files) {
            try {
                FileInfo info = file.query_info("*", FileQueryInfoFlags.NONE);
                if (info.get_file_type() == FileType.DIRECTORY) {
                    warning("Ignoring directory drop: %s", file.get_path() ?? "");
                    continue;
                }
                files.add(file);
                file_infos.add(info);
                if (info.get_size() > max_size) {
                    max_size = info.get_size();
                }
            } catch (Error e) { }
        }
        if (files.size == 0) return;

        FileSendOverlay overlay = new FileSendOverlay.for_files(files, file_infos);
        overlay.send_file.connect(() => send_files.begin(files));

        stream_interactor.get_module(FileManager.IDENTITY).get_file_size_limits.begin(conversation, (_, res) => {
            HashMap<int, long> limits = stream_interactor.get_module(FileManager.IDENTITY).get_file_size_limits.end(res);
            bool something_works = false;
            foreach (var limit in limits.values) {
                if (limit >= max_size) {
                    something_works = true;
                }
            }
            if (!something_works && limits.has_key(0)) {
                if (max_size > limits[0] && overlay != null) {
                    overlay.set_file_too_large();
                }
            }
        });

        overlay.close.connect(() => {
            // We don't want drag'n'drop to be active while the overlay is active
            view.remove_overlay_dialog();
            overlay_dialog = null;
            update_file_upload_status.begin();
            overlay = null;
        });

        view.add_overlay_dialog(overlay.get_widget());
        overlay_dialog = overlay.get_widget();

        update_file_upload_status.begin();
    }

    private async void send_files(Gee.List<File> files) {
        FileManager fm = stream_interactor.get_module(FileManager.IDENTITY);
        foreach (File file in files) {
            yield fm.send_file(file, conversation);
        }
    }

    private void show_attention_banner(string text, bool incoming) {
        var box = new Box(Orientation.HORIZONTAL, 6);
        box.add_css_class("lingo-attention-banner");
        if (incoming) {
            box.add_css_class("lingo-attention-banner-incoming");
        }
        var icon = new Image.from_icon_name("dialog-warning-symbolic") { pixel_size = 16 };
        icon.add_css_class("lingo-attention-icon");
        var label = new Label(text) { xalign = 0, hexpand = true, wrap = true, selectable = true };
        var close_btn = new Button.from_icon_name("window-close-symbolic") { has_frame = false };
        box.append(icon);
        box.append(label);
        box.append(close_btn);

        bool removed = false;
        close_btn.clicked.connect(() => {
            if (!removed) {
                removed = true;
                view.conversation_frame.remove_notification(box);
            }
        });

        view.conversation_frame.add_notification(box);
        Timeout.add_seconds(8, () => {
            if (!removed) {
                removed = true;
                view.conversation_frame.remove_notification(box);
            }
            return false;
        });
    }

    private void trigger_attention_nudge() {
        if (attention_nudge_timeout_id != 0) {
            Source.remove(attention_nudge_timeout_id);
            attention_nudge_timeout_id = 0;
        }
        view.remove_css_class("lingo-attention-nudge-left");
        view.remove_css_class("lingo-attention-nudge-right");
        view.add_css_class("lingo-attention-flash");

        int step = 0;
        attention_nudge_timeout_id = Timeout.add(70, () => {
            step++;
            view.remove_css_class("lingo-attention-nudge-left");
            view.remove_css_class("lingo-attention-nudge-right");
            if (step >= 6) {
                view.remove_css_class("lingo-attention-flash");
                attention_nudge_timeout_id = 0;
                return false;
            }
            if (step % 2 == 1) {
                view.add_css_class("lingo-attention-nudge-left");
            } else {
                view.add_css_class("lingo-attention-nudge-right");
            }
            return true;
        });
    }

    private bool forward_key_press_to_chat_input(EventControllerKey key_controller, uint keyval, uint keycode, Gdk.ModifierType state) {
        if (view.get_root().get_focus() is TextView) {
            return false;
        }

        // Don't forward / change focus on Control / Alt
        if (keyval == Gdk.Key.Control_L || keyval == Gdk.Key.Control_R ||
                keyval == Gdk.Key.Alt_L || keyval == Gdk.Key.Alt_R) {
            return false;
        }
        // Don't forward / change focus on Control + ...
        if ((state & ModifierType.CONTROL_MASK) > 0) {
            return false;
        }

        return key_controller.forward(view.chat_input.chat_text_view.text_view);
    }
}
}
