using Gee;

namespace Xmpp.Xep.Attention {

public const string NS_URI = "urn:xmpp:attention:0";

public class Module : XmppStreamModule {
    public static ModuleIdentity<Module> IDENTITY = new ModuleIdentity<Module>(NS_URI, "0224_attention");

    public signal void attention_received(XmppStream stream, Jid from, MessageStanza message);

    public static MessageStanza build_attention_stanza(Jid to, string? body = null) {
        MessageStanza message = new MessageStanza() { to=to, type_=MessageStanza.TYPE_HEADLINE };
        message.stanza.put_node(new StanzaNode.build("attention", NS_URI).add_self_xmlns());
        if (body != null && body.strip().length > 0) {
            message.body = body;
        }
        MessageProcessingHints.set_message_hint(message, MessageProcessingHints.HINT_NO_STORE);
        return message;
    }

    public void send_attention(XmppStream stream, Jid to, string? body = null) {
        MessageStanza message = build_attention_stanza(to, body);
        stream.get_module(MessageModule.IDENTITY).send_message.begin(stream, message);
    }

    public static bool is_attention_message(MessageStanza message) {
        if (message.is_error()) return false;
        if (DelayedDelivery.get_time_for_message(message) != null ||
                message.stanza.get_subnode("x", "jabber:x:delay") != null) {
            return false;
        }
        return message.stanza.get_subnode("attention", NS_URI) != null;
    }

    public override void attach(XmppStream stream) {
        stream.get_module(ServiceDiscovery.Module.IDENTITY).add_feature(stream, NS_URI);
        stream.get_module(MessageModule.IDENTITY).received_message.connect(on_received_message);
    }

    public override void detach(XmppStream stream) {
        stream.get_module(ServiceDiscovery.Module.IDENTITY).remove_feature(stream, NS_URI);
        stream.get_module(MessageModule.IDENTITY).received_message.disconnect(on_received_message);
    }

    public override string get_ns() { return NS_URI; }
    public override string get_id() { return IDENTITY.id; }

    private void on_received_message(XmppStream stream, MessageStanza message) {
        if (message.from != null && is_attention_message(message)) {
            attention_received(stream, message.from, message);
        }
    }
}

}
