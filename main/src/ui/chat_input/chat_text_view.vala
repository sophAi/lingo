using Gdk;
using Gee;
using Gtk;

using Dino.Entities;
using Xmpp;

namespace Dino.Ui {

public class ChatInputSegment : Object {
    public bool is_emoji { get; set; default = false; }
    public string text { get; set; default = ""; }
    public Gee.List<Xep.MessageMarkup.Span> markups { get; default = new ArrayList<Xep.MessageMarkup.Span>(); }
    public string? emoji_file_path { get; set; default = null; }
    public string? emoji_pack_name { get; set; default = null; }
    public string? emoji_name { get; set; default = null; }
}

public class ChatTextViewController : Object {

    public signal void send_text();

    public OccupantsTabCompletor occupants_tab_completor;

    private ChatTextView widget;

    public ChatTextViewController(ChatTextView widget, StreamInteractor stream_interactor) {
        this.widget = widget;
        occupants_tab_completor = new OccupantsTabCompletor(stream_interactor, widget.text_view);

        widget.send_text.connect(() => {
            send_text();
        });
    }

    public void initialize_for_conversation(Conversation conversation) {
        occupants_tab_completor.initialize_for_conversation(conversation);
    }
}

public class ChatTextView : Box {

    public signal void send_text();
    public signal void cancel_input();

    public ScrolledWindow scrolled_window = new ScrolledWindow() { propagate_natural_height=true, max_content_height=300, hexpand=true };
    public TextView text_view = new TextView() { hexpand=true, wrap_mode=Gtk.WrapMode.WORD_CHAR, valign=Align.CENTER, margin_top=7, margin_bottom=7 };
    private int vscrollbar_min_height;
    private int min_rows = 1;
    private bool fixed_height_mode = false;
    private uint wait_queue_resize;
    private SmileyConverter smiley_converter;

    private TextTag italic_tag;
    private TextTag bold_tag;
    private TextTag strikethrough_tag;

    construct {
        valign = Align.CENTER;
        scrolled_window.set_child(text_view);
        this.append(scrolled_window);

        var text_input_key_events = new EventControllerKey() { name = "dino-text-input-view-key-events" };
        text_input_key_events.key_pressed.connect(on_text_input_key_press);
        text_view.add_controller(text_input_key_events);

        italic_tag = text_view.buffer.create_tag("italic");
        italic_tag.style = Pango.Style.ITALIC;

        bold_tag = text_view.buffer.create_tag("bold");
        bold_tag.weight = Pango.Weight.BOLD;

        strikethrough_tag = text_view.buffer.create_tag("strikethrough");
        strikethrough_tag.strikethrough = true;

        smiley_converter = new SmileyConverter(text_view);

        scrolled_window.vadjustment.changed.connect(on_upper_notify);

        text_view.realize.connect(() => {
            var minimum_size = Requisition();
            scrolled_window.get_preferred_size(out minimum_size, null);
            vscrollbar_min_height = minimum_size.height;
            if (fixed_height_mode) {
                Idle.add(() => {
                    if (fixed_height_mode) {
                        set_min_rows(min_rows);
                    }
                    return Source.REMOVE;
                });
            }
        });
    }

    public void set_text(Message message) {
        // Get a copy of the markup spans, such that we can modify them
        var markups = new ArrayList<Xep.MessageMarkup.Span>();
        foreach (var markup in message.get_markups()) {
            markups.add(new Xep.MessageMarkup.Span() { types=markup.types, start_char=markup.start_char, end_char=markup.end_char });
        }

        text_view.buffer.text = Util.remove_fallbacks_adjust_markups(message.body, message.quoted_item_id > 0, message.get_fallbacks(), markups);

        foreach (var markup in markups) {
            foreach (var ty in markup.types) {
                TextTag tag = null;
                switch (ty) {
                    case Xep.MessageMarkup.SpanType.EMPHASIS:
                        tag = italic_tag;
                        break;
                    case Xep.MessageMarkup.SpanType.STRONG_EMPHASIS:
                        tag = bold_tag;
                        break;
                    case Xep.MessageMarkup.SpanType.DELETED:
                        tag = strikethrough_tag;
                        break;
                }
                TextIter start_selection, end_selection;
                text_view.buffer.get_iter_at_offset(out start_selection, markup.start_char);
                text_view.buffer.get_iter_at_offset(out end_selection, markup.end_char);
                text_view.buffer.apply_tag(tag, start_selection, end_selection);
            }
        }
    }

    public override void dispose() {
        base.dispose();
        if (wait_queue_resize != 0) {
            Source.remove(wait_queue_resize);
            wait_queue_resize = 0;
        }
    }

    public void set_min_rows(int rows) {
        fixed_height_mode = true;
        min_rows = rows.clamp(1, 10);

        text_view.valign = Align.FILL;
        text_view.margin_top = 0;
        text_view.margin_bottom = 0;
        text_view.top_margin = 6;
        text_view.bottom_margin = 6;

        scrolled_window.propagate_natural_height = false;
        scrolled_window.propagate_natural_width = false;
        scrolled_window.hscrollbar_policy = PolicyType.NEVER;
        scrolled_window.vscrollbar_policy = PolicyType.AUTOMATIC;
        scrolled_window.overlay_scrolling = false;
        scrolled_window.get_vscrollbar().visible = true;

        int line_h = 20;
        Pango.Context? pctx = text_view.get_pango_context();
        if (pctx != null) {
            Pango.FontMetrics? metrics = pctx.get_metrics(null, null);
            if (metrics != null) {
                line_h = int.max(18, (int) Math.ceil((double) (metrics.get_ascent() + metrics.get_descent()) / Pango.SCALE));
            }
        }
        int target_h = min_rows * line_h + text_view.top_margin + text_view.bottom_margin + 2;
        scrolled_window.min_content_height = target_h;
        scrolled_window.max_content_height = target_h;
        scrolled_window.height_request = target_h;

        if (wait_queue_resize != 0) {
            Source.remove(wait_queue_resize);
            wait_queue_resize = 0;
        }
        queue_resize();
    }

    private void on_upper_notify() {
        if (fixed_height_mode) return;
        // hack. otherwise the textview would only show the last row(s) when entering a new row on some systems.
        int content_h = int.min(scrolled_window.max_content_height, (int) scrolled_window.vadjustment.upper + text_view.margin_top + text_view.margin_bottom);
        scrolled_window.height_request = int.max(scrolled_window.min_content_height, content_h);
        scrolled_window.vadjustment.page_size = double.min(scrolled_window.height_request - (text_view.margin_top + text_view.margin_bottom), scrolled_window.vadjustment.upper);

        // hack for vscrollbar not requiring space and making textview higher //TODO doesn't resize immediately
        scrolled_window.get_vscrollbar().visible = (scrolled_window.vadjustment.upper > scrolled_window.max_content_height - 2 * this.vscrollbar_min_height);
        start_queue_resize_if_needed();
    }

    private void start_queue_resize_if_needed() {
        if (wait_queue_resize == 0) {
            wait_queue_resize = Timeout.add(100, queue_resize_if_needed);
        }
    }

    private bool queue_resize_if_needed() {
        if (scrolled_window.get_height() == scrolled_window.height_request) {
            wait_queue_resize = 0;
            return false;
        } else {
            queue_resize();
            return true;
        }
    }

    private bool on_text_input_key_press(EventControllerKey controller, uint keyval, uint keycode, Gdk.ModifierType state) {
        // Enter pressed -> Send message (except if it was Shift+Enter)
        if (keyval in new uint[]{ Key.Return, Key.KP_Enter }) {
            // Allow the text view to process the event. Needed for IME.
            if (text_view.im_context_filter_keypress(controller.get_current_event())) {
                return true;
            }

            if ((state & ModifierType.SHIFT_MASK) > 0) {
                // Let the default handler normally insert a newline if shift was hold
                return false;
            } else if (has_sendable_content()) {
                send_text();
            }
            return true;
        }

        if (keyval == Key.Escape) {
            cancel_input();
        }

        // Style text section bold (CTRL + b) or italic (CTRL + i)
        if ((state & ModifierType.CONTROL_MASK) > 0) {
            if (keyval in new uint[]{ Key.i, Key.b }) {
                TextIter start_selection, end_selection;
                text_view.buffer.get_selection_bounds(out start_selection, out end_selection);

                TextTag tag = null;
                bool already_formatted = false;
                var markup_types = get_markup_types_from_iter(start_selection);
                if (keyval == Key.i) {
                    tag = italic_tag;
                    already_formatted = markup_types.contains(Xep.MessageMarkup.SpanType.EMPHASIS);
                } else if (keyval == Key.b) {
                    tag = bold_tag;
                    already_formatted = markup_types.contains(Xep.MessageMarkup.SpanType.STRONG_EMPHASIS);
                } else if (keyval == Key.s) {
                    tag = strikethrough_tag;
                    already_formatted = markup_types.contains(Xep.MessageMarkup.SpanType.DELETED);
                }
                if (tag != null) {
                    if (already_formatted) {
                        text_view.buffer.remove_tag(tag, start_selection, end_selection);
                    } else {
                        text_view.buffer.apply_tag(tag, start_selection, end_selection);
                    }
                }
            }
        }

        return false;
    }

    public bool insert_custom_emoji(string file_path, string pack_name, string emoji_name) {
        try {
            var paintable = new CustomEmojiPaintable(file_path, pack_name, emoji_name, 28);
            TextIter iter;
            text_view.buffer.get_iter_at_mark(out iter, text_view.buffer.get_insert());
            text_view.buffer.insert_paintable(iter, paintable);
            return true;
        } catch (Error e) {
            warning("Failed to insert custom emoji %s: %s", file_path, e.message);
            return false;
        }
    }

    public bool has_sendable_content() {
        TextIter iter;
        text_view.buffer.get_start_iter(out iter);
        while (!iter.is_end()) {
            if (iter.get_paintable() is CustomEmojiPaintable) {
                return true;
            }
            unichar ch = iter.get_char();
            if (ch != 0xFFFC && ch != 0 && !ch.isspace()) {
                return true;
            }
            if (!iter.forward_char()) break;
        }
        return false;
    }

    private static void flush_text_segment(
        Gee.List<ChatInputSegment> out_segments,
        StringBuilder text_buf,
        Gee.List<Xep.MessageMarkup.Span> span_buf,
        bool preserve_whitespace
    ) {
        string raw = text_buf.str;
        text_buf.truncate(0);
        if (raw.length == 0) {
            span_buf.clear();
            return;
        }

        string final_text = raw;
        int lead_trim = 0;
        if (!preserve_whitespace) {
            int raw_chars = raw.char_count();
            int start_idx = 0;
            int end_idx = raw_chars;
            unichar ch = 0;
            int byte_idx = 0;
            while (start_idx < raw_chars && raw.get_next_char(ref byte_idx, out ch) && ch.isspace()) {
                start_idx++;
            }
            while (end_idx > start_idx) {
                int pos = raw.index_of_nth_char(end_idx - 1);
                if (!raw.get_char(pos).isspace()) break;
                end_idx--;
            }
            if (start_idx >= end_idx) {
                span_buf.clear();
                return;
            }
            lead_trim = start_idx;
            int s_byte = raw.index_of_nth_char(start_idx);
            int e_byte = (end_idx == raw_chars) ? raw.length : raw.index_of_nth_char(end_idx);
            final_text = raw.substring(s_byte, e_byte - s_byte);
        }

        int final_chars = final_text.char_count();
        var seg = new ChatInputSegment() {
            is_emoji = false,
            text = final_text
        };
        foreach (var sp in span_buf) {
            int ns = int.max(0, sp.start_char - lead_trim);
            int ne = int.min(final_chars, sp.end_char - lead_trim);
            if (ne > ns) {
                seg.markups.add(new Xep.MessageMarkup.Span() {
                    types = sp.types,
                    start_char = ns,
                    end_char = ne
                });
            }
        }
        span_buf.clear();
        out_segments.add(seg);
    }

    public Gee.List<ChatInputSegment> extract_segments(bool preserve_whitespace = false) {
        var segments = new ArrayList<ChatInputSegment>();
        var text_buf = new StringBuilder();
        var span_buf = new ArrayList<Xep.MessageMarkup.Span>();
        Xep.MessageMarkup.Span? current_span = null;
        int seg_char_idx = 0;

        TextIter iter;
        text_view.buffer.get_start_iter(out iter);
        while (!iter.is_end()) {
            Gdk.Paintable? p = iter.get_paintable();
            CustomEmojiPaintable? emoji = p as CustomEmojiPaintable;
            if (emoji != null) {
                if (current_span != null) {
                    span_buf.add(current_span);
                    current_span = null;
                }
                flush_text_segment(segments, text_buf, span_buf, preserve_whitespace);
                seg_char_idx = 0;
                segments.add(new ChatInputSegment() {
                    is_emoji = true,
                    emoji_file_path = emoji.file_path,
                    emoji_pack_name = emoji.pack_name,
                    emoji_name = emoji.emoji_name
                });
            } else {
                unichar ch = iter.get_char();
                if (ch != 0xFFFC && ch != 0) {
                    var char_markups = get_markup_types_from_iter(iter);
                    if (current_span != null && (!char_markups.contains_all(current_span.types) || !current_span.types.contains_all(char_markups))) {
                        span_buf.add(current_span);
                        current_span = null;
                    }
                    if (char_markups.size > 0) {
                        if (current_span == null) {
                            current_span = new Xep.MessageMarkup.Span() {
                                types = char_markups,
                                start_char = seg_char_idx,
                                end_char = seg_char_idx + 1
                            };
                        } else {
                            current_span.end_char = seg_char_idx + 1;
                        }
                    }
                    text_buf.append_unichar(ch);
                    seg_char_idx++;
                }
            }
            if (!iter.forward_char()) break;
        }
        if (current_span != null) {
            span_buf.add(current_span);
        }
        flush_text_segment(segments, text_buf, span_buf, preserve_whitespace);
        return segments;
    }

    public void import_draft(Gee.List<ChatInputSegment> draft) {
        text_view.buffer.text = "";
        foreach (var seg in draft) {
            if (seg.is_emoji && seg.emoji_file_path != null) {
                insert_custom_emoji(seg.emoji_file_path, seg.emoji_pack_name ?? "custom", seg.emoji_name ?? "");
            } else if (seg.text.length > 0) {
                TextIter end_iter;
                text_view.buffer.get_end_iter(out end_iter);
                int base_offset = end_iter.get_offset();
                text_view.buffer.insert(ref end_iter, seg.text, seg.text.length);
                foreach (var markup in seg.markups) {
                    foreach (var ty in markup.types) {
                        TextTag? tag = null;
                        switch (ty) {
                            case Xep.MessageMarkup.SpanType.EMPHASIS:
                                tag = italic_tag;
                                break;
                            case Xep.MessageMarkup.SpanType.STRONG_EMPHASIS:
                                tag = bold_tag;
                                break;
                            case Xep.MessageMarkup.SpanType.DELETED:
                                tag = strikethrough_tag;
                                break;
                        }
                        if (tag != null) {
                            TextIter s_iter, e_iter;
                            text_view.buffer.get_iter_at_offset(out s_iter, base_offset + markup.start_char);
                            text_view.buffer.get_iter_at_offset(out e_iter, base_offset + markup.end_char);
                            text_view.buffer.apply_tag(tag, s_iter, e_iter);
                        }
                    }
                }
            }
        }
    }

    public Gee.List<Xep.MessageMarkup.Span> get_markups() {
        var markups = new HashMap<Xep.MessageMarkup.SpanType, Xep.MessageMarkup.SpanType>();
        markups[Xep.MessageMarkup.SpanType.EMPHASIS] = Xep.MessageMarkup.SpanType.EMPHASIS;
        markups[Xep.MessageMarkup.SpanType.STRONG_EMPHASIS] = Xep.MessageMarkup.SpanType.STRONG_EMPHASIS;
        markups[Xep.MessageMarkup.SpanType.DELETED] = Xep.MessageMarkup.SpanType.DELETED;

        var ended_groups = new ArrayList<Xep.MessageMarkup.Span>();
        Xep.MessageMarkup.Span current_span = null;

        TextIter iter;
        text_view.buffer.get_start_iter(out iter);
        int i = 0;
        do {
            var char_markups = get_markup_types_from_iter(iter);

            // Not the same set of markups as last character -> end all spans
            if (current_span != null && (!char_markups.contains_all(current_span.types) || !current_span.types.contains_all(char_markups))) {
                ended_groups.add(current_span);
                current_span = null;
            }

            if (char_markups.size > 0) {
                if (current_span == null) {
                    current_span = new Xep.MessageMarkup.Span() { types=char_markups, start_char=i, end_char=i + 1 };
                } else {
                    current_span.end_char = i + 1;
                }
            }

            i++;
        } while (iter.forward_char());

        if (current_span != null) {
            ended_groups.add(current_span);
        }

        return ended_groups;
    }

    private Gee.List<Xep.MessageMarkup.SpanType> get_markup_types_from_iter(TextIter iter) {
        var ret = new ArrayList<Xep.MessageMarkup.SpanType>();

        foreach (TextTag tag in iter.get_tags()) {
            if (tag.style == Pango.Style.ITALIC) {
                ret.add(Xep.MessageMarkup.SpanType.EMPHASIS);
            } else if (tag.weight == Pango.Weight.BOLD) {
                ret.add(Xep.MessageMarkup.SpanType.STRONG_EMPHASIS);
            } else if (tag.strikethrough) {
                ret.add(Xep.MessageMarkup.SpanType.DELETED);
            }
        }
        return ret;
    }
}

}
