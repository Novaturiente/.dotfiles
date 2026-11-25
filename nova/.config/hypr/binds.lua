-- ═══════════════════════════════════════════════════════════════════════════
-- KEYBINDINGS — port of niri modules/binds.kdl
-- Mod = SUPER. Comments name the niri action each bind replaces.
-- ═══════════════════════════════════════════════════════════════════════════
local M   = "SUPER"
local dsp = hl.dsp
local S   = "~/.dotfiles/scripts/"

local function bind(keys, action, opts) hl.bind(keys, action, opts) end
local function run(cmd) return dsp.exec_cmd(cmd) end
-- own systemd scope: systemd-oomd then kills only this app, not the whole Hyprland session
local function app(cmd) return run("systemd-run --user --scope --collect -q -- " .. cmd) end
local LOCK   = { locked = true, repeating = true }
local REPEAT = { repeating = true }

-- ── Help / theme ───────────────────────────────────────────────────────────
bind(M .. " + SHIFT + slash", run("qs -c island ipc call island toggle keybindings"))
bind(M .. " + SHIFT + T",     run("qs -c island ipc call island toggle theme"))
bind("CTRL + ALT + W",         run("qs -c island ipc call island toggle wallpaper"))

-- ── Applications ───────────────────────────────────────────────────────────
bind(M .. " + space",          run("ghostty"))
bind(M .. " + W",              app("novabrowser"))
bind(M .. " + CTRL + W",       app("novabrowser --profile=Work"))
bind(M .. " + SHIFT + W",      app("novabrowser --profile=personal"))
bind(M .. " + Return",         run("ghostty --title='tmux' -e zsh -ic tmux"))
bind(M .. " + D",              run("qs -c island ipc call island toggle spotlight || " .. S .. "quickshell/launcher.sh"))
bind(M .. " + SHIFT + D",      run(S .. "rofi/tv-edit.sh"))
bind(M .. " + N",              run("ghostty -e nvim"))
bind(M .. " + T",              run("qs -c island ipc call island toggle tools"))
bind(M .. " + A",              run("qs -c island ipc call island toggle agent"))  -- nova-agent chat
bind(M .. " + CTRL + T",       run("~/.local/bin/tv-remote"))
bind(M .. " + E",              run("ghostty -e explorenova"))

-- ── Utilities & menus ──────────────────────────────────────────────────────
bind(M .. " + O",              run(S .. "file_picker.sh"))
bind(M .. " + SHIFT + O",      run(S .. "ocr_select.sh"))
bind(M .. " + S",              run("qs -c island ipc call island toggle browser"))
bind(M .. " + CTRL + G",       run(S .. "fix_grammar.sh"))
bind(M .. " + SHIFT + C",      run("qs -c island ipc call island toggle dashboard"))
bind(M .. " + SHIFT + N",      run(S .. "tasks.sh"))
bind(M .. " + V",              run("qs -c island ipc call island toggle clipboard"))
bind(M .. " + SHIFT + P",      run(S .. "quickshell/pass.sh"))
bind(M .. " + CTRL + N",       run("qs -c island ipc call island toggle hub"))  -- notifications + media
bind(M .. " + P",              run("scrcpy --max-fps 60 -Sw --turn-screen-off --stay-awake --keep-active --power-off-on-close --window-height=1150"))
bind(M .. " + CTRL + P",       run("scrcpy --max-fps 60 -Sw --turn-screen-off --stay-awake --keep-active --power-off-on-close --new-display=1920x1080 --window-title 'dexmode'"))
bind("ALT + space",            run("handy --toggle-transcription"))

-- ── Screenshots + recording (waytator) ─────────────────────────────────────
-- Save folder, clipboard copy and recording audio (system sound / mic) are set in
-- waytator's Preferences. Screen modes pass the focused output: bare captures can
-- also hit virtual outputs (e.g. W16). Running a --record bind again stops it.
-- INTEL_DEBUG=noccs: else Hyprland hands over Meteor Lake compressed buffers (MTL_RC_CCS_CC)
-- that VAAPI encodes as green stripes. Only the first launch's env counts (single instance).
local W = "INTEL_DEBUG=noccs waytator "
local focused = "--screen \"$(hyprctl -j monitors | jq -r '.[] | select(.focused).name')\""
bind(M .. " + SHIFT + S", run(W .. "--screenshot"), { description = "screenshot region -> editor" })
bind("Print",             run(W .. "--screenshot --notify"), { description = "screenshot region" })
bind("CTRL + Print",      run(W .. "--screenshot screen --notify " .. focused), { description = "screenshot screen" })
-- waytator has no window screenshot mode: grim the active window to file + clipboard
bind("ALT + Print",       run("mkdir -p ~/Desktop/Screenshots && f=~/Desktop/Screenshots/Screenshot\\ from\\ $(date +%Y-%m-%d\\ %H-%M-%S).png && grim -g \"$(hyprctl -j activewindow | jq -r '\"\\(.at[0]),\\(.at[1]) \\(.size[0])x\\(.size[1])\"')\" \"$f\" && wl-copy < \"$f\""), { description = "screenshot window" })
bind(M .. " + CTRL + R",         run(W .. "--record screen " .. focused), { description = "record screen / stop" })
bind(M .. " + CTRL + SHIFT + R", run(W .. "--record area"), { description = "record region / stop" })
bind(M .. " + CTRL + ALT + R",   run(W .. "--record window"), { description = "record window / stop" })

-- ── System controls ────────────────────────────────────────────────────────
bind(M .. " + SHIFT + L",       run(S .. "lock.sh"))
bind(M .. " + SHIFT + E",       run("qs -c island ipc call island toggle power"))
bind(M .. " + Q",               dsp.window.close())
bind(M .. " + BackSpace",       dsp.window.close())
bind("CTRL + ALT + Delete",     dsp.exit())
bind(M .. " + CTRL + SHIFT + P", dsp.dpms({ action = "off" }))
bind("XF86PowerOff",            run("systemctl suspend-then-hibernate"), { locked = true })
bind("switch:on:Lid Switch",    run("systemctl suspend-then-hibernate"), { locked = true })
bind(M .. " + B",               run("qs -c island ipc call island toggleAutoHide"))

-- niri toggle-keyboard-shortcuts-inhibit: a submap where only Mod+Escape is live,
-- so every other key reaches the focused app (VMs, remote desktops).
bind(M .. " + Escape", dsp.submap("passthru"))
hl.define_submap("passthru", function()
    hl.bind(M .. " + Escape", dsp.submap("reset"))
end)

-- ── Media keys ─────────────────────────────────────────────────────────────
-- Volume goes through the island (Pipewire + its OSD); wpctl if it is not running.
local VOL = "qs -c island ipc call island volume %s || wpctl %s"
bind("XF86AudioRaiseVolume",         run(VOL:format("5", "set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+")),  LOCK)
bind("XF86AudioLowerVolume",         run(VOL:format("-5", "set-volume @DEFAULT_AUDIO_SINK@ 5%-")),      LOCK)
-- Brightness goes through the island so it flashes its OSD (sysfs has no change
-- signal); falls back to the script if the island is not running.
local BRIGHT = "qs -c island ipc call island brightness %s || " .. S .. "brightness.sh %s"
bind("SHIFT + XF86AudioRaiseVolume", run(BRIGHT:format("up", "up")),     LOCK)
bind("SHIFT + XF86AudioLowerVolume", run(BRIGHT:format("down", "down")), LOCK)
bind("XF86AudioMute",                run(VOL:format("mute", "set-mute @DEFAULT_AUDIO_SINK@ toggle")),      { locked = true })
bind("SHIFT + XF86AudioMute",        run("if pkill swayidle; then notify-send 'Suspend disabled'; else swayidle -w & notify-send 'Suspend enabled'; fi"), { locked = true })
bind("XF86AudioMicMute",             run(VOL:format("micmute", "set-mute @DEFAULT_AUDIO_SOURCE@ toggle")), { locked = true })
bind("XF86MonBrightnessUp",          run(BRIGHT:format("up", "up")),     LOCK)
bind("XF86MonBrightnessDown",        run(BRIGHT:format("down", "down")), LOCK)

-- ── TV (Xiaomi TV over adb; tv-remote.service keeps the connection up) ─────
local TVKEY = "adb -s 192.168.220.102:5555 shell input keyevent KEYCODE_"
bind(M .. " + CTRL + space", run(TVKEY .. "MEDIA_PLAY_PAUSE"))
-- Mod+Alt+Space toggles TV remote mode: until pressed again, the keyboard drives the TV
-- and no key reaches the laptop.
local TV_KEYS = { Up = "DPAD_UP", Down = "DPAD_DOWN", Left = "DPAD_LEFT", Right = "DPAD_RIGHT",
    Return = "DPAD_CENTER", Escape = "BACK", BackSpace = "DEL", Home = "HOME", space = "SPACE",
    XF86AudioRaiseVolume = "VOLUME_UP", XF86AudioLowerVolume = "VOLUME_DOWN", XF86AudioMute = "VOLUME_MUTE" }
for c in ("abcdefghijklmnopqrstuvwxyz0123456789"):gmatch(".") do TV_KEYS[c] = c:upper() end
local function tv_mode(on) return function()
    hl.dispatch(dsp.submap(on and "tv" or "reset"))
    hl.exec_cmd("notify-send -t 2000 'TV remote' '" .. (on and "On: keyboard controls the TV" or "Off") .. "'")
end end
bind(M .. " + ALT + space", tv_mode(true))
hl.define_submap("tv", function()
    hl.bind(M .. " + ALT + space", tv_mode(false))
    hl.bind(M .. " + CTRL + space", run(TVKEY .. "MEDIA_PLAY_PAUSE"))
    for k, code in pairs(TV_KEYS) do hl.bind(k, run(TVKEY .. code), REPEAT) end
    hl.bind("catchall", function() end) -- swallow every other key
end)

-- ── Columns (focus-column-* / move-column-*) ────────────────────────────────
for _, k in ipairs({ "left", "H" }) do
    bind(M .. " + " .. k,          dsp.focus({ direction = "l" }))
    bind(M .. " + CTRL + " .. k,   dsp.layout("swapcol l"))
end
for _, k in ipairs({ "right", "L" }) do
    bind(M .. " + " .. k,          dsp.focus({ direction = "r" }))
    bind(M .. " + CTRL + " .. k,   dsp.layout("swapcol r"))
end

-- ── Windows inside a column (move-window-up/down) ───────────────────────────
for _, k in ipairs({ "down", "J" }) do bind(M .. " + CTRL + " .. k, dsp.window.move({ direction = "d" })) end
for _, k in ipairs({ "up",   "K" }) do bind(M .. " + CTRL + " .. k, dsp.window.move({ direction = "u" })) end

-- ── Monitors ───────────────────────────────────────────────────────────────
bind(M .. " + SHIFT + left",  dsp.focus({ monitor = "l" }))
bind(M .. " + SHIFT + right", dsp.focus({ monitor = "r" }))
for k, d in pairs({ left = "l", down = "d", up = "u", right = "r", H = "l", J = "d", K = "u", L = "r" }) do
    bind(M .. " + SHIFT + CTRL + " .. k, dsp.window.move({ monitor = d }))
end

-- ── Workspaces (niri vertical workspaces) ────────────────────────────────────
-- Up/down only visit workspaces that hold windows, plus one empty after the
-- last of them (niri's trailing empty workspace). Empty gaps are skipped.
-- Workspace 1 (browsers) is always reachable going up, even when empty.
-- Returns the target id, or nil when there is nowhere to go.
local function ws_step(dir, moving)
    local cur = hl.get_active_workspace()
    if not cur then return nil end
    local ids = {}
    for _, ws in ipairs(hl.get_workspaces()) do
        -- a window being moved off its workspace doesn't keep that one alive
        local n = ws.windows - ((moving and ws.id == cur.id) and 1 or 0)
        if not ws.special and ws.id > 0 and n > 0 then ids[#ids + 1] = ws.id end
    end
    table.sort(ids)
    if dir > 0 then
        for _, id in ipairs(ids) do if id > cur.id then return id end end
        local tail = (ids[#ids] or 0) + 1
        return tail > cur.id and tail or nil
    end
    for i = #ids, 1, -1 do if ids[i] < cur.id then return ids[i] end end
    return cur.id > 1 and 1 or nil
end
local function ws_focus(dir) return function()
    local id = ws_step(dir, false)
    if id then hl.dispatch(dsp.focus({ workspace = id })) end
end end
local function ws_move(dir) return function()
    local id = ws_step(dir, true)
    if id then hl.dispatch(dsp.window.move({ workspace = id })) end
end end

for _, k in ipairs({ "down", "J", "Page_Down" }) do bind(M .. " + " .. k, ws_focus(1)) end
for _, k in ipairs({ "up",   "K", "Page_Up" })   do bind(M .. " + " .. k, ws_focus(-1)) end
for _, k in ipairs({ "Page_Down", "U" }) do bind(M .. " + CTRL + " .. k, ws_move(1)) end
for _, k in ipairs({ "Page_Up",   "I" }) do bind(M .. " + CTRL + " .. k, ws_move(-1)) end
-- niri move-workspace-up/down (Mod+Shift+U/I, Page_Up/Down): no Hyprland equivalent, unbound.

for i = 1, 9 do
    bind(M .. " + " .. i,          dsp.focus({ workspace = i }))
    bind(M .. " + CTRL + " .. i,   dsp.window.move({ workspace = i }))
end

-- Scratchpad: hidden special workspace shown over the current one.
bind(M .. " + grave",         dsp.workspace.toggle_special("scratch"))
bind(M .. " + SHIFT + grave", dsp.window.move({ workspace = "special:scratch" }))

-- Home dashboard pop-up (scripts/home-popup.py). Activating the running instance
-- over D-Bus toggles its window (fast); the script starts only when none runs.
bind(M .. " + SHIFT + H", run("gdbus call --session -d site.novarch.HomePopup -o /site/novarch/HomePopup "
    .. "-m org.freedesktop.Application.Activate '{}' >/dev/null 2>&1 || "
    .. "systemd-run --user --scope --collect -q -- " .. S .. "home-popup.py"))

-- Window switcher (niri's overview slot, Alt+Tab).
bind("ALT + Tab",    run("qs -c island ipc call island toggle switcher"))

-- ── Mouse wheel ────────────────────────────────────────────────────────────
bind(M .. " + mouse_down",                dsp.focus({ direction = "r" }))
bind(M .. " + mouse_up",                  dsp.focus({ direction = "l" }))
bind(M .. " + CTRL + mouse_down",         ws_focus(1))
bind(M .. " + CTRL + mouse_up",           ws_focus(-1))
bind(M .. " + mouse_right",               ws_move(1))
bind(M .. " + mouse_left",                ws_move(-1))
bind(M .. " + CTRL + mouse_right",        dsp.layout("swapcol r"))
bind(M .. " + CTRL + mouse_left",         dsp.layout("swapcol l"))
bind(M .. " + SHIFT + mouse_down",        dsp.focus({ direction = "r" }))
bind(M .. " + SHIFT + mouse_up",          dsp.focus({ direction = "l" }))
bind(M .. " + CTRL + SHIFT + mouse_down", dsp.layout("swapcol r"))
bind(M .. " + CTRL + SHIFT + mouse_up",   dsp.layout("swapcol l"))

-- Drag / resize with Mod + mouse (niri does this by default).
bind(M .. " + mouse:272", dsp.window.drag(),   { mouse = true })
bind(M .. " + mouse:273", dsp.window.resize(), { mouse = true })

-- ── Window management ──────────────────────────────────────────────────────
bind(M .. " + bracketleft",  dsp.layout("consume_or_expel prev"))
bind(M .. " + bracketright", dsp.layout("consume_or_expel next"))
bind(M .. " + comma",        dsp.layout("consume"))
bind(M .. " + period",       dsp.layout("expel"))

bind(M .. " + R",            dsp.layout("colresize +conf"))           -- switch-preset-column-width
bind(M .. " + SHIFT + R",    dsp.window.resize({ x = 0, y = -100, relative = true })) -- no preset heights in Hyprland
bind(M .. " + ALT + R",      dsp.layout("promote"))                   -- closest to reset-window-height
bind(M .. " + F",            dsp.layout("colresize 1.0"))             -- maximize-column
bind(M .. " + SHIFT + F",    dsp.window.fullscreen({ mode = "fullscreen" }))
bind(M .. " + C",            dsp.layout("center"))                    -- center-column
bind(M .. " + CTRL + C",     dsp.layout("fit visible"))               -- center-visible-columns

bind(M .. " + minus",         dsp.layout("colresize -0.1"),                              REPEAT)
bind(M .. " + equal",         dsp.layout("colresize +0.1"),                              REPEAT)
bind(M .. " + SHIFT + minus", dsp.window.resize({ x = 0, y = -100, relative = true }),   REPEAT)
bind(M .. " + SHIFT + equal", dsp.window.resize({ x = 0, y = 100,  relative = true }),   REPEAT)

bind(M .. " + CTRL + F", dsp.window.float({ action = "toggle" }))
-- switch-focus-between-floating-and-tiling
bind(M .. " + SHIFT + Tab", function()
    local w = hl.get_active_window()
    local floating = w ~= nil and w.floating
    hl.dispatch(dsp.window.cycle_next({ tiled = floating, floating = not floating }))
end, { description = "switch focus floating/tiling" })
