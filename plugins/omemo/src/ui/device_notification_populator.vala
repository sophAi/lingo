using Gee;
using Dino.Entities;
using Xmpp;
using Gtk;

namespace Dino.Plugins.Omemo {

public class DeviceNotificationPopulator : NotificationPopulator, Object {

    public string id { get { return "device_notification"; } }

    private StreamInteractor? stream_interactor;
    private Plugin plugin;
    private HashMap<Conversation, NotificationCollection> notification_collections = new HashMap<Conversation, NotificationCollection>(Conversation.hash_func, Conversation.equals_func);
    private HashMap<Conversation, ConversationNotification> active_notifications = new HashMap<Conversation, ConversationNotification>(Conversation.hash_func, Conversation.equals_func);

    public DeviceNotificationPopulator(Plugin plugin, StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;
        this.plugin = plugin;

        stream_interactor.account_added.connect(on_account_added);
    }

    public void init(Conversation conversation, NotificationCollection notification_collection, Plugins.WidgetType type) {
        notification_collections[conversation] = notification_collection;
        active_notifications.unset(conversation);
        if (plugin.has_new_devices(conversation.account, conversation.counterpart) && conversation.type_ == Conversation.Type.CHAT) {
            display_notification_for(conversation);
        }
    }

    public void close(Conversation conversation) {
        notification_collections.unset(conversation);
        active_notifications.unset(conversation);
    }

    private void display_notification_for(Conversation conv) {
        if (!notification_collections.has_key(conv) || active_notifications.has_key(conv)) return;
        NotificationCollection notification_collection = notification_collections[conv];
        ConversationNotification notification = new ConversationNotification(plugin, conv);
        notification.should_hide.connect(() => {
            should_hide_for(conv);
        });
        active_notifications[conv] = notification;
        notification_collection.add_meta_notification(notification);
    }

    public void should_hide_for(Conversation conv) {
        if (!active_notifications.has_key(conv) || !notification_collections.has_key(conv)) return;
        if (!plugin.has_new_devices(conv.account, conv.counterpart)) {
            ConversationNotification notification = active_notifications[conv];
            notification_collections[conv].remove_meta_notification(notification);
            active_notifications.unset(conv);
        }
    }

    private void on_account_added(Account account) {
        stream_interactor.module_manager.get_module(account, StreamModule.IDENTITY).bundle_fetched.connect_after((jid, device_id, bundle) => {
            var convs = new ArrayList<Conversation>();
            foreach (Conversation conv in notification_collections.keys) {
                convs.add(conv);
            }
            foreach (Conversation conv in convs) {
                if (conv.account.equals(account) && jid.equals(conv.counterpart) && conv.type_ == Conversation.Type.CHAT && plugin.has_new_devices(conv.account, conv.counterpart)) {
                    display_notification_for(conv);
                }
            }
        });
    }
}

private class ConversationNotification : MetaConversationNotification {
    private Widget widget;
    private Plugin plugin;
    private Jid jid;
    private Account account;
    public signal void should_hide();

    public ConversationNotification(Plugin plugin, Conversation conversation) {
        this.plugin = plugin;
        this.jid = jid;
        this.account = account;

        Box box = new Box(Orientation.HORIZONTAL, 5);
        Button manage_button = new Button.with_label(_("Manage"));
        manage_button.clicked.connect(() => {
            manage_button.activate();

            var variant = new Variant.tuple(new Variant[] {new Variant.int32(conversation.id), new Variant.string("encryption")});
            GLib.Application.get_default().activate_action("open-conversation-details", variant);
        });
        box.append(new Label(_("This contact has new devices")) { margin_end=10 });
        box.append(manage_button);
        widget = box;
    }

    public override Object? get_widget(WidgetType type) {
        return widget;
    }
}

}
