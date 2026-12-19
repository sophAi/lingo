using Gee;
using Gdk;
using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public class MainWindow : Adw.ApplicationWindow {

    public signal void conversation_selected(Conversation conversation);

    public new string? title { get; set; }
    public string? subtitle { get; set; }

    public WelcomePlaceholder welcome_placeholder = new WelcomePlaceholder();
    public NoAccountsPlaceholder accounts_placeholder = new NoAccountsPlaceholder();
    public ConversationView conversation_view;
    public ConversationSelector conversation_selector;
    public ConversationTitlebar conversation_titlebar;
    public Widget conversation_list_titlebar;
    public Box box = new Box(Orientation.VERTICAL, 0) { orientation=Orientation.VERTICAL };
    private Adw.Leaflet leaflet;
    public Box left_box;
    public Box right_box;
    public Adw.Flap search_flap;
    public GlobalSearch global_search;
    private Stack stack = new Stack();
    private Stack left_stack;
    private Stack right_stack;

    private StreamInteractor stream_interactor;
    private Database db;
    private Config config;
    private Box tab_strip = new Box(Orientation.HORIZONTAL, 4);
    private ScrolledWindow tab_scrolled = new ScrolledWindow();
    private Conversation? active_tab_conversation = null;
    private HashSet<Conversation> attention_tabs = new HashSet<Conversation>(Conversation.hash_func, Conversation.equals_func);

    class construct {
        var shortcut = new Shortcut(new KeyvalTrigger(Key.F, ModifierType.CONTROL_MASK), new CallbackAction((widget, args) => {
            ((MainWindow) widget).search_flap.reveal_flap = true;
            return false;
        }));
        add_shortcut(shortcut);
    }

    public MainWindow(Application application, StreamInteractor stream_interactor, Database db, Config config) {
        Object(application : application);
        this.stream_interactor = stream_interactor;
        this.db = db;
        this.config = config;

        string? active_profile = Dino.get_profile();
        this.title = (active_profile != null && active_profile.length > 0) ? @"Lingo ($active_profile) - Chat" : "Lingo - Chat";
        this.default_width = 600;
        this.default_height = 480;

        this.add_css_class("dino-main");
        this.add_css_class("lingo-chat-window");

        ((Widget)this).realize.connect(restore_window_size);

        setup_unified();
        setup_headerbar();
        setup_tabs();
        setup_stack();
    }

    private void setup_unified() {
        Builder builder = new Builder.from_resource("/im/dino/Dino/unified_main_content.ui");
        leaflet = (Adw.Leaflet) builder.get_object("leaflet");
        box.append(leaflet);
        left_box = (Box) builder.get_object("left_box");
        left_box.visible = false;
        right_box = (Box) builder.get_object("right_box");
        left_stack = (Stack) builder.get_object("left_stack");
        right_stack = (Stack) builder.get_object("right_stack");
        conversation_view = (ConversationView) builder.get_object("conversation_view");
        search_flap = (Adw.Flap) builder.get_object("search_flap");
        conversation_selector = ((ConversationSelector) builder.get_object("conversation_list")).init(stream_interactor);
        conversation_selector.conversation_selected.connect_after(() => leaflet.navigate(Adw.NavigationDirection.FORWARD));

        Adw.Bin search_frame = (Adw.Bin) builder.get_object("search_frame");
        global_search = new GlobalSearch(stream_interactor);
        search_frame.set_child(global_search.get_widget());
    }

    private void setup_headerbar() {
        conversation_list_titlebar = get_conversation_list_titlebar(stream_interactor);
        conversation_titlebar = new ConversationTitlebar();
        conversation_titlebar.header_bar.show_start_title_buttons = true;
        conversation_titlebar.header_bar.show_end_title_buttons = true;
        conversation_titlebar.back_button_visible = false;
        left_box.prepend(conversation_list_titlebar);
        right_box.prepend(conversation_titlebar.get_widget());
    }

    private void setup_tabs() {
        tab_scrolled.vscrollbar_policy = PolicyType.NEVER;
        tab_scrolled.hscrollbar_policy = PolicyType.AUTOMATIC;
        tab_scrolled.hexpand = true;
        tab_scrolled.add_css_class("lingo-chat-tabs");
        tab_strip.margin_start = 6;
        tab_strip.margin_end = 6;
        tab_strip.margin_top = 3;
        tab_strip.margin_bottom = 3;
        tab_scrolled.set_child(tab_strip);
        right_box.insert_child_after(tab_scrolled, conversation_titlebar.get_widget());

        stream_interactor.get_module(ConversationManager.IDENTITY).conversation_activated.connect(() => rebuild_tabs());
        stream_interactor.get_module(ConversationManager.IDENTITY).conversation_deactivated.connect(() => rebuild_tabs());
        stream_interactor.get_module(RosterManager.IDENTITY).updated_roster_item.connect(() => rebuild_tabs());
        stream_interactor.get_module(PresenceManager.IDENTITY).show_received.connect(() => rebuild_tabs());
        stream_interactor.get_module(PresenceManager.IDENTITY).received_offline_presence.connect(() => rebuild_tabs());
        stream_interactor.get_module(ContentItemStore.IDENTITY).new_item.connect(() => rebuild_tabs());
        Dino.Application? app_inst = GLib.Application.get_default() as Dino.Application;
        if (app_inst != null && app_inst.settings != null) {
            app_inst.settings.notify["ui-classic-3d"].connect(() => rebuild_tabs());
        }
        MaintenanceManager? mm = stream_interactor.get_module(MaintenanceManager.IDENTITY);
        if (mm != null) {
            mm.history_cleaned.connect(() => rebuild_tabs());
            mm.history_restored.connect(() => rebuild_tabs());
        }
        MessageRetraction? mr = stream_interactor.get_module(MessageRetraction.IDENTITY);
        if (mr != null) {
            mr.item_retracted.connect(() => rebuild_tabs());
        }
        rebuild_tabs();
    }

    public void set_active_tab(Conversation? conv) {
        this.active_tab_conversation = conv;
        rebuild_tabs();
    }

    public void trigger_attention_alert(Conversation conv) {
        attention_tabs.add(conv);
        rebuild_tabs();
        Timeout.add_seconds(4, () => {
            attention_tabs.remove(conv);
            rebuild_tabs();
            return false;
        });
    }

    public void rebuild_tabs() {
        Widget? child = tab_strip.get_first_child();
        while (child != null) {
            Widget? next = child.get_next_sibling();
            tab_strip.remove(child);
            child = next;
        }

        Gee.List<Conversation> active_convs = stream_interactor.get_module(ConversationManager.IDENTITY).get_active_conversations();
        tab_scrolled.visible = active_convs.size > 0;

        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);

        foreach (Conversation conv in active_convs) {
            bool is_active = (active_tab_conversation != null && conv.equals(active_tab_conversation));
            var tab_box = new Box(Orientation.HORIZONTAL, 2);
            tab_box.add_css_class("lingo-chat-tab");
            if (is_active) {
                tab_box.add_css_class("lingo-chat-tab-active");
            }
            if (attention_tabs.contains(conv)) {
                tab_box.add_css_class("lingo-chat-tab-attention");
            }

            var tab_icon = new Image();
            if (conv.type_ == Conversation.Type.GROUPCHAT) {
                LingoTheme.apply_pidgin_icon(tab_icon, "status", "chat", "dino-status-chat", 14);
            } else {
                LingoTheme.apply_presence_icon(tab_icon, pm.get_last_show(conv.counterpart.bare_jid, conv.account), 14);
            }
            string name = Util.get_conversation_display_name(stream_interactor, conv);
            int unread = is_active ? 0 : ci.get_num_unread(conv);
            if (unread > 0) {
                name = @"$name ($unread)";
            }

            var select_btn = new Button();
            select_btn.has_frame = false;
            var btn_content = new Box(Orientation.HORIZONTAL, 4);
            btn_content.append(tab_icon);
            btn_content.append(new Label(name) { ellipsize = Pango.EllipsizeMode.END, max_width_chars = 18 });
            select_btn.set_child(btn_content);
            select_btn.clicked.connect(() => {
                conversation_selected(conv);
            });

            var close_btn = new Button.from_icon_name("window-close-symbolic");
            close_btn.has_frame = false;
            close_btn.add_css_class("lingo-tab-close");
            close_btn.tooltip_text = _("Close conversation");
            close_btn.clicked.connect(() => {
                stream_interactor.get_module(ConversationManager.IDENTITY).close_conversation(conv);
            });

            tab_box.append(select_btn);
            tab_box.append(close_btn);
            tab_strip.append(tab_box);
        }
    }

    private void setup_stack() {
        stack.add_named(box, "main");
        stack.add_named(welcome_placeholder, "welcome_placeholder");
        stack.add_named(accounts_placeholder, "accounts_placeholder");
        set_content(stack);
    }

    public enum StackState {
        CLEAN_START,
        NO_ACTIVE_ACCOUNTS,
        NO_ACTIVE_CONVERSATIONS,
        CONVERSATION
    }

    public void set_stack_state(StackState stack_state) {
        if (stack_state == StackState.CONVERSATION) {
            left_stack.set_visible_child_name("content");
            right_stack.set_visible_child_name("content");

            stack.set_visible_child_name("main");
        } else if (stack_state == StackState.CLEAN_START || stack_state == StackState.NO_ACTIVE_ACCOUNTS) {
            if (stack_state == StackState.CLEAN_START) {
                stack.set_visible_child_name("welcome_placeholder");
            } else if (stack_state == StackState.NO_ACTIVE_ACCOUNTS) {
                stack.set_visible_child_name("accounts_placeholder");
            }
        } else if (stack_state == StackState.NO_ACTIVE_CONVERSATIONS) {
            stack.set_visible_child_name("main");
            left_stack.set_visible_child_name("placeholder");
            right_stack.set_visible_child_name("placeholder");
        }
    }

    public void loop_conversations(bool backwards) {
        conversation_selector.loop_conversations(backwards);
    }

    public void restore_window_size() {
        Gdk.Display? display = Gdk.Display.get_default();
        if (display != null) {
            Gdk.Surface? surface = get_surface();
            Gdk.Monitor? monitor = display.get_monitor_at_surface(surface);

            if (monitor != null &&
                    config.window_width <= monitor.geometry.width &&
                    config.window_height <= monitor.geometry.height) {
                set_default_size(config.window_width, config.window_height);
            }
        }
        if (config.window_maximize) {
            maximize();
        }

        ((Widget)this).unrealize.connect(() => {
            save_window_size();
            config.window_maximize = this.maximized;
        });
    }

    public void save_window_size() {
        if (this.maximized) return;

        Gdk.Display? display = get_display();
        Gdk.Surface? surface = get_surface();
        if (display != null && surface != null) {
            Gdk.Monitor monitor = display.get_monitor_at_surface(surface);

            // Only store if the values have changed and are reasonable-looking.
            if (config.window_width != default_width && default_width > 0 && default_width <= monitor.geometry.width) {
                config.window_width = default_width;
            }
            if (config.window_height != default_height && default_height > 0 && default_height <= monitor.geometry.height) {
                config.window_height = default_height;
            }
        }
    }
}

public class WelcomePlaceholder : MainWindowPlaceholder {
    public WelcomePlaceholder() {
        status_page.title = _("Welcome to Dino!");
        status_page.description = _("Sign in or create an account to get started.");
        primary_button.label = _("Set up account");
        primary_button.visible = true;
    }
}

public class NoAccountsPlaceholder : MainWindowPlaceholder {
    public NoAccountsPlaceholder() {
        status_page.title = _("No active accounts");
        primary_button.label = _("Manage accounts");
        primary_button.visible = true;
    }
}

[GtkTemplate (ui = "/im/dino/Dino/unified_window_placeholder.ui")]
public class MainWindowPlaceholder : Box {
    [GtkChild] public unowned Adw.StatusPage status_page;
    [GtkChild] public unowned Button primary_button;
    [GtkChild] public unowned Button secondary_button;
}

}
