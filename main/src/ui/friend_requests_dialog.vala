using Gee;
using Gtk;
using Xmpp;

using Dino.Entities;

namespace Dino.Ui {

public class FriendRequestsDialog : Adw.Window {
    private StreamInteractor stream_interactor;
    private Adw.PreferencesGroup incoming_group;
    private Adw.PreferencesGroup outgoing_group;
    private Gee.List<Widget> incoming_rows = new ArrayList<Widget>();
    private Gee.List<Widget> outgoing_rows = new ArrayList<Widget>();

    private ulong requests_changed_id = 0;
    private ulong roster_updated_id = 0;
    private ulong roster_removed_id = 0;

    public FriendRequestsDialog(StreamInteractor stream_interactor) {
        this.stream_interactor = stream_interactor;

        this.title = _("Friend Requests");
        this.default_width = 560;
        this.default_height = 500;
        this.modal = false;

        var root_box = new Box(Orientation.VERTICAL, 0);

        var header_bar = new Adw.HeaderBar();
        root_box.append(header_bar);

        var scrolled = new ScrolledWindow();
        scrolled.vexpand = true;
        scrolled.hscrollbar_policy = PolicyType.NEVER;

        var clamp = new Adw.Clamp();
        clamp.maximum_size = 640;
        clamp.margin_start = 16;
        clamp.margin_end = 16;
        clamp.margin_top = 16;
        clamp.margin_bottom = 24;

        var content_box = new Box(Orientation.VERTICAL, 20);

        incoming_group = new Adw.PreferencesGroup();
        incoming_group.title = _("Incoming Friend Requests");
        incoming_group.description = _("Contacts requesting permission to see your presence and chat with you.");
        content_box.append(incoming_group);

        outgoing_group = new Adw.PreferencesGroup();
        outgoing_group.title = _("Outgoing Pending Requests");
        outgoing_group.description = _("Contacts you have invited who have not yet authorized your request.");
        content_box.append(outgoing_group);

        clamp.set_child(content_box);
        scrolled.set_child(clamp);
        root_box.append(scrolled);
        this.set_content(root_box);

        PresenceManager presence_manager = stream_interactor.get_module(PresenceManager.IDENTITY);
        RosterManager roster_manager = stream_interactor.get_module(RosterManager.IDENTITY);

        requests_changed_id = presence_manager.subscription_requests_changed.connect(rebuild_lists);
        roster_updated_id = roster_manager.updated_roster_item.connect(() => rebuild_lists());
        roster_removed_id = roster_manager.removed_roster_item.connect(() => rebuild_lists());

        this.close_request.connect(() => {
            on_destroy();
            return false;
        });
        rebuild_lists();
    }

    private void on_destroy() {
        PresenceManager? presence_manager = stream_interactor.get_module(PresenceManager.IDENTITY);
        if (presence_manager != null && requests_changed_id != 0) {
            presence_manager.disconnect(requests_changed_id);
            requests_changed_id = 0;
        }
        RosterManager? roster_manager = stream_interactor.get_module(RosterManager.IDENTITY);
        if (roster_manager != null) {
            if (roster_updated_id != 0) {
                roster_manager.disconnect(roster_updated_id);
                roster_updated_id = 0;
            }
            if (roster_removed_id != 0) {
                roster_manager.disconnect(roster_removed_id);
                roster_removed_id = 0;
            }
        }
    }

    private void rebuild_lists() {
        foreach (Widget w in incoming_rows) {
            incoming_group.remove(w);
        }
        incoming_rows.clear();

        foreach (Widget w in outgoing_rows) {
            outgoing_group.remove(w);
        }
        outgoing_rows.clear();

        PresenceManager presence_manager = stream_interactor.get_module(PresenceManager.IDENTITY);
        BlockingManager blocking_manager = stream_interactor.get_module(BlockingManager.IDENTITY);
        RosterManager roster_manager = stream_interactor.get_module(RosterManager.IDENTITY);

        Gee.List<SubscriptionRequest> incoming = presence_manager.get_pending_subscription_requests();
        if (incoming.size == 0) {
            var empty_row = new Adw.ActionRow();
            empty_row.title = _("No incoming friend requests");
            empty_row.subtitle = _("New contact authorization requests will appear here automatically.");
            incoming_group.add(empty_row);
            incoming_rows.add(empty_row);
        } else {
            foreach (SubscriptionRequest req in incoming) {
                Widget row = build_incoming_row(req, presence_manager, blocking_manager);
                incoming_group.add(row);
                incoming_rows.add(row);
            }
        }

        int outgoing_count = 0;
        foreach (Account account in stream_interactor.get_accounts()) {
            foreach (Roster.Item item in roster_manager.get_roster(account)) {
                if (item.subscription_requested || item.subscription == Roster.Item.SUBSCRIPTION_FROM) {
                    Widget row = build_outgoing_row(account, item, presence_manager);
                    outgoing_group.add(row);
                    outgoing_rows.add(row);
                    outgoing_count++;
                }
            }
        }
        if (outgoing_count == 0) {
            var empty_row = new Adw.ActionRow();
            empty_row.title = _("No outgoing pending requests");
            empty_row.subtitle = _("Contacts awaiting authorization will appear here.");
            outgoing_group.add(empty_row);
            outgoing_rows.add(empty_row);
        }
    }

    private Widget build_incoming_row(SubscriptionRequest req, PresenceManager presence_manager, BlockingManager blocking_manager) {
        var row = new Adw.PreferencesRow();
        row.activatable = false;

        var vbox = new Box(Orientation.VERTICAL, 8);
        vbox.margin_top = 12;
        vbox.margin_bottom = 12;
        vbox.margin_start = 12;
        vbox.margin_end = 12;

        var title_lbl = new Label(null);
        title_lbl.set_markup(@"<b>$(Markup.escape_text(req.jid.to_string()))</b>");
        title_lbl.xalign = 0;
        title_lbl.selectable = true;
        vbox.append(title_lbl);

        string time_str = req.received_at.format("%Y-%m-%d %H:%M");
        var meta_lbl = new Label(_("Account: %s  •  Received: %s").printf(req.account.bare_jid.to_string(), time_str));
        meta_lbl.xalign = 0;
        meta_lbl.add_css_class("dim-label");
        meta_lbl.add_css_class("caption");
        vbox.append(meta_lbl);

        if (req.message != null && req.message.length > 0) {
            var msg_lbl = new Label(_("Verification message: \"%s\"").printf(req.message));
            msg_lbl.xalign = 0;
            msg_lbl.wrap = true;
            msg_lbl.selectable = true;
            vbox.append(msg_lbl);
        }

        var alias_entry = new Entry();
        alias_entry.placeholder_text = _("Optional alias / nickname");
        alias_entry.hexpand = true;
        vbox.append(alias_entry);

        var btn_box = new Box(Orientation.HORIZONTAL, 8);
        btn_box.halign = Align.END;

        var accept_add_btn = new Button.with_label(_("Accept & Add"));
        accept_add_btn.add_css_class("suggested-action");
        accept_add_btn.clicked.connect(() => {
            presence_manager.approve_and_add_friend(req.account, req.jid, alias_entry.text);
        });

        var allow_only_btn = new Button.with_label(_("Allow Only"));
        allow_only_btn.clicked.connect(() => {
            presence_manager.approve_subscription(req.account, req.jid);
        });

        var deny_btn = new Button.with_label(_("Deny"));
        deny_btn.clicked.connect(() => {
            presence_manager.deny_subscription(req.account, req.jid);
        });

        var block_btn = new Button.with_label(_("Block"));
        block_btn.add_css_class("destructive-action");
        block_btn.sensitive = blocking_manager != null && blocking_manager.is_supported(req.account);
        block_btn.clicked.connect(() => {
            presence_manager.deny_and_block(req.account, req.jid);
        });

        btn_box.append(accept_add_btn);
        btn_box.append(allow_only_btn);
        btn_box.append(deny_btn);
        btn_box.append(block_btn);
        vbox.append(btn_box);

        row.set_child(vbox);
        return row;
    }

    private Widget build_outgoing_row(Account account, Roster.Item item, PresenceManager presence_manager) {
        var row = new Adw.ActionRow();
        string display = (item.name != null && item.name.length > 0)
            ? @"$(item.name) ($(item.jid))"
            : item.jid.to_string();
        row.title = display;
        row.subtitle = _("Account: %s  •  Waiting for authorization").printf(account.bare_jid.to_string());

        var resend_btn = new Button.with_label(_("Resend"));
        resend_btn.valign = Align.CENTER;
        resend_btn.clicked.connect(() => {
            presence_manager.request_subscription(account, item.jid);
        });

        var cancel_btn = new Button.with_label(_("Cancel"));
        cancel_btn.valign = Align.CENTER;
        cancel_btn.add_css_class("destructive-action");
        cancel_btn.clicked.connect(() => {
            presence_manager.cancel_outgoing_request(account, item.jid);
        });

        row.add_suffix(resend_btn);
        row.add_suffix(cancel_btn);
        return row;
    }
}

}
