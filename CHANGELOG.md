# Changelog

All notable changes to Bus & Tram Hub Planner are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the mod uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). The mod's
`revision` in `mod.json` is MAJOR * 10000 + MINOR * 100 + PATCH.

## [Unreleased]

## [1.2.0] - 2026-12-20

### Added
- An "Open the planner" button in the game's line, vehicle and station
  windows. In a line window, and in the window of a station with settings
  such as a bus station, it is in the row of buttons at the bottom of the
  window, beside the game's "Manage Line" or "Configure". In a vehicle
  window it is an icon in its row of buttons, with "Open the planner" as its
  tooltip, and so it is in a line or station window whose row has no room
  for the text. A window without that row, such as a road stop's, has it
  below the title, and so does a window whose row another mod has changed.
  It opens the planner of the line's or the stop's town on the Lines tab
  with the line's group selected; from a vehicle, the vehicle list of its
  line is opened too, and from a stop, the stop list of its group. If the
  planner is already open on that town, it is brought to the front without
  being read again, so your unbuilt changes and Undo stay (a line or stop
  made after the planner was opened has the town read again, once). For the
  hub, a stop in no group or a line the planner has no group for, it opens
  the Lines tab only. The button appears for your bus and tram passenger
  lines that stay inside one town, the vehicles on them, and the road stops
  and bus stations of a town.
- In a game with Age of Mobility and its vehicle ageing on, vehicles that have
  reached their lifespan are marked: their age in the planner's vehicle list
  turns red, and their line's row shows a red alert icon whose tooltip gives
  how many. The age's tooltip shows how much of the lifespan a vehicle has
  used and how long is left. Without Age of Mobility, or with its ageing off, nothing changes.

### Changed
- On a line's row, the occupancy button that opens the occupancy record now
  shows the average of the record (its last 10 passes at most), the same data
  the record shows, instead of the current value ("–" while the record shows
  no values: until the vehicles have gone round once, and after the line's
  stops change). The average occupancy of the vehicles running now is on the
  first line of the vehicles button's tooltip.
- Every built line's row keeps its occupancy record button, also with no
  vehicles, and an open record no longer closes when the line's vehicles are
  sold.

## [1.1.0] - 2026-12-18

### Added
- The planner is now available in 11 more languages: German, Spanish, French,
  Italian, Korean, Dutch, Polish, Portuguese (Brazil), Russian and Chinese
  (Simplified and Traditional).

### Changed
- In a town with no lines yet and only one stop besides the hub, the first
  group now starts as an out-and-back line, so "Build lines" makes a line there
  too (it starts as a one-way loop when there are enough stops for one).

### Fixed
- Dragging stops in the list of a group that is not the selected group no
  longer selects that group when you let go of the stop inside the group's
  section (this happened on the game's stable build).

## [1.0.0] - 2026-12-17

### Added
- A planner window for a town's bus and tram network around one hub: a map of
  the town with its buildings, stops and lines on the left, the "Stops" and
  "Lines" tabs on the right. It opens from the town window ("Open the
  planner") and from a button in the bar at the bottom of the screen, for the
  town nearest the centre of the view.
- Stops tab: three coverage targets (60, 80 or 95 % of the town's buildings)
  that spread new stops over the town and count the stops already there.
  "Place stops" places them in the game. The map shows each stop's range.
- Stops only cargo lines use are excluded automatically; a right click
  excludes any other stop or puts it back. An excluded stop does not count
  towards the coverage and is not shown on the Lines tab.
- The hub is picked when the planner first opens for a town; any stop can be
  made the hub with a right click.
- The town's bus and tram lines, also those made by hand, are read as groups
  when the planner opens. Lines that leave the town, or are neither
  out-and-back nor a loop, are only shown on the map and never changed.
- Groups of stops: a right click starts a new group or adds a stop to the
  selected one. Each group runs out-and-back, as a one-way loop or as a loop
  both ways, with buses or trams, and stops at the hub or not.
- Stop order by dragging the rows of a group's list, or "Reorder as
  recommended" for the order the planner works out. Undo and Redo for changes
  to the plan.
- "Build lines" makes or rewrites the lines of the new and changed groups in
  one go and buys vehicles for new lines.
- Tram lines get tram track on their streets, from the tram depot and where
  an out-and-back line turns back, with catenary from 1910 on (earlier if the
  chosen tram needs it).
- A hub that is a bus station without tram track is rebuilt with it (and with
  catenary, as on the streets) when "Build lines" makes or rewrites a tram
  group that stops there, or when you press "Add one" or "Replace" on such a
  line; also when its track lacks the catenary the chosen tram needs. The station must have the game's "Tram Track" setting;
  if it cannot get track, its tram groups are not built and the planner says so.
- Route "Default" or "Custom" per group: Custom picks the streets by weights
  (Off, Low, Medium, High) for corners, residential streets, U-turns in the
  hub and, for trams, streets without track. The map shows the new route at
  once.
- A list of the vehicles running on your bus and tram lines to choose what is
  bought; while none is running, the quietest one on sale. Buttons on each
  line add one vehicle or replace the line's vehicles.
- Occupancy record per line, kept in the savegame: the average occupancy of
  each leg and the average number of people waiting at each stop over the last
  10 passes.
- Waypoints of a line are shown on the map and in the stop list, and can be
  removed one by one.
- A button on a stop's row opens the game's "Select Terminals" for that stop.
  Shown on the game builds 40444, 40460, 40461, 40462 and 40464 only, because
  it uses a part of the Line Manager that can change between builds.
- The game's line problems in the group's section, naming the stops; a street
  that lost its tram track is red on the map, and "Build lines" lays it again.
- Line colours can be chosen in the planner and go to the group's lines at
  once; a colour changed in the Line Manager shows in the planner.
- The window follows the game's font size setting, and can be resized on game
  builds that allow it.
- Mod setting "Log of actions and builds" (off at first): writes what the
  planner does to the game's log, for bug reports.
- Commands for automated in-game tests through the Remote Probe mod
  (docs/e2e.md). They do nothing without it.
