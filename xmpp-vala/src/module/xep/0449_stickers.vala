namespace Xmpp.Xep.Stickers {
    public const string NS_URI = "urn:xmpp:stickers:0";

    public static void set_sticker(MessageStanza message, string? pack_id) {
        var node = new StanzaNode.build("sticker", NS_URI).add_self_xmlns();
        if (pack_id != null && pack_id.strip().length > 0) {
            node.put_attribute("pack", pack_id.strip());
        }
        message.stanza.put_node(node);
    }

    public static string? get_sticker_pack(MessageStanza message) {
        StanzaNode? node = message.stanza.get_subnode("sticker", NS_URI);
        if (node == null) return null;
        return node.get_attribute("pack") ?? "";
    }

    public static bool is_sticker(MessageStanza message) {
        return message.stanza.get_subnode("sticker", NS_URI) != null;
    }
}
