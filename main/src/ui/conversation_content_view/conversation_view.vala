using Gee;
using Gtk;
using Gdk;
using Pango;

using Dino.Entities;

namespace Dino.Ui.ConversationSummary {

[GtkTemplate (ui = "/im/dino/Dino/conversation_content_view/view.ui")]
public class ConversationView : Widget, Plugins.ConversationItemCollection, Plugins.NotificationCollection {
    private const int MESSAGE_MENU_BOX_OFFSET = -20;

    public Conversation? conversation { get; private set; }

    [GtkChild] public unowned ScrolledWindow scrolled;
    [GtkChild] private unowned Revealer notification_revealer;
    [GtkChild] private unowned Box message_menu_box;
    [GtkChild] private unowned Box notifications;
    [GtkChild] private unowned Box main;
    [GtkChild] private unowned Widget main_wrap_box;
    [GtkChild] private unowned Box history_limit_box;
    [GtkChild] private unowned Label history_limit_label;
    [GtkChild] private unowned Button load_older_history_button;
    [GtkChild] private unowned Revealer zoom_toast_revealer;
    [GtkChild] private unowned Label zoom_toast_label;

    private HashMap<string, Widget> action_buttons = new HashMap<string, Widget>();
    private Gee.List<Dino.Plugins.MessageAction>? message_actions = null;
    private PopoverMenu? context_menu_popover = null;
    private EmojiChooser? reaction_emoji_popover = null;
    private SimpleActionGroup context_action_group = new SimpleActionGroup();
    private Gee.List<string> context_action_names = new ArrayList<string>();

    private StreamInteractor stream_interactor;
    private Gee.TreeSet<ContentMetaItem> content_items = new Gee.TreeSet<ContentMetaItem>(compare_content_meta_items);
    private Gee.TreeSet<Plugins.MetaConversationItem> meta_items = new TreeSet<Plugins.MetaConversationItem>(compare_meta_items);
    private Gee.HashMap<Plugins.MetaConversationItem, ConversationItemSkeleton> item_item_skeletons = new Gee.HashMap<Plugins.MetaConversationItem, ConversationItemSkeleton>();
    private Gee.HashMap<FileMetaItem, ImageAlbumWidget> album_widgets = new Gee.HashMap<FileMetaItem, ImageAlbumWidget>();
    private uint album_regroup_idle_id = 0;
    private Gee.HashMap<Plugins.MetaConversationItem, Widget> widgets = new Gee.HashMap<Plugins.MetaConversationItem, Widget>();
    private Gee.List<Widget> widget_order = new Gee.ArrayList<Widget>();
    private ContentProvider content_populator;
    private SubscriptionNotitication subscription_notification;
    private ChatStatePopulator? chat_state_populator = null;
    private DateSeparatorPopulator? date_separator_populator = null;
    private UnreadIndicatorPopulator? unread_indicator_populator = null;
    private Gee.List<Plugins.ConversationAdditionPopulator> local_addition_populators = new ArrayList<Plugins.ConversationAdditionPopulator>();
    private MaintenanceManager? maintenance_mgr = null;
    private ulong maintenance_cleaned_id = 0;
    private ulong maintenance_restored_id = 0;
    private MessageRetraction? retraction_mgr = null;
    private ulong item_retracted_id = 0;
    private Dino.Entities.Settings? app_settings = null;
    private ulong display_days_notify_id = 0;
    private ulong message_style_notify_id = 0;
    private ulong zoom_notify_id = 0;
    private uint zoom_toast_timeout_id = 0;
    private bool show_older_history_override = false;

    private double? was_value;
    private double? was_upper;
    private double? was_page_size;

    private Mutex reloading_mutex = Mutex();
    private bool firstLoad = true;
    private bool at_current_content = true;
    private bool reload_messages = true;
    Widget currently_highlighted = null;
    ContentMetaItem? current_meta_item = null;
    double last_y = -1;

    construct {
        this.layout_manager = new BinLayout();
        main_wrap_box.layout_manager = new BinLayout();
        message_menu_box.visible = false;
        this.insert_action_group("ctx", context_action_group);
        Gtk.Viewport? vp = scrolled.get_child() as Gtk.Viewport;
        if (vp != null) {
            vp.scroll_to_focus = false;
        }

        // Setup all message menu buttons (kept hidden; actions are shown via right-click menu)
        var correction_button = new Button() { name="correction" };
        correction_button.clicked.connect((button) => {
            on_action_button_clicked(button, null);
        });
        action_buttons["correction"] = correction_button;
        message_menu_box.append(correction_button);

        var reply_button = new Button() { name="reply" };
        reply_button.clicked.connect((button) => {
            on_action_button_clicked(button, null);
        });
        action_buttons["reply"] = reply_button;
        message_menu_box.append(reply_button);

        var reaction_button = new MenuButton() { name="reaction" };
        EmojiChooser chooser = new EmojiChooser();
        chooser.emoji_picked.connect((emoji) => {
            on_action_button_clicked(reaction_button, new GLib.Variant.string(emoji));
        });
        reaction_button.popover = chooser;
        action_buttons["reaction"] = reaction_button;
        message_menu_box.append(reaction_button);

        var retract_button = new Button() { name="retract" };
        retract_button.clicked.connect((button) => {
            on_action_button_clicked(button, null);
        });
        action_buttons["retract"] = retract_button;
        message_menu_box.append(retract_button);

        load_older_history_button.clicked.connect(() => {
            show_older_history_override = true;
            history_limit_box.visible = false;
            if (content_items.size == 0) {
                if (conversation != null) {
                    display_latest();
                }
            } else {
                load_earlier_messages();
            }
        });
    }

    public ConversationView init(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;
        scrolled.vadjustment.notify["upper"].connect_after(on_upper_notify);
        scrolled.vadjustment.notify["page-size"].connect(on_upper_notify);
        scrolled.vadjustment.notify["value"].connect(on_value_notify);

        content_populator = new ContentProvider(stream_interactor);
        subscription_notification = new SubscriptionNotitication(stream_interactor);

        add_meta_notification.connect(on_add_meta_notification);
        remove_meta_notification.connect(on_remove_meta_notification);

        Application app = GLib.Application.get_default() as Application;
        chat_state_populator = new ChatStatePopulator(stream_interactor);
        date_separator_populator = new DateSeparatorPopulator(stream_interactor);
        unread_indicator_populator = new UnreadIndicatorPopulator(stream_interactor);
        local_addition_populators.add(chat_state_populator);
        local_addition_populators.add(date_separator_populator);
        local_addition_populators.add(unread_indicator_populator);

        maintenance_mgr = stream_interactor.get_module(MaintenanceManager.IDENTITY);
        if (maintenance_mgr != null) {
            maintenance_cleaned_id = maintenance_mgr.history_cleaned.connect(on_history_cleaned);
            maintenance_restored_id = maintenance_mgr.history_restored.connect(on_history_restored);
        }
        retraction_mgr = stream_interactor.get_module(MessageRetraction.IDENTITY);
        if (retraction_mgr != null) {
            item_retracted_id = retraction_mgr.item_retracted.connect(on_item_retracted);
        }
        app_settings = app.settings;
        if (app_settings != null) {
            display_days_notify_id = app_settings.notify["chatbox-display-days"].connect(on_chatbox_display_days_changed);
            message_style_notify_id = app_settings.notify["chatbox-message-style"].connect(on_chatbox_message_style_changed);
            zoom_notify_id = app_settings.notify["chatbox-zoom-percent"].connect(on_chatbox_zoom_changed);
        }

        EventControllerScroll zoom_scroll = new EventControllerScroll(EventControllerScrollFlags.VERTICAL | EventControllerScrollFlags.DISCRETE);
        zoom_scroll.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        zoom_scroll.scroll.connect((controller, dx, dy) => {
            if ((controller.get_current_event_state() & Gdk.ModifierType.CONTROL_MASK) == 0) {
                return false;
            }
            int step = (dy < 0) ? 10 : ((dy > 0) ? -10 : 0);
            if (step != 0) {
                adjust_chatbox_zoom(step);
            }
            return true;
        });
        scrolled.add_controller(zoom_scroll);

        // Intercept right-click in CAPTURE phase to block Gtk.Label's built-in clipboard menu
        // and display a clean unified context menu for messages, images, album tiles, and files.
        GestureClick right_click = new GestureClick();
        right_click.button = 3;
        right_click.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        main.add_controller(right_click);
        right_click.pressed.connect((n_press, x, y) => {
            if (handle_context_menu_click(x, y)) {
                right_click.set_state(Gtk.EventSequenceState.CLAIMED);
            }
        });

        return this;
    }

    public void cleanup() {
        dismiss_context_popovers();
        if (maintenance_mgr != null && maintenance_cleaned_id != 0) {
            maintenance_mgr.disconnect(maintenance_cleaned_id);
            maintenance_cleaned_id = 0;
        }
        if (maintenance_mgr != null && maintenance_restored_id != 0) {
            maintenance_mgr.disconnect(maintenance_restored_id);
            maintenance_restored_id = 0;
        }
        if (retraction_mgr != null && item_retracted_id != 0) {
            retraction_mgr.disconnect(item_retracted_id);
            item_retracted_id = 0;
        }
        if (app_settings != null && display_days_notify_id != 0) {
            if (SignalHandler.is_connected(app_settings, display_days_notify_id)) {
                app_settings.disconnect(display_days_notify_id);
            }
            display_days_notify_id = 0;
        }
        if (app_settings != null && message_style_notify_id != 0) {
            if (SignalHandler.is_connected(app_settings, message_style_notify_id)) {
                app_settings.disconnect(message_style_notify_id);
            }
            message_style_notify_id = 0;
        }
        if (app_settings != null && zoom_notify_id != 0) {
            if (SignalHandler.is_connected(app_settings, zoom_notify_id)) {
                app_settings.disconnect(zoom_notify_id);
            }
            zoom_notify_id = 0;
        }
        if (zoom_toast_timeout_id != 0) {
            Source.remove(zoom_toast_timeout_id);
            zoom_toast_timeout_id = 0;
        }

        Dino.Application? app = GLib.Application.get_default() as Dino.Application;
        if (this.conversation != null) {
            foreach (Plugins.ConversationAdditionPopulator populator in local_addition_populators) {
                populator.close(this.conversation);
            }
            if (app != null) {
                foreach (Plugins.ConversationItemPopulator populator in app.plugin_registry.conversation_addition_populators) {
                    populator.close(this.conversation);
                }
                foreach (Plugins.NotificationPopulator populator in app.plugin_registry.notification_populators) {
                    populator.close(this.conversation);
                }
            }
        }
        if (chat_state_populator != null) {
            chat_state_populator.cleanup();
        }
        if (unread_indicator_populator != null) {
            unread_indicator_populator.cleanup();
        }
        local_addition_populators.clear();
        if (content_populator != null) {
            content_populator.uninit();
        }
        if (subscription_notification != null) {
            subscription_notification.cleanup();
        }
        clear();
        this.conversation = null;
    }

    ~ConversationView() {
        cleanup();
    }

    public override void dispose() {
        if (zoom_toast_timeout_id != 0) {
            Source.remove(zoom_toast_timeout_id);
            zoom_toast_timeout_id = 0;
        }
        dismiss_context_popovers();
        base.dispose();
    }

    private void adjust_chatbox_zoom(int delta) {
        if (app_settings == null) return;
        int target = (app_settings.chatbox_zoom_percent + delta).clamp(50, 250);
        if (target != app_settings.chatbox_zoom_percent) {
            app_settings.chatbox_zoom_percent = target;
        } else {
            show_zoom_toast(target);
        }
    }

    public void reset_chatbox_zoom() {
        if (app_settings == null) return;
        if (app_settings.chatbox_zoom_percent != 100) {
            app_settings.chatbox_zoom_percent = 100;
        } else {
            show_zoom_toast(100);
        }
    }

    private void on_chatbox_zoom_changed() {
        if (app_settings == null) return;
        show_zoom_toast(app_settings.chatbox_zoom_percent.clamp(50, 250));
    }

    private void show_zoom_toast(int pct) {
        zoom_toast_label.label = @"$(pct)%";
        zoom_toast_revealer.reveal_child = true;
        if (zoom_toast_timeout_id != 0) {
            Source.remove(zoom_toast_timeout_id);
        }
        zoom_toast_timeout_id = Timeout.add(1000, () => {
            zoom_toast_timeout_id = 0;
            zoom_toast_revealer.reveal_child = false;
            return Source.REMOVE;
        });
    }

    private void dismiss_context_popovers() {
        if (context_menu_popover != null) {
            if (context_menu_popover.visible) {
                context_menu_popover.popdown();
            }
            if (context_menu_popover.get_parent() != null) {
                context_menu_popover.unparent();
            }
            context_menu_popover = null;
        }
        if (reaction_emoji_popover != null) {
            if (reaction_emoji_popover.visible) {
                reaction_emoji_popover.popdown();
            }
            if (reaction_emoji_popover.get_parent() != null) {
                reaction_emoji_popover.unparent();
            }
            reaction_emoji_popover = null;
        }
    }

    private void clear_context_actions() {
        foreach (string name in context_action_names) {
            context_action_group.remove_action(name);
        }
        context_action_names.clear();
    }

    private delegate void ContextActionCallback();

    private void register_context_action(string name, bool enabled, owned ContextActionCallback callback) {
        var sa = new SimpleAction(name, null);
        sa.set_enabled(enabled);
        sa.activate.connect(() => callback());
        context_action_group.add_action(sa);
        context_action_names.add(name);
    }

    private static bool is_descendant_of(Widget? w, Widget ancestor) {
        Widget? cur = w;
        while (cur != null) {
            if (cur == ancestor) return true;
            cur = cur.get_parent();
        }
        return false;
    }

    private void restore_focus_after_popover(Gtk.Window? win, Gtk.Widget? prev_focus) {
        if (win == null) return;
        Gtk.Widget? current_focus = win.get_focus();
        if (current_focus != null && is_descendant_of(current_focus, scrolled) && !(current_focus is TextView)) {
            if (prev_focus != null && prev_focus.get_mapped() && !is_descendant_of(prev_focus, scrolled)) {
                win.set_focus(prev_focus);
            } else {
                win.set_focus(null);
            }
        }
    }

    private bool handle_context_menu_click(double x, double y) {
        Gtk.Window? root_win = this.get_root() as Gtk.Window;
        Gtk.Widget? prev_focus = (root_win != null && !is_descendant_of(root_win.get_focus(), scrolled)) ? root_win.get_focus() : null;

        dismiss_context_popovers();
        clear_context_actions();

        Widget? picked = main.pick(x, y, PickFlags.DEFAULT);
        ImageAlbumWidget? hit_album = null;
        int hit_album_tile_idx = -1;
        FileWidget? hit_file_widget = null;

        Widget? cur = picked;
        while (cur != null && cur != main) {
            if (hit_album == null && cur is ImageAlbumWidget) {
                hit_album = (ImageAlbumWidget) cur;
                hit_album_tile_idx = hit_album.find_tile_index_for_widget(picked);
            }
            if (hit_file_widget == null && cur is FileWidget) {
                hit_file_widget = (FileWidget) cur;
            }
            cur = cur.get_parent();
        }

        // Find target row skeleton (by widget ancestry first, then Y coordinate fallback)
        ContentMetaItem? target_meta_item = null;
        ConversationItemSkeleton? target_skeleton = null;
        cur = picked;
        while (cur != null && cur != main && target_skeleton == null) {
            foreach (Plugins.MetaConversationItem item in item_item_skeletons.keys) {
                ConversationItemSkeleton sk = item_item_skeletons[item];
                if (sk.get_widget() == cur) {
                    target_skeleton = sk;
                    target_meta_item = item as ContentMetaItem;
                    break;
                }
            }
            cur = cur.get_parent();
        }

        if (target_skeleton == null) {
            double h = 0;
            foreach (Plugins.MetaConversationItem item in meta_items) {
                Widget? w = widgets[item];
                if (w == null || !w.visible) continue;
                h += w.get_allocated_height() + w.margin_top + w.margin_bottom;
                if (h >= y) {
                    if (item_item_skeletons.has_key(item)) {
                        target_skeleton = item_item_skeletons[item];
                        target_meta_item = item as ContentMetaItem;
                    }
                    break;
                }
            }
        }

        if (target_meta_item == null) {
            return false;
        }
        if (target_meta_item.in_edit_mode) {
            return false;
        }

        FileTransfer? tile_ft = null;
        if (hit_album != null && hit_album_tile_idx >= 0) {
            tile_ft = hit_album.get_transfer_at(hit_album_tile_idx);
            if (tile_ft != null) {
                foreach (ContentMetaItem ci in content_items) {
                    FileMetaItem? fm = ci as FileMetaItem;
                    if (fm != null && fm.file_transfer == tile_ft) {
                        target_meta_item = fm;
                        break;
                    }
                }
            }
        }

        double vx = x;
        double vy = y;
        main.translate_coordinates(this, x, y, out vx, out vy);

        var root_menu = new GLib.Menu();

        // 1. File / image actions section
        FileMetaItem? file_meta = target_meta_item as FileMetaItem;
        FileWidget? target_file_widget = hit_file_widget ?? (target_skeleton != null ? (target_skeleton.widget as FileWidget) : null);
        FileTransfer? action_ft = (hit_album != null && tile_ft != null) ? tile_ft : (file_meta != null ? file_meta.file_transfer : null);

        if (action_ft != null && ((hit_album != null && tile_ft != null) || target_file_widget != null)) {
            var file_section = new GLib.Menu();
            bool has_local_file = (action_ft.state == FileTransfer.State.COMPLETE && action_ft.path != null && action_ft.get_file() != null && action_ft.get_file().query_exists());
            if (has_local_file) {
                if (FileImageWidget.can_display(action_ft)) {
                    ImageAlbumWidget? album_ref = hit_album;
                    int tile_idx_ref = hit_album_tile_idx;
                    FileWidget? fw_ref = target_file_widget;
                    register_context_action("file-zoom", true, () => {
                        dismiss_context_popovers();
                        if (album_ref != null && tile_idx_ref >= 0) {
                            album_ref.open_lightbox_at(tile_idx_ref);
                        } else if (fw_ref != null) {
                            fw_ref.activate_action("file.zoom", null);
                        }
                    });
                    file_section.append("放大檢視", "ctx.file-zoom");
                }

                ImageAlbumWidget? album_ref_open = hit_album;
                FileTransfer ft_ref_open = action_ft;
                FileWidget? fw_ref_open = target_file_widget;
                register_context_action("file-open", true, () => {
                    dismiss_context_popovers();
                    if (album_ref_open != null) {
                        album_ref_open.open_transfer_file(ft_ref_open);
                    } else if (fw_ref_open != null) {
                        fw_ref_open.activate_action("file.open", null);
                    }
                });
                file_section.append("開啟", "ctx.file-open");

                ImageAlbumWidget? album_ref_save = hit_album;
                FileTransfer ft_ref_save = action_ft;
                FileWidget? fw_ref_save = target_file_widget;
                register_context_action("file-save-as", true, () => {
                    dismiss_context_popovers();
                    if (album_ref_save != null) {
                        album_ref_save.save_transfer_file_as(ft_ref_save);
                    } else if (fw_ref_save != null) {
                        fw_ref_save.activate_action("file.save_as", null);
                    }
                });
                file_section.append("另存新檔…", "ctx.file-save-as");
            } else if (action_ft.state == FileTransfer.State.IN_PROGRESS) {
                ImageAlbumWidget? album_ref_cancel = hit_album;
                FileTransfer ft_ref_cancel = action_ft;
                FileWidget? fw_ref_cancel = target_file_widget;
                register_context_action("file-cancel", true, () => {
                    dismiss_context_popovers();
                    if (album_ref_cancel != null) {
                        album_ref_cancel.cancel_transfer(ft_ref_cancel);
                    } else if (fw_ref_cancel != null) {
                        fw_ref_cancel.activate_action("file.cancel", null);
                    }
                });
                file_section.append("取消傳輸", "ctx.file-cancel");
            } else if ((action_ft.state == FileTransfer.State.NOT_STARTED || action_ft.state == FileTransfer.State.FAILED) &&
                       action_ft.direction == FileTransfer.DIRECTION_RECEIVED &&
                       !action_ft.sfs_sources.is_empty) {
                ImageAlbumWidget? album_ref_dl = hit_album;
                FileTransfer ft_ref_dl = action_ft;
                FileWidget? fw_ref_dl = target_file_widget;
                register_context_action("file-download", true, () => {
                    dismiss_context_popovers();
                    if (album_ref_dl != null) {
                        album_ref_dl.download_transfer(ft_ref_dl);
                    } else if (fw_ref_dl != null) {
                        fw_ref_dl.activate_action("file.download", null);
                    }
                });
                file_section.append("下載檔案", "ctx.file-download");
            }

            if (file_section.get_n_items() > 0) {
                root_menu.append_section(null, file_section);
            }
        }

        // 2. Message actions section (Reply, Add reaction, Edit, Retract)
        Gee.List<Plugins.MessageAction>? actions = target_meta_item.get_item_actions(Plugins.WidgetType.GTK4);
        if (actions != null && actions.size > 0) {
            var msg_section = new GLib.Menu();
            foreach (Plugins.MessageAction act in actions) {
                string label;
                switch (act.name) {
                    case "reply":
                        label = "回覆";
                        break;
                    case "reaction":
                        label = "新增回應表情…";
                        break;
                    case "correction":
                        label = "編輯訊息";
                        break;
                    case "retract":
                        label = (act.tooltip != null && act.tooltip.strip().length > 0) ? act.tooltip : "收回訊息";
                        break;
                    default:
                        label = (act.tooltip != null && act.tooltip.strip().length > 0) ? act.tooltip : act.name;
                        break;
                }

                string action_id = @"msg-$(act.name)";
                Plugins.MessageAction act_ref = act;
                if (act.name == "reaction") {
                    int anchor_x = (int) vx;
                    int anchor_y = (int) vy;
                    register_context_action(action_id, act.sensitive, () => {
                        dismiss_context_popovers();
                        var chooser = new EmojiChooser();
                        chooser.set_parent(this);
                        chooser.pointing_to = Gdk.Rectangle() { x = anchor_x, y = anchor_y, width = 1, height = 1 };
                        chooser.emoji_picked.connect((emoji) => {
                            if (act_ref.callback != null) {
                                act_ref.callback(new GLib.Variant.string(emoji));
                            }
                        });
                        chooser.closed.connect(() => {
                            if (reaction_emoji_popover == chooser) {
                                reaction_emoji_popover = null;
                                Idle.add(() => {
                                    if (chooser.get_parent() != null) {
                                        chooser.unparent();
                                    }
                                    restore_focus_after_popover(root_win, prev_focus);
                                    return Source.REMOVE;
                                });
                            }
                        });
                        reaction_emoji_popover = chooser;
                        chooser.popup();
                    });
                } else {
                    register_context_action(action_id, act.sensitive, () => {
                        dismiss_context_popovers();
                        if (act_ref.callback != null) {
                            act_ref.callback(null);
                        }
                    });
                }
                msg_section.append(label, @"ctx.$action_id");
            }
            if (msg_section.get_n_items() > 0) {
                root_menu.append_section(null, msg_section);
            }
        }

        if (root_menu.get_n_items() > 0) {
            var popover = new PopoverMenu.from_model(root_menu) {
                has_arrow = false,
                halign = Align.START
            };
            popover.set_parent(this);
            popover.pointing_to = Gdk.Rectangle() { x = (int) vx, y = (int) vy, width = 1, height = 1 };
            popover.closed.connect(() => {
                if (context_menu_popover == popover) {
                    context_menu_popover = null;
                    Idle.add(() => {
                        if (popover.get_parent() != null) {
                            popover.unparent();
                        }
                        restore_focus_after_popover(root_win, prev_focus);
                        return Source.REMOVE;
                    });
                }
            });
            context_menu_popover = popover;
            popover.popup();
        }

        // Always claim right-click over a message item so Gtk.Label's built-in clipboard menu never appears
        return true;
    }

    private DateTime? get_active_history_cutoff() {
        if (show_older_history_override || app_settings == null) return null;
        int days = app_settings.chatbox_display_days.clamp(0, 3650);
        if (days <= 0) return null;
        DateTime now_local = new DateTime.now_local();
        DateTime today_start = new DateTime.local(now_local.get_year(), now_local.get_month(), now_local.get_day_of_month(), 0, 0, 0);
        return today_start.add_days(-days).to_utc();
    }

    private void update_history_limit_banner() {
        if (conversation == null || app_settings == null) {
            history_limit_box.visible = false;
            return;
        }
        DateTime? cutoff = get_active_history_cutoff();
        if (cutoff == null) {
            history_limit_box.visible = false;
            return;
        }
        bool has_older = stream_interactor.get_module(ContentItemStore.IDENTITY).has_items_before(conversation, cutoff);
        if (!has_older) {
            history_limit_box.visible = false;
            return;
        }
        int days = app_settings.chatbox_display_days.clamp(1, 3650);
        history_limit_label.label = (content_items.size == 0)
            ? @"最近 $days 天內沒有對話"
            : @"僅顯示最近 $days 天內的對話";
        history_limit_box.visible = true;
    }

    private void on_chatbox_display_days_changed() {
        if (this.conversation == null) return;
        Conversation active_conv = this.conversation;
        show_older_history_override = false;
        clear();
        initialize_for_conversation_(active_conv);
        display_latest();
        at_current_content = true;
    }

    private void on_chatbox_message_style_changed() {
        if (this.conversation == null) return;
        Conversation active_conv = this.conversation;
        clear();
        initialize_for_conversation_(active_conv);
        display_latest();
        at_current_content = true;
    }

    private void on_item_retracted(Conversation retracted_conv, int content_item_id, string? log_entry_key, DateTime? item_time, string? file_name) {
        if (this.conversation == null || !this.conversation.equals(retracted_conv)) return;

        ContentMetaItem? target = null;
        foreach (ContentMetaItem ci in content_items) {
            if (ci.content_item.id == content_item_id) {
                target = ci;
                break;
            }
        }
        if (target == null) return;

        remove_item(target);
        cleanup_orphaned_date_separators();
        update_history_limit_banner();
    }

    private void cleanup_orphaned_date_separators() {
        var remaining_dates = new Gee.HashSet<string>();
        DateTime? earliest_date = null;
        foreach (ContentMetaItem ci in content_items) {
            if (ci.time == null) continue;
            DateTime local = ci.time.to_local();
            DateTime day = new DateTime.local(local.get_year(), local.get_month(), local.get_day_of_month(), 0, 0, 0);
            remaining_dates.add(local.format("%Y-%m-%d"));
            if (earliest_date == null || day.compare(earliest_date) < 0) {
                earliest_date = day;
            }
        }
        string? earliest_key = earliest_date != null ? earliest_date.format("%Y-%m-%d") : null;

        var orphans = new ArrayList<Plugins.MetaConversationItem>();
        foreach (Plugins.MetaConversationItem item in meta_items) {
            MetaDateItem? date_item = item as MetaDateItem;
            if (date_item == null || date_item.time == null) continue;
            string date_key = date_item.time.to_local().format("%Y-%m-%d");
            if (!remaining_dates.contains(date_key) || (earliest_key != null && date_key == earliest_key)) {
                orphans.add(date_item);
            }
        }
        foreach (Plugins.MetaConversationItem orphan in orphans) {
            remove_item(orphan);
        }
    }

    private void on_history_cleaned(Conversation? cleaned_conv, CleanupStats stats) {
        if (this.conversation == null) return;
        if (cleaned_conv != null && !this.conversation.equals(cleaned_conv)) return;
        Conversation active_conv = this.conversation;
        clear();
        initialize_for_conversation_(active_conv);
        display_latest();
        at_current_content = true;
    }

    private void on_history_restored(RestoreStats stats) {
        if (this.conversation == null) return;
        Conversation active_conv = this.conversation;
        clear();
        initialize_for_conversation_(active_conv);
        display_latest();
        at_current_content = true;
    }

    public void activate_last_message_correction() {
        Gee.BidirIterator<Plugins.MetaConversationItem> iter = content_items.bidir_iterator();
        iter.last();
        for (int i = 0; i < 10 && content_items.size > i; i++) {
            Plugins.MetaConversationItem item = iter.get();
            MessageMetaItem message_item = item as MessageMetaItem;
            if (message_item != null) {
                if ((conversation.type_ == Conversation.Type.CHAT && message_item.jid.equals_bare(conversation.account.bare_jid)) ||
                        (conversation.type_ == Conversation.Type.GROUPCHAT &&
                        message_item.jid.equals(stream_interactor.get_module(MucManager.IDENTITY).get_own_jid(conversation.counterpart, conversation.account)))) {
                    message_item.in_edit_mode = true;
                    break;
                }
            }
            iter.previous();
        }
    }

    private bool is_highlight_fixed() {
        foreach (Widget widget in action_buttons.values) {
            MenuButton? menu_button = widget as MenuButton;
            if (menu_button != null && menu_button.popover.visible) return true;

            ToggleButton? toggle_button = widget as ToggleButton;
            if (toggle_button != null && toggle_button.active) return true;
        }
        return false;
    }

    private void on_leave_notify_event() {
        if (is_highlight_fixed()) return;

        if (currently_highlighted != null) {
            currently_highlighted.remove_css_class("highlight");
            currently_highlighted = null;
        }
        message_menu_box.visible = false;
    }

    private void update_highlight(double x, double y) {
        if (is_highlight_fixed()) return;

        if (currently_highlighted != null && (last_y - y).abs() <= 2) {
            return;
        }

        last_y = y;

        // Get widget under pointer
        int h = 0;
        Widget? w = null;
        foreach (Plugins.MetaConversationItem item in meta_items) {
            Widget? widget = widgets[item];
            if (widget == null || !widget.visible) continue;
            h += widget.get_allocated_height() + widget.margin_top + widget.margin_bottom;
            if (h >= y) {
                w = widget;
                break;
            }
        };

        if (currently_highlighted != null) {
            currently_highlighted.remove_css_class("highlight");
        }

        currently_highlighted = null;
        current_meta_item = null;

        if (w == null) {
            update_message_menu();
            return;
        }

        // Get widget coordinates in main
        double widget_x, widget_y;
        w.translate_coordinates(main, 0, 0, out widget_x, out widget_y);

        // Get MessageItem
        foreach (Plugins.MetaConversationItem item in item_item_skeletons.keys) {
            if (item_item_skeletons[item].get_widget() == w) {
                current_meta_item = item as ContentMetaItem;
            }
        }

        update_message_menu();

        if (current_meta_item != null) {
            // Highlight widget
            currently_highlighted = w;
            currently_highlighted.add_css_class("highlight");

            // Move message menu
            message_menu_box.margin_top = (int)(widget_y + MESSAGE_MENU_BOX_OFFSET);
        }
    }

    private void update_message_menu() {
        if (current_meta_item == null) {
            message_menu_box.visible = false;
            return;
        }

        var current_message_actions = current_meta_item.get_item_actions(Plugins.WidgetType.GTK4);

        message_actions = current_meta_item.get_item_actions(Plugins.WidgetType.GTK4);

        if (message_actions != null) {
            message_menu_box.visible = true;

            foreach (Widget widget in action_buttons.values) {
                widget.visible = false;
            }

            // Configure as many buttons as we need with the actions for the current meta item
            foreach (var message_action in current_message_actions) {
                if (!action_buttons.has_key(message_action.name)) continue;
                Widget button_widget = action_buttons[message_action.name];
                button_widget.visible = true;
                if (message_action.name == "reaction") {
                    MenuButton button = (MenuButton) button_widget;
                    button.sensitive = message_action.sensitive;
                    button.icon_name = message_action.icon_name;
                    button.tooltip_text = Util.string_if_tooltips_active(message_action.tooltip);
                } else if (message_action.callback != null) {
                    Button button = (Button) button_widget;
                    button.sensitive = message_action.sensitive;
                    button.icon_name = message_action.icon_name;
                    button.tooltip_text = Util.string_if_tooltips_active(message_action.tooltip);
                }
            }
        } else {
            message_menu_box.visible = false;
        }
    }

    public void initialize_for_conversation(Conversation? conversation) {
        // Workaround for rendering issues
        if (firstLoad) {
            main.visible = false;
            Idle.add(() => {
                main.visible=true;
                return false;
            });
            firstLoad = false;
        }
        if (conversation == this.conversation && at_current_content) {
            // Just make sure we are scrolled down
            if (scrolled.vadjustment.value != scrolled.vadjustment.upper) {
                scroll_animation(scrolled.vadjustment.upper).play();
            }
            return;
        }
        clear();
        initialize_for_conversation_(conversation);
        display_latest();
        at_current_content = true;
        // Scroll to end
        scrolled.vadjustment.value = scrolled.vadjustment.upper;
    }

    private void scroll_and_highlight_item(Plugins.MetaConversationItem target, uint duration = 500) {
        Widget widget = null;
        int h = 0;
        foreach (Plugins.MetaConversationItem item in meta_items) {
            widget = widgets[item];
            if (target == item) {
                break;
            }
            h += widget.get_allocated_height();
        }
        if (widget != widgets[target]) {
            warning("Target item widget not reached");
            return;
        }
        double target_height = h - scrolled.vadjustment.page_size * 1/3;
        Adw.Animation animation = scroll_animation(target_height);
        animation.done.connect(() => {
            widget.remove_css_class("highlight-once");
            widget.add_css_class("highlight-once");
            Timeout.add(5000, () => {
                widget.remove_css_class("highlight-once");
                return false;
            });
        });
        animation.play();
    }

    private Adw.Animation scroll_animation(double target) {
        return new Adw.TimedAnimation(scrolled, scrolled.vadjustment.value, target, 500,
                new Adw.PropertyAnimationTarget(scrolled.vadjustment, "value")
        );
    }

    public void initialize_around_message(Conversation conversation, ContentItem content_item) {
        if (conversation == this.conversation) {
            ContentMetaItem? matching_item = content_items.first_match(it => it.content_item.id == content_item.id);
            if (matching_item != null) {
                scroll_and_highlight_item(matching_item);
                return;
            }
        }
        clear();
        initialize_for_conversation_(conversation);
        DateTime? cutoff = get_active_history_cutoff();
        if (cutoff != null && content_item.time.compare(cutoff) < 0) {
            show_older_history_override = true;
        }
        DateTime? active_cutoff = get_active_history_cutoff();
        Gee.List<ContentMetaItem> before_items = content_populator.populate_before(conversation, content_item, 40, active_cutoff);
        foreach (ContentMetaItem item in before_items) {
            do_insert_item(item);
        }
        ContentMetaItem meta_item = content_populator.get_content_meta_item(content_item);
        insert_new(meta_item);
        content_items.add(meta_item);
        meta_items.add(meta_item);

        Gee.List<ContentMetaItem> after_items = content_populator.populate_after(conversation, content_item, 40, active_cutoff);
        foreach (ContentMetaItem item in after_items) {
            do_insert_item(item);
        }
        if (after_items.size == 40) {
            at_current_content = false;
        }

        // Compute where to jump to for centered message, jump, highlight.
        reload_messages = false;
        Timeout.add(700, () => {
            scroll_and_highlight_item(meta_item, 300);
            reload_messages = true;
            return false;
        });
    }

    private void initialize_for_conversation_(Conversation? conversation) {
        if (this.conversation == conversation) {
            debug("Re-initialized for %s", conversation.counterpart.bare_jid.to_string());
        }
        // Deinitialize old conversation
        Dino.Application app = Dino.Application.get_default();
        if (this.conversation != null) {
            foreach (Plugins.ConversationAdditionPopulator populator in local_addition_populators) {
                populator.close(this.conversation);
            }
            foreach (Plugins.ConversationItemPopulator populator in app.plugin_registry.conversation_addition_populators) {
                populator.close(this.conversation);
            }
            foreach (Plugins.NotificationPopulator populator in app.plugin_registry.notification_populators) {
                populator.close(this.conversation);
            }
        }

        // Clear data structures
        clear_notifications();
        this.conversation = conversation;
        show_older_history_override = false;
        history_limit_box.visible = false;

        // Init for new conversation
        foreach (Plugins.ConversationAdditionPopulator populator in local_addition_populators) {
            populator.init(conversation, this, Plugins.WidgetType.GTK4);
        }
        foreach (Plugins.ConversationItemPopulator populator in app.plugin_registry.conversation_addition_populators) {
            populator.init(conversation, this, Plugins.WidgetType.GTK4);
        }
        content_populator.init(this, conversation, Plugins.WidgetType.GTK4);
        subscription_notification.init(conversation, this);
    }

    private void display_latest() {
        Gee.List<ContentMetaItem> items = content_populator.populate_latest(conversation, 40, get_active_history_cutoff());
        foreach (ContentMetaItem item in items) {
            do_insert_item(item);
        }

        Application app = GLib.Application.get_default() as Application;
        foreach (Plugins.NotificationPopulator populator in app.plugin_registry.notification_populators) {
            populator.init(conversation, this, Plugins.WidgetType.GTK4);
        }
        update_history_limit_banner();
        Idle.add(() => { on_value_notify(); return false; });
    }

    public void insert_item(Plugins.MetaConversationItem item) {
        if (meta_items.size > 0) {
            bool after_last = meta_items.last().time.compare(item.time) <= 0;
            bool within_range = compare_meta_items(meta_items.last(), item) > 0 && compare_meta_items(meta_items.first(), item) < 0;
            if (item is MetaDateItem) {
                within_range = compare_meta_items(meta_items.last(), item) >= 0 && compare_meta_items(meta_items.first(), item) <= 0;
            }
            bool accept = within_range || (at_current_content && after_last);
            if (!accept) {
                return;
            }
        }

        do_insert_item(item);
    }

    public void do_insert_item(Plugins.MetaConversationItem item) {
        lock (meta_items) {
            insert_new(item);
            if (item is ContentMetaItem) {
                content_items.add((ContentMetaItem)item);
            }
            meta_items.add(item);
        }

        inserted_item(item);
        schedule_album_regroup();
    }

    private void remove_item(Plugins.MetaConversationItem item) {
        if (item is FileMetaItem && album_widgets.has_key((FileMetaItem) item)) {
            album_widgets.unset((FileMetaItem) item);
        }
        Plugins.MetaConversationItem? lower_item = meta_items.lower(item);
        Plugins.MetaConversationItem? upper_item = meta_items.higher(item);

        ConversationItemSkeleton? skeleton = item_item_skeletons[item];
        if (current_meta_item == item || (skeleton != null && currently_highlighted == skeleton.get_widget())) {
            if (currently_highlighted != null) {
                currently_highlighted.remove_css_class("highlight");
                currently_highlighted = null;
            }
            current_meta_item = null;
            message_actions = null;
            message_menu_box.visible = false;
        }
        if (skeleton != null) {
            main.remove(skeleton.get_widget());
            widgets.unset(item);
            widget_order.remove(skeleton.get_widget());
            item_item_skeletons.unset(item);

            if (item is ContentMetaItem) {
                content_items.remove((ContentMetaItem)item);
            }
            meta_items.remove(item);
            skeleton.cleanup();
        }

        if (upper_item != null && item_item_skeletons.has_key(upper_item)) {
            item_item_skeletons[upper_item].show_skeleton = (lower_item == null || !can_merge(upper_item, lower_item));
        }

        removed_item(item);
        schedule_album_regroup();
    }

    public void on_add_meta_notification(Plugins.MetaConversationNotification notification) {
        Widget? widget = (Widget) notification.get_widget(Plugins.WidgetType.GTK4);
        if (widget != null) {
            add_notification(widget);
        }
    }

    public void on_remove_meta_notification(Plugins.MetaConversationNotification notification){
        Widget? widget = (Widget) notification.get_widget(Plugins.WidgetType.GTK4);
        if (widget != null) {
            remove_notification(widget);
        }
    }

    public void add_notification(Widget widget) {
        notifications.append(widget);
        Timeout.add(20, () => {
            notification_revealer.transition_duration = 200;
            notification_revealer.reveal_child = true;
            return false;
        });
    }

    public void remove_notification(Widget widget) {
        notification_revealer.reveal_child = false;
        notifications.remove(widget);
    }

    private Widget insert_new(Plugins.MetaConversationItem item) {
        Plugins.MetaConversationItem? lower_item = meta_items.lower(item);

        // Fill datastructure
        ConversationItemSkeleton item_skeleton = new ConversationItemSkeleton(stream_interactor, conversation, item);
        item_item_skeletons[item] = item_skeleton;
        int index = lower_item != null ? widget_order.index_of(item_item_skeletons[lower_item].get_widget()) + 1 : 0;
        widget_order.insert(index, item_skeleton.get_widget());

        // Insert widget
        widgets[item] = item_skeleton.get_widget();
        widgets[item].insert_after(main, item_item_skeletons.has_key(lower_item) ? item_item_skeletons[lower_item].get_widget() : null);

        if (lower_item != null) {
            if (can_merge(item, lower_item)) {
                item_skeleton.show_skeleton = false;
            } else {
                item_skeleton.show_skeleton = true;
            }
        } else {
            item_skeleton.show_skeleton = true;
        }

        Plugins.MetaConversationItem? upper_item = meta_items.higher(item);
        if (upper_item != null) {
            if (!can_merge(upper_item, item)) {
                ConversationItemSkeleton upper_skeleton = item_item_skeletons[upper_item];
                upper_skeleton.show_skeleton = true;
            }
        }

        // If an item from the past was added, add everything between that item and the (post-)first present item
        if (index == 0) {
            Dino.Application app = Dino.Application.get_default();
            DateTime end_time = (widget_order.size == 1) ? new DateTime.now_utc() : meta_items.higher(item).time;
            foreach (Plugins.ConversationAdditionPopulator populator in local_addition_populators) {
                populator.populate_timespan(conversation, item.time, end_time);
            }
            foreach (Plugins.ConversationAdditionPopulator populator in app.plugin_registry.conversation_addition_populators) {
                populator.populate_timespan(conversation, item.time, end_time);
            }
        }
        return item_skeleton.get_widget();
    }

    private bool can_merge(Plugins.MetaConversationItem upper_item /*more recent, displayed below*/, Plugins.MetaConversationItem lower_item /*less recent, displayed above*/) {
        return upper_item.time != null && lower_item.time != null &&
            upper_item.time.difference(lower_item.time) < TimeSpan.MINUTE &&
            upper_item.jid != null && lower_item.jid != null &&
            upper_item.jid.equals(lower_item.jid) &&
            upper_item.encryption == lower_item.encryption &&
            (upper_item.mark == Message.Marked.WONTSEND) == (lower_item.mark == Message.Marked.WONTSEND);
    }

    private void on_action_button_clicked(Widget widget, GLib.Variant? variant = null) {
        foreach (var action in message_actions) {
            if (action.name != widget.name) continue;
            action.callback(variant);
        }
    }

    private void on_upper_notify() {
        if (was_upper != null && was_page_size != null &&
                (scrolled.vadjustment.upper - was_upper).abs() < 0.5 &&
                (scrolled.vadjustment.page_size - was_page_size).abs() < 0.5) {
            return;
        }
        if (was_upper == null || scrolled.vadjustment.value >  was_upper - was_page_size - 1) { // scrolled down or content smaller than page size
            if (at_current_content) {
                Idle.add(() => {
                    // If we do this directly without Idle.add, scrolling down doesn't work properly
                    scrolled.vadjustment.value = scrolled.vadjustment.upper - scrolled.vadjustment.page_size; // scroll down
                    return false;
                });
            }
        } else if (scrolled.vadjustment.value < scrolled.vadjustment.upper - scrolled.vadjustment.page_size - 1) {
            scrolled.vadjustment.value = scrolled.vadjustment.upper - was_upper + scrolled.vadjustment.value; // stay at same content
        }
        was_upper = scrolled.vadjustment.upper;
        was_page_size = scrolled.vadjustment.page_size;
        was_value = scrolled.vadjustment.value;
        reloading_mutex.trylock();
        reloading_mutex.unlock();
    }

    private void on_value_notify() {
        if (scrolled.vadjustment.value < 400) {
            load_earlier_messages();
        } else if (scrolled.vadjustment.upper - (scrolled.vadjustment.value + scrolled.vadjustment.page_size) < 400) {
            load_later_messages();
        }
    }

    private void load_earlier_messages() {
        was_value = scrolled.vadjustment.value;
        if (!reloading_mutex.trylock()) return;
        if (content_items.size > 0) {
            Gee.List<ContentMetaItem> items = content_populator.populate_before(conversation, ((ContentMetaItem) content_items.first()).content_item, 20, get_active_history_cutoff());
            foreach (ContentMetaItem item in items) {
                do_insert_item(item);
            }
            if (items.size == 0) {
                reloading_mutex.unlock();
            }
        } else {
            reloading_mutex.unlock();
        }
    }

    private void load_later_messages() {
        if (!reloading_mutex.trylock()) return;
        if (content_items.size > 0 && !at_current_content) {
            Gee.List<ContentMetaItem> items = content_populator.populate_after(conversation, ((ContentMetaItem) content_items.last()).content_item, 20, get_active_history_cutoff());
            if (items.size == 0) {
                at_current_content = true;
                reloading_mutex.unlock();
            }
            foreach (ContentMetaItem item in items) {
                do_insert_item(item);
            }
        } else {
            reloading_mutex.unlock();
        }
    }

    private static int compare_content_meta_items(ContentMetaItem a, ContentMetaItem b) {
        return compare_meta_items(a, b);
    }

    private static int compare_meta_items(Plugins.MetaConversationItem a, Plugins.MetaConversationItem b) {
        int cmp1 = a.time.compare(b.time);
        if (cmp1 != 0) return cmp1;

        return a.secondary_sort_indicator - b.secondary_sort_indicator;
    }

    private void schedule_album_regroup() {
        if (album_regroup_idle_id != 0) return;
        album_regroup_idle_id = Idle.add(() => {
            album_regroup_idle_id = 0;
            regroup_image_albums();
            return false;
        });
    }

    private static bool is_album_image_item(Plugins.MetaConversationItem item) {
        FileMetaItem? fm = item as FileMetaItem;
        return fm != null && fm.is_image_transfer() && !fm.file_transfer.is_sticker();
    }

    private static bool can_group_album(FileMetaItem prev, FileMetaItem curr) {
        if (!prev.is_image_transfer() || !curr.is_image_transfer()) return false;
        if (prev.jid == null || curr.jid == null || !prev.jid.equals(curr.jid)) return false;
        if (prev.file_transfer.direction != curr.file_transfer.direction) return false;
        if (prev.encryption != curr.encryption) return false;
        if (prev.time == null || curr.time == null) return false;
        TimeSpan diff = curr.time.difference(prev.time).abs();
        return diff <= 60 * TimeSpan.SECOND;
    }

    private void regroup_image_albums() {
        if (conversation == null) return;

        var items_list = new ArrayList<Plugins.MetaConversationItem>();
        foreach (var item in meta_items) {
            items_list.add(item);
        }

        int i = 0;
        while (i < items_list.size) {
            Plugins.MetaConversationItem cur = items_list[i];
            if (!is_album_image_item(cur)) {
                i++;
                continue;
            }

            var run = new ArrayList<FileMetaItem>();
            run.add((FileMetaItem) cur);
            int j = i + 1;
            while (j < items_list.size && is_album_image_item(items_list[j])) {
                FileMetaItem next_fm = (FileMetaItem) items_list[j];
                if (!can_group_album(run[run.size - 1], next_fm)) break;
                run.add(next_fm);
                j++;
            }

            if (run.size >= 2) {
                FileMetaItem leader = run[0];
                var transfers = new ArrayList<FileTransfer>();
                foreach (var fm in run) {
                    transfers.add(fm.file_transfer);
                }

                if (item_item_skeletons.has_key(leader)) {
                    ConversationItemSkeleton leader_skel = item_item_skeletons[leader];
                    leader_skel.get_widget().visible = true;
                    ImageAlbumWidget album;
                    if (album_widgets.has_key(leader)) {
                        album = album_widgets[leader];
                        album.update_transfers(transfers);
                    } else {
                        album = new ImageAlbumWidget(transfers, stream_interactor);
                        album_widgets[leader] = album;
                    }
                    leader_skel.set_album_override_widget(album);
                }

                for (int k = 1; k < run.size; k++) {
                    FileMetaItem member = run[k];
                    if (album_widgets.has_key(member)) {
                        album_widgets.unset(member);
                    }
                    if (item_item_skeletons.has_key(member)) {
                        ConversationItemSkeleton member_skel = item_item_skeletons[member];
                        member_skel.set_album_override_widget(null);
                        member_skel.get_widget().visible = false;
                    }
                }
            } else {
                FileMetaItem single = run[0];
                if (album_widgets.has_key(single)) {
                    album_widgets.unset(single);
                }
                if (item_item_skeletons.has_key(single)) {
                    ConversationItemSkeleton single_skel = item_item_skeletons[single];
                    single_skel.set_album_override_widget(null);
                    single_skel.get_widget().visible = true;
                }
            }

            i = j;
        }
    }

    private void clear() {
        dismiss_context_popovers();
        if (album_regroup_idle_id != 0) {
            Source.remove(album_regroup_idle_id);
            album_regroup_idle_id = 0;
        }
        album_widgets.clear();
        currently_highlighted = null;
        current_meta_item = null;
        message_actions = null;
        message_menu_box.visible = false;
        was_upper = null;
        was_page_size = null;
        foreach (var skeleton in item_item_skeletons.values) {
            skeleton.cleanup();
        }
        item_item_skeletons.clear();
        foreach (Widget widget in widgets.values) {
            widget.unparent();
        }
        widgets.clear();
        foreach (var item in content_items) {
            item.dispose();
        }
        content_items.clear();
        meta_items.clear();
        widget_order.clear();

        Widget? notification = notifications.get_first_child();
        while (notification != null) {
            notifications.remove(notification);
            notification = notifications.get_first_child();
        }
    }

    private void clear_notifications() {
//        notifications.@foreach((widget) => { notifications.remove(widget); });
        notification_revealer.transition_duration = 0;
        notification_revealer.set_reveal_child(false);
    }
}

}
