using Gtk;

using Dino.Entities;

namespace Dino.Ui {

public static Adw.HeaderBar get_conversation_list_titlebar(StreamInteractor stream_interactor) {
    Builder builder = new Builder.from_resource("/im/dino/Dino/conversation_list_titlebar.ui");
    MenuButton add_button = (MenuButton) builder.get_object("add_button");
    MenuButton menu_button = (MenuButton) builder.get_object("menu_button");
    Button friend_requests_button = (Button) builder.get_object("friend_requests_button");
    Label friend_requests_badge = (Label) builder.get_object("friend_requests_badge");
    create_add_menu(add_button, menu_button);
    setup_friend_requests_button(stream_interactor, friend_requests_button, friend_requests_badge);
    return (Adw.HeaderBar) builder.get_object("header_bar");
}

private static void update_friend_requests_badge(PresenceManager presence_manager, Button button, Label badge) {
    int count = presence_manager.get_pending_subscription_request_count();
    if (count > 0) {
        badge.label = count.to_string();
        badge.visible = true;
        button.add_css_class("suggested-action");
    } else {
        badge.label = "";
        badge.visible = false;
        button.remove_css_class("suggested-action");
    }
}

private static void setup_friend_requests_button(StreamInteractor stream_interactor, Button button, Label badge) {
    button.tooltip_text = Util.string_if_tooltips_active(_("Friend Requests"));
    PresenceManager presence_manager = stream_interactor.get_module(PresenceManager.IDENTITY);

    update_friend_requests_badge(presence_manager, button, badge);
    ulong handler_id = presence_manager.subscription_requests_changed.connect(() => {
        update_friend_requests_badge(presence_manager, button, badge);
    });
    button.unrealize.connect(() => {
        if (handler_id != 0) {
            presence_manager.disconnect(handler_id);
            handler_id = 0;
        }
    });
}

private static void create_add_menu(MenuButton add_button, MenuButton menu_button) {
    add_button.tooltip_text = Util.string_if_tooltips_active(_("Start Conversation"));

    Builder add_builder = new Builder.from_resource("/im/dino/Dino/menu_add.ui");
    MenuModel add_menu_model = add_builder.get_object("menu_add") as MenuModel;
    add_button.set_menu_model(add_menu_model);

    Builder menu_builder = new Builder.from_resource("/im/dino/Dino/menu_app.ui");
    MenuModel menu_menu_model = menu_builder.get_object("menu_app") as MenuModel;
    menu_button.set_menu_model(menu_menu_model);
}

}
