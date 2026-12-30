using Gee;
using Gtk;
using Pango;

using Dino.Entities;

namespace Dino.Ui {

public class UnreadTitlebarEntry : Plugins.ConversationTitlebarEntry, Object {
    public string id { get { return "unread"; } }
    public double order { get { return 5; } }

    private class UnreadEntryItem {
        public Conversation conv;
        public int unread;
        public string display_name;

        public UnreadEntryItem(Conversation conv, int unread, string display_name) {
            this.conv = conv;
            this.unread = unread;
            this.display_name = display_name;
        }
    }

    private MenuButton button = new MenuButton() { visible = false, valign = Align.CENTER };
    private Label badge_label = new Label("") { xalign = 0.5f, valign = Align.CENTER };
    private Popover popover = new Popover();
    private Label popover_header = new Label("") { xalign = 0, margin_start = 6, margin_end = 6, margin_top = 2, margin_bottom = 2 };
    private Box list_box = new Box(Orientation.VERTICAL, 2);

    private StreamInteractor stream_interactor;
    private Conversation? conversation;
    private uint update_idle_id = 0;
    private bool cleaned_up = false;

    private ulong new_item_id = 0;
    private ulong focused_in_id = 0;
    private ulong focused_out_id = 0;
    private ulong conv_activated_id = 0;
    private ulong conv_deactivated_id = 0;
    private ulong show_received_id = 0;
    private ulong offline_presence_id = 0;
    private ulong updated_roster_id = 0;
    private ulong local_alias_changed_id = 0;
    private ulong item_retracted_id = 0;
    private ulong history_cleaned_id = 0;
    private ulong history_restored_id = 0;

    public UnreadTitlebarEntry(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;

        button.add_css_class("lingo-unread-titlebar-btn");
        Box btn_box = new Box(Orientation.HORIZONTAL, 4) { valign = Align.CENTER };
        Image bell_icon = new Image.from_icon_name("dino-bell-large-symbolic") {
            pixel_size = 16,
            valign = Align.CENTER
        };
        badge_label.add_css_class("lingo-unread-pill");
        btn_box.append(bell_icon);
        btn_box.append(badge_label);
        button.set_child(btn_box);

        popover.add_css_class("lingo-unread-popover");
        Box root_box = new Box(Orientation.VERTICAL, 4) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6,
            width_request = 230
        };

        popover_header.add_css_class("lingo-unread-popover-header");
        root_box.append(popover_header);

        ScrolledWindow scrolled = new ScrolledWindow() {
            hscrollbar_policy = PolicyType.NEVER,
            vscrollbar_policy = PolicyType.AUTOMATIC,
            propagate_natural_height = true,
            max_content_height = 280
        };
        scrolled.set_child(list_box);
        root_box.append(scrolled);

        root_box.append(new Separator(Orientation.HORIZONTAL));

        Button show_buddy_list_btn = new Button() { has_frame = false };
        show_buddy_list_btn.add_css_class("lingo-unread-popover-item");
        Box buddy_btn_box = new Box(Orientation.HORIZONTAL, 8);
        buddy_btn_box.append(new Image.from_icon_name("view-list-symbolic") {
            pixel_size = 16,
            valign = Align.CENTER
        });
        buddy_btn_box.append(new Label("顯示好友清單") {
            xalign = 0,
            hexpand = true
        });
        show_buddy_list_btn.set_child(buddy_btn_box);
        show_buddy_list_btn.clicked.connect(() => {
            popover.popdown();
            (GLib.Application.get_default() as Application)?.set_buddy_list_visible(true);
        });
        root_box.append(show_buddy_list_btn);

        popover.set_child(root_box);
        button.popover = popover;

        popover.notify["visible"].connect(() => {
            if (!cleaned_up && popover.visible) {
                int total = 0;
                Gee.List<UnreadEntryItem> entries = collect_other_unreads(out total);
                rebuild_popover_list(entries, total);
            }
        });

        ContentItemStore cis = stream_interactor.get_module(ContentItemStore.IDENTITY);
        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);
        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        RosterManager rm = stream_interactor.get_module(RosterManager.IDENTITY);
        MessageRetraction? mr = stream_interactor.get_module(MessageRetraction.IDENTITY);
        MaintenanceManager? mm = stream_interactor.get_module(MaintenanceManager.IDENTITY);

        new_item_id = cis.new_item.connect(() => schedule_update());
        focused_in_id = ci.focused_in.connect(() => schedule_update());
        focused_out_id = ci.focused_out.connect(() => schedule_update());
        conv_activated_id = cm.conversation_activated.connect(() => schedule_update());
        conv_deactivated_id = cm.conversation_deactivated.connect(() => schedule_update());
        show_received_id = pm.show_received.connect(() => {
            if (popover.visible) schedule_update();
        });
        offline_presence_id = pm.received_offline_presence.connect(() => {
            if (popover.visible) schedule_update();
        });
        updated_roster_id = rm.updated_roster_item.connect(() => {
            if (button.visible) schedule_update();
        });
        local_alias_changed_id = rm.local_alias_changed.connect(() => {
            if (button.visible) schedule_update();
        });
        if (mr != null) {
            item_retracted_id = mr.item_retracted.connect(() => schedule_update());
        }
        if (mm != null) {
            history_cleaned_id = mm.history_cleaned.connect(() => schedule_update());
            history_restored_id = mm.history_restored.connect(() => schedule_update());
        }
    }

    public new void set_conversation(Conversation conversation) {
        this.conversation = conversation;
        schedule_update();
    }

    public new void unset_conversation() {
        this.conversation = null;
        schedule_update();
    }

    public Object? get_widget(Plugins.WidgetType type) {
        if (type != Plugins.WidgetType.GTK4) return null;
        return button;
    }

    public void cleanup() {
        if (cleaned_up) return;
        cleaned_up = true;

        if (update_idle_id != 0) {
            Source.remove(update_idle_id);
            update_idle_id = 0;
        }
        if (popover.visible) {
            popover.popdown();
        }
        if (stream_interactor != null) {
            if (new_item_id != 0) {
                stream_interactor.get_module(ContentItemStore.IDENTITY).disconnect(new_item_id);
                new_item_id = 0;
            }
            if (focused_in_id != 0) {
                stream_interactor.get_module(ChatInteraction.IDENTITY).disconnect(focused_in_id);
                focused_in_id = 0;
            }
            if (focused_out_id != 0) {
                stream_interactor.get_module(ChatInteraction.IDENTITY).disconnect(focused_out_id);
                focused_out_id = 0;
            }
            if (conv_activated_id != 0) {
                stream_interactor.get_module(ConversationManager.IDENTITY).disconnect(conv_activated_id);
                conv_activated_id = 0;
            }
            if (conv_deactivated_id != 0) {
                stream_interactor.get_module(ConversationManager.IDENTITY).disconnect(conv_deactivated_id);
                conv_deactivated_id = 0;
            }
            if (show_received_id != 0) {
                stream_interactor.get_module(PresenceManager.IDENTITY).disconnect(show_received_id);
                show_received_id = 0;
            }
            if (offline_presence_id != 0) {
                stream_interactor.get_module(PresenceManager.IDENTITY).disconnect(offline_presence_id);
                offline_presence_id = 0;
            }
            if (updated_roster_id != 0) {
                stream_interactor.get_module(RosterManager.IDENTITY).disconnect(updated_roster_id);
                updated_roster_id = 0;
            }
            if (local_alias_changed_id != 0) {
                stream_interactor.get_module(RosterManager.IDENTITY).disconnect(local_alias_changed_id);
                local_alias_changed_id = 0;
            }
            MessageRetraction? mr = stream_interactor.get_module(MessageRetraction.IDENTITY);
            if (mr != null && item_retracted_id != 0) {
                mr.disconnect(item_retracted_id);
                item_retracted_id = 0;
            }
            MaintenanceManager? mm = stream_interactor.get_module(MaintenanceManager.IDENTITY);
            if (mm != null) {
                if (history_cleaned_id != 0) {
                    mm.disconnect(history_cleaned_id);
                    history_cleaned_id = 0;
                }
                if (history_restored_id != 0) {
                    mm.disconnect(history_restored_id);
                    history_restored_id = 0;
                }
            }
        }
        this.conversation = null;
    }

    private void schedule_update() {
        if (cleaned_up || update_idle_id != 0) return;
        update_idle_id = Idle.add(() => {
            update_idle_id = 0;
            if (!cleaned_up) {
                update_unread_state();
            }
            return Source.REMOVE;
        });
    }

    private Gee.List<UnreadEntryItem> collect_other_unreads(out int total) {
        total = 0;
        var entries = new ArrayList<UnreadEntryItem>();
        ConversationManager cm = stream_interactor.get_module(ConversationManager.IDENTITY);
        ChatInteraction ci = stream_interactor.get_module(ChatInteraction.IDENTITY);

        foreach (Conversation conv in cm.get_active_conversations()) {
            if (this.conversation != null && conv.equals(this.conversation)) continue;
            int unread = ci.get_num_unread(conv);
            if (unread > 0) {
                string display_name = Util.get_conversation_display_name(stream_interactor, conv);
                entries.add(new UnreadEntryItem(conv, unread, display_name));
                total += unread;
            }
        }

        entries.sort((a, b) => {
            bool a_has_time = (a.conv.last_active != null);
            bool b_has_time = (b.conv.last_active != null);
            if (a_has_time && b_has_time) {
                int cmp = b.conv.last_active.compare(a.conv.last_active);
                if (cmp != 0) return cmp;
            } else if (a_has_time != b_has_time) {
                return a_has_time ? -1 : 1;
            }
            return a.display_name.collate(b.display_name);
        });

        return entries;
    }

    private void update_unread_state() {
        int total = 0;
        Gee.List<UnreadEntryItem> entries = collect_other_unreads(out total);

        if (total <= 0) {
            if (popover.visible) {
                popover.popdown();
            }
            button.visible = false;
            button.tooltip_text = null;
            return;
        }

        badge_label.label = (total > 99) ? "99+" : total.to_string();

        var sb = new StringBuilder("其他未讀訊息：");
        int limit = int.min(entries.size, 5);
        for (int i = 0; i < limit; i++) {
            if (i > 0) sb.append("、");
            sb.append(@"$(entries[i].display_name) ($(entries[i].unread))");
        }
        if (entries.size > limit) {
            sb.append(@" 等 $(entries.size) 個對話");
        }
        button.tooltip_text = sb.str;
        button.visible = true;

        if (popover.visible) {
            rebuild_popover_list(entries, total);
        }
    }

    private void rebuild_popover_list(Gee.List<UnreadEntryItem> entries, int total) {
        Widget? child;
        while ((child = list_box.get_first_child()) != null) {
            list_box.remove(child);
        }

        popover_header.label = @"其他未讀訊息（共 $total 則）";

        PresenceManager pm = stream_interactor.get_module(PresenceManager.IDENTITY);
        foreach (UnreadEntryItem entry in entries) {
            Conversation target_conv = entry.conv;

            Button row_btn = new Button() { has_frame = false };
            row_btn.add_css_class("lingo-unread-popover-item");

            Box hbox = new Box(Orientation.HORIZONTAL, 8);

            Image status_icon = new Image() { valign = Align.CENTER };
            if (target_conv.type_ == Conversation.Type.GROUPCHAT) {
                LingoTheme.apply_pidgin_icon(status_icon, "status", "chat", "dino-status-chat", 16);
            } else {
                string? show = pm.get_last_show(target_conv.counterpart.bare_jid, target_conv.account);
                LingoTheme.apply_presence_icon(status_icon, show, 16);
            }
            hbox.append(status_icon);

            Label name_lbl = new Label(entry.display_name) {
                xalign = 0,
                ellipsize = EllipsizeMode.END,
                hexpand = true,
                max_width_chars = 24
            };
            hbox.append(name_lbl);

            Label count_lbl = new Label((entry.unread > 99) ? "99+" : entry.unread.to_string()) {
                xalign = 0.5f,
                valign = Align.CENTER
            };
            count_lbl.add_css_class("lingo-unread-pill");
            hbox.append(count_lbl);

            row_btn.set_child(hbox);
            row_btn.clicked.connect(() => {
                popover.popdown();
                (GLib.Application.get_default() as Application)?.open_conversation_window(target_conv, true);
            });
            list_box.append(row_btn);
        }
    }
}

}
