using Gee;
using Gtk;
using Pango;
using Xmpp;

using Dino.Entities;

namespace Dino.Ui {

public class BuddyListWindow : Adw.ApplicationWindow {
    public signal void buddy_activated(Conversation conversation);

    private Application app;
    private StreamInteractor stream_interactor;
    private Database db;

    private Stack content_stack = new Stack();
    private Expander buddies_expander;
    private ListBox buddies_list_box = new ListBox();
    private Expander conferences_expander;
    private ListBox conferences_list_box = new ListBox();

    private DropDown status_dropdown;
    private Entry status_entry = new Entry();
    private Button self_avatar_button = new Button() { has_frame = false, valign = Align.CENTER };
    private AvatarPicture self_avatar = new AvatarPicture() { width_request = 32, height_request = 32 };
    private bool updating_status_ui = false;
    private uint rebuild_idle_id = 0;

    private Gee.List<ulong> signal_ids = new ArrayList<ulong>();

    private class BuddyEntry {
        public Account account;
        public Jid bare_jid;
        public string display_name;
        public string? show;
        public string? status_msg;
        public int unread;
        public int tier;
    }

    private class BuddyRow : ListBoxRow {
        public Account account;
        public Jid bare_jid;
        public Conversation? group_conversation;

        public BuddyRow.for_buddy(Account account, Jid bare_jid) {
            this.account = account;
            this.bare_jid = bare_jid;
        }

        public BuddyRow.for_groupchat(Conversation conv) {
            this.account = conv.account;
            this.bare_jid = conv.counterpart;
            this.group_conversation = conv;
        }
    }

    public BuddyListWindow(Application app, StreamInteractor stream_interactor, Database db) {
        Object(application: app);
        this.app = app;
        this.stream_interactor = stream_interactor;
        this.db = db;

        this.default_width = 330;
        this.default_height = 480;
        this.add_css_class("lingo-buddy-list");
        update_window_title();

        var root_box = new Box(Orientation.VERTICAL, 0);

        Adw.HeaderBar header_bar = get_conversation_list_titlebar(stream_interactor);
        header_bar.show_end_title_buttons = true;
        header_bar.show_start_title_buttons = true;
        root_box.append(header_bar);

        // Welcome page (no accounts)
        var welcome_page = new Adw.StatusPage();
        welcome_page.icon_name = Application.get_app_icon_name();
        welcome_page.title = "Lingo XMPP";
        welcome_page.description = _("Add an XMPP account (e.g. chatterboxtown.us) to start chatting.");
        var add_acct_btn = new Button.with_label(_("Add Account"));
        add_acct_btn.add_css_class("suggested-action");
        add_acct_btn.add_css_class("pill");
        add_acct_btn.halign = Align.CENTER;
        add_acct_btn.clicked.connect(() => {
            var dialog = new ManageAccounts.AddAccountDialog(stream_interactor, db);
            dialog.set_transient_for(this);
            dialog.present();
        });
        welcome_page.set_child(add_acct_btn);
        content_stack.add_named(welcome_page, "welcome");

        // Buddy list page
        var buddies_page = new Box(Orientation.VERTICAL, 0);

        var scrolled = new ScrolledWindow();
        scrolled.hscrollbar_policy = PolicyType.NEVER;
        scrolled.vexpand = true;

        var list_container = new Box(Orientation.VERTICAL, 4);
        list_container.margin_top = 4;
        list_container.margin_bottom = 4;

        var buddies_lbl = new Label(null) { xalign = 0 };
        buddies_lbl.set_markup("<b>Buddies</b>");
        buddies_expander = new Expander(null);
        buddies_expander.label_widget = buddies_lbl;
        buddies_expander.expanded = true;
        buddies_expander.margin_start = 4;
        buddies_expander.margin_end = 4;

        buddies_list_box.selection_mode = SelectionMode.SINGLE;
        buddies_list_box.activate_on_single_click = false;
        buddies_list_box.add_css_class("lingo-buddy-listbox");
        buddies_list_box.row_activated.connect(on_buddy_row_activated);
        buddies_expander.set_child(buddies_list_box);
        list_container.append(buddies_expander);

        var conf_lbl = new Label(null) { xalign = 0 };
        conf_lbl.set_markup("<b>Conferences</b>");
        conferences_expander = new Expander(null);
        conferences_expander.label_widget = conf_lbl;
        conferences_expander.expanded = true;
        conferences_expander.visible = false;
        conferences_expander.margin_start = 4;
        conferences_expander.margin_end = 4;

        conferences_list_box.selection_mode = SelectionMode.SINGLE;
        conferences_list_box.activate_on_single_click = false;
        conferences_list_box.add_css_class("lingo-buddy-listbox");
        conferences_list_box.row_activated.connect(on_conference_row_activated);
        conferences_expander.set_child(conferences_list_box);
        list_container.append(conferences_expander);

        scrolled.set_child(list_container);
        buddies_page.append(scrolled);

        // Bottom status bar (Pidgin style)
        buddies_page.append(new Separator(Orientation.HORIZONTAL));
        var status_box = new Box(Orientation.VERTICAL, 6);
        status_box.add_css_class("lingo-status-box");

        var top_status_row = new Box(Orientation.HORIZONTAL, 8);
        var statuses = new StringList({
            "上線 (Available)",
            "離開 (Away)",
            "忙碌 (DND)",
            "長期離開 (XA)",
            "離線 (Offline)"
        });
        status_dropdown = new DropDown(statuses, null);
        status_dropdown.hexpand = true;
        configure_status_dropdown_factory();
        status_dropdown.notify["selected"].connect(() => {
            if (!updating_status_ui) {
                apply_own_presence();
            }
        });
        top_status_row.append(status_dropdown);
        self_avatar_button.add_css_class("lingo-avatar-flat");
        self_avatar_button.set_child(self_avatar);
        self_avatar_button.tooltip_text = "點選更換或儲存我的頭像";
        self_avatar_button.set_cursor_from_name("pointer");
        self_avatar_button.clicked.connect(show_self_avatar_menu);
        top_status_row.append(self_avatar_button);
        status_box.append(top_status_row);

        status_entry.placeholder_text = "輸入狀態訊息…";
        status_entry.hexpand = true;
        status_entry.activate.connect(() => {
            apply_own_presence();
        });
        status_box.append(status_entry);

        buddies_page.append(status_box);
        content_stack.add_named(buddies_page, "buddies");
        content_stack.vexpand = true;

        root_box.append(content_stack);
        this.set_content(root_box);

        connect_signals();
        refresh_stack();
        update_window_title();
        refresh_self_avatar();
        rebuild_now();

        ((Widget) this).unrealize.connect(() => {
            disconnect_signals();
        });
    }

    private void connect_signals() {
        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        RosterManager rm = stream_interactor.get_module(RosterManager.IDENTITY);
        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        ContentItemStore cis = stream_interactor.get_module(ContentItemStore.IDENTITY);
        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);
        AvatarManager am = stream_interactor.get_module(AvatarManager.IDENTITY);
        MaintenanceManager? mm = stream_interactor.get_module(MaintenanceManager.IDENTITY);
        MessageRetraction? mr = stream_interactor.get_module(MessageRetraction.IDENTITY);

        signal_ids.add(stream_interactor.account_added.connect(() => { refresh_stack(); update_window_title(); refresh_self_avatar(); schedule_rebuild(); }));
        signal_ids.add(stream_interactor.account_removed.connect(() => { refresh_stack(); update_window_title(); refresh_self_avatar(); schedule_rebuild(); }));
        signal_ids.add(stream_interactor.connection_manager.connection_state_changed.connect(() => update_window_title()));
        signal_ids.add(app.settings.notify["hide-offline-buddies"].connect(() => schedule_rebuild()));
        signal_ids.add(app.settings.notify["ui-classic-3d"].connect(() => {
            configure_status_dropdown_factory();
            schedule_rebuild();
        }));
        signal_ids.add(rm.updated_roster_item.connect(() => schedule_rebuild()));
        signal_ids.add(rm.removed_roster_item.connect(() => schedule_rebuild()));
        signal_ids.add(pm.show_received.connect(() => schedule_rebuild()));
        signal_ids.add(pm.received_offline_presence.connect(() => schedule_rebuild()));
        signal_ids.add(pm.own_presence_changed.connect(on_own_presence_changed));
        signal_ids.add(cm.conversation_activated.connect(() => schedule_rebuild()));
        signal_ids.add(cm.conversation_deactivated.connect(() => schedule_rebuild()));
        signal_ids.add(cis.new_item.connect(() => schedule_rebuild()));
        signal_ids.add(ci.focused_in.connect(() => schedule_rebuild()));
        signal_ids.add(ci.focused_out.connect(() => schedule_rebuild()));
        signal_ids.add(am.received_avatar.connect(() => { refresh_self_avatar(); schedule_rebuild(); }));
        signal_ids.add(am.fetched_avatar.connect(() => { refresh_self_avatar(); schedule_rebuild(); }));
        if (mm != null) {
            signal_ids.add(mm.history_cleaned.connect(() => schedule_rebuild()));
            signal_ids.add(mm.history_restored.connect(() => schedule_rebuild()));
        }
        if (mr != null) {
            signal_ids.add(mr.item_retracted.connect(() => schedule_rebuild()));
        }
    }

    private void disconnect_signals() {
        if (rebuild_idle_id != 0) {
            Source.remove(rebuild_idle_id);
            rebuild_idle_id = 0;
        }
        // Signals will become inactive when window closes/app quits, avoid accessing null stream_interactor
    }

    private void refresh_stack() {
        bool has_accounts = db.get_accounts().size > 0 || stream_interactor.get_accounts().size > 0;
        content_stack.visible_child_name = has_accounts ? "buddies" : "welcome";
    }

    private void update_window_title() {
        var names = new ArrayList<string>();
        ConnectionManager conn_mgr = stream_interactor.connection_manager;
        foreach (Account acc in stream_interactor.get_accounts()) {
            if (conn_mgr.get_state(acc) == ConnectionManager.ConnectionState.CONNECTED) {
                string jid_str = acc.bare_jid.to_string();
                if (!names.contains(jid_str)) names.add(jid_str);
            }
        }
        if (names.size == 0) {
            foreach (Account acc in stream_interactor.get_accounts()) {
                string jid_str = acc.bare_jid.to_string();
                if (!names.contains(jid_str)) names.add(jid_str);
            }
        }
        if (names.size == 0) {
            foreach (Account acc in db.get_accounts()) {
                if (acc.enabled) {
                    string jid_str = acc.bare_jid.to_string();
                    if (!names.contains(jid_str)) names.add(jid_str);
                }
            }
        }
        if (names.size == 0) {
            foreach (Account acc in db.get_accounts()) {
                string jid_str = acc.bare_jid.to_string();
                if (!names.contains(jid_str)) names.add(jid_str);
            }
        }
        if (names.size == 0) {
            this.title = "";
            return;
        }
        var sb = new StringBuilder();
        for (int i = 0; i < names.size; i++) {
            if (i > 0) sb.append(", ");
            sb.append(names[i]);
        }
        this.title = sb.str;
    }

    private void refresh_self_avatar() {
        Gee.List<Account> accounts = stream_interactor.get_accounts();
        if (accounts.size > 0) {
            Account acc = accounts[0];
            File? av = stream_interactor.get_module(AvatarManager.IDENTITY).get_avatar_file(acc, acc.bare_jid);
            self_avatar.model = new ViewModel.CompatAvatarPictureModel(stream_interactor).add(acc.display_name, acc.bare_jid.to_string(), av);
            self_avatar.visible = true;
        } else {
            self_avatar.model = new ViewModel.CompatAvatarPictureModel(stream_interactor).add("L", "lingo", null);
        }
    }

    private void apply_own_presence() {
        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        pm.set_own_presence(show_for_index(status_dropdown.selected), status_entry.text);
    }

    private void on_own_presence_changed(string show, string? status_msg) {
        updating_status_ui = true;
        status_dropdown.selected = index_for_show(show);
        if (status_msg != null && status_entry.text != status_msg) {
            status_entry.text = status_msg;
        }
        updating_status_ui = false;
    }

    private static string show_for_index(uint idx) {
        switch (idx) {
            case 1: return Xmpp.Presence.Stanza.SHOW_AWAY;
            case 2: return Xmpp.Presence.Stanza.SHOW_DND;
            case 3: return Xmpp.Presence.Stanza.SHOW_XA;
            case 4: return "offline";
            default: return Xmpp.Presence.Stanza.SHOW_ONLINE;
        }
    }

    private static uint index_for_show(string? show) {
        switch (show) {
            case Xmpp.Presence.Stanza.SHOW_AWAY: return 1;
            case Xmpp.Presence.Stanza.SHOW_DND: return 2;
            case Xmpp.Presence.Stanza.SHOW_XA: return 3;
            case "offline": return 4;
            default: return 0;
        }
    }

    private void schedule_rebuild() {
        if (rebuild_idle_id != 0) return;
        rebuild_idle_id = Idle.add(() => {
            rebuild_idle_id = 0;
            rebuild_now();
            return Source.REMOVE;
        });
    }

    private void rebuild_now() {
        refresh_stack();

        clear_listbox(buddies_list_box);
        clear_listbox(conferences_list_box);

        RosterManager rm = stream_interactor.get_module(RosterManager.IDENTITY);
        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);
        AvatarManager am = stream_interactor.get_module(AvatarManager.IDENTITY);

        var buddy_map = new HashMap<string, BuddyEntry>();
        var entries = new ArrayList<BuddyEntry>();
        var group_convs = new ArrayList<Conversation>();

        foreach (Account account in stream_interactor.get_accounts()) {
            foreach (Roster.Item item in rm.get_roster(account)) {
                if (item.jid == null) continue;
                Jid bare = item.jid.bare_jid;
                string key = @"$(account.bare_jid)|$(bare)";
                if (!buddy_map.has_key(key)) {
                    BuddyEntry e = create_buddy_entry(account, bare, pm, cm, ci);
                    buddy_map[key] = e;
                    entries.add(e);
                }
            }
        }

        foreach (Conversation conv in cm.get_active_conversations()) {
            if (conv.type_ == Conversation.Type.CHAT) {
                Jid bare = conv.counterpart.bare_jid;
                string key = @"$(conv.account.bare_jid)|$(bare)";
                if (!buddy_map.has_key(key)) {
                    BuddyEntry e = create_buddy_entry(conv.account, bare, pm, cm, ci);
                    buddy_map[key] = e;
                    entries.add(e);
                }
            } else if (conv.type_ == Conversation.Type.GROUPCHAT) {
                group_convs.add(conv);
            }
        }

        entries.sort((a, b) => {
            if (a.tier != b.tier) return a.tier - b.tier;
            return a.display_name.collate(b.display_name);
        });

        bool hide_offline = app.settings.hide_offline_buddies;
        foreach (BuddyEntry entry in entries) {
            if (hide_offline && entry.show == null) continue;
            buddies_list_box.append(build_buddy_row(entry, am));
        }

        foreach (Conversation gc in group_convs) {
            conferences_list_box.append(build_groupchat_row(gc, ci, am));
        }
        conferences_expander.visible = group_convs.size > 0;
    }

    private BuddyEntry create_buddy_entry(Account account, Jid bare, PresenceManager pm, ConversationManager cm, ChatInteraction ci) {
        string? show = pm.get_last_show(bare, account);
        string? status_msg = pm.get_last_status_message(bare, account);
        string? real_name = Dino.get_real_display_name(stream_interactor, account, bare);
        string display_name = real_name ?? bare.to_string();
        Conversation? conv = cm.get_conversation(bare, account, Conversation.Type.CHAT);
        int unread = (conv != null) ? ci.get_num_unread(conv) : 0;

        int tier;
        if (show == null) {
            tier = 2; // offline
        } else if (show == Xmpp.Presence.Stanza.SHOW_ONLINE || show == Xmpp.Presence.Stanza.SHOW_CHAT) {
            tier = 0; // online
        } else {
            tier = 1; // away / dnd / xa
        }

        return new BuddyEntry() {
            account = account,
            bare_jid = bare,
            display_name = display_name,
            show = show,
            status_msg = status_msg,
            unread = unread,
            tier = tier
        };
    }

    private Widget build_buddy_row(BuddyEntry entry, AvatarManager am) {
        var row = new BuddyRow.for_buddy(entry.account, entry.bare_jid);
        row.add_css_class("lingo-buddy-row");

        var hbox = new Box(Orientation.HORIZONTAL, 8);
        hbox.margin_top = 3;
        hbox.margin_bottom = 3;
        hbox.margin_start = 6;
        hbox.margin_end = 6;

        var status_icon = new Image();
        LingoTheme.apply_presence_icon(status_icon, entry.show, 16);
        status_icon.valign = Align.CENTER;
        hbox.append(status_icon);

        var center_box = new Box(Orientation.VERTICAL, 1);
        center_box.hexpand = true;
        center_box.valign = Align.CENTER;

        var name_line = new Box(Orientation.HORIZONTAL, 6);
        var name_lbl = new Label(entry.display_name);
        name_lbl.xalign = 0;
        name_lbl.ellipsize = EllipsizeMode.END;
        name_lbl.hexpand = true;
        if (entry.show == null) {
            name_lbl.add_css_class("dim-label");
        }
        name_line.append(name_lbl);

        if (entry.unread > 0) {
            var unread_lbl = new Label(entry.unread.to_string());
            unread_lbl.add_css_class("lingo-unread-pill");
            unread_lbl.valign = Align.CENTER;
            name_line.append(unread_lbl);
        }
        center_box.append(name_line);

        string? sub_text = entry.status_msg;
        if (sub_text == null && entry.show == null) {
            sub_text = _("Offline");
        }
        if (sub_text != null && sub_text.length > 0) {
            var sub_lbl = new Label(sub_text);
            sub_lbl.xalign = 0;
            sub_lbl.ellipsize = EllipsizeMode.END;
            sub_lbl.add_css_class("dim-label");
            sub_lbl.add_css_class("caption");
            center_box.append(sub_lbl);
        }
        hbox.append(center_box);

        File? av_file = am.get_avatar_file(entry.account, entry.bare_jid);
        var avatar = new AvatarPicture() { width_request = 30, height_request = 30, valign = Align.CENTER };
        avatar.model = new ViewModel.CompatAvatarPictureModel(stream_interactor).add(entry.display_name, entry.bare_jid.to_string(), av_file);
        if (entry.show == null || (entry.show != Xmpp.Presence.Stanza.SHOW_ONLINE && entry.show != Xmpp.Presence.Stanza.SHOW_CHAT)) {
            avatar.add_css_class("lingo-avatar-dimmed");
        }
        hbox.append(avatar);

        row.set_child(hbox);

        var right_click = new GestureClick() { button = 3 };
        right_click.pressed.connect((n_press, x, y) => {
            show_buddy_context_menu(row, entry.account, entry.bare_jid, (int) x, (int) y);
        });
        row.add_controller(right_click);

        return row;
    }

    public void focus_buddy_list() {
        buddies_expander.expanded = true;
        ListBoxRow? row = buddies_list_box.get_selected_row();
        if (row == null || !row.visible) {
            row = buddies_list_box.get_row_at_index(0);
            if (row != null) {
                buddies_list_box.select_row(row);
            }
        }
        if (row != null) {
            row.grab_focus();
            return;
        }
        if (conferences_expander.visible) {
            conferences_expander.expanded = true;
            ListBoxRow? conf_row = conferences_list_box.get_selected_row();
            if (conf_row == null || !conf_row.visible) {
                conf_row = conferences_list_box.get_row_at_index(0);
                if (conf_row != null) {
                    conferences_list_box.select_row(conf_row);
                }
            }
            if (conf_row != null) {
                conf_row.grab_focus();
                return;
            }
        }
        buddies_list_box.grab_focus();
    }

    private void show_self_avatar_menu() {
        Gee.List<Account> accounts = stream_interactor.get_accounts();
        if (accounts.size == 0) {
            Gee.List<Account> db_accounts = db.get_accounts();
            if (db_accounts.size == 0) return;
            accounts = db_accounts;
        }
        Account account = accounts[0];
        AvatarManager am = stream_interactor.get_module(AvatarManager.IDENTITY);

        var pop = new Popover();
        pop.set_parent(self_avatar_button);
        pop.closed.connect(() => {
            if (pop.get_parent() != null) pop.unparent();
        });

        var box = new Box(Orientation.VERTICAL, 2);
        box.margin_top = 4;
        box.margin_bottom = 4;
        box.margin_start = 4;
        box.margin_end = 4;

        var change_btn = new Button.with_label("更換我的頭像…") { has_frame = false };
        change_btn.clicked.connect(() => {
            pop.popdown();
            prompt_select_image("選擇我的頭像", this, (path) => {
                am.publish(account, path);
            });
        });
        box.append(change_btn);

        var save_btn = new Button.with_label("儲存目前頭像…") { has_frame = false };
        save_btn.sensitive = (am.get_avatar_file(account, account.bare_jid) != null);
        save_btn.clicked.connect(() => {
            pop.popdown();
            prompt_save_avatar("儲存我的頭像", account.bare_jid.localpart + ".png", this, (dest) => {
                am.save_avatar_to_file(account, account.bare_jid, dest);
            });
        });
        box.append(save_btn);

        var remove_btn = new Button.with_label("移除我的頭像") { has_frame = false };
        remove_btn.sensitive = am.has_avatar(account, account.bare_jid);
        remove_btn.clicked.connect(() => {
            pop.popdown();
            am.unset_avatar(account);
        });
        box.append(remove_btn);

        pop.set_child(box);
        pop.popup();
    }

    private void show_buddy_context_menu(Widget anchor, Account account, Jid bare_jid, int x, int y) {
        AvatarManager am = stream_interactor.get_module(AvatarManager.IDENTITY);
        var pop = new Popover();
        pop.set_parent(anchor);
        pop.pointing_to = Gdk.Rectangle() { x = x, y = y, width = 1, height = 1 };
        pop.closed.connect(() => {
            if (pop.get_parent() != null) pop.unparent();
        });

        var box = new Box(Orientation.VERTICAL, 2);
        box.margin_top = 4;
        box.margin_bottom = 4;
        box.margin_start = 4;
        box.margin_end = 4;

        var chat_btn = new Button.with_label("開啟對話") { has_frame = false };
        chat_btn.clicked.connect(() => {
            pop.popdown();
            ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
            Conversation conv = cm.create_conversation(bare_jid, account, Conversation.Type.CHAT);
            cm.start_conversation(conv);
            buddy_activated(conv);
        });
        box.append(chat_btn);

        var alias_btn = new Button.with_label("修改好友暱稱…") { has_frame = false };
        alias_btn.clicked.connect(() => {
            pop.popdown();
            prompt_edit_buddy_alias(this, stream_interactor, account, bare_jid);
        });
        box.append(alias_btn);

        var change_btn = new Button.with_label("更改好友頭像…") { has_frame = false };
        change_btn.clicked.connect(() => {
            pop.popdown();
            prompt_select_image("選擇好友頭像", this, (path) => {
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
            prompt_save_avatar("儲存好友頭像", bare_jid.localpart + ".png", this, (dest) => {
                am.save_avatar_to_file(account, bare_jid, dest);
            });
        });
        box.append(save_btn);

        ConversationManager cm_ctx = stream_interactor.get_module(ConversationManager.IDENTITY);
        Conversation? existing_conv = cm_ctx.get_conversation(bare_jid, account, Conversation.Type.CHAT);
        var clear_btn = new Button.with_label("清除對話紀錄…") { has_frame = false };
        clear_btn.sensitive = (existing_conv != null);
        clear_btn.clicked.connect(() => {
            pop.popdown();
            if (existing_conv != null) {
                prompt_clear_conversation_history(existing_conv);
            }
        });
        box.append(clear_btn);

        var remove_btn = new Button.with_label("刪除好友…") { has_frame = false };
        remove_btn.clicked.connect(() => {
            pop.popdown();
            prompt_remove_buddy(account, bare_jid);
        });
        box.append(remove_btn);

        pop.set_child(box);
        pop.popup();
    }

    public static void prompt_edit_buddy_alias(Window? parent, StreamInteractor stream_interactor, Account account, Jid bare_jid) {
        RosterManager rm = stream_interactor.get_module(RosterManager.IDENTITY);
        string? current_alias = rm.get_local_alias(account, bare_jid);
        Xmpp.Roster.Item? roster_item = rm.get_roster_item(account, bare_jid);
        string fallback_name = (roster_item != null && roster_item.name != null && roster_item.name.strip().length > 0)
            ? roster_item.name.strip()
            : bare_jid.to_string();

        var dialog = new Adw.MessageDialog(
            parent,
            "修改好友暱稱",
            @"僅在本機生效，不會同步至 XMPP 伺服器（$(bare_jid.to_string())）。"
        );

        var entry = new Entry() {
            text = current_alias ?? "",
            placeholder_text = fallback_name,
            activates_default = true
        };
        entry.margin_top = 6;
        dialog.set_extra_child(entry);

        dialog.add_response("cancel", "取消");
        dialog.add_response("clear", "恢復預設");
        dialog.add_response("save", "儲存");
        dialog.set_response_appearance("save", Adw.ResponseAppearance.SUGGESTED);
        dialog.set_default_response("save");
        dialog.set_close_response("cancel");

        entry.activate.connect(() => {
            dialog.response("save");
            dialog.close();
        });

        dialog.response.connect((resp) => {
            if (resp == "save") {
                rm.set_local_alias(account, bare_jid, entry.text.strip());
            } else if (resp == "clear") {
                rm.set_local_alias(account, bare_jid, null);
            }
        });
        dialog.present();
        entry.grab_focus();
    }

    private void prompt_remove_buddy(Account account, Jid bare_jid) {
        string? real_name = Dino.get_real_display_name(stream_interactor, account, bare_jid);
        string peer_name = real_name ?? bare_jid.to_string();

        var dialog = new Adw.MessageDialog(
            this,
            @"刪除好友「$peer_name」？",
            @"確定要從好友清單移除 $(bare_jid.to_string()) 並取消雙向狀態訂閱嗎？"
        );

        var opts_box = new Box(Orientation.VERTICAL, 6);
        opts_box.margin_top = 6;
        var clear_history_chk = new CheckButton.with_label("同時清除與此聯絡人的對話紀錄") { active = false };
        opts_box.append(clear_history_chk);
        dialog.set_extra_child(opts_box);

        dialog.add_response("cancel", "取消");
        dialog.add_response("confirm", "刪除好友");
        dialog.set_response_appearance("confirm", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.set_default_response("cancel");
        dialog.set_close_response("cancel");

        dialog.response.connect((resp) => {
            if (resp != "confirm") return;

            stream_interactor.get_module(RosterManager.IDENTITY).set_local_alias(account, bare_jid, null);
            stream_interactor.get_module(RosterManager.IDENTITY).remove_jid(account, bare_jid);
            stream_interactor.get_module(PresenceManager.IDENTITY).cancel_subscription(account, bare_jid);

            ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
            Conversation? conv = cm.get_conversation(bare_jid, account, Conversation.Type.CHAT);
            if (conv != null) {
                cm.close_conversation(conv);
                if (clear_history_chk.active) {
                    MaintenanceManager? mm = stream_interactor.get_module(MaintenanceManager.IDENTITY);
        MessageRetraction? mr = stream_interactor.get_module(MessageRetraction.IDENTITY);
                    if (mm != null) {
                        mm.cleanup_conversation.begin(
                            conv,
                            app.settings.cleanup_delete_files,
                            app.settings.cleanup_delete_logs,
                            app.settings.cleanup_backup_before,
                            (obj, res) => {
                                try {
                                    mm.cleanup_conversation.end(res);
                                } catch (Error e) {
                                    warning("Failed clearing history while removing buddy: %s", e.message);
                                }
                            }
                        );
                    }
                }
            }
            schedule_rebuild();
        });
        dialog.present();
    }

    private void prompt_clear_conversation_history(Conversation conv) {
        MaintenanceManager? mm = stream_interactor.get_module(MaintenanceManager.IDENTITY);
        MessageRetraction? mr = stream_interactor.get_module(MessageRetraction.IDENTITY);
        if (mm == null) return;
        Dino.Entities.Settings app_settings = Dino.Application.get_default().settings;

        string peer_name = Dino.get_conversation_display_name(stream_interactor, conv, null);
        var dialog = new Adw.MessageDialog(
            this,
            @"清除與「$peer_name」的對話紀錄？",
            "將刪除資料庫中此聯絡人的所有對話訊息與紀錄，聯絡人本身與加密金鑰會保留。"
        );

        var opts_box = new Box(Orientation.VERTICAL, 6);
        opts_box.margin_top = 6;
        var delete_files_chk = new CheckButton.with_label("同時刪除附件與圖片") { active = app_settings.cleanup_delete_files };
        var delete_logs_chk = new CheckButton.with_label("同時刪除對應 XHTML 文字紀錄") { active = app_settings.cleanup_delete_logs };
        var backup_first_chk = new CheckButton.with_label("清理前先建立打包備份") { active = app_settings.cleanup_backup_before };
        opts_box.append(delete_files_chk);
        opts_box.append(delete_logs_chk);
        opts_box.append(backup_first_chk);
        dialog.set_extra_child(opts_box);

        dialog.add_response("cancel", "取消");
        dialog.add_response("confirm", "清除對話");
        dialog.set_response_appearance("confirm", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.set_default_response("cancel");
        dialog.set_close_response("cancel");

        dialog.response.connect((resp) => {
            if (resp == "confirm") {
                mm.cleanup_conversation.begin(
                    conv,
                    delete_files_chk.active,
                    delete_logs_chk.active,
                    backup_first_chk.active,
                    (obj, res) => {
                        try {
                            mm.cleanup_conversation.end(res);
                        } catch (Error e) {
                            warning("Failed clearing conversation history: %s", e.message);
                        }
                    }
                );
            }
        });
        dialog.present();
    }

    public delegate void PathPickedCallback(string path);

    public static void prompt_select_image(string title, Window? parent, owned PathPickedCallback cb) {
        FileChooserNative chooser = new FileChooserNative(title, parent, FileChooserAction.OPEN, _("Select"), _("Cancel"));
        FileFilter img_filter = new FileFilter();
        foreach (Gdk.PixbufFormat fmt in Gdk.Pixbuf.get_formats()) {
            foreach (string mime in fmt.get_mime_types()) {
                img_filter.add_mime_type(mime);
            }
        }
        img_filter.set_filter_name(_("Images"));
        chooser.add_filter(img_filter);

        FileFilter all_filter = new FileFilter();
        all_filter.set_filter_name(_("All files"));
        all_filter.add_pattern("*");
        chooser.add_filter(all_filter);

        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT && chooser.get_file() != null) {
                string? path = chooser.get_file().get_path();
                if (path != null) cb(path);
            }
            chooser.destroy();
        });
        chooser.show();
    }

    public static void prompt_save_avatar(string title, string default_name, Window? parent, owned PathPickedCallback cb) {
        FileChooserNative chooser = new FileChooserNative(title, parent, FileChooserAction.SAVE, _("Save"), _("Cancel"));
        chooser.set_current_name(default_name);
        chooser.response.connect((response) => {
            if (response == ResponseType.ACCEPT && chooser.get_file() != null) {
                string? path = chooser.get_file().get_path();
                if (path != null) cb(path);
            }
            chooser.destroy();
        });
        chooser.show();
    }

    private Widget build_groupchat_row(Conversation conv, ChatInteraction ci, AvatarManager am) {
        var row = new BuddyRow.for_groupchat(conv);
        row.add_css_class("lingo-buddy-row");

        var hbox = new Box(Orientation.HORIZONTAL, 8);
        hbox.margin_top = 3;
        hbox.margin_bottom = 3;
        hbox.margin_start = 6;
        hbox.margin_end = 6;

        var status_icon = new Image();
        LingoTheme.apply_pidgin_icon(status_icon, "status", "chat", "dino-status-chat", 16);
        status_icon.valign = Align.CENTER;
        hbox.append(status_icon);

        string display = Dino.get_conversation_display_name(stream_interactor, conv, null);
        var name_lbl = new Label(display);
        name_lbl.xalign = 0;
        name_lbl.ellipsize = EllipsizeMode.END;
        name_lbl.hexpand = true;
        hbox.append(name_lbl);

        int unread = ci.get_num_unread(conv);
        if (unread > 0) {
            var unread_lbl = new Label(unread.to_string());
            unread_lbl.add_css_class("lingo-unread-pill");
            hbox.append(unread_lbl);
        }

        var avatar = new AvatarPicture() { width_request = 30, height_request = 30, valign = Align.CENTER };
        avatar.model = new ViewModel.CompatAvatarPictureModel(stream_interactor).set_conversation(conv);
        hbox.append(avatar);

        row.set_child(hbox);
        return row;
    }

    private void on_buddy_row_activated(ListBoxRow r) {
        BuddyRow? row = r as BuddyRow;
        if (row == null) return;
        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        Conversation conv = cm.create_conversation(row.bare_jid, row.account, Conversation.Type.CHAT);
        cm.start_conversation(conv);
        buddy_activated(conv);
    }

    private void on_conference_row_activated(ListBoxRow r) {
        BuddyRow? row = r as BuddyRow;
        if (row == null || row.group_conversation == null) return;
        buddy_activated(row.group_conversation);
    }

    private SignalListItemFactory create_status_dropdown_factory() {
        var factory = new SignalListItemFactory();
        factory.setup.connect((obj) => {
            var item = obj as ListItem;
            if (item == null) return;
            var box = new Box(Orientation.HORIZONTAL, 6);
            box.append(new Image() { pixel_size = 16, valign = Align.CENTER });
            box.append(new Label("") { xalign = 0, ellipsize = EllipsizeMode.END });
            item.child = box;
        });
        factory.bind.connect((obj) => {
            var item = obj as ListItem;
            var str_obj = item?.item as StringObject;
            var box = item?.child as Box;
            if (box == null || str_obj == null) return;
            var img = box.get_first_child() as Image;
            var lbl = img?.get_next_sibling() as Label;
            if (img == null || lbl == null) return;
            string text = str_obj.get_string();
            lbl.label = text;
            string? show = null;
            if (text.contains("Available")) show = Xmpp.Presence.Stanza.SHOW_ONLINE;
            else if (text.contains("XA")) show = Xmpp.Presence.Stanza.SHOW_XA;
            else if (text.contains("Away")) show = Xmpp.Presence.Stanza.SHOW_AWAY;
            else if (text.contains("DND")) show = Xmpp.Presence.Stanza.SHOW_DND;
            LingoTheme.apply_presence_icon(img, show, 16);
        });
        return factory;
    }

    private void configure_status_dropdown_factory() {
        status_dropdown.factory = create_status_dropdown_factory();
        status_dropdown.list_factory = create_status_dropdown_factory();
    }

    public static string icon_for_show(string? show) {
        switch (show) {
            case Xmpp.Presence.Stanza.SHOW_ONLINE: return "dino-status-online";
            case Xmpp.Presence.Stanza.SHOW_CHAT: return "dino-status-chat";
            case Xmpp.Presence.Stanza.SHOW_AWAY:
            case Xmpp.Presence.Stanza.SHOW_XA: return "dino-status-away";
            case Xmpp.Presence.Stanza.SHOW_DND: return "dino-status-dnd";
            default: return "dino-status-offline";
        }
    }

    private static void clear_listbox(ListBox lb) {
        Widget? child = lb.get_first_child();
        while (child != null) {
            Widget? next = child.get_next_sibling();
            lb.remove(child);
            child = next;
        }
    }
}

}
