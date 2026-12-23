---
id: HOME-06
title: Bottom tabs
source: giv - Requirements - Home and profile switcher
source_version: "1.1"
status: In progress
depends_on: []
adrs: [ADR-0008, ADR-0005]
---

# HOME-06 Bottom tabs

The app shows a tab bar whose tabs come from configuration, so a tab is added without
changing the app. The server's part is one call that returns the tab list in effect.
In Sprint 1 the list is `["home"]`, so the app shows no bar.

## Requirements covered

- HOME-06.1 The app must have one tab bar component used by Home and by every screen that is a tab. [mobile]
- HOME-06.2 The tabs to show, and their order, must be read from the configuration entry bottom_tabs. Allowed values in Phase 1 are home, calendar, messages and sam.
- HOME-06.3 The Sprint 1 value of bottom_tabs must be ["home"].
- HOME-06.4 When the configuration lists fewer than two tabs, the bar must not be shown and the screen must use the freed space. [mobile]
- HOME-06.5 When the bar is shown, each tab must show its icon and label: Home, Calendar, Messages, Sam. [mobile]
- HOME-06.6 The tab of the screen in front must be marked as active with the accent colour and a dot under the label. Exactly one tab is active. [mobile]
- HOME-06.7 Tapping a tab must open that tab's screen. Tapping the active tab must scroll its screen to the top. [mobile]
- HOME-06.8 The bar must sit above the bottom safe area and must stay in place while the screen scrolls. [mobile]
- HOME-06.9 The bar must be hidden while a full-screen sheet or the keyboard covers the bottom of the screen. [mobile]
- HOME-06.10 If the configuration cannot be read, the app must use the value bundled with the build.
- HOME-06.11 A value in the configuration that the app does not know must be ignored.
- HOME-06.12 Each tab must have an accessibility label equal to its name, and the active tab must be announced as selected. [mobile]

Field rule from the document: bottom_tabs must be a list of text values; anything else is
treated as missing. Tests of this rule are tagged HOME-06.2.

## Acceptance criteria

- AC-HOME-06.1 Given bottom_tabs is ["home"], when the app opens Home, then there is no tab bar and Home's content reaches the bottom safe area. Server part: the call returns ["home"].
- AC-HOME-06.2 Given a tester sets bottom_tabs to ["home","calendar"] in the development environment and restarts the app, when the app opens Home, then it shows a bar with Home (active) and Calendar. Server part: the call returns the new, higher version.
- AC-HOME-06.3 Given bottom_tabs is ["home","messages","calendar"], when the app opens Home, then the tabs appear in that order. Server part: the call keeps the order.
- AC-HOME-06.4 Given bottom_tabs is ["home","calendar","explore"], when the app opens Home, then it shows Home and Calendar only. [mobile]
- AC-HOME-06.5 Given the bar is shown and Home is scrolled down, when the user taps Home, then Home scrolls to the top. [mobile]
- AC-HOME-06.6 Given the bar is shown, when the user switches to the person cared for's view with the profile switcher, then the bar is unchanged. [mobile]
- AC-HOME-06.7 Given the bar is shown, when the user opens the invite sheet (CIR-04), then the bar is not visible until the sheet closes. [mobile]
- AC-HOME-06.8 Given the app cannot reach the server on first launch, when it opens Home, then it uses the bundled value and does not crash. Server part: when no value is in effect, the call returns null, so the app uses its bundled value.

## Out of scope

- The Calendar and Messages tabs (Sprint 2), the unread dot on Messages (Sprint 2), the Sam tab (Sprint 3), Explore and Journal (Phase 2).
- Leaving out a tab whose feature flag is off. The document allows it as optional, but names no tab-to-flag mapping (Q-HOME-06-1).
- Writing configuration through the API: the seed file and the service role write it.

## Open questions

- Q-HOME-06-1 Which feature flag, if any, guards each tab? Default: none; the server returns the list as stored.
- Q-HOME-06-2 Should signed-out callers get the tab list? Default: yes. The call also serves the Welcome screen before sign-in (ACC-01), and the list holds no personal data.
