using Gee;
using Gtk;

namespace Dino.Ui {

public class CustomEmojiPopover : Gtk.Popover {
    public signal void emoji_selected(CustomEmojiItem item);

    private const string TAB_RECENT = "__recent__";
    private const string TAB_ALL = "__all__";

    private CustomEmojiManager manager;
    private ulong packs_changed_id = 0;
    private ulong recent_changed_id = 0;

    private SearchEntry search_entry;
    private Box tabs_box;
    private Stack content_stack;
    private FlowBox flow_box;

    private string active_tab = TAB_ALL;
    private bool dirty = true;
    private bool updating_tabs = false;

    public CustomEmojiPopover(CustomEmojiManager manager) {
        this.manager = manager;

        var root = new Box(Orientation.VERTICAL, 6) {
            width_request = 380,
            height_request = 340,
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6
        };

        // Top search + action buttons
        var top_row = new Box(Orientation.HORIZONTAL, 4);
        search_entry = new SearchEntry() {
            placeholder_text = "搜尋自訂表情...",
            hexpand = true
        };
        search_entry.search_changed.connect(rebuild_grid);

        var refresh_btn = new Button.from_icon_name("view-refresh-symbolic") {
            tooltip_text = "重新掃描表情包目錄"
        };
        refresh_btn.add_css_class("flat");
        refresh_btn.clicked.connect(() => {
            manager.reload();
        });

        var open_btn = new Button.from_icon_name("folder-open-symbolic") {
            tooltip_text = "開啟表情包資料夾"
        };
        open_btn.add_css_class("flat");
        open_btn.clicked.connect(() => {
            manager.open_emoji_folder();
        });

        top_row.append(search_entry);
        top_row.append(refresh_btn);
        top_row.append(open_btn);
        root.append(top_row);

        // Category tab bar
        tabs_box = new Box(Orientation.HORIZONTAL, 4);
        var tabs_scroll = new ScrolledWindow() {
            hscrollbar_policy = PolicyType.AUTOMATIC,
            vscrollbar_policy = PolicyType.NEVER,
            child = tabs_box
        };
        root.append(tabs_scroll);

        // Main content stack: grid / empty
        content_stack = new Stack() {
            vexpand = true,
            hexpand = true
        };

        flow_box = new FlowBox() {
            selection_mode = SelectionMode.NONE,
            min_children_per_line = 5,
            max_children_per_line = 6,
            homogeneous = true,
            column_spacing = 4,
            row_spacing = 4,
            valign = Align.START
        };
        var grid_scroll = new ScrolledWindow() {
            hscrollbar_policy = PolicyType.NEVER,
            vscrollbar_policy = PolicyType.AUTOMATIC,
            vexpand = true,
            hexpand = true,
            child = flow_box
        };
        content_stack.add_named(grid_scroll, "grid");

        var empty_box = new Box(Orientation.VERTICAL, 10) {
            valign = Align.CENTER,
            halign = Align.CENTER,
            margin_start = 16,
            margin_end = 16
        };
        var empty_label = new Label("尚無自訂表情圖檔\n請將 PNG / WebP / GIF / JPG 放入表情包資料夾\n（可用子資料夾分類）") {
            justify = Justification.CENTER,
            wrap = true
        };
        empty_label.add_css_class("dim-label");
        var empty_open_btn = new Button.with_label("開啟表情包資料夾") {
            halign = Align.CENTER
        };
        empty_open_btn.clicked.connect(() => {
            manager.open_emoji_folder();
        });
        empty_box.append(empty_label);
        empty_box.append(empty_open_btn);
        content_stack.add_named(empty_box, "empty");

        root.append(content_stack);
        this.child = root;

        packs_changed_id = manager.packs_changed.connect(() => {
            dirty = true;
            if (this.visible) {
                refresh_all();
            }
        });
        recent_changed_id = manager.recent_changed.connect(() => {
            dirty = true;
            if (this.visible) {
                refresh_all();
            }
        });

        ((Gtk.Widget) this).map.connect(() => {
            if (dirty) {
                refresh_all();
            }
        });
    }

    public override void dispose() {
        if (packs_changed_id != 0) {
            manager.disconnect(packs_changed_id);
            packs_changed_id = 0;
        }
        if (recent_changed_id != 0) {
            manager.disconnect(recent_changed_id);
            recent_changed_id = 0;
        }
        base.dispose();
    }

    private void refresh_all() {
        dirty = false;
        rebuild_tabs();
        rebuild_grid();
    }

    private void add_tab_button(string tab_id, string label_text) {
        var btn = new ToggleButton.with_label(label_text) {
            active = (active_tab == tab_id)
        };
        btn.add_css_class("flat");
        btn.toggled.connect(() => {
            if (updating_tabs) return;
            if (btn.active) {
                active_tab = tab_id;
                updating_tabs = true;
                Widget? w = tabs_box.get_first_child();
                while (w != null) {
                    var tb = w as ToggleButton;
                    if (tb != null && tb != btn) {
                        tb.active = false;
                    }
                    w = w.get_next_sibling();
                }
                updating_tabs = false;
                rebuild_grid();
            } else if (active_tab == tab_id) {
                // Keep active tab selected
                updating_tabs = true;
                btn.active = true;
                updating_tabs = false;
            }
        });
        tabs_box.append(btn);
    }

    private void rebuild_tabs() {
        updating_tabs = true;
        Widget? child = tabs_box.get_first_child();
        while (child != null) {
            Widget? next = child.get_next_sibling();
            tabs_box.remove(child);
            child = next;
        }

        var recent = manager.get_recent_items();
        var packs = manager.get_packs();

        bool tab_exists = (active_tab == TAB_ALL) || (active_tab == TAB_RECENT && recent.size > 0);
        if (!tab_exists) {
            foreach (var p in packs) {
                if (p.name == active_tab) {
                    tab_exists = true;
                    break;
                }
            }
        }
        if (!tab_exists) {
            active_tab = TAB_ALL;
        }

        if (recent.size > 0) {
            add_tab_button(TAB_RECENT, "最近");
        }
        add_tab_button(TAB_ALL, "全部");
        foreach (var p in packs) {
            add_tab_button(p.name, p.name);
        }
        updating_tabs = false;
    }

    private void rebuild_grid() {
        Widget? child = flow_box.get_first_child();
        while (child != null) {
            Widget? next = child.get_next_sibling();
            flow_box.remove(child);
            child = next;
        }

        if (manager.get_total_emoji_count() == 0) {
            content_stack.set_visible_child_name("empty");
            return;
        }

        string query = search_entry.text.strip().down();
        var items = new ArrayList<CustomEmojiItem>();

        if (query.length > 0) {
            foreach (var p in manager.get_packs()) {
                foreach (var it in p.items) {
                    if (it.name.down().contains(query) || p.name.down().contains(query)) {
                        items.add(it);
                    }
                }
            }
        } else if (active_tab == TAB_RECENT) {
            foreach (var it in manager.get_recent_items()) {
                items.add(it);
            }
        } else if (active_tab == TAB_ALL) {
            foreach (var p in manager.get_packs()) {
                foreach (var it in p.items) {
                    items.add(it);
                }
            }
        } else {
            foreach (var p in manager.get_packs()) {
                if (p.name == active_tab) {
                    foreach (var it in p.items) {
                        items.add(it);
                    }
                    break;
                }
            }
        }

        foreach (var it in items) {
            var pic = new Picture() {
                width_request = 44,
                height_request = 44,
                can_shrink = true,
                halign = Align.CENTER,
                valign = Align.CENTER
            };
            Gdk.Texture? tex = manager.get_thumbnail(it, 48);
            if (tex != null) {
                pic.paintable = tex;
            }
            var btn = new Button() {
                child = pic,
                width_request = 54,
                height_request = 54,
                tooltip_text = it.is_gif ? @"$(it.name) (GIF)" : it.name
            };
            btn.add_css_class("flat");
            CustomEmojiItem captured = it;
            btn.clicked.connect(() => {
                emoji_selected(captured);
            });
            flow_box.insert(btn, -1);
        }

        content_stack.set_visible_child_name("grid");
    }
}

}
