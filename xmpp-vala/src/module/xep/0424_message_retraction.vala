using Gee;

namespace Xmpp.Xep.MessageRetraction {

public const string NS_URI = "urn:xmpp:message-retract:1";
public const string LEGACY_NS_URI = "urn:xmpp:message-retract:0";
public const string FASTEN_NS_URI = "urn:xmpp:fasten:0";
public const string FALLBACK_BODY = "This person attempted to retract a previous message, but it's unsupported by your client.";

public class Module : XmppStreamModule {
    public static ModuleIdentity<Module> IDENTITY = new ModuleIdentity<Module>(NS_URI, "0424_message_retraction");

    public signal void received_retraction(XmppStream stream, Jid from_jid, string target_id, MessageStanza stanza);

    private ReceivedPipelineListener received_pipeline_listener = new ReceivedPipelineListener();

    public static MessageStanza build_retraction_stanza(Jid jid, string stanza_type, string target_id) {
        StanzaNode retract_node = new StanzaNode.build("retract", NS_URI)
                .add_self_xmlns()
                .put_attribute("id", target_id);

        MessageStanza message = new MessageStanza() {
            to = jid,
            type_ = stanza_type,
            body = FALLBACK_BODY
        };
        message.stanza.put_node(retract_node);

        var locations = new ArrayList<FallbackIndication.FallbackLocation>();
        locations.add(new FallbackIndication.FallbackLocation.whole_body());
        FallbackIndication.set_fallback(message, new FallbackIndication.Fallback(NS_URI, locations));

        MessageProcessingHints.set_message_hint(message, MessageProcessingHints.HINT_STORE);
        return message;
    }

    public static string? extract_retract_id(MessageStanza message) {
        StanzaNode? retract_node = message.stanza.get_subnode("retract", NS_URI);
        if (retract_node != null) {
            string? target_id = retract_node.get_attribute("id");
            if (target_id != null && target_id.length > 0) {
                return target_id;
            }
        }

        // Legacy XEP-0424 v0 wrapped inside XEP-0422 fasten <apply-to id='...'><retract xmlns='urn:xmpp:message-retract:0'/></apply-to>
        StanzaNode? apply_to = message.stanza.get_subnode("apply-to", FASTEN_NS_URI);
        if (apply_to != null && apply_to.get_subnode("retract", LEGACY_NS_URI) != null) {
            string? target_id = apply_to.get_attribute("id");
            if (target_id != null && target_id.length > 0) {
                return target_id;
            }
        }

        return null;
    }

    public void send_retraction(XmppStream stream, Jid jid, string stanza_type, string target_id) {
        MessageStanza message = build_retraction_stanza(jid, stanza_type, target_id);
        stream.get_module(MessageModule.IDENTITY).send_message.begin(stream, message);
    }

    public override void attach(XmppStream stream) {
        stream.get_module(ServiceDiscovery.Module.IDENTITY).add_feature(stream, NS_URI);
        stream.get_module(MessageModule.IDENTITY).received_pipeline.connect(received_pipeline_listener);
    }

    public override void detach(XmppStream stream) {
        stream.get_module(ServiceDiscovery.Module.IDENTITY).remove_feature(stream, NS_URI);
        stream.get_module(MessageModule.IDENTITY).received_pipeline.disconnect(received_pipeline_listener);
    }

    public override string get_ns() { return NS_URI; }
    public override string get_id() { return IDENTITY.id; }
}

public class ReceivedPipelineListener : StanzaListener<MessageStanza> {

    private const string[] after_actions_const = {"EXTRACT_MESSAGE_2"};

    public override string action_group { get { return ""; } }
    public override string[] after_actions { get { return after_actions_const; } }

    public override async bool run(XmppStream stream, MessageStanza message) {
        string? target_id = Module.extract_retract_id(message);
        if (target_id == null) return false;

        stream.get_module(Module.IDENTITY).received_retraction(stream, message.from, target_id, message);
        return true;
    }
}

}
