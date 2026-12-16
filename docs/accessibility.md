# Accessibility audit and verification

Audit baseline: master `5916429477de7e42af98930e61a577503ff00467`, 2026-12-16.
This is a source and regression audit, not a WCAG conformance claim or a
completed screen-reader evaluation of a deployed OpenWrt installation.

| Area | Finding and technical response | Verification still needed |
| --- | --- | --- |
| Keyboard actions | Shared buttons are native buttons. Clickable metric tiles now have button semantics, a tab stop, and Enter/Space activation. Passive metrics remain outside tab order. Shared row handles now expose a localized name and keyboard operation: Up/Down reorder, Enter/Space move down, with retained focus and bounded edges. Pointer behavior remains available. | Test every view for additional pointer-only controls and keyboard traps; verify reorder announcements with assistive technology. |
| Navigation focus | Client navigation replaced content without moving focus. Successful navigation now focuses the page content; initial rendering preserves browser focus. | Check focus visibility, back/forward navigation and title/heading announcement with real LuCI and assistive technology. |
| Sidebar | Named navigation, current-page state, open state, Escape close, close-button focus, restoration to the opener and edge Tab wrapping have regression fixtures. | Test narrow/wide layouts, horizontal navigation, zoom and RTL. Check background interaction and hidden links in the accessibility tree. |
| Accessible names | Shared icon buttons, language/theme switches, sidebar controls and help have labels/state; decorative icons are hidden. | Inspect computed names and label associations for every form, table, custom picker, upload and validation error. Do not infer this from visible text alone. |
| Focus visibility | Shared buttons and switches have focus styling. Metrics and navigation destinations now receive an explicit outline. | Measure contrast in all themes, forced-colors mode, 200%/400% zoom and narrow reflow. Some input styles remove the native outline and depend on custom borders/shadows. |
| Screen readers | Semantic buttons, navigation and expanded/current states provide a basis. Automated Node tests cannot observe speech or the browser accessibility tree. | NVDA with Firefox/Chromium and VoiceOver with Safari, including errors, progress, live status updates, modals, tables and no duplicate announcements. |
| Motion and perception | Interface includes animations, icons and color-coded state. | Verify reduced motion, non-color status equivalents, contrast and text resizing; audit all charts and dynamic counters. |
| Internationalization | English/Persian plus additional dictionaries, directional layout and language controls exist. | Check language/direction announcements, mixed-direction endpoint text, truncation and translation consistency on actual pages. |
| Project participation | Markdown documentation and GitHub issues/PRs support text participation. | Audit repository front pages, linked video-only instructions and downloadable documents; provide text equivalents where needed. |

## Manual acceptance procedure

On a test router with synthetic settings, visit Home, Configs, subscription,
DNS, routing, ACL, server, status, logs, update and appearance pages. Record the
package commit, OpenWrt/LuCI version, browser, assistive technology and language.
Use only Tab, Shift-Tab, arrows, Enter, Space and Escape. Complete each primary
operation, cancel dialogs, trigger invalid inputs and recover without a mouse.
Focus must stay visible and return to a useful destination. Controls must expose
their names, roles, values and state; errors must identify their field and be
announced. Asynchronous changes must be perceivable without disruptive repeated
speech. Test light/dark, RTL/LTR, forced colors, reduced motion and zoom/reflow.
Log defects with exact reproduction steps and rerun after fixes.

Automated regression commands: `node test/test-shared-ui-actions.js`,
`node test/test-shared-ui-shell.js`, `node test/test-navigation.js`, and the full
`sh test/run-luci-coverage.sh OUTPUT_DIRECTORY`. Tests verify selected behavior,
not screen-reader compatibility. `accessibility_best_practices` stays Unmet
until the remaining view-level and deployed-browser evidence is sufficient.
