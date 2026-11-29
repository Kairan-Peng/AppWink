# Hidden Bar

## macOS 27 direct build

Run AppWink from `/Applications`, enable **Hide Menu Bar** in Settings and
grant AppWink Accessibility access in **System Settings → Privacy & Security →
Accessibility**. Click the arrow to expand the bar. In a left-to-right layout,
Command-drag the icons you want to hide to the left of the arrow and keep other
icons on the right. Directions reverse on a right-to-left menu bar. To hide
several adjacent icons, you can move the arrow past them.

AppWink uses the direct build’s position-based grouping. It reads the
arrangement again when you collapse. Click the arrow to collapse, or allow
30 seconds after expanding. All icons owned by one app hide together. If one of its icons is on the visible
side, that app stays visible. macOS controls the overflow chevron (`«`) when a
display has too little space. A narrow built-in display can show the chevron
while a wider external display shows all its icons.

AppWink reads positions through Accessibility and uses the private macOS menu
bar visibility service used by the upstream direct build. It checks that the
service exists before enabling the feature. If AppWink cannot locate its arrow
or honor the arrangement, it leaves the bar expanded. Expand to release the
restriction and see the icons again. Turning off the feature or quitting
AppWink also releases it. [Upstream manual](https://github.com/consolelabs/hidden/blob/v1.13.4/docs/MANUAL.md#macos-27-direct-download-build)

Camera or microphone use temporarily expands the bar so the macOS privacy
indicator remains visible. This check does not detect screen recording.
Clicking the clock while collapsed temporarily reveals the bar for Notification
Center. macOS may hide certain system extras, including Focus and Now Playing,
while the restriction is active. macOS can also hide the icon of an app
installed outside `/Applications`, including in `~/Applications`, even when
AppWink requests that it stay visible. To keep one of these apps visible,
quit it, move it to the system Applications folder and open it there.
While the bar is expanded, check that its icon is on the visible side of the
arrow. macOS can give a relocated app a new slot.

## macOS 14–26

Click the arrow to expand. In a left-to-right layout, Command-drag the icons
you want to hide to the left of the vertical divider. Keep other icons to the
right of the arrow. The divider must be on the hidden side of the arrow.
Directions reverse on a right-to-left menu bar. Click the arrow to collapse
manually or wait 30 seconds after expanding.

The divider returns to 20 points on expansion. When collapsed, it uses twice
the widest attached display's full width, bounded to 500–10,000 points. The
controller updates its width when displays change and waits for AppKit to
restore the two saved positions at startup. [Upstream legacy engine](https://github.com/consolelabs/hidden/blob/v1.13.4/hidden/Features/StatusBar/Engine/LegacyLengthEngine.swift) · [MIT attribution](../THIRD_PARTY_NOTICES.md)
