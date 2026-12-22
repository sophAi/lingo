namespace Xmpp.Test {

class StanzaTest : Gee.TestCase {
    public StanzaTest() {
        base("Stanza");

        add_async_test("node_one", (cb) => { test_node_one.begin(cb); });
        add_async_test("typical_stream", (cb) => { test_typical_stream.begin(cb); });
        add_async_test("ack_stream", (cb) => { test_ack_stream.begin(cb); });
        add_test("get_attribute_(u)int", test_get_attribute_int);
        add_test("presence_subscribe_status", test_presence_subscribe_status);
        add_test("attention_stanza", test_attention_stanza);
        add_test("vcard_publish_iq", test_vcard_publish_iq);
        add_test("retraction_stanza", test_retraction_stanza);
        add_test("sticker_stanza", test_sticker_stanza);
        add_test("lingo_sticker_ref", test_lingo_sticker_ref);
    }

    private async void test_node_one(Gee.TestFinishedCallback cb) {
        var node1 = new StanzaNode.build("test", "ns1_uri")
                .add_self_xmlns()
                .put_attribute("ns2", "ns2_uri", XMLNS_URI)
                .put_attribute("bla", "blub")
                .put_node(new StanzaNode.build("testaa", "ns2_uri")
                    .put_attribute("ns3", "ns3_uri", XMLNS_URI))
                .put_node(new StanzaNode.build("testbb", "ns3_uri")
                    .add_self_xmlns());

        var xml1 = node1.to_xml();
        var node2 = yield new StanzaReader.for_string(xml1).read_node();
        fail_if_not(node1.equals(node2));
        fail_if_not_eq_str(node1.to_string(), node2.to_string());
        cb();
    }

    private async void test_typical_stream(Gee.TestFinishedCallback cb) {
        var stream = """
        <?xml version='1.0' encoding='UTF-8'?>
        <stream:stream
                to='example.com'
                xmlns='jabber:client'
                xmlns:stream='http://etherx.jabber.org/streams'
                version='1.0'>
            <message from='laurence@example.net/churchyard'
                    to='juliet@example.com'
                    xml:lang='en'>
                <body> I'll send a friar with speed, to Mantua, with my letters to thy lord.</body>
            </message>
        </stream:stream>
        """;
        var root_node_cmp = new StanzaNode.build("stream", "http://etherx.jabber.org/streams")
                .put_attribute("to", "example.com")
                .put_attribute("xmlns", "jabber:client")
                .put_attribute("stream", "http://etherx.jabber.org/streams", XMLNS_URI)
                .put_attribute("version", "1.0");
        var node_cmp = new StanzaNode.build("message")
                .put_attribute("from", "laurence@example.net/churchyard")
                .put_attribute("to", "juliet@example.com")
                .put_attribute("lang", "en", XML_URI)
                .put_node(new StanzaNode.build("body")
                        .put_node(new StanzaNode.text(" I'll send a friar with speed, to Mantua, with my letters to thy lord.")));

        var reader = new StanzaReader.for_string(stream);
        fail_if_not_eq_node(root_node_cmp, yield reader.read_root_node());
        fail_if_not_eq_node(node_cmp, yield reader.read_node());
        yield reader.read_node();
        yield fail_if_not_end_of_stream(reader);
        cb();
    }

    private async void fail_if_not_end_of_stream(StanzaReader reader) {
        try {
            yield reader.read_node();
            fail_if_reached("end of stream should be reached");
        } catch (IOError.CLOSED e) {
            return;
        } catch (Error e) {
            fail_if_reached("Unexpected error");
        }
    }

    private async void test_ack_stream(Gee.TestFinishedCallback cb) {
        var stream = """
        <?xml version='1.0' encoding='UTF-8'?>
        <stream:stream
                to='example.com'
                xmlns='jabber:client'
                xmlns:stream='http://etherx.jabber.org/streams'
                xmlns:ack='http://jabber.org/protocol/ack'
                version='1.0'>
            <stream:features>
                <ack:ack/>
                <bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>
                    <required/>
                </bind>
            </stream:features>
            <ack:r/>
        </stream:stream>
        """;
        var root_node_cmp = new StanzaNode.build("stream", "http://etherx.jabber.org/streams")
                .put_attribute("to", "example.com")
                .put_attribute("xmlns", "jabber:client")
                .put_attribute("stream", "http://etherx.jabber.org/streams", XMLNS_URI)
                .put_attribute("ack", "http://jabber.org/protocol/ack", XMLNS_URI)
                .put_attribute("version", "1.0");
        var node_cmp = new StanzaNode.build("features", XmppStream.NS_URI)
                .put_node(new StanzaNode.build("ack", "http://jabber.org/protocol/ack"))
                .put_node(new StanzaNode.build("bind", "urn:ietf:params:xml:ns:xmpp-bind")
                        .add_self_xmlns()
                        .put_node(new StanzaNode.build("required", "urn:ietf:params:xml:ns:xmpp-bind")));
        var node2_cmp = new StanzaNode.build("r", "http://jabber.org/protocol/ack");

        var reader = new StanzaReader.for_string(stream);
        fail_if_not_eq_node(root_node_cmp, yield reader.read_root_node());
        fail_if_not_eq_node(node_cmp, yield reader.read_node());
        fail_if_not_eq_node(node2_cmp, yield reader.read_node());
        yield reader.read_node();
        yield fail_if_not_end_of_stream(reader);
        cb();
    }

    private void test_get_attribute_int() {
        var stanza_node = new StanzaNode.build("test", "ns").add_self_xmlns().put_attribute("bar", "42");
        fail_if_not_eq_int(stanza_node.get_attribute_int("bar", -2), 42);
        fail_if_not_eq_uint(stanza_node.get_attribute_uint("bar", 3), 42);

        stanza_node = new StanzaNode.build("test", "ns").add_self_xmlns().put_attribute("bar", "-42");
        fail_if_not_eq_int(stanza_node.get_attribute_int("bar", -2), -42);
        fail_if_not_eq_uint(stanza_node.get_attribute_uint("bar", 3), 3);

        stanza_node = new StanzaNode.build("test", "ns").add_self_xmlns();
        fail_if_not_eq_int(stanza_node.get_attribute_int("bar", -2), -2);
        fail_if_not_eq_uint(stanza_node.get_attribute_uint("bar", 3), 3);

        stanza_node = new StanzaNode.build("test", "ns").add_self_xmlns().put_attribute("bar", "0x42");
        fail_if_not_eq_int(stanza_node.get_attribute_int("bar", -2), -2);
        fail_if_not_eq_uint(stanza_node.get_attribute_uint("bar", 3), 3);

        stanza_node = new StanzaNode.build("test", "ns").add_self_xmlns().put_attribute("bar", "str");
        fail_if_not_eq_int(stanza_node.get_attribute_int("bar", -2), -2);
        fail_if_not_eq_uint(stanza_node.get_attribute_uint("bar", 3), 3);

    }

    private void test_presence_subscribe_status() {
        try {
            var presence = new Xmpp.Presence.Stanza();
            presence.to = new Jid("bob@chatterboxtown.us");
            presence.type_ = Xmpp.Presence.Stanza.TYPE_SUBSCRIBE;
            presence.status = "Hi, please add me";

            var parsed = new Xmpp.Presence.Stanza.from_stanza(presence.stanza, new Jid("alice@chatterboxtown.us/res"));
            fail_if_not_eq_str(parsed.type_, Xmpp.Presence.Stanza.TYPE_SUBSCRIBE);
            fail_if_not_eq_str(parsed.status, "Hi, please add me");
        } catch (InvalidJidError e) {
            fail_if_reached("Unexpected InvalidJidError");
        }
    }

    private void test_attention_stanza() {
        try {
            var to = new Jid("bob@example.com/pidgin");
            var msg = Xmpp.Xep.Attention.Module.build_attention_stanza(to, "Wake up!");
            fail_if_not_eq_str(msg.type_, MessageStanza.TYPE_HEADLINE);
            fail_if_not_eq_str(msg.body, "Wake up!");
            fail_if_not(msg.stanza.get_subnode("attention", Xmpp.Xep.Attention.NS_URI) != null);
            fail_if_not(msg.stanza.get_subnode(Xmpp.Xep.MessageProcessingHints.HINT_NO_STORE, "urn:xmpp:hints") != null);
            fail_if_not(Xmpp.Xep.Attention.Module.is_attention_message(msg));

            var delayed = Xmpp.Xep.Attention.Module.build_attention_stanza(to);
            Xmpp.Xep.DelayedDelivery.Module.set_message_delay(delayed, new DateTime.utc(2026, 1, 1, 0, 0, 0));
            fail_if(Xmpp.Xep.Attention.Module.is_attention_message(delayed));

            var err = Xmpp.Xep.Attention.Module.build_attention_stanza(to);
            err.type_ = "error";
            fail_if(Xmpp.Xep.Attention.Module.is_attention_message(err));
        } catch (InvalidJidError e) {
            fail_if_reached("Unexpected InvalidJidError");
        }
    }

    private void test_vcard_publish_iq() {
        uint8[] dummy_png = { 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a };
        var iq = Xmpp.Xep.VCard.build_publish_iq(dummy_png, "image/png");
        fail_if_not_eq_str(iq.type_, Iq.Stanza.TYPE_SET);
        var vcard = iq.stanza.get_subnode("vCard", "vcard-temp");
        fail_if(vcard == null);
        var photo = vcard.get_subnode("PHOTO", "vcard-temp");
        fail_if(photo == null);
        fail_if_not_eq_str(photo.get_deep_string_content("TYPE"), "image/png");
        fail_if_not_eq_str(photo.get_deep_string_content("BINVAL"), Base64.encode(dummy_png));
    }

    private void test_retraction_stanza() {
        try {
            var to = new Jid("bob@chatterboxtown.us");
            var msg = Xmpp.Xep.MessageRetraction.Module.build_retraction_stanza(to, MessageStanza.TYPE_CHAT, "origin-123");
            fail_if_not_eq_str(msg.type_, MessageStanza.TYPE_CHAT);
            fail_if_not_eq_str(msg.body, Xmpp.Xep.MessageRetraction.FALLBACK_BODY);
            fail_if_not_eq_str(Xmpp.Xep.MessageRetraction.Module.extract_retract_id(msg), "origin-123");

            var retract_node = msg.stanza.get_subnode("retract", Xmpp.Xep.MessageRetraction.NS_URI);
            fail_if(retract_node == null);
            fail_if_not_eq_str(retract_node.get_attribute("id"), "origin-123");

            var fallbacks = Xmpp.Xep.FallbackIndication.get_fallbacks(msg);
            fail_if_not_eq_int(fallbacks.size, 1);
            fail_if_not_eq_str(fallbacks[0].ns_uri, Xmpp.Xep.MessageRetraction.NS_URI);
            fail_if_not(msg.stanza.get_subnode(Xmpp.Xep.MessageProcessingHints.HINT_STORE, "urn:xmpp:hints") != null);

            // Legacy XEP-0424 v0 fasten format
            var legacy = new MessageStanza() { to = to, type_ = MessageStanza.TYPE_CHAT };
            legacy.stanza.put_node(
                new StanzaNode.build("apply-to", Xmpp.Xep.MessageRetraction.FASTEN_NS_URI)
                    .add_self_xmlns()
                    .put_attribute("id", "legacy-456")
                    .put_node(new StanzaNode.build("retract", Xmpp.Xep.MessageRetraction.LEGACY_NS_URI).add_self_xmlns())
            );
            fail_if_not_eq_str(Xmpp.Xep.MessageRetraction.Module.extract_retract_id(legacy), "legacy-456");

            // Normal chat message without retract node
            var normal = new MessageStanza() { to = to, type_ = MessageStanza.TYPE_CHAT, body = "hello" };
            fail_if(Xmpp.Xep.MessageRetraction.Module.extract_retract_id(normal) != null);
        } catch (InvalidJidError e) {
            fail_if_reached("Unexpected InvalidJidError");
        }
    }

    private void test_sticker_stanza() {
        try {
            var to = new Jid("bob@chatterboxtown.us");
            var with_pack = new MessageStanza() { to = to, type_ = MessageStanza.TYPE_CHAT };
            Xmpp.Xep.Stickers.set_sticker(with_pack, "cats");
            fail_if_not(Xmpp.Xep.Stickers.is_sticker(with_pack));
            fail_if_not_eq_str(Xmpp.Xep.Stickers.get_sticker_pack(with_pack), "cats");
            var node = with_pack.stanza.get_subnode("sticker", Xmpp.Xep.Stickers.NS_URI);
            fail_if(node == null);
            fail_if_not_eq_str(node.get_attribute("pack"), "cats");

            var no_pack = new MessageStanza() { to = to, type_ = MessageStanza.TYPE_CHAT };
            Xmpp.Xep.Stickers.set_sticker(no_pack, null);
            fail_if_not(Xmpp.Xep.Stickers.is_sticker(no_pack));
            fail_if_not_eq_str(Xmpp.Xep.Stickers.get_sticker_pack(no_pack), "");

            var normal = new MessageStanza() { to = to, type_ = MessageStanza.TYPE_CHAT, body = "hi" };
            fail_if(Xmpp.Xep.Stickers.is_sticker(normal));
            fail_if(Xmpp.Xep.Stickers.get_sticker_pack(normal) != null);
        } catch (InvalidJidError e) {
            fail_if_reached("Unexpected InvalidJidError");
        }
    }

    private void test_lingo_sticker_ref() {
        try {
            // Round-trip URI with Unicode pack name, spaces, and gif filename
            string uri = Xmpp.Xep.LingoStickerRef.build_sticker_ref_uri("可愛貓咪", "happy dance.gif");
            string pack, filename;
            fail_if_not(Xmpp.Xep.LingoStickerRef.parse_sticker_ref_uri(uri, out pack, out filename));
            fail_if_not_eq_str(pack, "可愛貓咪");
            fail_if_not_eq_str(filename, "happy dance.gif");

            // Empty pack normalizes to 預設
            string def_uri = Xmpp.Xep.LingoStickerRef.build_sticker_ref_uri("", "wave.png");
            fail_if_not(Xmpp.Xep.LingoStickerRef.parse_sticker_ref_uri(def_uri, out pack, out filename));
            fail_if_not_eq_str(pack, "預設");
            fail_if_not_eq_str(filename, "wave.png");

            // Reject path traversal, hidden files, and non-matching text
            fail_if(Xmpp.Xep.LingoStickerRef.is_safe_segment("../etc/passwd"));
            fail_if(Xmpp.Xep.LingoStickerRef.is_safe_segment("a/b"));
            fail_if(Xmpp.Xep.LingoStickerRef.is_safe_segment(".."));
            fail_if(Xmpp.Xep.LingoStickerRef.is_safe_segment(".secret.gif"));
            fail_if(Xmpp.Xep.LingoStickerRef.parse_sticker_ref_uri("lingo-sticker://..%2Fetc/passwd", out pack, out filename));
            fail_if(Xmpp.Xep.LingoStickerRef.parse_sticker_ref_uri("lingo-sticker://cats/.hidden.gif", out pack, out filename));
            fail_if(Xmpp.Xep.LingoStickerRef.parse_sticker_ref_uri("hello world", out pack, out filename));

            // Probe IQ nodes and hit/miss/error detection
            var probe_node = Xmpp.Xep.LingoStickerRef.build_probe_node("可愛貓咪", "dance.gif");
            fail_if_not_eq_str(probe_node.name, "sticker-probe");
            fail_if_not_eq_str(probe_node.ns_uri, Xmpp.Xep.LingoStickerRef.NS_URI);
            fail_if_not_eq_str(probe_node.get_attribute("pack"), "可愛貓咪");
            fail_if_not_eq_str(probe_node.get_attribute("filename"), "dance.gif");

            var req_iq = new Iq.Stanza.get(probe_node) {
                from = new Jid("alice@example.org/res"),
                to = new Jid("bob@example.org/res")
            };
            var hit_iq = new Iq.Stanza.result(req_iq, Xmpp.Xep.LingoStickerRef.build_probe_result_node(true));
            var miss_iq = new Iq.Stanza.result(req_iq, Xmpp.Xep.LingoStickerRef.build_probe_result_node(false));
            var err_iq = new Iq.Stanza.error(req_iq, new ErrorStanza.service_unavailable());
            fail_if_not(Xmpp.Xep.LingoStickerRef.is_probe_hit(hit_iq));
            fail_if(Xmpp.Xep.LingoStickerRef.is_probe_hit(miss_iq));
            fail_if(Xmpp.Xep.LingoStickerRef.is_probe_hit(err_iq));
            fail_if(Xmpp.Xep.LingoStickerRef.is_probe_hit(null));

            // MessageStanza <sticker-ref> element
            var msg = new MessageStanza() { to = new Jid("bob@example.org"), type_ = MessageStanza.TYPE_CHAT };
            Xmpp.Xep.LingoStickerRef.set_sticker_ref(msg, "預設", "smile.gif");
            fail_if_not(Xmpp.Xep.LingoStickerRef.get_sticker_ref(msg, out pack, out filename));
            fail_if_not_eq_str(pack, "預設");
            fail_if_not_eq_str(filename, "smile.gif");
        } catch (InvalidJidError e) {
            fail_if_reached("Unexpected InvalidJidError");
        }
    }

}

}
