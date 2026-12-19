#include <gtk/gtk.h>
#include <glib.h>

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

    XWMHints hints;
    memset(&hints, 0, sizeof(hints));
    hints.flags = InputHint;
    hints.input = False;
    XSetWMHints(xdisplay, xid, &hints);

    XFlush(xdisplay);
G_GNUC_END_IGNORE_DEPRECATIONS
}

void lingo_x11_position_notification_window(GtkWindow *window, int logical_width, int logical_height, int margin) {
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

    GdkMonitor *monitor = gdk_display_get_monitor_at_surface(display, surface);
    gboolean unref_monitor = FALSE;
    if (monitor == NULL) {
        GListModel *monitors = gdk_display_get_monitors(display);
        if (monitors != NULL && g_list_model_get_n_items(monitors) > 0) {
            monitor = GDK_MONITOR(g_list_model_get_item(monitors, 0));
            unref_monitor = (monitor != NULL);
        }
    }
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

    int x = workarea.x + workarea.width - logical_width - margin;
    int y = workarea.y + workarea.height - logical_height - margin;
    if (x < workarea.x) x = workarea.x;
    if (y < workarea.y) y = workarea.y;

    int scale = gdk_surface_get_scale_factor(surface);
    if (scale < 1) scale = 1;

    XMoveWindow(xdisplay, xid, x * scale, y * scale);
    XFlush(xdisplay);
G_GNUC_END_IGNORE_DEPRECATIONS
}

#else

void lingo_x11_configure_notification_window(GtkWindow *window) {
    (void) window;
}

void lingo_x11_position_notification_window(GtkWindow *window, int logical_width, int logical_height, int margin) {
    (void) window;
    (void) logical_width;
    (void) logical_height;
    (void) margin;
}

#endif
