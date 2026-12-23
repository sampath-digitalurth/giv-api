---
id: HOME-01
title: Home screen
source: giv - Requirements - Home and profile switcher
source_version: "1.1"
status: Draft
depends_on: [CIR-01, HOME-06]
adrs: [ADR-0008]
---

# HOME-01 Home screen

Home is the first screen after onboarding: top bar, date and greeting, and a tile area
that shows Care Circle cards while no tile is switched on. Most of it is drawn by the app.
The server's parts: the tile flags (through GET /v1/config, see HOME-06), the "my circles"
call (CIR-01.10) and saving the user's time zone.

## Requirements covered

- HOME-01.1 Home must be the first screen for a signed-in user who has finished onboarding (ACC-03.6). [mobile]
- HOME-01.2 The top bar must show, left to right: the profile chip (avatar, name, small down arrow), the giv logo and a cog button. [mobile]
- HOME-01.3 In the caregiver's own view the chip must show the caregiver's initials and first name. [mobile]
- HOME-01.4 Tapping the chip must open the profile switcher (HOME-05). Tapping the cog must open Profile (ACC-03.13). [mobile]
- HOME-01.5 Under the top bar, the caregiver's own view must show the date as weekday, month and day, in the phone's time zone and language. [mobile]
- HOME-01.6 It must show the greeting "{Good morning | Good afternoon | Good evening}, {first name}", by the phone's clock. [mobile]
- HOME-01.7 The greeting and date must be worked out again each time Home comes to the front. [mobile]
- HOME-01.8 Home must have a tile area. Each tile (Sam bar, My Day, Wellbeing, Me Time) must be shown only when its feature flag is on. In the Sprint 1 build all four flags must be off.
- HOME-01.9 While no tile flag is on, the tile area must show one Care Circle card for each Care Circle the user belongs to: the person cared for's avatar and name, the user's role label, and "{n} caregiver(s)".
- HOME-01.10 Home must scroll if its content is taller than the screen; the top bar and the tab bar stay in place. [mobile]
- HOME-01.11 Home must load the user's name and Care Circles from the "my circles" call (CIR-01.10) and refresh them when the user pulls down.
- HOME-01.12 Home must not show the app tour, the "From Your Check-in" strip, or any count of "insights" or "reminders" in Sprint 1. [mobile]
- HOME-01.13 The app must update the user's saved time zone when the phone's time zone has changed since the last launch.

The flag keys are `home_tile_sam`, `home_tile_my_day`, `home_tile_wellbeing` and
`home_tile_me_time`; the seed file creates them, all off.

## Acceptance criteria

- AC-HOME-01.1 Given the caregiver's first name and a phone clock at 14:30 on a Tuesday, when Home opens, then it shows the weekday date and "Good afternoon, {first name}". [mobile]
- AC-HOME-01.2 Given the phone clock is set to 08:00, then to 19:00, when Home comes to the front each time, then it shows "Good morning" and then "Good evening". [mobile]
- AC-HOME-01.3 Given the caregiver is on Home, when they look at the top bar, then they see the chip with initials, first name and an arrow, the giv logo and a cog. [mobile]
- AC-HOME-01.4 Given the caregiver is on Home, when they tap the cog, then Profile opens with their name, their email and Log out. [mobile]
- AC-HOME-01.5 Given the Sprint 1 build, when the caregiver looks for Sam, My Day, Wellbeing and Me Time, then none of them is shown. Server part: all four tile flags are off in GET /v1/config.
- AC-HOME-01.6 Given the caregiver is primary caregiver for one person cared for and one other caregiver has joined, when Home opens, then it shows one card with the person's initials and name, "Primary caregiver" and "2 caregivers"; tapping it opens that person's view.
- AC-HOME-01.7 Given the caregiver belongs to two circles, when Home opens, then it shows two cards, in the order they joined.
- AC-HOME-01.8 Given a caregiver who joined a circle by invitation, when they open Home, then they see their own greeting and one card with the person's name, "Secondary caregiver" and "2 caregivers".
- AC-HOME-01.9 Given Home was opened earlier today and the phone is now offline, when the app opens, then Home shows the cached name and cards and the offline banner. [mobile]
- AC-HOME-01.10 Given a new phone whose first load fails, when Home opens, then it shows the load-failed message and the top bar still works. [mobile]

## Out of scope

- The tiles themselves (Sprints 2 and 3).
- The profile switcher (HOME-05) and the person cared for's view.

## Open questions

- Q-HOME-01-1 Which call saves the time zone (HOME-01.13): a small `PATCH /v1/me` in accounts, or part of sign-in? Default: `PATCH /v1/me` with If-Match.
- Q-HOME-01-2 Does the "my circles" call (CIR-01.10) return the member counts, or does Home count? Default: the call returns them, counted under row-level security.
