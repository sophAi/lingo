using Gee;

namespace Xmpp.Xep.LingoStickerRef {

public const string NS_URI = "urn:lingo:sticker-ref:0";
public const string URI_PREFIX = "lingo-sticker://";

public static bool is_safe_segment(string? s, bool allow_empty = false) {
    if (s == null) return false;
    if (s.length == 0) return allow_empty;
    if (s == "." || s == ".." || s.has_prefix(".")) return false;
    if (s.contains("/") || s.contains("\\") || s.contains("\r") || s.contains("\n")) {
        return false;
    }
    return true;
}

public static string build_sticker_ref_uri(string pack, string filename) {
    string norm_pack = (pack != null && pack.strip().length > 0) ? pack.strip() : "預設";
    string esc_pack = Uri.escape_string(norm_pack, null, false);
    string esc_file = Uri.escape_string(filename, null, false);
    return URI_PREFIX + esc_pack + "/" + esc_file;
}

public static bool parse_sticker_ref_uri(string? body, out string pack, out string filename) {
    pack = "";
    filename = "";
    if (body == null) return false;
    string trimmed = body.strip();
    if (!trimmed.has_prefix(URI_PREFIX)) return false;

    string remainder = trimmed.substring(URI_PREFIX.length);
    string[] parts = remainder.split("/");
    if (parts.length != 2) return false;
    if (parts[0].down().contains("%00") || parts[1].down().contains("%00")) return false;

    string? decoded_pack = Uri.unescape_string(parts[0]);
    string? decoded_file = Uri.unescape_string(parts[1]);
    if (decoded_pack == null || decoded_file == null) return false;
    if (!is_safe_segment(decoded_pack, true) || !is_safe_segment(decoded_file, false)) return false;

    pack = decoded_pack;
    filename = decoded_file;
    return true;
}

public static StanzaNode build_probe_node(string pack, string filename) {
    string norm_pack = (pack != null && pack.strip().length > 0) ? pack.strip() : "預設";
    var node = new StanzaNode.build("sticker-probe", NS_URI).add_self_xmlns();
    node.put_attribute("pack", norm_pack);
    node.put_attribute("filename", filename);
    return node;
}

public static StanzaNode build_probe_result_node(bool hit) {
    var node = new StanzaNode.build("sticker-probe", NS_URI).add_self_xmlns();
    node.put_attribute("status", hit ? "hit" : "miss");
    return node;
}

public static bool is_probe_hit(Iq.Stanza? result_iq) {
    if (result_iq == null || result_iq.is_error() || result_iq.type_ != Iq.Stanza.TYPE_RESULT) {
        return false;
    }
    StanzaNode? node = result_iq.stanza.get_subnode("sticker-probe", NS_URI);
    if (node == null) return false;
    return node.get_attribute("status") == "hit";
}

public static void set_sticker_ref(MessageStanza message, string pack, string filename) {
    string norm_pack = (pack != null && pack.strip().length > 0) ? pack.strip() : "預設";
    var node = new StanzaNode.build("sticker-ref", NS_URI).add_self_xmlns();
    node.put_attribute("pack", norm_pack);
    node.put_attribute("filename", filename);
    message.stanza.put_node(node);
}

public static bool get_sticker_ref(MessageStanza message, out string pack, out string filename) {
    pack = "";
    filename = "";
    StanzaNode? node = message.stanza.get_subnode("sticker-ref", NS_URI);
    if (node == null) return false;
    string p = node.get_attribute("pack") ?? "";
    string? f = node.get_attribute("filename");
    if (!is_safe_segment(p, true) || !is_safe_segment(f, false)) return false;
    pack = p;
    filename = f;
    return true;
}

public delegate bool LocalStickerCheckFunc(string pack, string filename);

public class Module : XmppStreamModule, Iq.Handler {
    public static ModuleIdentity<Module> IDENTITY = new ModuleIdentity<Module>(NS_URI, "lingo_sticker_ref");

    public LocalStickerCheckFunc? local_check_handler = null;

    public override void attach(XmppStream stream) {
        stream.get_module(Iq.Module.IDENTITY).register_for_namespace(NS_URI, this);
        stream.get_module(ServiceDiscovery.Module.IDENTITY).add_feature(stream, NS_URI);
    }

    public override void detach(XmppStream stream) {
        stream.get_module(Iq.Module.IDENTITY).unregister_from_namespace(NS_URI, this);
        stream.get_module(ServiceDiscovery.Module.IDENTITY).remove_feature(stream, NS_URI);
    }

    public async void on_iq_get(XmppStream stream, Iq.Stanza iq) {
        StanzaNode? probe_node = iq.stanza.get_subnode("sticker-probe", NS_URI);
        bool hit = false;
        if (probe_node != null) {
            string p = probe_node.get_attribute("pack") ?? "";
            string? f = probe_node.get_attribute("filename");
            if (is_safe_segment(p, true) && is_safe_segment(f, false) && local_check_handler != null) {
                hit = local_check_handler(p, f);
            }
        }
        stream.get_module(Iq.Module.IDENTITY).send_iq(
            stream,
            new Iq.Stanza.result(iq, build_probe_result_node(hit)),
            null,
            Priority.HIGH
        );
    }

    public async bool probe_remote(XmppStream stream, Jid target_full_jid, string pack, string filename, uint timeout_ms = 1200) {
        if (!is_safe_segment(pack, true) || !is_safe_segment(filename, false)) {
            return false;
        }
        Iq.Stanza iq = new Iq.Stanza.get(build_probe_node(pack, filename)) { to = target_full_jid };
        bool finished = false;
        bool hit = false;
        uint timeout_id = 0;

        SourceFunc callback = probe_remote.callback;
        timeout_id = Timeout.add(timeout_ms, () => {
            timeout_id = 0;
            if (!finished) {
                finished = true;
                callback();
            }
            return Source.REMOVE;
        });

        stream.get_module(Iq.Module.IDENTITY).send_iq(stream, iq, (_, result_iq) => {
            if (!finished) {
                finished = true;
                hit = is_probe_hit(result_iq);
                if (timeout_id != 0) {
                    Source.remove(timeout_id);
                    timeout_id = 0;
                }
                Idle.add((owned) callback);
            }
        }, Priority.HIGH);

        yield;
        return hit;
    }

    public override string get_ns() { return NS_URI; }
    public override string get_id() { return IDENTITY.id; }
}

}
