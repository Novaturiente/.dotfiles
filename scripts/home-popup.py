#!/usr/bin/env python3
# Home dashboard pop-up: home.novarch.site in a bare WebKit window that Hyprland
# floats with a slide-from-the-island animation (rule in hypr/hyprland.lua,
# Mod+Shift+H in hypr/binds.lua). Single instance: activating it again (a second
# launch or D-Bus Activate) shows or hides the window; the page stays loaded.
# *.novarch.site services open inside the pop-up; other links open in the default
# browser and hide the pop-up. Esc hides, Alt+Left goes back.
import os
import subprocess
from urllib.parse import urlparse

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
gi.require_version("WebKit2", "4.1")
from gi.repository import Gdk, Gtk, WebKit2  # noqa: E402

URL = "https://home.novarch.site"
DATA = os.path.expanduser("~/.local/share/home-popup")
# Clear the dashboard's own page background (Homepage's custom.css sets it with
# !important; a user-level !important rule wins) so Hyprland's blur shows through.
# Dashboard only: services keep their own backgrounds so they stay readable.
CLEAR_BG = "html, body { background: transparent !important; }"


def inside(uri):
    host = urlparse(uri).hostname or ""
    return host == "novarch.site" or host.endswith(".novarch.site")


def external(view, uri):
    subprocess.Popen(["xdg-open", uri])
    view.get_toplevel().hide()


def on_policy(view, decision, kind):
    T = WebKit2.PolicyDecisionType
    if kind not in (T.NAVIGATION_ACTION, T.NEW_WINDOW_ACTION):
        return False
    nav = decision.get_navigation_action()
    uri = nav.get_request().get_uri()
    if kind == T.NEW_WINDOW_ACTION:
        decision.ignore()
        view.load_uri(uri) if inside(uri) else external(view, uri)
        return True
    if nav.get_navigation_type() == WebKit2.NavigationType.LINK_CLICKED and not inside(uri):
        decision.ignore()
        external(view, uri)
        return True
    return False


def on_key(win, event, view):
    if event.keyval == Gdk.KEY_Escape:
        win.hide()
        return True
    if event.keyval == Gdk.KEY_Left and event.state & Gdk.ModifierType.MOD1_MASK:
        view.go_back()
        return True
    return False


def on_activate(app):
    for win in app.get_windows():  # already running: toggle
        win.hide() if win.get_visible() else win.present()
        return
    data = WebKit2.WebsiteDataManager(base_data_directory=DATA, base_cache_directory=DATA + "/cache")
    data.get_cookie_manager().set_persistent_storage(DATA + "/cookies.sqlite",
                                                     WebKit2.CookiePersistentStorage.SQLITE)
    content = WebKit2.UserContentManager()
    content.add_style_sheet(WebKit2.UserStyleSheet(
        CLEAR_BG, WebKit2.UserContentInjectedFrames.TOP_FRAME, WebKit2.UserStyleLevel.USER,
        [URL + "/*"], None))
    view = WebKit2.WebView(web_context=WebKit2.WebContext.new_with_website_data_manager(data),
                           user_content_manager=content)
    view.set_background_color(Gdk.RGBA(0, 0, 0, 0))
    view.connect("decide-policy", on_policy)
    view.load_uri(URL)
    win = Gtk.ApplicationWindow(application=app, title="home-popup")
    win.set_visual(win.get_screen().get_rgba_visual())  # alpha channel for the see-through page
    win.set_app_paintable(True)
    win.set_decorated(False)
    win.connect("key-press-event", on_key, view)  # runs before the page sees the key
    win.add(view)
    win.show_all()


app = Gtk.Application(application_id="site.novarch.HomePopup")
app.connect("activate", on_activate)
app.run(None)
