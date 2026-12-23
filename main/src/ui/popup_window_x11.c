#include <gtk/gtk.h>
#include <glib.h>
#include <string.h>

#ifdef HAVE_X11
#include <gdk/x11/gdkx.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/Xutil.h>

static void send_net_wm_state_add(Display *xdisplay, Window xid, Atom state_atom, Atom atom1, Atom atom2) {
    XEvent xev;
    memset(&xev, 0, sizeof(xev));
    xev.type = ClientMessage;
    xev.xclient.window = xid;
    xev.xclient.message_type = state_atom;
    xev.xclient.format = 32;
    xev.xclient.data.l[0] = 1; /* _NET_WM_STATE_ADD */
    xev.xclient.data.l[1] = (long) atom1;
    xev.xclient.data.l[2] = (long) atom2;
    xev.xclient.data.l[3] = 1; /* Normal application indication */

    XSendEvent(xdisplay, DefaultRootWindow(xdisplay), False,
               SubstructureRedirectMask | SubstructureNotifyMask, &xev);
}

static void strip_wm_take_focus(Display *xdisplay, Window xid) {
    Atom *protocols = NULL;
    int count = 0;
    if (!XGetWMProtocols(xdisplay, xid, &protocols, &count) || protocols == NULL) {
        return;
    }
    Atom take_focus = XInternAtom(xdisplay, "WM_TAKE_FOCUS", False);
    Atom *filtered = g_new(Atom, count > 0 ? count : 1);
    int out_count = 0;
    gboolean changed = FALSE;
    for (int i = 0; i < count; i++) {
        if (protocols[i] == take_focus) {
            changed = TRUE;
            continue;
        }
        filtered[out_count++] = protocols[i];
    }
    if (changed) {
        XSetWMProtocols(xdisplay, xid, filtered, out_count);
    }
    g_free(filtered);
    XFree(protocols);
}

void lingo_x11_configure_notification_window(GtkWindow *window) {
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

    Display *xdisplay = gdk_x11_display_get_xdisplay(display);
    Window xid = gdk_x11_surface_get_xid(surface);
    if (xdisplay == NULL || xid == 0) {
        return;
    }

    /* Bypass WM management so Compiz never focuses or redirects modal-group focus to popups */
    XSetWindowAttributes swa;
    memset(&swa, 0, sizeof(swa));
    swa.override_redirect = True;
    XChangeWindowAttributes(xdisplay, xid, CWOverrideRedirect, &swa);

    /* EWMH: user time 0 tells the WM not to focus this window on map */
    gdk_x11_surface_set_user_time(surface, 0);

    Atom wm_window_type = XInternAtom(xdisplay, "_NET_WM_WINDOW_TYPE", False);
    Atom wm_type_notif = XInternAtom(xdisplay, "_NET_WM_WINDOW_TYPE_NOTIFICATION", False);
    XChangeProperty(xdisplay, xid, wm_window_type, XA_ATOM, 32, PropModeReplace,
                    (unsigned char *) &wm_type_notif, 1);

    Atom wm_state = XInternAtom(xdisplay, "_NET_WM_STATE", False);
    Atom state_above = XInternAtom(xdisplay, "_NET_WM_STATE_ABOVE", False);
    Atom state_sticky = XInternAtom(xdisplay, "_NET_WM_STATE_STICKY", False);
    Atom state_skip_taskbar = XInternAtom(xdisplay, "_NET_WM_STATE_SKIP_TASKBAR", False);
    Atom state_skip_pager = XInternAtom(xdisplay, "_NET_WM_STATE_SKIP_PAGER", False);

    Atom states[4] = { state_above, state_sticky, state_skip_taskbar, state_skip_pager };
    XChangeProperty(xdisplay, xid, wm_state, XA_ATOM, 32, PropModeReplace,
                    (unsigned char *) states, 4);

    send_net_wm_state_add(xdisplay, xid, wm_state, state_above, state_sticky);
    send_net_wm_state_add(xdisplay, xid, wm_state, state_skip_taskbar, state_skip_pager);

    /* Strip WM_TAKE_FOCUS so combined with InputHint=False this is ICCCM "No Input" */
    strip_wm_take_focus(xdisplay, xid);

    /* Detach from Lingo's client leader / window group so Compiz modal grouping never redirects focus */
    Atom wm_client_leader = XInternAtom(xdisplay, "WM_CLIENT_LEADER", False);
    XDeleteProperty(xdisplay, xid, wm_client_leader);

    XWMHints hints;
    memset(&hints, 0, sizeof(hints));
    hints.flags = InputHint;
    hints.input = False;
    XSetWMHints(xdisplay, xid, &hints);

    XFlush(xdisplay);
G_GNUC_END_IGNORE_DEPRECATIONS
}

static GdkMonitor *resolve_target_monitor(GdkDisplay *display, Display *xdisplay, GdkSurface *surface, const char *monitor_pref, gboolean *out_unref) {
    *out_unref = FALSE;
    GListModel *monitors = gdk_display_get_monitors(display);
    guint n_mons = monitors != NULL ? g_list_model_get_n_items(monitors) : 0;

    if (monitor_pref != NULL && g_strcmp0(monitor_pref, "cursor") == 0 && n_mons > 0) {
        Window root_ret = None, child_ret = None;
        int root_x = 0, root_y = 0, win_x = 0, win_y = 0;
        unsigned int mask = 0;
        if (XQueryPointer(xdisplay, DefaultRootWindow(xdisplay), &root_ret, &child_ret,
                          &root_x, &root_y, &win_x, &win_y, &mask)) {
            for (guint i = 0; i < n_mons; i++) {
                GdkMonitor *m = GDK_MONITOR(g_list_model_get_item(monitors, i));
                if (m == NULL) continue;
                GdkRectangle geom = {0, 0, 0, 0};
                gdk_monitor_get_geometry(m, &geom);
                int mscale = gdk_monitor_get_scale_factor(m);
                if (mscale < 1) mscale = 1;
                int x0 = geom.x * mscale;
                int y0 = geom.y * mscale;
                int x1 = x0 + geom.width * mscale;
                int y1 = y0 + geom.height * mscale;
                if (root_x >= x0 && root_x < x1 && root_y >= y0 && root_y < y1) {
                    *out_unref = TRUE;
                    return m;
                }
                g_object_unref(m);
            }
        }
    } else if (monitor_pref != NULL && monitor_pref[0] != '\0' && n_mons > 0) {
        for (guint i = 0; i < n_mons; i++) {
            GdkMonitor *m = GDK_MONITOR(g_list_model_get_item(monitors, i));
            if (m == NULL) continue;
            const char *conn = gdk_monitor_get_connector(m);
            if (conn != NULL && g_strcmp0(conn, monitor_pref) == 0) {
                *out_unref = TRUE;
                return m;
            }
            g_object_unref(m);
        }
    }

    if (n_mons > 0) {
        GdkMonitor *primary = GDK_MONITOR(g_list_model_get_item(monitors, 0));
        if (primary != NULL) {
            *out_unref = TRUE;
            return primary;
        }
    }

    return gdk_display_get_monitor_at_surface(display, surface);
}

void lingo_x11_position_notification_window(
    GtkWindow *window,
    int logical_width,
    int logical_height,
    int margin,
    const char *position,
    const char *monitor_pref
) {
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

    Display *xdisplay = gdk_x11_display_get_xdisplay(display);
    Window xid = gdk_x11_surface_get_xid(surface);
    if (xdisplay == NULL || xid == 0) {
        return;
    }

    gboolean unref_monitor = FALSE;
    GdkMonitor *monitor = resolve_target_monitor(display, xdisplay, surface, monitor_pref, &unref_monitor);
    if (monitor == NULL) {
        return;
    }

    GdkRectangle workarea = {0, 0, 0, 0};
    gdk_x11_monitor_get_workarea(monitor, &workarea);
    if (workarea.width <= 0 || workarea.height <= 0) {
        gdk_monitor_get_geometry(monitor, &workarea);
    }

    if (unref_monitor) {
        g_object_unref(monitor);
    }

    if (workarea.width <= 0 || workarea.height <= 0) {
        return;
    }

    const char *pos = (position != NULL && position[0] != '\0') ? position : "top-right";
    int x = workarea.x + workarea.width - logical_width - margin;
    int y = workarea.y + margin;

    if (g_strcmp0(pos, "top-left") == 0) {
        x = workarea.x + margin;
        y = workarea.y + margin;
    } else if (g_strcmp0(pos, "top-center") == 0) {
        x = workarea.x + (workarea.width - logical_width) / 2;
        y = workarea.y + margin;
    } else if (g_strcmp0(pos, "top-right") == 0) {
        x = workarea.x + workarea.width - logical_width - margin;
        y = workarea.y + margin;
    } else if (g_strcmp0(pos, "bottom-left") == 0) {
        x = workarea.x + margin;
        y = workarea.y + workarea.height - logical_height - margin;
    } else if (g_strcmp0(pos, "bottom-center") == 0) {
        x = workarea.x + (workarea.width - logical_width) / 2;
        y = workarea.y + workarea.height - logical_height - margin;
    } else if (g_strcmp0(pos, "bottom-right") == 0) {
        x = workarea.x + workarea.width - logical_width - margin;
        y = workarea.y + workarea.height - logical_height - margin;
    }

    int max_x = workarea.x + MAX(0, workarea.width - logical_width);
    int max_y = workarea.y + MAX(0, workarea.height - logical_height);
    if (x < workarea.x) x = workarea.x;
    if (x > max_x) x = max_x;
    if (y < workarea.y) y = workarea.y;
    if (y > max_y) y = max_y;

    int scale = gdk_surface_get_scale_factor(surface);
    if (scale < 1) scale = 1;

    XSizeHints *sh = XAllocSizeHints();
    if (sh != NULL) {
        long supplied = 0;
        XGetWMNormalHints(xdisplay, xid, sh, &supplied);
        sh->flags |= USPosition | PPosition;
        sh->x = x * scale;
        sh->y = y * scale;
        XSetWMNormalHints(xdisplay, xid, sh);
        XFree(sh);
    }

    XMoveWindow(xdisplay, xid, x * scale, y * scale);
    XRaiseWindow(xdisplay, xid);
    XFlush(xdisplay);
G_GNUC_END_IGNORE_DEPRECATIONS
}

#else

void lingo_x11_configure_notification_window(GtkWindow *window) {
    (void) window;
}

void lingo_x11_position_notification_window(
    GtkWindow *window,
    int logical_width,
    int logical_height,
    int margin,
    const char *position,
    const char *monitor_pref
) {
    (void) window;
    (void) logical_width;
    (void) logical_height;
    (void) margin;
    (void) position;
    (void) monitor_pref;
}

#endif
