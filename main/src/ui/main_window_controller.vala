using Gee;
using Gdk;
using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public class MainWindowController : Object {

    private StreamInteractor stream_interactor;
    public Conversation? conversation { get; private set; }
    private Application app;
    private Database db;
    private MainWindow window;
    private bool cleaned_up = false;

    public ConversationViewController conversation_view_controller { get; private set; }

    private ulong conversation_deactivated_id = 0;
    private ulong account_removed_id = 0;
    private ulong account_added_id = 0;
    private ulong conversation_activated_id = 0;

    public MainWindowController(Application application, StreamInteractor stream_interactor, Database db) {
        this.app = application;
        this.stream_interactor = stream_interactor;
        this.db = db;

        conversation_deactivated_id = stream_interactor.get_module(ConversationManager.IDENTITY).conversation_deactivated.connect((deactivated_conv) => {
            if (this.conversation != null && this.conversation.equals(deactivated_conv)) {
                app.close_conversation_window(deactivated_conv, true);
            }
        });
        account_removed_id = stream_interactor.account_removed.connect((account) => {
            if (this.conversation != null && this.conversation.account.equals(account)) {
                app.close_conversation_window(this.conversation, true);
            } else {
                update_stack_state();
            }
        });
    }

    public void set_window(MainWindow window) {
        this.window = window;

        this.conversation_view_controller = new ConversationViewController(window.conversation_view, window.conversation_titlebar, stream_interactor);

        conversation_view_controller.search_menu_entry.button.bind_property("active", window.search_flap, "reveal-flap", BindingFlags.SYNC_CREATE | BindingFlags.BIDIRECTIONAL);

        window.search_flap.notify["reveal-flap"].connect(() => {
            if (window.search_flap.reveal_flap) {
                if (window.conversation_view.conversation_frame.conversation != null && window.global_search.search_entry.text == "") {
                    reset_search_entry();
                }
                window.global_search.search_entry.grab_focus();
                window.global_search.search_entry.set_position((int)window.global_search.search_entry.text.length);
            }
        });
        window.global_search.selected_item.connect((item) => {
            if (this.conversation != null && item.conversation.equals(this.conversation)) {
                window.conversation_view.conversation_frame.initialize_around_message(item.conversation, item);
            } else {
                app.jump_to_conversation_message(item.conversation, item);
            }
            if (window.search_flap.folded) {
                close_search();
            }
        });

        window.welcome_placeholder.primary_button.clicked.connect(() => {
            ManageAccounts.AddAccountDialog dialog = new ManageAccounts.AddAccountDialog(stream_interactor, db);
            dialog.set_transient_for(app.get_active_window());
            dialog.present();
        });
        window.accounts_placeholder.primary_button.clicked.connect(() => { app.activate_action("preferences", null); });

        Widget window_widget = ((Widget) window);

        EventControllerKey key_event_controller = new EventControllerKey();
        window_widget.add_controller(key_event_controller);
        // TODO GTK4: Why doesn't this work with key_pressed signal
        key_event_controller.key_released.connect((keyval) => {
            if (keyval == Gdk.Key.Escape) {
                close_search();
            }
        });

        EventControllerFocus focus_event_controller = new EventControllerFocus();
        window_widget.add_controller(focus_event_controller);
        focus_event_controller.enter.connect(() => {
            if (!cleaned_up && conversation != null) {
                stream_interactor.get_module(ChatInteraction.IDENTITY).on_window_focus_in(conversation);
            }
        });
        focus_event_controller.leave.connect(() => {
            if (!cleaned_up && conversation != null) {
                stream_interactor.get_module(ChatInteraction.IDENTITY).on_window_focus_out(conversation);
            }
        });

        account_added_id = stream_interactor.account_added.connect((account) => { update_stack_state(true); });
        conversation_activated_id = stream_interactor.get_module(ConversationManager.IDENTITY).conversation_activated.connect(() => update_stack_state());
        update_stack_state();
    }

    public void select_conversation(Conversation? conversation, bool do_reset_search = true, bool default_initialize_conversation = true) {
        this.conversation = conversation;
        window.bound_conversation = conversation;

        conversation_view_controller.select_conversation(conversation, default_initialize_conversation);

        stream_interactor.get_module(ChatInteraction.IDENTITY).on_conversation_selected(conversation);
        conversation.active = true; // only for conversation_selected
        window.set_stack_state(MainWindow.StackState.CONVERSATION);

        if (do_reset_search) {
            reset_search_entry();
        }
    }

    public void jump_to_message(ContentItem content_item) {
        if (conversation == null || cleaned_up) return;
        window.conversation_view.conversation_frame.initialize_around_message(conversation, content_item);
    }

    public void quote_content_item(int content_item_id) {
        if (conversation == null || cleaned_up) return;
        conversation_view_controller.quote_content_item(content_item_id);
    }

    public void notify_received_attention(Conversation conv, string? body) {
        if (cleaned_up) return;
        conversation_view_controller.notify_received_attention(conv, body);
    }

    public void cleanup() {
        if (cleaned_up) return;
        cleaned_up = true;

        if (stream_interactor != null) {
            if (conversation_deactivated_id != 0) {
                stream_interactor.get_module(ConversationManager.IDENTITY).disconnect(conversation_deactivated_id);
                conversation_deactivated_id = 0;
            }
            if (account_removed_id != 0) {
                stream_interactor.disconnect(account_removed_id);
                account_removed_id = 0;
            }
            if (account_added_id != 0) {
                stream_interactor.disconnect(account_added_id);
                account_added_id = 0;
            }
            if (conversation_activated_id != 0) {
                stream_interactor.get_module(ConversationManager.IDENTITY).disconnect(conversation_activated_id);
                conversation_activated_id = 0;
            }
            if (this.conversation != null) {
                stream_interactor.get_module(ChatInteraction.IDENTITY).on_window_focus_out(this.conversation);
            }
        }
        if (conversation_view_controller != null) {
            conversation_view_controller.cleanup();
        }
        this.conversation = null;
    }

    private void update_stack_state(bool know_exists = false) {
        ArrayList<Account> accounts = stream_interactor.get_accounts();
        if (!know_exists && accounts.size == 0) {
            if (db.get_accounts().size == 0) {
                window.set_stack_state(MainWindow.StackState.CLEAN_START);
            } else {
                window.set_stack_state(MainWindow.StackState.NO_ACTIVE_ACCOUNTS);
            }
        } else if (stream_interactor.get_module(ConversationManager.IDENTITY).get_active_conversations().size == 0) {
            window.set_stack_state(MainWindow.StackState.NO_ACTIVE_CONVERSATIONS);
        } else {
            window.set_stack_state(MainWindow.StackState.CONVERSATION);
        }
    }

    private void reset_search_entry() {
        if (window.conversation_view.conversation_frame.conversation != null) {
            switch (conversation.type_) {
                case Conversation.Type.CHAT:
                case Conversation.Type.GROUPCHAT_PM:
                    window.global_search.search_entry.text = @"with:$(conversation.counterpart) ";
                    break;
                case Conversation.Type.GROUPCHAT:
                    window.global_search.search_entry.text = @"in:$(conversation.counterpart) ";
                    break;
            }
        }
    }

    private void close_search() {
        conversation_view_controller.search_menu_entry.button.active = false;
    }
}

}
