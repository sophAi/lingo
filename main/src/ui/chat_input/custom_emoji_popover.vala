using Gee;
using Gtk;

namespace Dino.Ui {

public class CustomEmojiPopover : Gtk.Popover {
    public signal void unicode_emoji_selected(string emoji);
    public signal void emoji_selected(CustomEmojiItem item);
    public signal void open_system_emoji_requested();

    public const string TAB_RECENT = "__recent__";
    public const string TAB_EMOJI = "__emoji__";
    private const string TAB_CUSTOM_EMPTY = "__custom_empty__";

    private struct BuiltinEmoji {
        string emoji;
        string keywords;
    }

    private const BuiltinEmoji[] BUILTIN_EMOJIS = {
        // Smileys & Emotions
        {"😀", "笑臉 開心 微笑 grin smile happy"},
        {"😃", "大笑 開心 smiley happy"},
        {"😄", "開心 笑 smile laugh happy"},
        {"😁", "露齒笑 開心 grin beaming"},
        {"😆", "哈哈 大笑 laugh squinting"},
        {"😅", "苦笑 尷尬 汗 sweat smile awkward"},
        {"🤣", "笑翻 爆笑 rofl laughing"},
        {"😂", "笑哭 哈哈 joy laugh lol"},
        {"🙂", "微笑 slightly smiling"},
        {"🙃", "倒臉 無奈 upside down"},
        {"😉", "眨眼 調皮 wink"},
        {"😊", "害羞 微笑 blush happy"},
        {"😇", "天使 乖 innocent angel"},
        {"🥰", "愛心 喜歡 撒嬌 hearts smiling love"},
        {"😍", "眼冒愛心 喜歡 heart eyes love"},
        {"🤩", "崇拜 星星眼 star struck wow"},
        {"😘", "飛吻 親親 kiss blowing"},
        {"😗", "親親 kissing"},
        {"☺️", "溫暖 微笑 warm smile"},
        {"😚", "閉眼親親 kiss blush"},
        {"😙", "微笑親親 kiss smile"},
        {"🥲", "含淚微笑 感動 smiling tear"},
        {"😋", "好吃 吐舌 yum delicious"},
        {"😛", "吐舌 調皮 tongue"},
        {"😜", "眨眼吐舌 wink tongue silly"},
        {"🤪", "搞怪 wacky silly"},
        {"😝", "吐舌大笑 squinting tongue"},
        {"🤑", "發財 錢 money rich"},
        {"🤗", "抱抱 hug"},
        {"🤭", "偷笑 捂嘴 giggle oops"},
        {"🤫", "噓 安靜 shush quiet"},
        {"🤔", "思考 嗯 thinking hmm"},
        {"🤐", "閉嘴 拉鍊 zipper mouth"},
        {"🤨", "挑眉 懷疑 raised eyebrow"},
        {"😐", "無語 面無表情 neutral meh"},
        {"😑", "無言 無奈 expressionless"},
        {"😶", "沉默 無言 no mouth"},
        {"😏", "得意 邪笑 smirk"},
        {"😒", "不爽 無奈 unamused"},
        {"🙄", "翻白眼 eye roll"},
        {"😬", "尷尬 咬牙 grimace awkward"},
        {"😌", "放心 安心 relieved"},
        {"😔", "難過 失落 pensive sad"},
        {"😪", "想睡 睏 sleepy tired"},
        {"🤤", "流口水 drooling"},
        {"😴", "睡覺 晚安 sleeping zzz"},
        {"😷", "口罩 生病 mask sick"},
        {"🤒", "發燒 體溫計 fever sick"},
        {"🤕", "受傷 繃帶 bandage hurt"},
        {"🤢", "噁心 想吐 nauseated"},
        {"🤮", "嘔吐 vomit sick"},
        {"🤧", "打噴嚏 感冒 sneeze"},
        {"🥵", "好熱 炎熱 hot"},
        {"🥶", "好冷 結冰 cold"},
        {"🥴", "頭暈 醉 woozy dizzy"},
        {"😵", "暈倒 dizzy"},
        {"🤯", "爆炸 震驚 mind blown"},
        {"🤠", "牛仔 cowboy"},
        {"🥳", "慶祝 派對 party celebrate"},
        {"🥸", "偽裝 disguise"},
        {"😎", "酷 墨鏡 cool sunglasses"},
        {"🤓", "書呆子 眼鏡 nerd"},
        {"🧐", "端詳 monocle"},
        {"😕", "困惑 confused"},
        {"😟", "擔心 worried"},
        {"🙁", "不開心 frown"},
        {"😮", "哇 驚訝 open mouth wow"},
        {"😯", "驚訝 hushed"},
        {"😲", "震驚 astonished shocked"},
        {"😳", "臉紅 害羞 flushed"},
        {"🥺", "拜託 可憐 pleading puppy"},
        {"😦", "皺眉驚訝 frowning open"},
        {"😧", "痛苦 anguished"},
        {"😨", "害怕 fearful scared"},
        {"😰", "冒冷汗 焦慮 anxious sweat"},
        {"😥", "鬆口氣 難過 sad relieved"},
        {"😢", "哭 傷心 cry sad"},
        {"😭", "大哭 淚崩 sob crying"},
        {"😱", "尖叫 嚇死 scream shocked"},
        {"😖", "苦惱 confounded"},
        {"😣", "忍耐 persevering"},
        {"😞", "失望 disappointed"},
        {"😓", "累 汗 downcast sweat"},
        {"😩", "累死了 weary tired"},
        {"😫", "疲憊 tired exhausted"},
        {"🥱", "打哈欠 yawn"},
        {"😤", "生氣 哼 triumph hmph"},
        {"😡", "憤怒 暴怒 rage angry mad"},
        {"😠", "生氣 angry"},
        {"🤬", "罵髒話 swearing angry"},
        {"😈", "小惡魔 smiling imp"},
        {"💀", "骷髏 笑死 skull dead"},
        {"💩", "大便 poop"},
        {"🤡", "小丑 clown"},
        {"👻", "鬼 ghost"},
        {"👽", "外星人 alien"},
        {"🤖", "機器人 robot"},
        {"😺", "貓笑 smiley cat"},
        {"😸", "貓大笑 grin cat"},
        {"😹", "貓笑哭 joy cat"},
        {"😻", "貓愛心 heart eyes cat"},
        {"🙀", "貓嚇到 weary cat"},

        // Gestures & People
        {"👋", "揮手 嗨 你好 掰掰 wave hello bye"},
        {"🤚", "舉手 raised back hand"},
        {"✋", "手 停止 stop hand"},
        {"👌", "OK 沒問題 好 ok perfect"},
        {"🤌", "捏手指 pinched"},
        {"✌️", "勝利 耶 peace victory"},
        {"🤞", "祝福 希望 crossed fingers luck"},
        {"🤟", "愛你 love you"},
        {"🤘", "搖滾 rock"},
        {"🤙", "打電話 666 call me"},
        {"👈", "左 point left"},
        {"👉", "右 point right"},
        {"👆", "上 point up"},
        {"👇", "下 point down"},
        {"☝️", "注意 一 index up"},
        {"👍", "讚 好棒 thumbs up good ok like"},
        {"👎", "倒讚 不好 thumbs down bad"},
        {"✊", "加油 拳頭 fist"},
        {"👊", "擊拳 punch bump"},
        {"👏", "拍手 鼓掌 clap applause"},
        {"🙌", "舉雙手 歡呼 hooray"},
        {"👐", "張開手 open hands"},
        {"🤝", "握手 合作 handshake deal"},
        {"🙏", "拜託 謝謝 祈禱 pray thanks please"},
        {"💪", "肌肉 加油 強 muscle strong"},
        {"🫡", "敬禮 收到 salute roger"},
        {"🫶", "比愛心 heart hands"},
        {"🤦", "扶額 無奈 facepalm"},
        {"🤷", "聳肩 不知道 shrug"},

        // Hearts & Symbols
        {"❤️", "愛心 紅心 喜歡 heart love red"},
        {"🧡", "橘愛心 orange heart"},
        {"💛", "黃愛心 yellow heart"},
        {"💚", "綠愛心 green heart"},
        {"💙", "藍愛心 blue heart"},
        {"💜", "紫愛心 purple heart"},
        {"🖤", "黑愛心 black heart"},
        {"🤍", "白愛心 white heart"},
        {"💔", "心碎 broken heart"},
        {"❣️", "愛心驚嘆 heart exclamation"},
        {"💕", "雙愛心 two hearts"},
        {"💞", "愛心 sparkling"},
        {"💖", "閃亮愛心 sparkling heart"},
        {"💗", "心跳 growing heart"},
        {"💯", "一百分 滿分 100"},
        {"💢", "生氣 怒 anger"},
        {"💥", "爆炸 boom collision"},
        {"💫", "頭暈 星星 dizzy"},
        {"💦", "汗滴 水 sweat"},
        {"💤", "睡覺 zzz sleep"},
        {"🔥", "火 熱門 厲害 fire hot lit"},
        {"✨", "閃亮 星星 sparkles"},
        {"⭐", "星星 star"},
        {"🌟", "閃耀星星 glowing star"},
        {"🎉", "慶祝 彩花 party tada"},
        {"🎊", "彩球 confetti"},
        {"🎈", "氣球 balloon"},
        {"🎁", "禮物 gift present"},
        {"✅", "打勾 完成 check ok done"},
        {"❌", "叉叉 錯誤 cross no wrong"},
        {"❗", "驚嘆號 注意 exclamation"},
        {"❓", "問號 疑惑 question"},
        {"💡", "燈泡 點子 bulb idea"},
        {"📌", "釘選 pin"},
        {"⏰", "鬧鐘 時間 alarm clock"},
        {"⌛", "沙漏 等待 hourglass"},
        {"💰", "錢袋 money bag"},
        {"💎", "鑽石 diamond"},
        {"🏆", "獎盃 冠軍 trophy win"},
        {"🎵", "音樂 音符 music note"},

        // Animals & Nature
        {"🐶", "狗 dog puppy"},
        {"🐱", "貓 cat kitty"},
        {"🐭", "老鼠 mouse"},
        {"🐰", "兔子 rabbit bunny"},
        {"🐻", "熊 bear"},
        {"🐼", "熊貓 panda"},
        {"🦊", "狐狸 fox"},
        {"🐸", "青蛙 frog"},
        {"🐧", "企鵝 penguin"},
        {"🐦", "鳥 bird"},
        {"🌸", "櫻花 flower cherry blossom"},
        {"🌹", "玫瑰 rose"},
        {"🌻", "向日葵 sunflower"},
        {"🍀", "幸運草 clover luck"},
        {"🌈", "彩虹 rainbow"},
        {"☀️", "太陽 晴天 sun sunny"},
        {"🌧️", "下雨 rain"},
        {"❄️", "雪 下雪 snow"},
        {"🌙", "月亮 晚安 moon night"},

        // Food & Drink
        {"☕", "咖啡 coffee"},
        {"🍵", "茶 綠茶 tea"},
        {"🧋", "珍奶 珍珠奶茶 bubble tea boba"},
        {"🍺", "啤酒 乾杯 beer cheers"},
        {"🍻", "乾杯 cheers beers"},
        {"🍰", "蛋糕 cake"},
        {"🎂", "生日蛋糕 birthday cake"},
        {"🍕", "披薩 pizza"},
        {"🍔", "漢堡 burger"},
        {"🍜", "拉麵 麵 ramen noodles"},
        {"🍣", "壽司 sushi"},
        {"🍦", "冰淇淋 ice cream"},
        {"🍎", "蘋果 apple"},
        {"🍌", "香蕉 banana"},
        {"🍉", "西瓜 watermelon"},
        {"🍿", "爆米花 popcorn"},

        // Objects & Activities
        {"💻", "電腦 筆電 laptop computer"},
        {"📱", "手機 phone mobile"},
        {"📷", "相機 拍照 camera photo"},
        {"🎮", "遊戲 電玩 game gaming"},
        {"🚀", "火箭 rocket"},
        {"✈️", "飛機 出國 airplane travel"},
        {"🚗", "汽車 開車 car"},
        {"🏠", "家 回家 home house"},
        {"📝", "筆記 紀錄 memo note"},
        {"📎", "迴紋針 檔案 paperclip"}
    };

    private CustomEmojiManager manager;
    private ulong packs_changed_id = 0;
    private ulong recent_changed_id = 0;
    private ulong preview_size_changed_id = 0;

    private Box root;
    private SearchEntry search_entry;
    private Button refresh_btn;
    private Button open_btn;
    private Box tabs_box;
    private Stack content_stack;
    private FlowBox flow_box;
    private Box emoji_footer_box;
    private ScrolledWindow grid_scroll;
    private Scrollbar grid_vscrollbar;
    private ScrolledWindow tabs_scroll;
    private Scrollbar tabs_hscrollbar;

    private string active_tab = TAB_EMOJI;
    private bool dirty = true;
    private bool updating_tabs = false;
    private bool _custom_packs_enabled = true;
    private int custom_preview_size = 64;
    private uint grid_generation = 0;
    private uint batch_idle_id = 0;
    private uint vbar_sync_idle_id = 0;
    private uint hbar_sync_idle_id = 0;
    private bool is_disposed = false;
    private const int BATCH_SIZE = 24;

    public bool custom_packs_enabled {
        get { return _custom_packs_enabled; }
        set {
            if (_custom_packs_enabled == value) return;
            _custom_packs_enabled = value;
            refresh_btn.visible = value;
            open_btn.visible = value;
            dirty = true;
            if (this.visible) {
                refresh_all();
            }
        }
    }

    public int get_custom_preview_size() {
        return custom_preview_size;
    }

    private void apply_preview_size_layout(int sz) {
        if (root == null) return;
        if (sz <= 52) {
            root.width_request = 400;
            root.height_request = 380;
        } else if (sz <= 68) {
            root.width_request = 430;
            root.height_request = 410;
        } else if (sz <= 84) {
            root.width_request = 496;
            root.height_request = 440;
        } else if (sz <= 100) {
            root.width_request = 468;
            root.height_request = 470;
        } else if (sz <= 116) {
            root.width_request = 532;
            root.height_request = 500;
        } else {
            root.width_request = 596;
            root.height_request = 520;
        }
    }

    public CustomEmojiPopover(CustomEmojiManager manager) {
        this.manager = manager;
        this.custom_preview_size = manager.get_preview_size().clamp(40, 160);
        this.add_css_class("lingo-emoji-popover");

        root = new Box(Orientation.VERTICAL, 6) {
            width_request = 400,
            height_request = 380,
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6
        };
        apply_preview_size_layout(this.custom_preview_size);

        // Top search + action buttons
        var top_row = new Box(Orientation.HORIZONTAL, 4);
        search_entry = new SearchEntry() {
            placeholder_text = "搜尋表情或表情包...",
            hexpand = true
        };
        search_entry.search_changed.connect(rebuild_grid);

        refresh_btn = new Button.from_icon_name("view-refresh-symbolic") {
            tooltip_text = "重新掃描表情包目錄"
        };
        refresh_btn.add_css_class("flat");
        refresh_btn.add_css_class("lingo-emoji-tool-btn");
        refresh_btn.clicked.connect(() => {
            manager.reload();
        });

        open_btn = new Button.from_icon_name("folder-open-symbolic") {
            tooltip_text = "開啟表情包資料夾"
        };
        open_btn.add_css_class("flat");
        open_btn.add_css_class("lingo-emoji-tool-btn");
        open_btn.clicked.connect(() => {
            manager.open_emoji_folder();
        });

        top_row.append(search_entry);
        top_row.append(refresh_btn);
        top_row.append(open_btn);
        root.append(top_row);

        // Main content stack: grid / empty_recent / empty_custom / empty_search
        content_stack = new Stack() {
            vexpand = true,
            hexpand = true
        };

        flow_box = new FlowBox() {
            selection_mode = SelectionMode.NONE,
            min_children_per_line = 6,
            max_children_per_line = 7,
            homogeneous = false,
            column_spacing = 4,
            row_spacing = 4,
            valign = Align.START
        };
        grid_scroll = new ScrolledWindow() {
            hscrollbar_policy = PolicyType.NEVER,
            vscrollbar_policy = PolicyType.EXTERNAL,
            vexpand = true,
            hexpand = true,
            child = flow_box
        };
        grid_vscrollbar = new Scrollbar(Orientation.VERTICAL, grid_scroll.vadjustment);
        grid_vscrollbar.add_css_class("lingo-emoji-grid-vscrollbar");
        grid_vscrollbar.visible = false;
        grid_scroll.vadjustment.notify["upper"].connect(schedule_vbar_sync);
        grid_scroll.vadjustment.notify["page-size"].connect(schedule_vbar_sync);
        grid_scroll.vadjustment.changed.connect(schedule_vbar_sync);
        var grid_container = new Box(Orientation.HORIZONTAL, 4) {
            vexpand = true,
            hexpand = true
        };
        grid_container.append(grid_scroll);
        grid_container.append(grid_vscrollbar);
        content_stack.add_named(grid_container, "grid");

        var empty_recent_box = new Box(Orientation.VERTICAL, 8) {
            valign = Align.CENTER,
            halign = Align.CENTER
        };
        var empty_recent_lbl = new Label("尚未有最近使用的表情") {
            justify = Justification.CENTER
        };
        empty_recent_lbl.add_css_class("dim-label");
        empty_recent_box.append(empty_recent_lbl);
        content_stack.add_named(empty_recent_box, "empty_recent");

        var empty_search_box = new Box(Orientation.VERTICAL, 8) {
            valign = Align.CENTER,
            halign = Align.CENTER
        };
        var empty_search_lbl = new Label("找不到符合的表情") {
            justify = Justification.CENTER
        };
        empty_search_lbl.add_css_class("dim-label");
        empty_search_box.append(empty_search_lbl);
        content_stack.add_named(empty_search_box, "empty_search");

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
        empty_open_btn.add_css_class("lingo-emoji-action-btn");
        empty_open_btn.clicked.connect(() => {
            manager.open_emoji_folder();
        });
        empty_box.append(empty_label);
        empty_box.append(empty_open_btn);
        content_stack.add_named(empty_box, "empty_custom");

        root.append(content_stack);

        // Footer bar for Emoji tab: "更多…" button opening system Gtk.EmojiChooser
        emoji_footer_box = new Box(Orientation.VERTICAL, 4);
        emoji_footer_box.append(new Separator(Orientation.HORIZONTAL));
        var footer_row = new Box(Orientation.HORIZONTAL, 6);
        var hint_lbl = new Label("找不到想要的 Emoji？") {
            xalign = 0,
            hexpand = true
        };
        hint_lbl.add_css_class("dim-label");
        var more_btn = new Button.with_label("更多…") {
            tooltip_text = "開啟系統完整 Emoji 選擇器"
        };
        more_btn.add_css_class("lingo-emoji-action-btn");
        more_btn.clicked.connect(() => {
            open_system_emoji_requested();
        });
        footer_row.append(hint_lbl);
        footer_row.append(more_btn);
        emoji_footer_box.append(footer_row);
        root.append(emoji_footer_box);

        // Category tab bar pinned at bottom with dedicated horizontal scrollbar strictly underneath
        root.append(new Separator(Orientation.HORIZONTAL));
        tabs_box = new Box(Orientation.HORIZONTAL, 4) {
            margin_top = 2,
            margin_bottom = 2
        };
        tabs_scroll = new ScrolledWindow() {
            hscrollbar_policy = PolicyType.EXTERNAL,
            vscrollbar_policy = PolicyType.NEVER,
            propagate_natural_height = true,
            child = tabs_box
        };
        tabs_hscrollbar = new Scrollbar(Orientation.HORIZONTAL, tabs_scroll.hadjustment);
        tabs_hscrollbar.add_css_class("lingo-emoji-tabs-scrollbar");
        tabs_scroll.hadjustment.notify["upper"].connect(schedule_hbar_sync);
        tabs_scroll.hadjustment.notify["page-size"].connect(schedule_hbar_sync);
        tabs_scroll.hadjustment.changed.connect(schedule_hbar_sync);
        tabs_hscrollbar.visible = false;
        var tabs_bar = new Box(Orientation.VERTICAL, 2);
        tabs_bar.add_css_class("lingo-emoji-tabs-bar");
        tabs_bar.append(tabs_scroll);
        tabs_bar.append(tabs_hscrollbar);
        root.append(tabs_bar);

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
        preview_size_changed_id = manager.preview_size_changed.connect((sz) => {
            if (is_disposed) return;
            custom_preview_size = sz.clamp(40, 160);
            apply_preview_size_layout(custom_preview_size);
            dirty = true;
            rebuild_grid();
        });

        ((Gtk.Widget) this).map.connect(() => {
            if (dirty) {
                refresh_all();
            }
        });

        refresh_all();
    }

    public override void dispose() {
        is_disposed = true;
        grid_generation++;
        cancel_pending_batch();
        if (vbar_sync_idle_id != 0) {
            Source.remove(vbar_sync_idle_id);
            vbar_sync_idle_id = 0;
        }
        if (hbar_sync_idle_id != 0) {
            Source.remove(hbar_sync_idle_id);
            hbar_sync_idle_id = 0;
        }
        if (packs_changed_id != 0) {
            manager.disconnect(packs_changed_id);
            packs_changed_id = 0;
        }
        if (recent_changed_id != 0) {
            manager.disconnect(recent_changed_id);
            recent_changed_id = 0;
        }
        if (preview_size_changed_id != 0) {
            manager.disconnect(preview_size_changed_id);
            preview_size_changed_id = 0;
        }
        base.dispose();
    }

    private void cancel_pending_batch() {
        if (batch_idle_id != 0) {
            Source.remove(batch_idle_id);
            batch_idle_id = 0;
        }
    }

    private void schedule_vbar_sync() {
        if (is_disposed || vbar_sync_idle_id != 0) return;
        vbar_sync_idle_id = Idle.add_full(Priority.DEFAULT, () => {
            vbar_sync_idle_id = 0;
            if (is_disposed || grid_scroll == null || grid_vscrollbar == null) return Source.REMOVE;
            bool need = (grid_scroll.vadjustment.upper > grid_scroll.vadjustment.page_size + 1.0);
            if (grid_vscrollbar.visible != need) {
                grid_vscrollbar.visible = need;
            }
            return Source.REMOVE;
        });
    }

    private void schedule_hbar_sync() {
        if (is_disposed || hbar_sync_idle_id != 0) return;
        hbar_sync_idle_id = Idle.add_full(Priority.DEFAULT, () => {
            hbar_sync_idle_id = 0;
            if (is_disposed || tabs_scroll == null || tabs_hscrollbar == null) return Source.REMOVE;
            bool need = (tabs_scroll.hadjustment.upper > tabs_scroll.hadjustment.page_size + 1.0);
            if (tabs_hscrollbar.visible != need) {
                tabs_hscrollbar.visible = need;
            }
            return Source.REMOVE;
        });
    }

    public void select_tab(string tab_id) {
        active_tab = tab_id;
        refresh_all();
    }

    public string get_active_tab() {
        return active_tab;
    }

    public Gee.List<string> get_tab_labels() {
        var labels = new ArrayList<string>();
        Widget? w = tabs_box.get_first_child();
        while (w != null) {
            var tb = w as ToggleButton;
            if (tb != null && tb.label != null) {
                labels.add(tb.label);
            }
            w = w.get_next_sibling();
        }
        return labels;
    }

    public int get_visible_item_count() {
        int count = 0;
        Widget? w = flow_box.get_first_child();
        while (w != null) {
            count++;
            w = w.get_next_sibling();
        }
        return count;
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
        btn.add_css_class("lingo-emoji-tab-btn");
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

        var packs = manager.get_packs();

        bool tab_exists = (active_tab == TAB_RECENT) || (active_tab == TAB_EMOJI);
        if (!tab_exists && _custom_packs_enabled) {
            if (active_tab == TAB_CUSTOM_EMPTY && packs.size == 0) {
                tab_exists = true;
            } else {
                foreach (var p in packs) {
                    if (p.name == active_tab) {
                        tab_exists = true;
                        break;
                    }
                }
            }
        }
        if (!tab_exists) {
            active_tab = TAB_EMOJI;
        }

        add_tab_button(TAB_RECENT, "最近");
        add_tab_button(TAB_EMOJI, "Emoji");
        if (_custom_packs_enabled) {
            if (packs.size > 0) {
                foreach (var p in packs) {
                    add_tab_button(p.name, p.name);
                }
            } else {
                add_tab_button(TAB_CUSTOM_EMPTY, "表情包");
            }
        }
        updating_tabs = false;
    }

    private void add_unicode_button(string emoji, string? tooltip) {
        var lbl = new Label(emoji) {
            halign = Align.CENTER,
            valign = Align.CENTER
        };
        var attrs = new Pango.AttrList();
        attrs.insert(Pango.attr_scale_new(1.7));
        lbl.attributes = attrs;

        var btn = new Button() {
            child = lbl,
            width_request = 44,
            height_request = 44,
            tooltip_text = tooltip
        };
        btn.add_css_class("flat");
        btn.add_css_class("lingo-emoji-cell-btn");
        string captured = emoji;
        btn.clicked.connect(() => {
            unicode_emoji_selected(captured);
        });
        flow_box.insert(btn, -1);
    }

    private void add_custom_button(CustomEmojiItem it, uint gen) {
        int pic_sz = custom_preview_size;
        int btn_sz = custom_preview_size + 8;
        var pic = new Picture() {
            width_request = pic_sz,
            height_request = pic_sz,
            can_shrink = true,
            halign = Align.CENTER,
            valign = Align.CENTER
        };
        Gdk.Texture? cached = manager.get_cached_thumbnail(it, pic_sz);
        if (cached != null) {
            pic.paintable = cached;
        } else {
            manager.get_thumbnail_async(it, pic_sz, (tex) => {
                if (!is_disposed && gen == grid_generation && tex != null) {
                    pic.paintable = tex;
                }
            });
        }
        var btn = new Button() {
            child = pic,
            width_request = btn_sz,
            height_request = btn_sz,
            tooltip_text = it.is_gif ? @"$(it.name) (GIF)" : it.name
        };
        btn.add_css_class("flat");
        btn.add_css_class("lingo-emoji-cell-btn");
        CustomEmojiItem captured = it;
        btn.clicked.connect(() => {
            emoji_selected(captured);
        });
        flow_box.insert(btn, -1);
    }

    private void enqueue_custom_items_batched(Gee.List<CustomEmojiItem> items, uint gen) {
        int total = items.size;
        int first_end = int.min(BATCH_SIZE, total);
        for (int i = 0; i < first_end; i++) {
            add_custom_button(items[i], gen);
        }
        if (total <= first_end) {
            return;
        }
        int cursor = first_end;
        batch_idle_id = Idle.add_full(Priority.DEFAULT, () => {
            if (is_disposed || gen != grid_generation) {
                batch_idle_id = 0;
                return Source.REMOVE;
            }
            int end = int.min(cursor + BATCH_SIZE, total);
            for (int i = cursor; i < end; i++) {
                add_custom_button(items[i], gen);
            }
            cursor = end;
            if (cursor >= total) {
                batch_idle_id = 0;
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });
    }

    private void rebuild_grid() {
        cancel_pending_batch();
        grid_generation++;
        uint gen = grid_generation;

        Widget? child = flow_box.get_first_child();
        while (child != null) {
            Widget? next = child.get_next_sibling();
            flow_box.remove(child);
            child = next;
        }

        string query = search_entry.text.strip().down();

        if (query.length == 0 && active_tab == TAB_EMOJI) {
            flow_box.min_children_per_line = 6;
            flow_box.max_children_per_line = 8;
        } else {
            int btn_sz = custom_preview_size + 8;
            int cols = int.max(3, (root.width_request - 32) / (btn_sz + 4));
            flow_box.min_children_per_line = (uint) int.min(cols, 4);
            flow_box.max_children_per_line = (uint) cols;
        }

        if (query.length > 0) {
            emoji_footer_box.visible = true;
            int matches = 0;
            foreach (unowned BuiltinEmoji be in BUILTIN_EMOJIS) {
                if (be.emoji.contains(query) || be.keywords.down().contains(query)) {
                    add_unicode_button(be.emoji, be.keywords);
                    matches++;
                }
            }
            if (_custom_packs_enabled) {
                var matched_custom = new ArrayList<CustomEmojiItem>();
                foreach (var p in manager.get_packs()) {
                    foreach (var it in p.items) {
                        if (it.name.down().contains(query) || p.name.down().contains(query)) {
                            matched_custom.add(it);
                            matches++;
                        }
                    }
                }
                enqueue_custom_items_batched(matched_custom, gen);
            }
            content_stack.set_visible_child_name(matches > 0 ? "grid" : "empty_search");
            return;
        }

        if (active_tab == TAB_RECENT) {
            emoji_footer_box.visible = false;
            var entries = manager.get_recent_entries(_custom_packs_enabled);
            if (entries.size == 0) {
                content_stack.set_visible_child_name("empty_recent");
                return;
            }
            foreach (var entry in entries) {
                if (entry.is_unicode && entry.unicode_emoji != null) {
                    add_unicode_button(entry.unicode_emoji, entry.unicode_emoji);
                } else if (entry.custom_item != null) {
                    add_custom_button(entry.custom_item, gen);
                }
            }
            content_stack.set_visible_child_name("grid");
        } else if (active_tab == TAB_EMOJI) {
            emoji_footer_box.visible = true;
            foreach (unowned BuiltinEmoji be in BUILTIN_EMOJIS) {
                add_unicode_button(be.emoji, be.keywords);
            }
            content_stack.set_visible_child_name("grid");
        } else if (active_tab == TAB_CUSTOM_EMPTY) {
            emoji_footer_box.visible = false;
            content_stack.set_visible_child_name("empty_custom");
        } else {
            emoji_footer_box.visible = false;
            var pack_items = new ArrayList<CustomEmojiItem>();
            foreach (var p in manager.get_packs()) {
                if (p.name == active_tab) {
                    foreach (var it in p.items) {
                        pack_items.add(it);
                    }
                    break;
                }
            }
            if (pack_items.size > 0) {
                enqueue_custom_items_batched(pack_items, gen);
                content_stack.set_visible_child_name("grid");
            } else {
                content_stack.set_visible_child_name("empty_custom");
            }
        }
    }
}

}
