using Gee;
using Gtk;

using Dino.Entities;

namespace Dino.Ui.ConversationSummary {

public class SubscriptionNotitication : Object {

    private StreamInteractor stream_interactor;
    private Conversation? conversation;
    private ConversationView? conversation_view;
    private ulong subscription_request_id = 0;

    public SubscriptionNotitication(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;

        subscription_request_id = stream_interactor.get_module(PresenceManager.IDENTITY).received_subscription_request.connect((jid, account) => {
            Conversation relevant_conversation = stream_interactor.get_module(ConversationManager.IDENTITY).create_conversation(jid, account, Conversation.Type.CHAT);
            stream_interactor.get_module(ConversationManager.IDENTITY).start_conversation(relevant_conversation);
            if (conversation != null && account.equals(conversation.account) && jid.equals(conversation.counterpart)) {
                show_pending_subscription_request();
            }
        });
    }

    public void cleanup() {
        if (stream_interactor != null && subscription_request_id != 0) {
            stream_interactor.get_module(PresenceManager.IDENTITY).disconnect(subscription_request_id);
            subscription_request_id = 0;
        }
        conversation = null;
        conversation_view = null;
    }

    public void init(Conversation conversation, ConversationView conversation_view) {
        this.conversation = conversation;
        this.conversation_view = conversation_view;

        if (conversation.type_ != Conversation.Type.CHAT) return;

        if (stream_interactor.get_module(PresenceManager.IDENTITY).exists_subscription_request(conversation.account, conversation.counterpart)) {
            // Show a notification of a pending subscription request
            show_pending_subscription_request();
        } else if (!conversation.counterpart.equals_bare(conversation.account.bare_jid)) {
            // Show a suggestion to request subscription if: We don't have subscription yet and didn't yet request it
            // Don't show this notification for chats with ourselves
            var roster_item = stream_interactor.get_module(RosterManager.IDENTITY).get_roster_item(conversation.account, conversation.counterpart);
            if (roster_item == null ||
                    (roster_item.subscription == Xmpp.Roster.Item.SUBSCRIPTION_NONE || roster_item.subscription == Xmpp.Roster.Item.SUBSCRIPTION_FROM) &&
                    !roster_item.subscription_requested) {
                show_no_subscription(roster_item != null);
            }
        }
    }

    private void show_no_subscription(bool already_in_roster) {
        Box box = new Box(Orientation.HORIZONTAL, 5);
        Button accept_button = new Button.with_label(_("Send request"));
        GLib.Application app = GLib.Application.get_default();
        accept_button.clicked.connect(() => {
            if (!already_in_roster) {
                stream_interactor.get_module(RosterManager.IDENTITY).add_jid(conversation.account, conversation.counterpart, null);
            }
            stream_interactor.get_module(PresenceManager.IDENTITY).request_subscription(conversation.account, conversation.counterpart);
            app.activate_action("accept-subscription", conversation.id);
            ((Dino.Ui.Application) app).focus_conversation_input(conversation);
            conversation_view.remove_notification(box);
        });
        box.append(new Label(_("You do not receive status updates from this contact yet.")) { margin_end=10 });
        box.append(accept_button);
        conversation_view.add_notification(box);
    }

    private void show_pending_subscription_request() {
        PresenceManager presence_manager = stream_interactor.get_module(PresenceManager.IDENTITY);
        BlockingManager blocking_manager = stream_interactor.get_module(BlockingManager.IDENTITY);
        SubscriptionRequest? req = presence_manager.get_subscription_request(conversation.account, conversation.counterpart);

        Box box = new Box(Orientation.HORIZONTAL, 5);
        Button accept_button = new Button.with_label(_("Accept"));
        Button deny_button = new Button.with_label(_("Deny"));
        GLib.Application app = GLib.Application.get_default();
        accept_button.clicked.connect(() => {
            app.activate_action("accept-subscription", conversation.id);
            ((Dino.Ui.Application) app).focus_conversation_input(conversation);
            conversation_view.remove_notification(box);
        });
        deny_button.clicked.connect(() => {
            app.activate_action("deny-subscription", conversation.id);
            ((Dino.Ui.Application) app).focus_conversation_input(conversation);
            conversation_view.remove_notification(box);
        });

        string prompt_text = (req != null && req.message != null && req.message.length > 0)
            ? _("This contact would like to add you to their contact list: \"%s\"").printf(req.message)
            : _("This contact would like to add you to their contact list");
        box.append(new Label(prompt_text) { margin_end=10, wrap=true });
        box.append(accept_button);
        box.append(deny_button);

        if (blocking_manager != null && blocking_manager.is_supported(conversation.account)) {
            Button block_button = new Button.with_label(_("Deny & Block"));
            block_button.add_css_class("destructive-action");
            block_button.clicked.connect(() => {
                presence_manager.deny_and_block(conversation.account, conversation.counterpart);
                ((Dino.Ui.Application) app).focus_conversation_input(conversation);
                conversation_view.remove_notification(box);
            });
            box.append(block_button);
        }

        ulong changed_id = 0;
        changed_id = presence_manager.subscription_requests_changed.connect(() => {
            if (!presence_manager.exists_subscription_request(conversation.account, conversation.counterpart)) {
                conversation_view.remove_notification(box);
            }
        });
        box.unrealize.connect(() => {
            if (changed_id != 0) {
                presence_manager.disconnect(changed_id);
                changed_id = 0;
            }
        });

        conversation_view.add_notification(box);
    }
}

}
