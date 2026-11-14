# Changelog

English release notes shown in the update dialog. The Korean history is in `CHANGELOG.md`.
Each release needs a `## <version>` section in both files.

## 1.14.2

- **Improved edge snapping across multiple displays.** Shared borders between displays still let you drag windows across freely, and holding at the border briefly snaps to that half of the display. Fixed snapping dropping out at the far right and bottom edges of secondary displays.
- **Cleaner placement for size-constrained and fixed-size windows.** Instead of failing when a grid selection is narrower than an app’s minimum size, windows now align cleanly within the selected area and stay inside the screen without spilling onto adjacent displays.
- Fixed missed window lookups during fast drags and restored sizes in Chromium and Electron apps.

## 1.14.1

- Redrawn all nine head directions for Sweater Girl, Rei, Cindy, Jini and Toynbee, with eye placement that follows the head as it looks up, down and sideways.
- Fixed Cindy’s eyes touching the glasses frames.
- Reduced eye sliding and changing eye spacing. Head turns now happen during a brief blink and respect Reduce Motion.

## 1.14.0

- **Four new characters.** Rei, Cindy, Jini and Toynbee are now in the Character menu in the menu bar.

## 1.13.0

- **Choose your character.** Pick Hoodie Kid or the new Sweater Girl from the Character menu in the menu bar; it appears the next time you open the grid.
- The grid-mode character now shows just its face, without the upper body.

## 1.12.0

- **The grid-mode cat is replaced by a new character.** When the grid opens, a clay character in the middle of the screen watches the pointer. Its eyes dart first and its head follows, blinking as it turns. When the pointer rests, it glances around a little. With Reduce Motion on, it looks without bouncing or blinking.
- The cat's annoyed and dozing expressions are gone along with the cat.
- New app icon featuring the character.

## 1.11.1

- Removed the cat-paw pointer from grid mode. The standard pointer stays visible while the grid is open.

## 1.11.0

- **In grid mode the pointer becomes a cat paw.** It grips and releases while you drag, and follows the Accessibility pointer size and Reduce Motion settings.
- The cat now blinks whichever way it is looking (it practically never blinked before). With Reduce Motion on, it looks at the pointer without the head-turn animation. The cat artwork now uses about 12 MB of memory instead of 47 MB.
- Fixed: resizing a window from its top or left border into a screen edge maximized or half-snapped the window.
- Edge snapping no longer triggers on the border between two displays, so moving a window to the other display no longer snaps it to a half.
- Fixed: after macOS briefly paused input monitoring, a plain right-click could open the grid, or the next click could leave a mouse button stuck.
- Fixed: revoking Accessibility access and then opening the menu could leave input monitoring running, and granting access again did not always restore the features.
- Fixed: the menu showed "Retry Update…" when there simply was no new version.
- Keyboard snapping: fixed windows moving to the wrong display when their center was off-screen, and a misleading "size limited" message for full-screen windows. Apps that size windows in character steps, such as terminals, now count as snapped.
- Shortcuts: combinations using only ⌥ and ⇧ (such as ⌥L) can no longer be assigned, because they block typing characters in other apps; stored ones fall back to the defaults. Key names now match your keyboard layout (AZERTY and others). The grid shortcut is passed through to the app while the grid is turned off.
- Settings: turning off Keyboard Snapping now really disables the shortcut fields. Fixed unsaved custom sizes disappearing when another setting changed, and the Settings window staying behind other windows after cancelling "capture from window".
- Cleaned up broken links in About: the privacy policy now opens inside the app, and the changelog links to the public releases page.
- Getting Started: fixed "Get Started" reverting changes made in Settings meanwhile, the "Current" custom grid option disappearing, and the language selection not updating.
- If the display arrangement changes while the grid is open, the snap is cancelled instead of using the old layout.
- Update notes are now available in English and Korean.
