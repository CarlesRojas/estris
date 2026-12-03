# Changelog

## Unreleased

## 0.5.0 - 2026-12-03

- Keep Awake: a new Keep Awake on Lid Close button in the menu bar menu keeps your Mac awake with the lid closed for a while (1 hour by default, set in Settings > Keep Awake), then lets it sleep. It needs Estris's background helper, allowed once in Login Items.
- Performance improvements and bug fixes.

## 0.4.2 - 2026-11-30

- Dock Preview: Ghostty windows (and others that fit themselves to the screen) stretched to the bottom no longer get shrunk when you move quickly on and off the Dock.
- Performance improvements and bug fixes.

## 0.4.1 - 2026-11-30

- Dock Preview: with the Dock set to hide automatically, windows stretched to the bottom of the screen no longer get shrunk to make room for it.
- Performance improvements and bug fixes.

## 0.4.0 - 2026-11-12

- Resizing a window no longer also resizes a window behind it whose edge happens to line up with the one you drag.
- Delete to Trash: Delete now also deletes folders and zip files selected on the desktop.
- Performance improvements and bug fixes.

## 0.3.3 - 2026-11-06

- When a new version is known, General > About shows it under the version with an Update button, as the menu bar menu does.
- Performance improvements and bug fixes.

## 0.3.2 - 2026-11-06

- Windows resized together with the one you're dragging no longer jump around, as they did in 0.3.1.
- Performance improvements and bug fixes.

## 0.3.1 - 2026-11-06

- Windows resized together with the one you're dragging follow the pointer more smoothly, and a slow app no longer holds up the others.
- Performance improvements and bug fixes.

## 0.3.0 - 2026-11-06

- Seasons has been removed.
- Window Snapping is smooth: the preview glides without stutter, and windows resized together keep up with the pointer.
- Performance improvements and bug fixes.

## 0.2.0 - 2026-10-29

- New utility, Seasons: snow in winter, pink petals in spring, sand in summer and leaves in autumn fall over your screens and pile up at the bottom and on top of windows. Push them around with the pointer, or move or shake a window to drop what's on it. Choose the season or let the date pick, have it fall in front of or behind windows, and set the density and how much piles up. Wind blows what falls and the piles. Pauses on battery and in full screen apps. Off by default.
- Seasons can be controlled from the menu bar menu: pick the season, start and stop the falling, and change the intensity and the wind. Choose what shows in Settings > Menu Bar.
- Performance improvements and bug fixes.

## 0.1.15 - 2026-10-28

- New utility, Delete to Trash: Delete deletes what's selected, as on Windows, in Finder, Photos, Notes and any app with a ⌘⌫ command. Shift-Delete deletes without going to the Trash. Each key can be turned off, and apps excluded. Typing works as usual. Off by default.
- Performance improvements and bug fixes.

## 0.1.14 - 2026-10-23

- Clipboard keeps text plain: it is recorded, shown and pasted without its styling, so the **Paste as plain text** setting is gone. This also fixes Estris freezing for up to half a minute when it opens, while the history held text copied from some web pages.
- Performance improvements and bug fixes.

## 0.1.13 - 2026-10-19

- Focus Follows Mouse also keeps new windows and popups in front for a moment (like a browser's screen sharing picker), so they no longer go behind as soon as you move the pointer. The time it keeps them in front now defaults to 2 seconds instead of 5.
- Auto Quit no longer quits apps that close a window to open another, like Android Studio after you pick a project. When an app closes its last window on its own, it gets 10 seconds to open a new one.
- Performance improvements and bug fixes.

## 0.1.12 - 2026-10-17

- Auto Quit now quits Safari when you close its last window.
- Performance improvements and bug fixes.

## 0.1.11 - 2026-10-15

- New utility, Rounded Corners: paints the corners of your screens black so they look rounded, as round as macOS windows by default, with a slider to change it. Off by default.
- Performance improvements and bug fixes.

## 0.1.10 - 2026-10-14

- Window Snapping can show the drag preview frosted instead of dark: turn on **Frosted preview** in its Dragging settings. The preview now also stays behind the window you're dragging.
- Performance improvements and bug fixes.

## 0.1.9 - 2026-10-12

- Focus Follows Mouse also keeps an app in front for a few seconds after you switch to it (clicking it, ⌘Tab, Mission Control), not only after it opens. The setting is now **Keep apps you open or switch to in front**.
- Performance improvements and bug fixes.

## 0.1.8 - 2026-10-12

- Focus Follows Mouse leaves the app in front alone while it has a panel or dialog open, so passing over the windows behind it no longer hides the panel.
- Performance improvements and bug fixes.

## 0.1.7 - 2026-10-12

- Remap: keyboards that reconnect while Estris is running, such as Bluetooth keyboards after starting the Mac, are recognized again, so their mappings keep working.
- Performance improvements and bug fixes.

## 0.1.6 - 2026-10-12

- Remap: wireless keyboards that showed as an unknown device after starting the Mac, with their mappings not working until turned off and on, are now recognized.
- Performance improvements and bug fixes.

## 0.1.5 - 2026-10-11

- Dock Preview shows window previews faster, especially when the Mac is busy.
- Performance improvements and bug fixes.

## 0.1.4 - 2026-10-11

- Performance improvements and bug fixes.

## 0.1.3 - 2026-10-11

- The menu bar menu no longer shows recent colors unless turned on in Settings > Menu Bar.

## 0.1.2 - 2026-10-11

- Updates: when a new version is out, the menu bar menu shows **Update Available** with a button that installs it. **Check for Updates…** is in General.
- Settings look as they should on the latest macOS: releases are built with the newest Xcode.

## 0.1.1 - 2026-10-11

- **Export & Import** in General: save all your settings to a file and load them again, on this Mac or another.
- The disk image shows how to install Estris: drag it to Applications. Opened from the disk image, Estris offers to move itself there, opens again from Applications and ejects the disk image.
- Every utility starts off, and nothing asks for a permission until you turn on one that needs it.
- Opening Estris (from Applications, also while it's running) shows Settings.
- Once Accessibility is allowed, Estris opens again by itself so every utility can use it.

## 0.1.0 - 2026-10-11

- First release, with ten utilities in the menu bar:
  - **Clipboard**: a history of what you copy, to pick from when pasting.
  - **Window Snapping**: drag windows to edges or use shortcuts; one shortcut arranges every window on the screen.
  - **Focus Follows Mouse**: the window under the pointer comes to the front.
  - **Dock Preview**: hover an app in the Dock to see its windows.
  - **Volume Mixer**: a volume and output device for each app.
  - **Color Picker**: pick any color on screen and copy it.
  - **Remap**: change what keys and mouse buttons do, per device.
  - **Middle Click**: a three-finger tap as a middle click.
  - **Keep Awake**: keep the Mac from sleeping.
  - **Auto Quit**: quit apps when their last window closes.
