#include <gtk/gtk.h>
#include <glib.h>
#include <stdint.h>
#include <string.h>

#ifdef HAVE_X11
#include <gdk/x11/gdkx.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/keysym.h>
#endif

typedef void (*LingoX11HotkeyCallback)(const char *id, uint32_t timestamp, gpointer user_data);

enum {
    LINGO_HOTKEY_OK = 0,
    LINGO_HOTKEY_DISABLED = 1,
    LINGO_HOTKEY_INVALID = 2,
    LINGO_HOTKEY_CONFLICT = 3,
    LINGO_HOTKEY_UNSUPPORTED = 4
};

#ifdef HAVE_X11

typedef struct {
    char *id;
    KeyCode keycode;
    unsigned int clean_mods;
    LingoX11HotkeyCallback cb;
    gpointer user_data;
} LingoHotkeyBinding;

typedef struct {
    Display *dpy;
    Window root;
    GIOChannel *channel;
    guint io_watch_id;
    unsigned int super_mask;
    unsigned int numlock_mask;
    unsigned int scrolllock_mask;
    GPtrArray *bindings;
} LingoX11HotkeyContext;

static gboolean g_grab_error_occurred = FALSE;
static unsigned long g_grab_target_serial = 0;

static int grab_error_handler(Display *dpy, XErrorEvent *ev) {
    (void) dpy;
    if (ev->error_code == BadAccess) {
        g_grab_error_occurred = TRUE;
    }
    return 0;
}

static void detect_modifier_masks(LingoX11HotkeyContext *ctx) {
    ctx->super_mask = Mod4Mask;
    ctx->numlock_mask = Mod2Mask;
    ctx->scrolllock_mask = 0;

    XModifierKeymap *map = XGetModifierMapping(ctx->dpy);
    if (!map) {
        return;
    }

    KeyCode kc_super_l = XKeysymToKeycode(ctx->dpy, XK_Super_L);
    KeyCode kc_super_r = XKeysymToKeycode(ctx->dpy, XK_Super_R);
    KeyCode kc_numlock = XKeysymToKeycode(ctx->dpy, XK_Num_Lock);
    KeyCode kc_scrolllock = XKeysymToKeycode(ctx->dpy, XK_Scroll_Lock);

    unsigned int found_super = 0;
    unsigned int found_num = 0;
    unsigned int found_scroll = 0;

    for (int mod_idx = 0; mod_idx < 8; mod_idx++) {
        unsigned int mask = 1u << mod_idx;
        for (int k = 0; k < map->max_keypermod; k++) {
            KeyCode kc = map->modifiermap[mod_idx * map->max_keypermod + k];
            if (kc == 0) continue;
            if ((kc_super_l != 0 && kc == kc_super_l) || (kc_super_r != 0 && kc == kc_super_r)) {
                found_super |= mask;
            }
            if (kc_numlock != 0 && kc == kc_numlock) {
                found_num |= mask;
            }
            if (kc_scrolllock != 0 && kc == kc_scrolllock) {
                found_scroll |= mask;
            }
        }
    }
    XFreeModifiermap(map);

    if (found_super != 0) ctx->super_mask = found_super;
    if (found_num != 0) ctx->numlock_mask = found_num;
    ctx->scrolllock_mask = found_scroll;
}

static void collect_ignored_mod_combos(LingoX11HotkeyContext *ctx, unsigned int out_combos[8], int *out_count) {
    unsigned int mods[3];
    int nmods = 0;
    mods[nmods++] = LockMask;
    if (ctx->numlock_mask != 0) mods[nmods++] = ctx->numlock_mask;
    if (ctx->scrolllock_mask != 0 && ctx->scrolllock_mask != ctx->numlock_mask) mods[nmods++] = ctx->scrolllock_mask;

    int total = 1 << nmods;
    *out_count = total;
    for (int i = 0; i < total; i++) {
        unsigned int mask = 0;
        for (int b = 0; b < nmods; b++) {
            if (i & (1 << b)) mask |= mods[b];
        }
        out_combos[i] = mask;
    }
}

static void ungrab_binding(LingoX11HotkeyContext *ctx, KeyCode keycode, unsigned int clean_mods) {
    unsigned int combos[8];
    int count = 0;
    collect_ignored_mod_combos(ctx, combos, &count);
    for (int i = 0; i < count; i++) {
        XUngrabKey(ctx->dpy, keycode, clean_mods | combos[i], ctx->root);
    }
    XSync(ctx->dpy, False);
}

static void free_binding(gpointer data) {
    LingoHotkeyBinding *b = (LingoHotkeyBinding *) data;
    if (!b) return;
    g_free(b->id);
    g_free(b);
}

static gboolean on_x11_io(GIOChannel *source, GIOCondition condition, gpointer user_data) {
    (void) source;
    (void) condition;
    LingoX11HotkeyContext *ctx = (LingoX11HotkeyContext *) user_data;
    if (!ctx || !ctx->dpy) return G_SOURCE_REMOVE;

    unsigned int relevant_mask = ShiftMask | ControlMask | Mod1Mask | ctx->super_mask;

    while (XPending(ctx->dpy) > 0) {
        XEvent ev;
        XNextEvent(ctx->dpy, &ev);
        if (ev.type != KeyPress) continue;

        unsigned int clean_mods = ev.xkey.state & relevant_mask;
        KeyCode kc = (KeyCode) ev.xkey.keycode;
        uint32_t ts = (uint32_t) ev.xkey.time;

        for (guint i = 0; i < ctx->bindings->len; i++) {
            LingoHotkeyBinding *b = (LingoHotkeyBinding *) g_ptr_array_index(ctx->bindings, i);
            if (b->keycode == kc && b->clean_mods == clean_mods && b->cb != NULL) {
                /* Copy id in case callback modifies bindings */
                char *id_copy = g_strdup(b->id);
                LingoX11HotkeyCallback cb = b->cb;
                gpointer ud = b->user_data;
                cb(id_copy, ts, ud);
                g_free(id_copy);
                break;
            }
        }
    }
    return G_SOURCE_CONTINUE;
}

LingoX11HotkeyContext *lingo_x11_hotkey_new(void) {
    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) {
        return NULL;
    }

    LingoX11HotkeyContext *ctx = g_new0(LingoX11HotkeyContext, 1);
    ctx->dpy = dpy;
    ctx->root = DefaultRootWindow(dpy);
    ctx->bindings = g_ptr_array_new_with_free_func(free_binding);
    detect_modifier_masks(ctx);

    ctx->channel = g_io_channel_unix_new(ConnectionNumber(dpy));
    ctx->io_watch_id = g_io_add_watch(ctx->channel, G_IO_IN | G_IO_PRI, on_x11_io, ctx);
    return ctx;
}

void lingo_x11_hotkey_unbind(LingoX11HotkeyContext *ctx, const char *id) {
    if (!ctx || !ctx->dpy || !id) return;
    for (guint i = 0; i < ctx->bindings->len; i++) {
        LingoHotkeyBinding *b = (LingoHotkeyBinding *) g_ptr_array_index(ctx->bindings, i);
        if (g_strcmp0(b->id, id) == 0) {
            ungrab_binding(ctx, b->keycode, b->clean_mods);
            g_ptr_array_remove_index(ctx->bindings, i);
            return;
        }
    }
}

void lingo_x11_hotkey_free(LingoX11HotkeyContext *ctx) {
    if (!ctx) return;
    if (ctx->io_watch_id != 0) {
        g_source_remove(ctx->io_watch_id);
        ctx->io_watch_id = 0;
    }
    if (ctx->channel) {
        g_io_channel_unref(ctx->channel);
        ctx->channel = NULL;
    }
    if (ctx->bindings) {
        for (guint i = 0; i < ctx->bindings->len; i++) {
            LingoHotkeyBinding *b = (LingoHotkeyBinding *) g_ptr_array_index(ctx->bindings, i);
            ungrab_binding(ctx, b->keycode, b->clean_mods);
        }
        g_ptr_array_unref(ctx->bindings);
        ctx->bindings = NULL;
    }
    if (ctx->dpy) {
        XCloseDisplay(ctx->dpy);
        ctx->dpy = NULL;
    }
    g_free(ctx);
}

int lingo_x11_hotkey_bind(
    LingoX11HotkeyContext *ctx,
    const char *id,
    const char *accel,
    LingoX11HotkeyCallback cb,
    gpointer user_data
) {
    if (!id || id[0] == '\0') return LINGO_HOTKEY_INVALID;
    if (!ctx || !ctx->dpy) return LINGO_HOTKEY_UNSUPPORTED;

    lingo_x11_hotkey_unbind(ctx, id);

    if (!accel || accel[0] == '\0') {
        return LINGO_HOTKEY_DISABLED;
    }

    guint keyval = 0;
    GdkModifierType gdk_mods = 0;
    if (!gtk_accelerator_parse(accel, &keyval, &gdk_mods) || keyval == 0) {
        return LINGO_HOTKEY_INVALID;
    }

    KeyCode keycode = XKeysymToKeycode(ctx->dpy, (KeySym) keyval);
    if (keycode == 0) {
        guint lower = gdk_keyval_to_lower(keyval);
        keycode = XKeysymToKeycode(ctx->dpy, (KeySym) lower);
    }
    if (keycode == 0) {
        return LINGO_HOTKEY_INVALID;
    }

    unsigned int clean_mods = 0;
    if (gdk_mods & GDK_SHIFT_MASK) clean_mods |= ShiftMask;
    if (gdk_mods & GDK_CONTROL_MASK) clean_mods |= ControlMask;
    if (gdk_mods & GDK_ALT_MASK) clean_mods |= Mod1Mask;
    if (gdk_mods & GDK_SUPER_MASK) clean_mods |= ctx->super_mask;

    if (clean_mods == 0) {
        return LINGO_HOTKEY_INVALID;
    }

    unsigned int combos[8];
    int count = 0;
    collect_ignored_mod_combos(ctx, combos, &count);

    g_grab_error_occurred = FALSE;
    g_grab_target_serial = NextRequest(ctx->dpy);
    XErrorHandler prev_handler = XSetErrorHandler(grab_error_handler);

    for (int i = 0; i < count; i++) {
        XGrabKey(ctx->dpy, keycode, clean_mods | combos[i], ctx->root, False, GrabModeAsync, GrabModeAsync);
    }
    XSync(ctx->dpy, False);
    XSetErrorHandler(prev_handler);
    (void) g_grab_target_serial;

    if (g_grab_error_occurred) {
        for (int i = 0; i < count; i++) {
            XUngrabKey(ctx->dpy, keycode, clean_mods | combos[i], ctx->root);
        }
        XSync(ctx->dpy, False);
        return LINGO_HOTKEY_CONFLICT;
    }

    LingoHotkeyBinding *b = g_new0(LingoHotkeyBinding, 1);
    b->id = g_strdup(id);
    b->keycode = keycode;
    b->clean_mods = clean_mods;
    b->cb = cb;
    b->user_data = user_data;
    g_ptr_array_add(ctx->bindings, b);
    return LINGO_HOTKEY_OK;
}

static gboolean x11_get_cardinal_prop(Display *dpy, Window win, Atom prop_atom, unsigned long *out_val) {
    Atom actual_type = None;
    int actual_format = 0;
    unsigned long nitems = 0;
    unsigned long bytes_after = 0;
    unsigned char *prop = NULL;
    if (XGetWindowProperty(dpy, win, prop_atom, 0, 1, False, XA_CARDINAL,
                           &actual_type, &actual_format, &nitems, &bytes_after, &prop) == Success && prop != NULL) {
        gboolean ok = FALSE;
        if (actual_type == XA_CARDINAL && actual_format == 32 && nitems >= 1) {
            *out_val = *(unsigned long *) prop;
            ok = TRUE;
        }
        XFree(prop);
        return ok;
    }
    return FALSE;
}

static gboolean x11_is_window_minimized(Display *dpy, Window xid) {
    Atom net_wm_state = XInternAtom(dpy, "_NET_WM_STATE", False);
    Atom hidden_atom = XInternAtom(dpy, "_NET_WM_STATE_HIDDEN", False);
    Atom actual_type = None;
    int actual_format = 0;
    unsigned long nitems = 0;
    unsigned long bytes_after = 0;
    unsigned char *prop = NULL;
    gboolean minimized = FALSE;

    if (XGetWindowProperty(dpy, xid, net_wm_state, 0, 64, False, XA_ATOM,
                           &actual_type, &actual_format, &nitems, &bytes_after, &prop) == Success && prop != NULL) {
        if (actual_type == XA_ATOM && actual_format == 32) {
            Atom *atoms = (Atom *) prop;
            for (unsigned long i = 0; i < nitems; i++) {
                if (atoms[i] == hidden_atom) {
                    minimized = TRUE;
                    break;
                }
            }
        }
        XFree(prop);
    }
    return minimized;
}

gboolean lingo_x11_is_window_active(GtkWindow *window) {
    if (window == NULL || !gtk_widget_get_visible(GTK_WIDGET(window))) {
        return FALSE;
    }
    if (!GTK_IS_NATIVE(window)) {
        return gtk_window_is_active(window);
    }
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
    if (surface == NULL) {
        return FALSE;
    }

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    if (!GDK_IS_X11_SURFACE(surface)) {
        return gtk_window_is_active(window);
    }
    GdkDisplay *display = gdk_surface_get_display(surface);
    if (display == NULL || !GDK_IS_X11_DISPLAY(display)) {
        return gtk_window_is_active(window);
    }
    Display *xdisplay = gdk_x11_display_get_xdisplay(display);
    Window xid = gdk_x11_surface_get_xid(surface);
G_GNUC_END_IGNORE_DEPRECATIONS

    if (xdisplay == NULL || xid == 0) {
        return gtk_window_is_active(window);
    }

    if (x11_is_window_minimized(xdisplay, xid)) {
        return FALSE;
    }

    Atom net_active_window = XInternAtom(xdisplay, "_NET_ACTIVE_WINDOW", False);
    Atom actual_type = None;
    int actual_format = 0;
    unsigned long nitems = 0;
    unsigned long bytes_after = 0;
    unsigned char *prop = NULL;
    if (XGetWindowProperty(xdisplay, DefaultRootWindow(xdisplay), net_active_window, 0, 1, False, XA_WINDOW,
                           &actual_type, &actual_format, &nitems, &bytes_after, &prop) == Success && prop != NULL) {
        gboolean active = FALSE;
        if (actual_type == XA_WINDOW && actual_format == 32 && nitems >= 1) {
            Window active_xid = *(Window *) prop;
            active = (active_xid == xid);
        }
        XFree(prop);
        return active;
    }

    return gtk_window_is_active(window);
}

void lingo_x11_activate_window(GtkWindow *window, uint32_t timestamp) {
    if (window == NULL || !GTK_IS_NATIVE(window)) {
        return;
    }
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
    if (surface == NULL) {
        return;
    }

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    if (!GDK_IS_X11_SURFACE(surface)) {
        return;
    }
    GdkDisplay *display = gdk_surface_get_display(surface);
    if (display == NULL || !GDK_IS_X11_DISPLAY(display)) {
        return;
    }
    if (timestamp > 0) {
        gdk_x11_surface_set_user_time(surface, timestamp);
    }
    Display *xdisplay = gdk_x11_display_get_xdisplay(display);
    Window xid = gdk_x11_surface_get_xid(surface);
G_GNUC_END_IGNORE_DEPRECATIONS

    if (xdisplay == NULL || xid == 0) {
        return;
    }

    Window root = DefaultRootWindow(xdisplay);
    unsigned long cur_desktop = 0;
    unsigned long win_desktop = 0;
    Atom net_current_desktop = XInternAtom(xdisplay, "_NET_CURRENT_DESKTOP", False);
    Atom net_wm_desktop = XInternAtom(xdisplay, "_NET_WM_DESKTOP", False);
    if (x11_get_cardinal_prop(xdisplay, root, net_current_desktop, &cur_desktop) &&
        x11_get_cardinal_prop(xdisplay, xid, net_wm_desktop, &win_desktop) &&
        win_desktop != cur_desktop && win_desktop != 0xFFFFFFFFUL) {
        XEvent desk_ev;
        memset(&desk_ev, 0, sizeof(desk_ev));
        desk_ev.type = ClientMessage;
        desk_ev.xclient.window = xid;
        desk_ev.xclient.message_type = net_wm_desktop;
        desk_ev.xclient.format = 32;
        desk_ev.xclient.data.l[0] = (long) cur_desktop;
        desk_ev.xclient.data.l[1] = 2; /* pager / global hotkey indication */
        XSendEvent(xdisplay, root, False,
                   SubstructureRedirectMask | SubstructureNotifyMask, &desk_ev);
    }

    Atom net_active_window = XInternAtom(xdisplay, "_NET_ACTIVE_WINDOW", False);
    XEvent xev;
    memset(&xev, 0, sizeof(xev));
    xev.type = ClientMessage;
    xev.xclient.window = xid;
    xev.xclient.message_type = net_active_window;
    xev.xclient.format = 32;
    xev.xclient.data.l[0] = 2; /* pager / global hotkey indication */
    xev.xclient.data.l[1] = (long) timestamp;
    xev.xclient.data.l[2] = 0;

    XSendEvent(xdisplay, root, False,
               SubstructureRedirectMask | SubstructureNotifyMask, &xev);
    XMapRaised(xdisplay, xid);
    XRaiseWindow(xdisplay, xid);
    XFlush(xdisplay);
}

#else

void *lingo_x11_hotkey_new(void) { return NULL; }
void lingo_x11_hotkey_free(void *ctx) { (void) ctx; }
void lingo_x11_hotkey_unbind(void *ctx, const char *id) { (void) ctx; (void) id; }
int lingo_x11_hotkey_bind(void *ctx, const char *id, const char *accel, LingoX11HotkeyCallback cb, gpointer user_data) {
    (void) ctx; (void) id; (void) accel; (void) cb; (void) user_data;
    return LINGO_HOTKEY_UNSUPPORTED;
}
gboolean lingo_x11_is_window_active(GtkWindow *window) {
    return window != NULL && gtk_widget_get_visible(GTK_WIDGET(window)) && gtk_window_is_active(window);
}
void lingo_x11_activate_window(GtkWindow *window, uint32_t timestamp) {
    (void) window; (void) timestamp;
}

#endif
