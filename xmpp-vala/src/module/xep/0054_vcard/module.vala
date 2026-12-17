namespace Xmpp.Xep.VCard {
private const string NS_URI = "vcard-temp";
private const string NS_URI_UPDATE = NS_URI + ":x:update";

public async Bytes? fetch_image(XmppStream stream, Jid jid, string hash) {
    Iq.Stanza iq = new Iq.Stanza.get(new StanzaNode.build("vCard", NS_URI).add_self_xmlns()) { to=jid };
    Iq.Stanza iq_res = yield stream.get_module(Iq.Module.IDENTITY).send_iq_async(stream, iq);

    if (iq_res.is_error()) return null;
    string? res = iq_res.stanza.get_deep_string_content(@"$NS_URI:vCard", "PHOTO", "BINVAL");
    if (res == null) return null;
    Bytes content = new Bytes.take(Base64.decode(res));
    string sha1 = Checksum.compute_for_bytes(ChecksumType.SHA1, content);
    if (sha1 != hash) return null;

    return content;
}

public static Iq.Stanza build_publish_iq(uint8[] image, string mime_type = "image/png") {
    StanzaNode vcard_node = new StanzaNode.build("vCard", NS_URI).add_self_xmlns()
        .put_node(new StanzaNode.build("PHOTO", NS_URI)
            .put_node(new StanzaNode.build("TYPE", NS_URI).put_node(new StanzaNode.text(mime_type)))
            .put_node(new StanzaNode.build("BINVAL", NS_URI).put_node(new StanzaNode.text(Base64.encode(image)))));
    return new Iq.Stanza.set(vcard_node);
}

public static Iq.Stanza build_unset_iq() {
    StanzaNode vcard_node = new StanzaNode.build("vCard", NS_URI).add_self_xmlns()
        .put_node(new StanzaNode.build("PHOTO", NS_URI));
    return new Iq.Stanza.set(vcard_node);
}

public void publish_png(XmppStream stream, uint8[] image, string? show = null, string? status_message = null) {
    string sha1 = Checksum.compute_for_data(ChecksumType.SHA1, image);
    Module? mod = stream.get_module(Module.IDENTITY);
    if (mod != null) {
        mod.own_avatar_hash = sha1;
    }
    stream.get_module(Iq.Module.IDENTITY).send_iq_async.begin(stream, build_publish_iq(image, "image/png"), Priority.DEFAULT, null, (obj, res) => {
        try {
            stream.get_module(Iq.Module.IDENTITY).send_iq_async.end(res);
        } catch (IOError e) { }
        if (show != "offline") {
            Presence.Stanza presence = new Presence.Stanza();
            if (show != null) presence.show = show;
            if (status_message != null && status_message.length > 0) presence.status = status_message;
            stream.get_module(Presence.Module.IDENTITY).send_presence(stream, presence);
        }
    });
}

public void unset_avatar(XmppStream stream, string? show = null, string? status_message = null) {
    Module? mod = stream.get_module(Module.IDENTITY);
    if (mod != null) {
        mod.own_avatar_hash = "";
    }
    stream.get_module(Iq.Module.IDENTITY).send_iq_async.begin(stream, build_unset_iq(), Priority.DEFAULT, null, (obj, res) => {
        try {
            stream.get_module(Iq.Module.IDENTITY).send_iq_async.end(res);
        } catch (IOError e) { }
        if (show != "offline") {
            Presence.Stanza presence = new Presence.Stanza();
            if (show != null) presence.show = show;
            if (status_message != null && status_message.length > 0) presence.status = status_message;
            stream.get_module(Presence.Module.IDENTITY).send_presence(stream, presence);
        }
    });
}

public class Module : XmppStreamModule {
    public static ModuleIdentity<Module> IDENTITY = new ModuleIdentity<Module>(NS_URI, "0153_vcard_based_avatars");

    public signal void received_avatar_hash(XmppStream stream, Jid jid, string hash);
    internal string? own_avatar_hash = null;

    public override void attach(XmppStream stream) {
        stream.get_module(Presence.Module.IDENTITY).received_presence.connect(on_received_presence);
        stream.get_module(Presence.Module.IDENTITY).pre_send_presence_stanza.connect(on_pre_send_presence);
    }

    public override void detach(XmppStream stream) {
        stream.get_module(Presence.Module.IDENTITY).received_presence.disconnect(on_received_presence);
        stream.get_module(Presence.Module.IDENTITY).pre_send_presence_stanza.disconnect(on_pre_send_presence);
    }

    public override string get_ns() { return NS_URI; }
    public override string get_id() { return IDENTITY.id; }

    private void on_pre_send_presence(XmppStream stream, Presence.Stanza presence) {
        if (own_avatar_hash == null) return;
        if (presence.type_ != Presence.Stanza.TYPE_AVAILABLE) return;
        if (presence.stanza.get_subnode("x", NS_URI_UPDATE) != null) return;

        StanzaNode update_node = new StanzaNode.build("x", NS_URI_UPDATE).add_self_xmlns();
        StanzaNode photo_node = new StanzaNode.build("photo", NS_URI_UPDATE);
        if (own_avatar_hash.length > 0) {
            photo_node.put_node(new StanzaNode.text(own_avatar_hash));
        }
        update_node.put_node(photo_node);
        presence.stanza.put_node(update_node);
    }

    private void on_received_presence(XmppStream stream, Presence.Stanza presence) {
        if (presence.type_ != Presence.Stanza.TYPE_AVAILABLE) {
            return;
        }
        StanzaNode? update_node = presence.stanza.get_subnode("x", NS_URI_UPDATE);
        if (update_node == null) return;
        StanzaNode? photo_node = update_node.get_subnode("photo", NS_URI_UPDATE);
        if (photo_node == null) return;
        string? sha1 = photo_node.get_string_content();
        if (sha1 == null) return;
        received_avatar_hash(stream, presence.from, sha1);
    }
}
}
