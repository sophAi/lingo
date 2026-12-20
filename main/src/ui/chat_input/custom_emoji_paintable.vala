using Gdk;
using Gtk;

namespace Dino.Ui {

public class CustomEmojiPaintable : Object, Gdk.Paintable {
    public string file_path { get; private set; }
    public string pack_name { get; private set; }
    public string emoji_name { get; private set; }
    private Gdk.Texture texture;

    public CustomEmojiPaintable(string file_path, string pack_name, string emoji_name, int max_size = 28) throws Error {
        this.file_path = file_path;
        this.pack_name = pack_name;
        this.emoji_name = emoji_name;

        int target = max_size > 0 ? max_size : 28;
        Gdk.Pixbuf pixbuf = new Gdk.Pixbuf.from_file_at_scale(file_path, target, target, true);
        this.texture = Gdk.Texture.for_pixbuf(pixbuf);
    }

    public void snapshot(Gdk.Snapshot snapshot, double width, double height) {
        texture.snapshot(snapshot, width, height);
    }

    public Gdk.PaintableFlags get_flags() {
        return Gdk.PaintableFlags.STATIC_CONTENTS | Gdk.PaintableFlags.STATIC_SIZE;
    }

    public int get_intrinsic_width() {
        return texture.get_width();
    }

    public int get_intrinsic_height() {
        return texture.get_height();
    }

    public double get_intrinsic_aspect_ratio() {
        int h = texture.get_height();
        if (h <= 0) return 1.0;
        return (double) texture.get_width() / (double) h;
    }
}

}
