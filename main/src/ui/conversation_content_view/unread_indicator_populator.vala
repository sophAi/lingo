using Gee;
using Gtk;

using Dino.Entities;
using Xmpp;

namespace Dino.Ui.ConversationSummary {

    class UnreadIndicatorPopulator : Plugins.ConversationItemPopulator, Plugins.ConversationAdditionPopulator, Object {

        public string id { get { return "unread_indicator"; } }

        private StreamInteractor stream_interactor;
        private Conversation? current_conversation;
        private UnreadIndicatorItem? unread_indicator = null;
        Plugins.ConversationItemCollection? item_collection = null;
        private ulong focused_out_id = 0;
        private ulong new_item_id = 0;

        public UnreadIndicatorPopulator(StreamInteractor stream_interactor) {
            this.stream_interactor = stream_interactor;

            focused_out_id = stream_interactor.get_module(ChatInteraction.IDENTITY).focused_out.connect(() => {
                update_unread_indicator();
            });

            new_item_id = stream_interactor.get_module(ContentItemStore.IDENTITY).new_item.connect(() => {
                if (current_conversation != null && !stream_interactor.get_module(ChatInteraction.IDENTITY).is_active_focus(current_conversation)) {
                    update_unread_indicator();
                }
            });
        }

        private void update_unread_indicator() {
            if (current_conversation == null || item_collection == null) return;

            ContentItem? read_up_to_item = stream_interactor.get_module(ContentItemStore.IDENTITY).get_item_by_id(current_conversation, current_conversation.read_up_to_item);
            int current_num_unread = stream_interactor.get_module(ChatInteraction.IDENTITY).get_num_unread(current_conversation);
            if (current_num_unread == 0 && unread_indicator != null) {
                item_collection.remove_item(unread_indicator);
                unread_indicator = null;
            }

            if (read_up_to_item != null && current_num_unread > 0) {
                if (unread_indicator != null) {
                    item_collection.remove_item(unread_indicator);
                }

                unread_indicator = new UnreadIndicatorItem(read_up_to_item);
                item_collection.insert_item(unread_indicator);
            }
        }

        public void init(Conversation conversation, Plugins.ConversationItemCollection item_collection, Plugins.WidgetType type) {
            current_conversation = conversation;
            this.item_collection = item_collection;
            update_unread_indicator();
        }

        public void close(Conversation conversation) {
            current_conversation = null;
            item_collection = null;
            unread_indicator = null;
        }

        public void cleanup() {
            if (stream_interactor != null) {
                if (focused_out_id != 0) {
                    stream_interactor.get_module(ChatInteraction.IDENTITY).disconnect(focused_out_id);
                    focused_out_id = 0;
                }
                if (new_item_id != 0) {
                    stream_interactor.get_module(ContentItemStore.IDENTITY).disconnect(new_item_id);
                    new_item_id = 0;
                }
            }
            current_conversation = null;
            item_collection = null;
            unread_indicator = null;
        }

        public void populate_timespan(Conversation conversation, DateTime after, DateTime before) { }
    }

    internal class UnreadIndicatorItem : Plugins.MetaConversationItem {
        public UnreadIndicatorItem(ContentItem after_item) {
            this.time = after_item.time;
            this.secondary_sort_indicator = int.MAX;
        }

        public override Object? get_widget(Plugins.ConversationItemWidgetInterface outer, Plugins.WidgetType type) {
            Box box = new Box(Orientation.HORIZONTAL, 10) { halign = Align.FILL, hexpand = true };
            box.add_css_class("dino-unread-line");

            Separator left_sep = new Separator(Orientation.HORIZONTAL) { valign = Align.CENTER, hexpand = true };
            box.append(left_sep);

            Label label = new Label(_("New")) { halign = Align.CENTER, hexpand = false };
            box.append(label);

            Separator right_sep = new Separator(Orientation.HORIZONTAL) { valign = Align.CENTER, hexpand = true };
            box.append(right_sep);

            return box;
        }

        public override Gee.List<Plugins.MessageAction>? get_item_actions(Plugins.WidgetType type) {
            return null;
        }
    }
}
