using Gtk;

using Dino.Entities;
using Dino.Ui;
using Xmpp;

public class Dino.Ui.Application : Adw.Application, Dino.Application {
    private const string[] KEY_COMBINATION_QUIT = {"<Ctrl>Q", null};
    private const string[] KEY_COMBINATION_ADD_CHAT = {"<Ctrl>T", null};
    private const string[] KEY_COMBINATION_ADD_CONFERENCE = {"<Ctrl>G", null};
    private const string[] KEY_COMBINATION_LOOP_CONVERSATIONS = {"<Ctrl>Tab", null};
    private const string[] KEY_COMBINATION_LOOP_CONVERSATIONS_REV = {"<Ctrl><Shift>Tab", null};
    private const string[] KEY_COMBINATION_SHOW_SETTINGS = {"<Ctrl>comma", null};

    public MainWindow window;
    public BuddyListWindow buddy_list_window;
    public MainWindowController controller;
    public TrayIconManager? tray_icon_manager = null;
    public GlobalHotkeyManager? hotkey_manager = null;
    public CustomPopupNotifier? custom_notifier = null;
    public CustomEmojiManager? custom_emoji_manager = null;
    private FriendRequestsDialog? friend_requests_dialog = null;
    private CssProvider? classic_theme_css_provider = null;
    private CssProvider? font_css_provider = null;
    private bool window_translucent = false;

    public Database db { get; set; }
    public Dino.Entities.Settings settings { get; set; }
    private Config config { get; set; }
    public StreamInteractor stream_interactor { get; set; }
    public Plugins.Registry plugin_registry { get; set; default = new Plugins.Registry(); }
    public SearchPathGenerator? search_path_generator { get; set; }

    internal static bool print_version = false;
    internal static string? profile_option = null;
    private const OptionEntry[] options = {
        { "version", 0, 0, OptionArg.NONE, ref print_version, "Display version number", null },
        { "profile", 0, 0, OptionArg.STRING, ref profile_option, "Run with an isolated profile directory and instance", "NAME" },
        { null }
    };

    public Application() throws Error {
        Object(
            application_id: Dino.get_application_id(),
            resource_base_path: "/im/dino/Dino",
            flags: ApplicationFlags.HANDLES_OPEN
        );
        init();
        Environment.set_application_name("Lingo");
        Window.set_default_icon_name(get_app_icon_name());

        create_actions();
        add_main_option_entries(options);

        startup.connect(() => {
            if (print_version) {
                print(@"Dino $(Dino.get_version())\n");
                Process.exit(0);
            }

            Gdk.Display? default_display = Gdk.Display.get_default();
            if (default_display != null) {
                IconTheme.get_for_display(default_display).add_resource_path("/im/dino/Dino/icons");
            }

            NotificationEvents notification_events = stream_interactor.get_module(NotificationEvents.IDENTITY);
            custom_emoji_manager = new CustomEmojiManager(settings);
            custom_notifier = new CustomPopupNotifier(stream_interactor);
            notification_events.register_notification_provider.begin(custom_notifier);
            get_notifications_dbus.begin((_, res) => {
                // It might take a bit to get the interface. NotificationEvents will queue any notifications in the meantime.
                try {
                    DBusNotifications? dbus_notifications = get_notifications_dbus.end(res);
                    if (dbus_notifications != null) {
                        FreeDesktopNotifier free_desktop_notifier = new FreeDesktopNotifier(stream_interactor, dbus_notifications);
                        custom_notifier.set_fallback_notifier(free_desktop_notifier);
                    } else {
                        custom_notifier.set_fallback_notifier(new GNotificationsNotifier(stream_interactor));
                    }
                } catch (Error e) {
                    debug("Failed accessing fdo notification server: %s", e.message);
                    custom_notifier.set_fallback_notifier(new GNotificationsNotifier(stream_interactor));
                }
            });

            notification_events.notify_content_item.connect((content_item, conversation) => {
                // Set urgency hint also if (normal) notifications are disabled
                // Don't set urgency hint in GNOME, produces "Window is active" notification
                var desktop_env = Environment.get_variable("XDG_CURRENT_DESKTOP");
                if (desktop_env == null || !desktop_env.down().contains("gnome")) {
                    if (this.active_window != null) {
//                        this.active_window.urgency_hint = true;
                    }
                }
            });
            stream_interactor.get_module(FileManager.IDENTITY).add_metadata_provider(new Util.AudioVideoFileMetadataProvider());
            stream_interactor.get_module(PresenceManager.IDENTITY).received_subscription_request.connect((jid, account) => {
                if (window != null) {
                    show_friend_requests_dialog();
                }
            });
        });

        shutdown.connect(() => {
            if (custom_emoji_manager != null) {
                custom_emoji_manager.dispose_monitor();
            }
            if (custom_notifier != null) {
                custom_notifier.dispose_popup();
            }
            if (hotkey_manager != null) {
                hotkey_manager.dispose_all();
            }
            if (tray_icon_manager != null) {
                tray_icon_manager.disable();
            }
        });

        activate.connect(() => {
            if (window == null) {
                controller = new MainWindowController(this, stream_interactor, db);
                config = new Config(db);
                window = new MainWindow(this, stream_interactor, db, config);
                window.hide_on_close = true;
                controller.set_window(window);

                buddy_list_window = new BuddyListWindow(this, stream_interactor, db);
                buddy_list_window.buddy_activated.connect((conversation) => {
                    controller.select_conversation(conversation);
                    window.present();
                });
                buddy_list_window.close_request.connect(() => {
                    if (settings.tray_icon && tray_icon_manager != null && tray_icon_manager.is_active) {
                        buddy_list_window.set_visible(false);
                        return true;
                    }
                    if ((get_flags() & ApplicationFlags.IS_SERVICE) != ApplicationFlags.IS_SERVICE) {
                        quit();
                    }
                    return false;
                });
                tray_icon_manager = new TrayIconManager(this, stream_interactor);
                hotkey_manager = new GlobalHotkeyManager();
                settings.notify["hotkey-chatbox"].connect(() => apply_global_hotkeys());
                settings.notify["hotkey-buddy-list"].connect(() => apply_global_hotkeys());
                apply_global_hotkeys();
                classic_theme_css_provider = new CssProvider();
                font_css_provider = new CssProvider();
                var display = Gdk.Display.get_default();
                if (display != null) {
                    StyleContext.add_provider_for_display(display, classic_theme_css_provider, STYLE_PROVIDER_PRIORITY_USER);
                    StyleContext.add_provider_for_display(display, font_css_provider, STYLE_PROVIDER_PRIORITY_USER);
                }
                settings.notify["ui-classic-3d"].connect(() => apply_classic_theme());
                settings.notify["buddy-list-font-family"].connect(() => apply_font_css());
                settings.notify["buddy-list-font-size"].connect(() => apply_font_css());
                settings.notify["chatbox-font-family"].connect(() => apply_font_css());
                settings.notify["chatbox-font-size"].connect(() => apply_font_css());
                settings.notify["chatbox-message-spacing"].connect(() => apply_font_css());
                apply_classic_theme();
                apply_font_css();
                stream_interactor.get_module(CounterpartInteractionManager.IDENTITY).received_attention.connect((conversation, from, body) => {
                    controller.select_conversation(conversation);
                    window.present();
                    window.trigger_attention_alert(conversation);
                });
            }
            buddy_list_window.present();
        });
    }

    public void handle_uri(string jid, string query, Gee.Map<string, string> options) {
        switch (query) {
            case "join":
                show_join_muc_dialog(null, jid);
                break;
            case "message":
                Gee.List<Account> accounts = stream_interactor.get_accounts();
                Jid parsed_jid = null;
                try {
                    parsed_jid = new Jid(jid);
                } catch (InvalidJidError ignored) {
                    // Ignored
                }
                if (accounts.size == 1 && parsed_jid != null) {
                    Conversation conversation = stream_interactor.get_module(ConversationManager.IDENTITY).create_conversation(parsed_jid, accounts[0], Conversation.Type.CHAT);
                    stream_interactor.get_module(ConversationManager.IDENTITY).start_conversation(conversation);
                    controller.select_conversation(conversation);
                    window.present();
                } else {
                    AddChatDialog dialog = new AddChatDialog(stream_interactor, stream_interactor.get_accounts());
                    dialog.set_filter(jid);
                    dialog.set_transient_for(this.get_active_window() ?? (Gtk.Window) buddy_list_window);
                    dialog.added.connect((conversation) => {
                        controller.select_conversation(conversation);
                        window.present();
                    });
                    dialog.present();
                }
                break;
        }
    }

    private void create_actions() {
        SimpleAction preferences_action = new SimpleAction("preferences", null);
        preferences_action.activate.connect(show_preferences_window);
        add_action(preferences_action);
        set_accels_for_action("app.preferences", KEY_COMBINATION_SHOW_SETTINGS);

        SimpleAction preferences_account_action = new SimpleAction("preferences-account", VariantType.INT32);
        preferences_account_action.activate.connect((variant) => {
            Account? account = db.get_account_by_id(variant.get_int32());
            if (account == null) return;
            show_preferences_account_window(account);
        });
        add_action(preferences_account_action);

        SimpleAction about_action = new SimpleAction("about", null);
        about_action.activate.connect(show_about_window);
        add_action(about_action);

        SimpleAction friend_requests_action = new SimpleAction("friend_requests", null);
        friend_requests_action.activate.connect(show_friend_requests_dialog);
        add_action(friend_requests_action);

        SimpleAction toggle_transparency_action = new SimpleAction("toggle_transparency", null);
        toggle_transparency_action.activate.connect(() => {
            window_translucent = !window_translucent;
            double target_opacity = window_translucent ? 0.90 : 1.00;
            if (buddy_list_window != null) buddy_list_window.opacity = target_opacity;
            if (window != null) window.opacity = target_opacity;
        });
        add_action(toggle_transparency_action);

        SimpleAction quit_action = new SimpleAction("quit", null);
        quit_action.activate.connect(quit);
        add_action(quit_action);
        set_accels_for_action("app.quit", KEY_COMBINATION_QUIT);

        SimpleAction open_conversation_action = new SimpleAction("open-conversation", VariantType.INT32);
        open_conversation_action.activate.connect((variant) => {
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(variant.get_int32());
            if (conversation != null) controller.select_conversation(conversation);
            Util.present_window(window);
        });
        add_action(open_conversation_action);

        SimpleAction open_conversation_details_action = new SimpleAction("open-conversation-details", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.STRING}));
        open_conversation_details_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null) return;

            string stack_value = variant.get_child_value(1).get_string();

            var conversation_details = ConversationDetails.setup_dialog(conversation, stream_interactor, window);
            conversation_details.stack.visible_child_name = stack_value;
            conversation_details.present();
        });
        add_action(open_conversation_details_action);

        SimpleAction deny_subscription_action = new SimpleAction("deny-subscription", VariantType.INT32);
        deny_subscription_action.activate.connect((variant) => {
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(variant.get_int32());
            if (conversation == null) return;
            stream_interactor.get_module(PresenceManager.IDENTITY).deny_subscription(conversation.account, conversation.counterpart);
        });
        add_action(deny_subscription_action);

        SimpleAction contacts_action = new SimpleAction("add_chat", null);
        contacts_action.activate.connect(() => {
            AddChatDialog add_chat_dialog = new AddChatDialog(stream_interactor, stream_interactor.get_accounts());
            add_chat_dialog.set_transient_for(this.get_active_window() ?? (Gtk.Window) buddy_list_window);
            add_chat_dialog.added.connect((conversation) => {
                controller.select_conversation(conversation);
                window.present();
            });
            add_chat_dialog.present();
        });
        add_action(contacts_action);
        set_accels_for_action("app.add_chat", KEY_COMBINATION_ADD_CHAT);

        SimpleAction conference_action = new SimpleAction("add_conference", null);
        conference_action.activate.connect(() => {
            AddConferenceDialog add_conference_dialog = new AddConferenceDialog(stream_interactor);
            add_conference_dialog.set_transient_for(this.get_active_window() ?? (Gtk.Window) buddy_list_window);
            add_conference_dialog.present();
        });
        add_action(conference_action);
        set_accels_for_action("app.add_conference", KEY_COMBINATION_ADD_CONFERENCE);

        SimpleAction accept_muc_invite_action = new SimpleAction("open-muc-join", VariantType.INT32);
        accept_muc_invite_action.activate.connect((variant) => {
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(variant.get_int32());
            if (conversation == null) return;
            show_join_muc_dialog(conversation.account, conversation.counterpart.to_string());
        });
        add_action(accept_muc_invite_action);

        SimpleAction accept_voice_request_action = new SimpleAction("accept-voice-request", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.STRING}));
        accept_voice_request_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null) return;

            string nick = variant.get_child_value(1).get_string();
            stream_interactor.get_module(MucManager.IDENTITY).change_role(conversation.account, conversation.counterpart, nick, "participant");
        });
        add_action(accept_voice_request_action);

        SimpleAction loop_conversations_action = new SimpleAction("loop_conversations", null);
        loop_conversations_action.activate.connect(() => { window.loop_conversations(false); });
        add_action(loop_conversations_action);
        set_accels_for_action("app.loop_conversations", KEY_COMBINATION_LOOP_CONVERSATIONS);

        SimpleAction loop_conversations_bw_action = new SimpleAction("loop_conversations_bw", null);
        loop_conversations_bw_action.activate.connect(() => { window.loop_conversations(true); });
        add_action(loop_conversations_bw_action);
        set_accels_for_action("app.loop_conversations_bw", KEY_COMBINATION_LOOP_CONVERSATIONS_REV);

        SimpleAction accept_call_action = new SimpleAction("accept-call", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.INT32}));
        accept_call_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null) return;

            int call_id = variant.get_child_value(1).get_int32();
            Call? call = stream_interactor.get_module(CallStore.IDENTITY).get_call_by_id(call_id, conversation);
            CallState? call_state = stream_interactor.get_module(Calls.IDENTITY).call_states[call];
            if (call_state == null) return;

            call_state.accept();

            var call_window = new CallWindow();
            call_window.controller = new CallWindowController(call_window, call_state, stream_interactor);
            call_window.present();
        });
        add_action(accept_call_action);

        SimpleAction deny_call_action = new SimpleAction("reject-call", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.INT32}));
        deny_call_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null) return;

            int call_id = variant.get_child_value(1).get_int32();
            Call? call = stream_interactor.get_module(CallStore.IDENTITY).get_call_by_id(call_id, conversation);
            CallState? call_state = stream_interactor.get_module(Calls.IDENTITY).call_states[call];
            if (call_state == null) return;

            call_state.reject();
        });
        add_action(deny_call_action);

        SimpleAction hide_offline_action = new SimpleAction.stateful(
            "hide_offline_buddies",
            null,
            new Variant.boolean(settings.hide_offline_buddies)
        );
        hide_offline_action.activate.connect(() => {
            settings.hide_offline_buddies = !settings.hide_offline_buddies;
            hide_offline_action.set_state(new Variant.boolean(settings.hide_offline_buddies));
        });
        settings.notify["hide-offline-buddies"].connect(() => {
            hide_offline_action.set_state(new Variant.boolean(settings.hide_offline_buddies));
        });
        add_action(hide_offline_action);
    }

    private void show_friend_requests_dialog() {
        if (friend_requests_dialog == null) {
            friend_requests_dialog = new FriendRequestsDialog(stream_interactor);
            Gtk.Window? parent_win = this.get_active_window() ?? (Gtk.Window) buddy_list_window;
            if (parent_win != null) {
                friend_requests_dialog.set_transient_for(parent_win);
            }
            LingoTheme.apply_window_class(friend_requests_dialog);
            friend_requests_dialog.close_request.connect(() => {
                friend_requests_dialog = null;
                return false;
            });
        }
        friend_requests_dialog.present();
    }

    private static string escape_css_string(string s) {
        return s.replace("\\", "\\\\").replace("\"", "\\\"");
    }

    private void apply_classic_theme() {
        if (classic_theme_css_provider == null) return;
        if (settings.ui_classic_3d) {
            classic_theme_css_provider.load_from_resource("/im/dino/Dino/classic-3d.css");
        } else {
            classic_theme_css_provider.load_from_string("");
        }
        if (buddy_list_window != null) LingoTheme.apply_window_class(buddy_list_window);
        if (window != null) LingoTheme.apply_window_class(window);
        foreach (Gtk.Window w in this.get_windows()) {
            LingoTheme.apply_window_class(w);
        }
    }

    private void apply_font_css() {
        if (font_css_provider == null) return;
        var css = new StringBuilder();

        string buddy_family = settings.buddy_list_font_family.strip();
        int buddy_size = settings.buddy_list_font_size;
        if (buddy_family.length > 0 || buddy_size >= 8) {
            css.append(".lingo-buddy-list list row label,\n");
            css.append(".lingo-buddy-list expander > title > label,\n");
            css.append(".lingo-buddy-list .lingo-status-box,\n");
            css.append(".lingo-buddy-list .lingo-status-box entry,\n");
            css.append(".lingo-buddy-list .lingo-status-box dropdown {\n");
            if (buddy_family.length > 0) {
                css.append_printf("    font-family: \"%s\";\n", escape_css_string(buddy_family));
            }
            if (buddy_size >= 8) {
                css.append_printf("    font-size: %dpt;\n", buddy_size.clamp(8, 32));
            }
            css.append("}\n");
        }

        string chat_family = settings.chatbox_font_family.strip();
        int chat_size = settings.chatbox_font_size;
        if (chat_family.length > 0 || chat_size >= 8) {
            css.append(".lingo-chat-window .message-box label,\n");
            css.append(".lingo-chat-window .dino-chatinput textview,\n");
            css.append(".lingo-chat-window .dino-chatinput textview text,\n");
            css.append(".lingo-chat-window .lingo-chat-tab label,\n");
            css.append(".lingo-chat-window .lingo-attention-banner label {\n");
            if (chat_family.length > 0) {
                css.append_printf("    font-family: \"%s\";\n", escape_css_string(chat_family));
            }
            if (chat_size >= 8) {
                css.append_printf("    font-size: %dpt;\n", chat_size.clamp(8, 32));
            }
            css.append("}\n");
        }

        int spacing = settings.chatbox_message_spacing.clamp(0, 24);
        css.append_printf(".lingo-chat-window .message-box.lingo-pidgin-inline {\n    margin-top: %dpx;\n    margin-bottom: %dpx;\n}\n", spacing, spacing);

        font_css_provider.load_from_string(css.str);
    }

    public static string get_app_icon_name() {
        if (FileUtils.test("/usr/share/icons/hicolor/48x48/apps/pidgin.png", FileTest.EXISTS) ||
                FileUtils.test("/usr/share/icons/hicolor/scalable/apps/pidgin.svg", FileTest.EXISTS)) {
            return "pidgin";
        }
        return "im.dino.Dino";
    }

    private void apply_global_hotkeys() {
        if (hotkey_manager == null) return;
        hotkey_manager.bind("chatbox", settings.hotkey_chatbox, (ts) => {
            toggle_chatbox_window(ts);
        });
        hotkey_manager.bind("buddy_list", settings.hotkey_buddy_list, (ts) => {
            toggle_buddy_list_window(ts);
        });
    }

    public void toggle_chatbox_window(uint32 timestamp = 0) {
        if (window == null) return;
        if (!window.visible || !window.is_active) {
            if (timestamp > 0) {
                window.present_with_time(timestamp);
            } else {
                window.present();
            }
        } else {
            window.set_visible(false);
        }
    }

    public void toggle_buddy_list_window(uint32 timestamp = 0) {
        if (buddy_list_window == null) return;
        if (!buddy_list_window.visible || !buddy_list_window.is_active) {
            if (timestamp > 0) {
                buddy_list_window.present_with_time(timestamp);
            } else {
                buddy_list_window.present();
            }
        } else {
            buddy_list_window.set_visible(false);
        }
    }

    public void set_buddy_list_visible(bool visible) {
        if (buddy_list_window == null) return;
        if (visible) {
            buddy_list_window.present();
        } else {
            buddy_list_window.set_visible(false);
        }
    }

    public void show_accounts_preferences_window() {
        Ui.PreferencesWindow dialog = new Ui.PreferencesWindow() { transient_for = this.get_active_window() ?? (Gtk.Window) buddy_list_window };
        LingoTheme.apply_window_class(dialog);
        dialog.model.populate(db, stream_interactor);
        dialog.set_visible_page_name("accounts");
        dialog.present();
    }

    public void show_general_preferences_window() {
        Ui.PreferencesWindow dialog = new Ui.PreferencesWindow() { transient_for = this.get_active_window() ?? (Gtk.Window) buddy_list_window };
        LingoTheme.apply_window_class(dialog);
        dialog.model.populate(db, stream_interactor);
        dialog.set_visible_page_name("general");
        dialog.present();
    }

    private void show_preferences_window() {
        Ui.PreferencesWindow dialog = new Ui.PreferencesWindow() { transient_for = this.get_active_window() ?? (Gtk.Window) buddy_list_window };
        LingoTheme.apply_window_class(dialog);
        dialog.model.populate(db, stream_interactor);
        dialog.present();
    }

    private void show_preferences_account_window(Account account) {
        Ui.PreferencesWindow dialog = new Ui.PreferencesWindow() { transient_for = this.get_active_window() ?? (Gtk.Window) buddy_list_window };
        LingoTheme.apply_window_class(dialog);
        dialog.model.populate(db, stream_interactor);
        dialog.accounts_page.account_chosen(account);
        dialog.present();
    }

    private void show_about_window() {
        string? version = Dino.get_version().strip().length == 0 ? null : Dino.get_version();
        if (version != null && !version.contains("git")) {
            switch (version.substring(0, 3)) {
                case "0.2": version = @"$version - Mexican Caribbean Coral Reefs"; break;
                case "0.3": version = @"$version - Theikenmeer"; break;
                case "0.4": version = @"$version - Ilulissat"; break;
                case "0.5": version = @"$version - Alentejo"; break;
            }
        }

        Adw.AboutWindow about_window = new Adw.AboutWindow();
        about_window.application_icon = get_app_icon_name();
        about_window.application_name = "Lingo";
        about_window.issue_url = "https://github.com/sophAi/lingo/issues";
        about_window.destroy_with_parent = true;
        about_window.transient_for = this.get_active_window() ?? (Gtk.Window) buddy_list_window;
        about_window.modal = true;
        about_window.title = "About Lingo";
        about_window.version = version;
        about_window.website = "https://dino.im/";
        about_window.copyright = "Copyright © 2016-2025 - Dino Team";
        about_window.license_type = License.GPL_3_0;
        about_window.present();
    }

    private void show_join_muc_dialog(Account? account, string jid) {
        Dialog dialog = new Dialog.with_buttons(_("Join Channel"), window, Gtk.DialogFlags.MODAL | Gtk.DialogFlags.USE_HEADER_BAR, _("Join"), ResponseType.OK, _("Cancel"), ResponseType.CANCEL);
        dialog.modal = true;
        Button ok_button = dialog.get_widget_for_response(ResponseType.OK) as Button;
        ok_button.add_css_class("suggested-action");
        ConferenceDetailsFragment conference_fragment = new ConferenceDetailsFragment(stream_interactor) { ok_button=ok_button };
        conference_fragment.jid = jid;
        if (account != null)  {
            conference_fragment.account = account;
        }
        Box content_area = dialog.get_content_area();
        content_area.append(conference_fragment);
        conference_fragment.joined.connect(() => {
            dialog.destroy();
        });
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.CANCEL) {
                dialog.destroy();
            }
        });
        dialog.present();
    }
}

