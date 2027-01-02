using Gtk;

using Dino.Entities;
using Dino.Ui;
using Xmpp;

public class Dino.Ui.Application : Adw.Application, Dino.Application {
    private Gee.HashMap<Conversation, MainWindow> chat_windows = new Gee.HashMap<Conversation, MainWindow>(Conversation.hash_func, Conversation.equals_func);
    private Gee.HashMap<Conversation, MainWindowController> chat_controllers = new Gee.HashMap<Conversation, MainWindowController>(Conversation.hash_func, Conversation.equals_func);
    public MainWindow? last_active_chat_window = null;
    private Conversation? last_active_conversation = null;
    public MainWindow? window { get { return last_active_chat_window; } }
    public MainWindowController? controller {
        owned get {
            if (last_active_chat_window != null && last_active_chat_window.bound_conversation != null) {
                return chat_controllers[last_active_chat_window.bound_conversation];
            }
            return null;
        }
    }
    public BuddyListWindow buddy_list_window;
    public TrayIconManager? tray_icon_manager = null;
    public GlobalHotkeyManager? hotkey_manager = null;
    public CustomPopupNotifier? custom_notifier = null;
    public CustomEmojiManager? custom_emoji_manager = null;
    public bool restart_requested { get; private set; default = false; }

    public void request_restart() {
        restart_requested = true;
        quit();
    }
    private FriendRequestsDialog? friend_requests_dialog = null;
    private Ui.PreferencesWindow? preferences_window = null;
    private CssProvider? classic_theme_css_provider = null;
    private CssProvider? font_css_provider = null;
    private CssProvider? appearance_css_provider = null;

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
                if (buddy_list_window != null) {
                    show_friend_requests_dialog();
                }
            });
        });

        shutdown.connect(() => {
            var open_convs = new Gee.ArrayList<Conversation>();
            foreach (Conversation conv in chat_windows.keys) {
                open_convs.add(conv);
            }
            foreach (Conversation conv in open_convs) {
                close_conversation_window(conv, false);
            }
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
            bool first_activate = (buddy_list_window == null);
            if (buddy_list_window == null) {
                config = new Config(db);

                buddy_list_window = new BuddyListWindow(this, stream_interactor, db);
                buddy_list_window.buddy_activated.connect((conversation) => {
                    open_conversation_window(conversation, true);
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
                appearance_css_provider = new CssProvider();
                var display = Gdk.Display.get_default();
                if (display != null) {
                    StyleContext.add_provider_for_display(display, classic_theme_css_provider, STYLE_PROVIDER_PRIORITY_USER);
                    StyleContext.add_provider_for_display(display, font_css_provider, STYLE_PROVIDER_PRIORITY_USER);
                    StyleContext.add_provider_for_display(display, appearance_css_provider, STYLE_PROVIDER_PRIORITY_USER + 5);
                    var compact_sb_provider = new CssProvider();
                    compact_sb_provider.load_from_string(
                        "scrollbar.lingo-emoji-tabs-scrollbar,\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar range,\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar trough,\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar contents {\n" +
                        "    min-height: 6px;\n" +
                        "    min-width: 0;\n" +
                        "    padding: 0;\n" +
                        "    margin: 0;\n" +
                        "    border: none;\n" +
                        "    box-shadow: none;\n" +
                        "    background-image: none;\n" +
                        "    transition: none;\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar trough {\n" +
                        "    border-radius: 99px;\n" +
                        "    background-color: rgba(128, 128, 128, 0.16);\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar slider {\n" +
                        "    min-height: 6px;\n" +
                        "    min-width: 24px;\n" +
                        "    padding: 0;\n" +
                        "    margin: 0;\n" +
                        "    border: none;\n" +
                        "    border-radius: 99px;\n" +
                        "    box-shadow: none;\n" +
                        "    background-image: none;\n" +
                        "    background-color: rgba(128, 128, 128, 0.55);\n" +
                        "    transition: none;\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar slider:hover,\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar slider:active {\n" +
                        "    border: none;\n" +
                        "    box-shadow: none;\n" +
                        "    background-image: none;\n" +
                        "    background-color: rgba(128, 128, 128, 0.80);\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-tabs-scrollbar button {\n" +
                        "    min-height: 0;\n" +
                        "    min-width: 0;\n" +
                        "    padding: 0;\n" +
                        "    margin: 0;\n" +
                        "    border: none;\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar,\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar range,\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar trough,\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar contents {\n" +
                        "    min-width: 6px;\n" +
                        "    min-height: 0;\n" +
                        "    padding: 0;\n" +
                        "    margin: 0;\n" +
                        "    border: none;\n" +
                        "    box-shadow: none;\n" +
                        "    background-image: none;\n" +
                        "    transition: none;\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar trough {\n" +
                        "    border-radius: 99px;\n" +
                        "    background-color: rgba(128, 128, 128, 0.16);\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar slider {\n" +
                        "    min-width: 6px;\n" +
                        "    min-height: 24px;\n" +
                        "    padding: 0;\n" +
                        "    margin: 0;\n" +
                        "    border: none;\n" +
                        "    border-radius: 99px;\n" +
                        "    box-shadow: none;\n" +
                        "    background-image: none;\n" +
                        "    background-color: rgba(128, 128, 128, 0.55);\n" +
                        "    transition: none;\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar slider:hover,\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar slider:active {\n" +
                        "    border: none;\n" +
                        "    box-shadow: none;\n" +
                        "    background-image: none;\n" +
                        "    background-color: rgba(128, 128, 128, 0.80);\n" +
                        "}\n" +
                        "scrollbar.lingo-emoji-grid-vscrollbar button {\n" +
                        "    min-height: 0;\n" +
                        "    min-width: 0;\n" +
                        "    padding: 0;\n" +
                        "    margin: 0;\n" +
                        "    border: none;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover > contents {\n" +
                        "    background-color: #ffffff;\n" +
                        "    background-image: none;\n" +
                        "    color: #1e1e1e;\n" +
                        "    border: 1px solid rgba(0, 0, 0, 0.22);\n" +
                        "    box-shadow: 0 4px 14px rgba(0, 0, 0, 0.20);\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover > arrow {\n" +
                        "    background-color: #ffffff;\n" +
                        "    background-image: none;\n" +
                        "    border: 1px solid rgba(0, 0, 0, 0.22);\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover scrolledwindow,\n" +
                        "popover.lingo-emoji-popover scrolledwindow > viewport,\n" +
                        "popover.lingo-emoji-popover flowbox {\n" +
                        "    background-color: transparent;\n" +
                        "    background-image: none;\n" +
                        "    color: #1e1e1e;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover label {\n" +
                        "    color: #1e1e1e;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover label.dim-label {\n" +
                        "    color: #5c636a;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover separator {\n" +
                        "    background-color: rgba(0, 0, 0, 0.12);\n" +
                        "    background-image: none;\n" +
                        "    border: none;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover entry {\n" +
                        "    background-color: #f3f4f6;\n" +
                        "    background-image: none;\n" +
                        "    color: #1e1e1e;\n" +
                        "    caret-color: #1e1e1e;\n" +
                        "    border: 1px solid #c2c6cc;\n" +
                        "    border-radius: 6px;\n" +
                        "    box-shadow: none;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover entry:focus-within {\n" +
                        "    background-color: #ffffff;\n" +
                        "    border-color: #3584e4;\n" +
                        "    box-shadow: 0 0 0 1px rgba(53, 132, 228, 0.25);\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover entry text,\n" +
                        "popover.lingo-emoji-popover entry image {\n" +
                        "    color: #1e1e1e;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover entry placeholder {\n" +
                        "    color: #6b7280;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button {\n" +
                        "    background-color: transparent;\n" +
                        "    background-image: none;\n" +
                        "    color: #1e1e1e;\n" +
                        "    border: 1px solid transparent;\n" +
                        "    box-shadow: none;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button:hover {\n" +
                        "    background-color: #eaf1fa;\n" +
                        "    border-color: #c5daf2;\n" +
                        "    color: #143a66;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button:active,\n" +
                        "popover.lingo-emoji-popover button:checked {\n" +
                        "    background-color: #dce8f6;\n" +
                        "    border-color: #9bc0e8;\n" +
                        "    color: #143a66;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button.lingo-emoji-action-btn {\n" +
                        "    background-color: #f3f4f6;\n" +
                        "    border: 1px solid #c2c6cc;\n" +
                        "    color: #1e1e1e;\n" +
                        "    border-radius: 5px;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button.lingo-emoji-action-btn:hover {\n" +
                        "    background-color: #eaf1fa;\n" +
                        "    border-color: #7aa7d9;\n" +
                        "    color: #143a66;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover .lingo-emoji-tabs-bar {\n" +
                        "    background-color: #f5f6f8;\n" +
                        "    border-radius: 6px;\n" +
                        "    padding: 3px 4px;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button.lingo-emoji-tab-btn {\n" +
                        "    padding: 3px 8px;\n" +
                        "    border-radius: 5px;\n" +
                        "    color: #2a2e33;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button.lingo-emoji-tab-btn:checked {\n" +
                        "    background-color: #dce8f6;\n" +
                        "    border-color: #9bc0e8;\n" +
                        "    color: #143a66;\n" +
                        "    font-weight: bold;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button.lingo-emoji-cell-btn {\n" +
                        "    padding: 2px;\n" +
                        "    border-radius: 6px;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover button.lingo-emoji-cell-btn:hover {\n" +
                        "    background-color: #eaf1fa;\n" +
                        "    border-color: #c5daf2;\n" +
                        "}\n" +
                        "popover.lingo-emoji-popover flowboxchild:hover {\n" +
                        "    background-color: #eaf1fa;\n" +
                        "    border-radius: 6px;\n" +
                        "}\n"
                    );
                    StyleContext.add_provider_for_display(display, compact_sb_provider, STYLE_PROVIDER_PRIORITY_USER + 10);
                }
                settings.notify["ui-classic-3d"].connect(() => apply_classic_theme());
                settings.notify["ui-color-scheme"].connect(() => apply_color_scheme());
                Adw.StyleManager.get_default().notify["dark"].connect(() => {
                    apply_classic_theme();
                    apply_window_appearance();
                });
                settings.notify["buddy-list-font-family"].connect(() => apply_font_css());
                settings.notify["buddy-list-font-size"].connect(() => apply_font_css());
                settings.notify["chatbox-font-family"].connect(() => apply_font_css());
                settings.notify["chatbox-font-size"].connect(() => apply_font_css());
                settings.notify["chatbox-bubble-meta-font-size"].connect(() => apply_font_css());
                settings.notify["chatbox-zoom-percent"].connect(() => apply_font_css());
                settings.notify["chatbox-message-spacing"].connect(() => apply_font_css());
                settings.notify["buddy-list-bg-color"].connect(() => apply_window_appearance());
                settings.notify["buddy-list-opacity"].connect(() => apply_window_appearance());
                settings.notify["chatbox-bg-color"].connect(() => apply_window_appearance());
                settings.notify["chatbox-bg-image"].connect(() => apply_window_appearance());
                settings.notify["chatbox-bg-image-mode"].connect(() => apply_window_appearance());
                settings.notify["chatbox-opacity"].connect(() => apply_window_appearance());
                settings.notify["chatbox-input-bg-color"].connect(() => apply_window_appearance());
                settings.notify["chatbox-input-opacity"].connect(() => apply_window_appearance());
                settings.notify["chatbox-message-style"].connect(() => apply_window_appearance());
                apply_color_scheme();
                apply_font_css();
                stream_interactor.get_module(ConversationManager.IDENTITY).conversation_deactivated.connect((conv) => {
                    if (last_active_conversation != null && last_active_conversation.equals(conv)) {
                        last_active_conversation = null;
                    }
                });
                stream_interactor.account_removed.connect((acc) => {
                    if (last_active_conversation != null && last_active_conversation.account.equals(acc)) {
                        last_active_conversation = null;
                    }
                });
                stream_interactor.get_module(CounterpartInteractionManager.IDENTITY).received_attention.connect((conversation, from, body) => {
                    bool already_open = chat_windows.has_key(conversation);
                    open_conversation_window(conversation, true);
                    if (!already_open) {
                        MainWindowController? ctrl = chat_controllers[conversation];
                        if (ctrl != null) {
                            ctrl.notify_received_attention(conversation, body);
                        }
                    }
                });
            }
            bool force_show_buddy = false;
            if (first_activate) {
                string? force_env = Environment.get_variable("LINGO_FORCE_SHOW_BUDDY_LIST");
                if (force_env == "1") {
                    force_show_buddy = true;
                }
                Environment.unset_variable("LINGO_FORCE_SHOW_BUDDY_LIST");
            }
            if (first_activate && !force_show_buddy && settings.start_minimized_to_tray && settings.tray_icon && tray_icon_manager != null && tray_icon_manager.is_active) {
                buddy_list_window.set_visible(false);
                return;
            }
            buddy_list_window.present();
        });
    }

    public Gee.Collection<MainWindow> get_chat_windows() {
        return chat_windows.values;
    }

    public MainWindow? get_chat_window(Conversation conversation) {
        return chat_windows[conversation];
    }

    public MainWindow open_conversation_window(Conversation conversation, bool present = true, uint32 timestamp = 0) {
        if (config == null) {
            config = new Config(db);
        }
        if (chat_windows.has_key(conversation)) {
            MainWindow existing = chat_windows[conversation];
            last_active_chat_window = existing;
            last_active_conversation = conversation;
            if (present) {
                if (timestamp > 0) {
                    existing.present_with_time(timestamp);
                } else {
                    existing.present();
                }
                focus_chat_window_input(existing);
            }
            return existing;
        }

        MainWindowController ctrl = new MainWindowController(this, stream_interactor, db);
        MainWindow win = new MainWindow(this, stream_interactor, db, config);
        win.hide_on_close = false;
        LingoTheme.apply_window_class(win);
        if (settings.chatbox_message_style == "line_bubble") {
            win.add_css_class("lingo-bubble-mode");
        }
        if (has_valid_chatbox_bg_image()) {
            win.add_css_class("lingo-has-bg-image");
        }
        win.opacity = settings.chatbox_opacity.clamp(20, 100) / 100.0;
        ctrl.set_window(win);

        chat_windows[conversation] = win;
        chat_controllers[conversation] = ctrl;

        win.notify["is-active"].connect(() => {
            if (win.is_active) {
                last_active_chat_window = win;
                last_active_conversation = conversation;
            }
        });
        win.close_request.connect(() => {
            close_conversation_window(conversation, false);
            return false;
        });

        ctrl.select_conversation(conversation);
        last_active_chat_window = win;
        last_active_conversation = conversation;
        if (present) {
            if (timestamp > 0) {
                win.present_with_time(timestamp);
            } else {
                win.present();
            }
            focus_chat_window_input(win);
        }
        return win;
    }

    public void close_conversation_window(Conversation conversation, bool destroy_window = true) {
        if (!chat_windows.has_key(conversation)) return;
        MainWindow win = chat_windows[conversation];
        MainWindowController? ctrl = chat_controllers[conversation];
        chat_windows.unset(conversation);
        chat_controllers.unset(conversation);

        if (ctrl != null) {
            ctrl.cleanup();
        }
        if (last_active_chat_window == win) {
            last_active_chat_window = null;
            foreach (MainWindow remaining in chat_windows.values) {
                last_active_chat_window = remaining;
                break;
            }
        }
        if (destroy_window) {
            win.destroy();
        }
    }

    private void focus_chat_window_input(MainWindow win) {
        if (win.conversation_view != null && win.conversation_view.chat_input != null) {
            win.conversation_view.chat_input.do_focus();
            Idle.add_full(Priority.DEFAULT, () => {
                if (win.visible && chat_windows.values.contains(win) && win.conversation_view != null && win.conversation_view.chat_input != null) {
                    win.conversation_view.chat_input.do_focus();
                }
                return Source.REMOVE;
            });
        }
    }

    public void focus_conversation_input(Conversation? conversation) {
        if (conversation == null || !chat_windows.has_key(conversation)) return;
        focus_chat_window_input(chat_windows[conversation]);
    }

    public void jump_to_conversation_message(Conversation conversation, ContentItem content_item) {
        open_conversation_window(conversation, true);
        MainWindowController? ctrl = chat_controllers[conversation];
        if (ctrl != null) {
            ctrl.jump_to_message(content_item);
        }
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
                    open_conversation_window(conversation, true);
                } else {
                    AddChatDialog dialog = new AddChatDialog(stream_interactor, stream_interactor.get_accounts());
                    dialog.set_filter(jid);
                    dialog.set_transient_for(this.get_active_window() ?? (Gtk.Window) buddy_list_window);
                    dialog.added.connect((conversation) => {
                        open_conversation_window(conversation, true);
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

        SimpleAction restart_action = new SimpleAction("restart-profile", null);
        restart_action.activate.connect(request_restart);
        add_action(restart_action);

        SimpleAction quit_action = new SimpleAction("quit", null);
        quit_action.activate.connect(quit);
        add_action(quit_action);

        SimpleAction open_conversation_action = new SimpleAction("open-conversation", VariantType.INT32);
        open_conversation_action.activate.connect((variant) => {
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(variant.get_int32());
            if (conversation == null) return;
            MainWindow win = open_conversation_window(conversation, false);
            Util.present_window(win);
            focus_chat_window_input(win);
        });
        add_action(open_conversation_action);

        SimpleAction open_conversation_details_action = new SimpleAction("open-conversation-details", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.STRING}));
        open_conversation_details_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null) return;

            string stack_value = variant.get_child_value(1).get_string();
            Gtk.Window? parent_win = ((Gtk.Window?) chat_windows[conversation]) ?? this.get_active_window() ?? (Gtk.Window) buddy_list_window;

            var conversation_details = ConversationDetails.setup_dialog(conversation, stream_interactor, parent_win);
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
                open_conversation_window(conversation, true);
            });
            add_chat_dialog.present();
        });
        add_action(contacts_action);

        SimpleAction conference_action = new SimpleAction("add_conference", null);
        conference_action.activate.connect(() => {
            AddConferenceDialog add_conference_dialog = new AddConferenceDialog(stream_interactor);
            add_conference_dialog.set_transient_for(this.get_active_window() ?? (Gtk.Window) buddy_list_window);
            add_conference_dialog.present();
        });
        add_action(conference_action);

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

        SimpleAction quote_action = new SimpleAction("quote", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.INT32}));
        quote_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null || !chat_controllers.has_key(conversation)) return;
            int content_item_id = variant.get_child_value(1).get_int32();
            chat_controllers[conversation].quote_content_item(content_item_id);
        });
        add_action(quote_action);

        SimpleAction jump_to_conversation_message_action = new SimpleAction("jump-to-conversation-message", new VariantType.tuple(new VariantType[]{VariantType.INT32, VariantType.INT32}));
        jump_to_conversation_message_action.activate.connect((variant) => {
            int conversation_id = variant.get_child_value(0).get_int32();
            Conversation? conversation = stream_interactor.get_module(ConversationManager.IDENTITY).get_conversation_by_id(conversation_id);
            if (conversation == null) return;
            int item_id = variant.get_child_value(1).get_int32();
            ContentItem? content_item = stream_interactor.get_module(ContentItemStore.IDENTITY).get_item_by_id(conversation, item_id);
            if (content_item == null) return;
            jump_to_conversation_message(conversation, content_item);
        });
        add_action(jump_to_conversation_message_action);

        SimpleAction close_conversation_action = new SimpleAction("close-current-conversation", null);
        close_conversation_action.activate.connect(() => {
            MainWindow? active_win = this.get_active_window() as MainWindow;
            if (active_win != null && active_win.bound_conversation != null) {
                Conversation conv = active_win.bound_conversation;
                stream_interactor.get_module(ConversationManager.IDENTITY).close_conversation(conv);
                close_conversation_window(conv, true);
            }
        });
        add_action(close_conversation_action);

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

    private void apply_color_scheme() {
        string scheme = Dino.Entities.Settings.normalize_ui_color_scheme(settings.ui_color_scheme);
        Adw.StyleManager style_mgr = Adw.StyleManager.get_default();
        if (scheme == "dark") {
            style_mgr.color_scheme = Adw.ColorScheme.FORCE_DARK;
        } else if (scheme == "system") {
            style_mgr.color_scheme = Adw.ColorScheme.DEFAULT;
        } else {
            style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
        }
        apply_classic_theme();
        apply_window_appearance();
    }

    private void apply_classic_theme() {
        if (classic_theme_css_provider == null) return;
        if (settings.ui_classic_3d) {
            if (LingoTheme.is_dark_active()) {
                classic_theme_css_provider.load_from_resource("/im/dino/Dino/classic-3d-dark.css");
            } else {
                classic_theme_css_provider.load_from_resource("/im/dino/Dino/classic-3d.css");
            }
        } else {
            classic_theme_css_provider.load_from_string("");
        }
        if (buddy_list_window != null) LingoTheme.apply_window_class(buddy_list_window);
        foreach (MainWindow chat_win in chat_windows.values) {
            LingoTheme.apply_window_class(chat_win);
        }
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
        int zoom_pct = settings.chatbox_zoom_percent.clamp(50, 250);
        double zoom_scale = zoom_pct / 100.0;
        char fmt_buf[32];

        // Input box uses unscaled base chatbox font settings
        if (chat_family.length > 0 || chat_size >= 8) {
            css.append(".lingo-chat-window .dino-chatinput textview,\n");
            css.append(".lingo-chat-window .dino-chatinput textview text {\n");
            if (chat_family.length > 0) {
                css.append_printf("    font-family: \"%s\";\n", escape_css_string(chat_family));
            }
            if (chat_size >= 8) {
                css.append_printf("    font-size: %dpt;\n", chat_size.clamp(8, 32));
            }
            css.append("}\n");
        }

        // Conversation body scales relative to zoom_scale
        if (chat_family.length > 0 || chat_size >= 8 || zoom_pct != 100) {
            css.append(".lingo-chat-window .message-box:not(.lingo-unread-separator-row):not(.lingo-date-separator-row) label,\n");
            css.append(".lingo-chat-window .lingo-attention-banner label {\n");
            if (chat_family.length > 0) {
                css.append_printf("    font-family: \"%s\";\n", escape_css_string(chat_family));
            }
            if (chat_size >= 8) {
                double scaled_chat_pt = chat_size.clamp(8, 32) * zoom_scale;
                css.append_printf("    font-size: %spt;\n", scaled_chat_pt.format(fmt_buf, "%.2f"));
            } else if (zoom_pct != 100) {
                css.append_printf("    font-size: %sem;\n", zoom_scale.format(fmt_buf, "%.2f"));
            }
            css.append("}\n");
        }

        int spacing = settings.chatbox_message_spacing.clamp(0, 24);
        int scaled_spacing = ((int) Math.round(spacing * zoom_scale)).clamp(0, 48);
        css.append_printf(".lingo-chat-window .message-box.lingo-pidgin-inline {\n    margin-top: %dpx;\n    margin-bottom: %dpx;\n}\n", scaled_spacing, scaled_spacing);

        int bubble_meta_size = settings.chatbox_bubble_meta_font_size.clamp(6, 20);
        double scaled_meta_pt = bubble_meta_size * zoom_scale;
        css.append_printf(
            ".lingo-chat-window .message-box label.lingo-bubble-time,\n" +
            ".lingo-chat-window .message-box label.lingo-bubble-read,\n" +
            ".lingo-chat-window .message-box label.lingo-bubble-read-error,\n" +
            ".lingo-chat-window .message-box label.lingo-bubble-sender,\n" +
            ".lingo-chat-window label.lingo-bubble-time,\n" +
            ".lingo-chat-window label.lingo-bubble-read,\n" +
            ".lingo-chat-window label.lingo-bubble-read-error,\n" +
            ".lingo-chat-window label.lingo-bubble-sender {\n" +
            "    font-size: %spt;\n" +
            "}\n",
            scaled_meta_pt.format(fmt_buf, "%.2f")
        );

        double scaled_sep_em = 0.85 * zoom_scale;
        css.append_printf(
            ".lingo-chat-window .lingo-date-separator label,\n" +
            ".lingo-chat-window .dino-unread-line label {\n" +
            "    font-size: %sem;\n" +
            "}\n",
            scaled_sep_em.format(fmt_buf, "%.2f")
        );

        last_font_css = css.str;
        font_css_provider.load_from_string(css.str);
    }

    private string last_font_css = "";
    private string last_appearance_css = "";

    public string get_font_css_for_test() {
        return last_font_css;
    }

    public string get_appearance_css_for_test() {
        return last_appearance_css;
    }

    private bool has_valid_chatbox_bg_image() {
        string p = settings.chatbox_bg_image.strip();
        return p.length > 0 && FileUtils.test(p, FileTest.IS_REGULAR);
    }

    private void apply_window_appearance() {
        if (buddy_list_window != null) {
            buddy_list_window.opacity = settings.buddy_list_opacity.clamp(20, 100) / 100.0;
        }
        double chat_opacity = settings.chatbox_opacity.clamp(20, 100) / 100.0;
        foreach (MainWindow chat_win in chat_windows.values) {
            chat_win.opacity = chat_opacity;
        }
        if (appearance_css_provider == null) return;

        var css = new StringBuilder();

        string buddy_bg = settings.buddy_list_bg_color.strip();
        if (buddy_bg.length > 0) {
            Gdk.RGBA rgba = Gdk.RGBA();
            if (rgba.parse(buddy_bg)) {
                string hex = CustomPopupNotifier.format_rgba_hex(rgba);
                double lum = 0.299 * rgba.red + 0.587 * rgba.green + 0.114 * rgba.blue;
                bool dark = lum < 0.55;
                string fg = dark ? "#f0f3f7" : "#000000";
                string muted = dark ? "rgba(240, 243, 247, 0.72)" : "#666666";
                string hover_bg = dark ? "rgba(255, 255, 255, 0.10)" : "rgba(0, 0, 0, 0.06)";
                string sel_bg = dark ? "rgba(96, 158, 224, 0.35)" : "rgba(74, 134, 198, 0.25)";

                css.append_printf(
                    "window.lingo-buddy-list scrolledwindow,\n" +
                    "window.lingo-buddy-list scrolledwindow > viewport,\n" +
                    "window.lingo-buddy-list list,\n" +
                    "window.lingo-buddy-list .lingo-buddy-listbox {\n" +
                    "    background-color: %s;\n" +
                    "    background-image: none;\n" +
                    "    color: %s;\n" +
                    "}\n" +
                    "window.lingo-buddy-list expander > title,\n" +
                    "window.lingo-buddy-list expander > title > label,\n" +
                    "window.lingo-buddy-list .lingo-buddy-row label:not(.lingo-unread-pill) {\n" +
                    "    color: %s;\n" +
                    "}\n" +
                    "window.lingo-buddy-list .lingo-buddy-row .dim-label,\n" +
                    "window.lingo-buddy-list .lingo-buddy-row .caption {\n" +
                    "    color: %s;\n" +
                    "    opacity: 1;\n" +
                    "}\n" +
                    "window.lingo-buddy-list .lingo-buddy-row:hover {\n" +
                    "    background-color: %s;\n" +
                    "    background-image: none;\n" +
                    "}\n" +
                    "window.lingo-buddy-list .lingo-buddy-row:selected {\n" +
                    "    background-color: %s;\n" +
                    "    background-image: none;\n" +
                    "}\n" +
                    "window.lingo-buddy-list .lingo-buddy-row:selected label:not(.lingo-unread-pill) {\n" +
                    "    color: %s;\n" +
                    "}\n",
                    hex, fg, fg, muted, hover_bg, sel_bg, fg
                );
            }
        }

        bool bubble_mode = (settings.chatbox_message_style == "line_bubble");
        bool has_bg_img = has_valid_chatbox_bg_image();
        foreach (MainWindow w in chat_windows.values) {
            if (bubble_mode) {
                w.add_css_class("lingo-bubble-mode");
            } else {
                w.remove_css_class("lingo-bubble-mode");
            }
            if (has_bg_img) {
                w.add_css_class("lingo-has-bg-image");
            } else {
                w.remove_css_class("lingo-has-bg-image");
            }
        }

        bool dark_mode = LingoTheme.is_dark_active();
        string default_bubble_bg = dark_mode ? "#1c222b" : "#d8e4f0";
        string classic_chrome_bg = dark_mode ? "#25282e" : "#d8d8d8";

        string chat_bg = settings.chatbox_bg_color.strip();
        if (has_bg_img) {
            string bg_path = settings.chatbox_bg_image.strip();
            string bg_uri = File.new_for_path(bg_path).get_uri();
            string bg_mode = Dino.Entities.Settings.normalize_chatbox_bg_image_mode(settings.chatbox_bg_image_mode);
            string size_rule = "cover";
            string repeat_rule = "no-repeat";
            if (bg_mode == "contain") {
                size_rule = "contain";
                repeat_rule = "no-repeat";
            } else if (bg_mode == "repeat") {
                size_rule = "auto";
                repeat_rule = "repeat";
            }
            string fallback_bg = "";
            if (chat_bg.length > 0) {
                Gdk.RGBA fb_rgba = Gdk.RGBA();
                if (fb_rgba.parse(chat_bg)) {
                    fallback_bg = @"    background-color: $(CustomPopupNotifier.format_rgba_hex(fb_rgba));\n";
                }
            } else if (bubble_mode) {
                fallback_bg = @"    background-color: $default_bubble_bg;\n";
            }
            css.append_printf(
                "window.lingo-chat-window.lingo-has-bg-image .lingo-conversation-area {\n" +
                "%s" +
                "    background-image: url(\"%s\");\n" +
                "    background-position: center;\n" +
                "    background-size: %s;\n" +
                "    background-repeat: %s;\n" +
                "}\n" +
                "window.lingo-chat-window.lingo-has-bg-image .lingo-conversation-area scrolledwindow,\n" +
                "window.lingo-chat-window.lingo-has-bg-image .lingo-conversation-area scrolledwindow > viewport {\n" +
                "    background-color: transparent;\n" +
                "    background-image: none;\n" +
                "}\n",
                fallback_bg, escape_css_string(bg_uri), size_rule, repeat_rule
            );
            if (chat_bg.length > 0) {
                Gdk.RGBA rgba = Gdk.RGBA();
                if (rgba.parse(chat_bg)) {
                    double lum = 0.299 * rgba.red + 0.587 * rgba.green + 0.114 * rgba.blue;
                    string fg = (lum < 0.55) ? "#f0f3f7" : "#1c1e21";
                    css.append_printf(
                        "window.lingo-chat-window:not(.lingo-bubble-mode) .lingo-conversation-area .message-box:not(.lingo-unread-separator-row) label {\n" +
                        "    color: %s;\n" +
                        "}\n",
                        fg
                    );
                }
            }
        } else if (chat_bg.length > 0) {
            Gdk.RGBA rgba = Gdk.RGBA();
            if (rgba.parse(chat_bg)) {
                string hex = CustomPopupNotifier.format_rgba_hex(rgba);
                double lum = 0.299 * rgba.red + 0.587 * rgba.green + 0.114 * rgba.blue;
                bool dark = lum < 0.55;
                string fg = dark ? "#f0f3f7" : "#1c1e21";
                string meta_fg = dark ? "rgba(220, 226, 234, 0.88)" : "rgba(82, 92, 104, 0.92)";

                css.append_printf(
                    "window.lingo-chat-window .lingo-conversation-area,\n" +
                    "window.lingo-chat-window .lingo-conversation-area scrolledwindow,\n" +
                    "window.lingo-chat-window .lingo-conversation-area scrolledwindow > viewport {\n" +
                    "    background-color: %s;\n" +
                    "    background-image: none;\n" +
                    "    color: %s;\n" +
                    "}\n" +
                    "window.lingo-chat-window:not(.lingo-bubble-mode) .lingo-conversation-area .message-box:not(.lingo-unread-separator-row) label {\n" +
                    "    color: %s;\n" +
                    "}\n" +
                    "window.lingo-chat-window.lingo-bubble-mode .lingo-bubble-time,\n" +
                    "window.lingo-chat-window.lingo-bubble-mode .lingo-bubble-read,\n" +
                    "window.lingo-chat-window.lingo-bubble-mode .lingo-bubble-sender {\n" +
                    "    color: %s;\n" +
                    "}\n",
                    hex, fg, fg, meta_fg
                );
            }
        } else if (bubble_mode) {
            css.append_printf(
                "window.lingo-chat-window.lingo-bubble-mode .lingo-conversation-area,\n" +
                "window.lingo-chat-window.lingo-bubble-mode .lingo-conversation-area scrolledwindow,\n" +
                "window.lingo-chat-window.lingo-bubble-mode .lingo-conversation-area scrolledwindow > viewport {\n" +
                "    background-color: %s;\n" +
                "    background-image: none;\n" +
                "}\n",
                default_bubble_bg
            );
        }

        css.append_printf(
            "window.lingo-chat-window .dino-conversation,\n" +
            "window.lingo-chat-window .dino-chatinput {\n" +
            "    background-color: @window_bg_color;\n" +
            "    background-image: none;\n" +
            "}\n" +
            "window.lingo-classic-3d.lingo-chat-window .dino-conversation,\n" +
            "window.lingo-classic-3d.lingo-chat-window .dino-chatinput {\n" +
            "    background-color: %s;\n" +
            "    background-image: none;\n" +
            "}\n",
            classic_chrome_bg
        );

        string input_bg = settings.chatbox_input_bg_color.strip();
        int input_op = settings.chatbox_input_opacity.clamp(20, 100);
        if (input_bg.length > 0 || input_op < 100) {
            Gdk.RGBA in_rgba = Gdk.RGBA();
            if (input_bg.length == 0 || !in_rgba.parse(input_bg)) {
                in_rgba.parse(dark_mode ? "#1d2025" : "#ffffff");
            }
            int r = ((int) Math.round(in_rgba.red * 255.0)).clamp(0, 255);
            int g = ((int) Math.round(in_rgba.green * 255.0)).clamp(0, 255);
            int b = ((int) Math.round(in_rgba.blue * 255.0)).clamp(0, 255);
            double alpha = input_op / 100.0;
            char alpha_buf[32];
            string alpha_str = alpha.format(alpha_buf, "%.2f");
            double base_lum = dark_mode ? 0.15 : 0.85;
            double eff_r = in_rgba.red * alpha + base_lum * (1.0 - alpha);
            double eff_g = in_rgba.green * alpha + base_lum * (1.0 - alpha);
            double eff_b = in_rgba.blue * alpha + base_lum * (1.0 - alpha);
            double lum = 0.299 * eff_r + 0.587 * eff_g + 0.114 * eff_b;
            string in_fg = (lum < 0.55) ? "#f0f3f7" : "#1c1e21";

            css.append_printf(
                "window.lingo-chat-window .dino-chatinput frame {\n" +
                "    background-color: rgba(%d, %d, %d, %s);\n" +
                "    background-image: none;\n" +
                "}\n" +
                "window.lingo-chat-window .dino-chatinput frame scrolledwindow,\n" +
                "window.lingo-chat-window .dino-chatinput frame scrolledwindow > viewport,\n" +
                "window.lingo-chat-window .dino-chatinput textview,\n" +
                "window.lingo-chat-window .dino-chatinput textview text {\n" +
                "    background-color: transparent;\n" +
                "    background-image: none;\n" +
                "    color: %s;\n" +
                "    caret-color: %s;\n" +
                "}\n",
                r, g, b, alpha_str, in_fg, in_fg
            );
        }

        last_appearance_css = css.str;
        appearance_css_provider.load_from_string(css.str);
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

    private delegate void WindowFocusCallback();

    private void present_and_focus_window(Gtk.Window win, uint32 timestamp, owned WindowFocusCallback on_focus) {
        if (timestamp > 0) {
            win.present_with_time(timestamp);
        } else {
            win.present();
        }
        GlobalHotkeyManager.activate_window(win, timestamp);
        on_focus();

        Idle.add_full(Priority.DEFAULT, () => {
            if (win.visible) {
                GlobalHotkeyManager.activate_window(win, timestamp);
                on_focus();
            }
            return Source.REMOVE;
        });

        ulong active_sig_id = 0;
        uint cleanup_timeout_id = 0;
        bool active_handled = false;
        active_sig_id = win.notify["is-active"].connect(() => {
            if (active_handled || !win.is_active) return;
            active_handled = true;
            if (win.visible) {
                on_focus();
            }
            if (cleanup_timeout_id != 0) {
                uint tid = cleanup_timeout_id;
                cleanup_timeout_id = 0;
                Source.remove(tid);
            }
            if (active_sig_id != 0) {
                ulong sid = active_sig_id;
                active_sig_id = 0;
                if (SignalHandler.is_connected(win, sid)) {
                    win.disconnect(sid);
                }
            }
        });
        cleanup_timeout_id = Timeout.add(300, () => {
            cleanup_timeout_id = 0;
            active_handled = true;
            if (active_sig_id != 0) {
                ulong sid = active_sig_id;
                active_sig_id = 0;
                if (SignalHandler.is_connected(win, sid)) {
                    win.disconnect(sid);
                }
            }
            return Source.REMOVE;
        });
    }

    public void toggle_chatbox_window(uint32 timestamp = 0) {
        if (last_active_chat_window != null && !chat_windows.values.contains(last_active_chat_window)) {
            last_active_chat_window = null;
        }
        foreach (MainWindow win in chat_windows.values) {
            if (GlobalHotkeyManager.is_window_active(win)) {
                last_active_chat_window = win;
                win.set_visible(false);
                return;
            }
        }
        if (last_active_chat_window == null && chat_windows.size > 0) {
            foreach (MainWindow win in chat_windows.values) {
                last_active_chat_window = win;
                break;
            }
        }
        if (last_active_chat_window == null) {
            Conversation? target = last_active_conversation;
            if (target == null) {
                Gee.List<Conversation> active_convs = stream_interactor.get_module(ConversationManager.IDENTITY).get_active_conversations();
                foreach (Conversation conv in active_convs) {
                    if (target == null) {
                        target = conv;
                    } else if (conv.last_active != null && (target.last_active == null || conv.last_active.compare(target.last_active) > 0)) {
                        target = conv;
                    }
                }
            }
            if (target != null) {
                MainWindow opened = open_conversation_window(target, true, timestamp);
                present_and_focus_window(opened, timestamp, () => {
                    if (opened.visible && chat_windows.values.contains(opened)) {
                        focus_chat_window_input(opened);
                    }
                });
                return;
            }
            if (buddy_list_window != null) {
                present_and_focus_window(buddy_list_window, timestamp, () => {
                    if (buddy_list_window != null && buddy_list_window.visible) {
                        buddy_list_window.focus_buddy_list();
                    }
                });
            }
            return;
        }
        MainWindow target_win = last_active_chat_window;
        present_and_focus_window(target_win, timestamp, () => {
            if (target_win.visible && chat_windows.values.contains(target_win)) {
                focus_chat_window_input(target_win);
            }
        });
    }

    public void toggle_buddy_list_window(uint32 timestamp = 0) {
        if (buddy_list_window == null) return;
        if (GlobalHotkeyManager.is_window_active(buddy_list_window)) {
            buddy_list_window.set_visible(false);
        } else {
            present_and_focus_window(buddy_list_window, timestamp, () => {
                if (buddy_list_window != null && buddy_list_window.visible) {
                    buddy_list_window.focus_buddy_list();
                }
            });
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

    private Ui.PreferencesWindow get_or_create_preferences_window() {
        if (preferences_window == null) {
            preferences_window = new Ui.PreferencesWindow();
            string? active_profile = Dino.get_profile();
            preferences_window.title = (active_profile != null && active_profile.length > 0)
                ? @"Lingo ($active_profile) - 偏好設定"
                : "Lingo - 偏好設定";
            LingoTheme.apply_window_class(preferences_window);
            preferences_window.model.populate(db, stream_interactor);
            preferences_window.close_request.connect(() => {
                preferences_window = null;
                return false;
            });
        }
        return preferences_window;
    }

    public void show_accounts_preferences_window() {
        Ui.PreferencesWindow dialog = get_or_create_preferences_window();
        dialog.set_visible_page_name("accounts");
        dialog.present();
    }

    public void show_general_preferences_window() {
        Ui.PreferencesWindow dialog = get_or_create_preferences_window();
        dialog.set_visible_page_name("general");
        dialog.present();
    }

    private void show_preferences_window() {
        Ui.PreferencesWindow dialog = get_or_create_preferences_window();
        dialog.present();
    }

    private void show_preferences_account_window(Account account) {
        Ui.PreferencesWindow dialog = get_or_create_preferences_window();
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
        Gtk.Window? parent_win = this.get_active_window() ?? (Gtk.Window) buddy_list_window;
        Dialog dialog = new Dialog.with_buttons(_("Join Channel"), parent_win, Gtk.DialogFlags.MODAL | Gtk.DialogFlags.USE_HEADER_BAR, _("Join"), ResponseType.OK, _("Cancel"), ResponseType.CANCEL);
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

