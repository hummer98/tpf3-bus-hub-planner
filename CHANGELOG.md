# Changelog

All notable changes to Bus & Tram Hub Planner are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the mod uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). The mod's
`revision` in `mod.json` is MAJOR * 10000 + MINOR * 100 + PATCH.

## [Unreleased]

## [1.11.0] - 2027-01-02

### Added
- Trams: a new window to choose the consist to buy, or to put one together from the vehicles on
  sale. It opens with the button on the Lines tab that shows the chosen consist. Compare
  consists by capacity, top speed, length and price, and save, edit, copy or delete your own.
  Nothing is bought there, so it needs no depot and no money. Saved consists are kept in the
  savegame and listed in every town; trams you added with the "+" before are among them.

### Changed
- The list of trams to buy and its "+" are replaced by the button that shows the chosen consist.
  Buses keep theirs.

### Fixed
- A tram line with no vehicles whose track is missing somewhere can now be repaired with "Build
  lines", with nothing else changed. The planner shows "Track cut" and draws the streets in red, as
  it does for a line with trams. Before, it only said "No path" and the button stayed on
  "No changes".
- When no tram is bought because a line's track is broken somewhere, the message now says that track
  or catenary is missing. Before, it always said that the catenary could not be put up.
- If the planner cannot be loaded, only its own buttons are missing now; the rest of the game's
  interface stays.

## [1.10.1] - 2027-01-01

### Changed
- Released again so that it reaches consoles too; the upload of 1.10.0 for consoles failed. The mod
  itself is the same as 1.10.0.

## [1.10.0] - 2027-01-01

### Added
- Right-click the hub on the Lines tab's map to choose whether the selected group stops there:
  "Group 1: do not stop at the hub", or "Group 1: stop at the hub" when it does not. It does
  the same as the HUB button in the group's row.

### Changed
- A loop left with only two stops (the hub counts) now becomes out-and-back by itself, so it can
  be built; before, "Build lines" asked for one more stop. If it gets a third stop again before
  you build or close the planner, it is a loop again, one way or both ways as before. If that is
  the stop you took out, the order of the stops is the same too.
- The long tooltip of the log setting in the planner settings is broken into lines, so it no longer
  runs off the screen.

### Fixed
- The planner keeps its own copies of the places where vehicles stop. After many route searches the
  game could change the ones it had handed out, and a route could then have been searched from
  another place.
- When a loop both ways becomes one line, every vehicle of the line that goes is moved to the line
  that stays. Before, some of them could have been passed over.

## [1.9.0] - 2026-12-30

### Added
- Planner settings: the new gear button at the right end of the row with the tabs opens a small
  window. You can choose how far away a depot must be before the planner asks about buying
  there (1, 2 or 5 km, or never), whether an out-and-back group becomes a loop when it gets a third stop or stays
  out-and-back, and whether new one-way loops run clockwise or anticlockwise (unless that way
  is a detour, see below). Changes apply at once in every town and are kept in the savegame.
  Lines already built do not change. Where the tabs, the numbers and the gear do not all fit
  (some languages at a larger font size), the row leaves out its two small icons.
- When the current settings give a built Custom group a better route than its lines take,
  for example after the town got a new street, the group now says "A better route is
  available". Point at it to see that route on the map. "Build lines" then updates the
  lines. They keep their platforms, stops and vehicles; their waypoints are replaced.
  Nothing changes until you press it.
- You can add a consist of your own to the lists of buses and trams to buy, even before one
  runs on your lines: press the new "+" beside the list, put the consist together in the
  game's vehicle store and buy it. It joins the list and is chosen, and the vehicle you
  bought is sold right away. The "+" needs a depot for buses or for trams on the map. Added
  consists are kept in the savegame and are listed in every town.
- Of the two lists of consists to buy, the one the selected group buys from is now
  highlighted: its icon has a blue background and its border is lighter. Both lists work as before.
- You can switch a group between bus and tram while its vehicles run. Choose the other kind
  and press "Build lines": the planner first tells you how many vehicles it will sell and
  buy, and the difference in price. It then buys one new vehicle at a time and sells one old
  one for it, so the line is never left without vehicles. If the money runs out on the way,
  the vehicles left keep running where they can; press "Build lines" again to finish the
  rest, before you close the planner or press "Reload". If the town has no tram depot, the question warns you before any track is paid for.
  Until now the other kind was grey while vehicles ran.
- When the planner asks before it buys at a far depot, it now names the depot, and the new
  "Show depot" button moves the camera there. The question stays open, so you can look first
  and then decide.

### Changed
- The map now draws a built Custom group along the route its lines really take, and the
  length and average speed of a round are for that route. Before, it drew the route the
  planner would choose now, which could differ from the one in the game.
- A click outside the question about a far depot no longer closes it. Until you answer, you
  cannot change the plan or choose another consist to buy; the tabs and the planner's map
  still work.
- A one-way loop in the recommended order now runs the other way round when that is clearly
  shorter (by more than 5 %), for example when the hub's platforms can only be entered from
  one side and the line would have to loop back to reach them. The planner works out both
  ways round for new groups and when you press "Reorder as recommended". Lines already built and
  orders you set yourself stay as they are.
- The lists of consists to buy are now also grey while vehicles are being bought or lines
  are being built.
- An out-and-back group now becomes a loop one way by itself when it gets a third stop
  (the hub counts). This goes for new groups and for lines already in the game; those
  change only when you press "Build lines". Groups that already have three or more stops
  out-and-back stay so, and so does a group you set back to out-and-back yourself.
  If you take stops away again before building, so that only two are left, the group goes
  back to out-and-back.

### Fixed
- Stops you delete in the game while the planner is open now leave the plan after a few
  seconds. Before, the planner kept them, and "Build lines" could fail. The other stops
  and the changes you have not built yet stay. If the hub was deleted, the planner chooses
  another one, as it does when you open it. This clears the Undo history.
- A Road Maintenance Building no longer counts as a tram depot. In a town with such a building
  but no tram depot, new groups now start as bus groups, and "Build lines" no longer lays
  tram track to the building.
- If another mod closes the "Replace" question, the planner no longer keeps waiting for
  an answer to it.
- Amounts of money are now written as in the game's own windows, in your language and with
  your "Money Number Format" setting. Before, the thousands always had a comma.

## [1.8.0] - 2026-12-29

### Added
- A stop can be in more than one group: right-click it on the map and choose "Also add to".
  It stays in its own group and joins the selected one, so the lines of both stop there.
  "Move to" still takes it out of its own group.
- The right-click menus on the map now have icons and show which groups the stop is in.
- Passenger harbours and airports are marked on the map, like train stations, with their
  names when you point at them. A yellow mark means the station, harbour or airport is not
  connected to a road. The planner does not choose a hub near a train station
  that has no road connection.
- Lines changed in the game while the planner is open (stops added, removed or reordered
  in the line manager, lines created or deleted) now show in the planner after a few
  seconds, without closing it. If you have changes you have not built yet, they are kept:
  the Lines tab says "Lines have changed", and Reload reads the lines and drops those
  changes. Reading the lines again clears the Undo history.
- Before buying buses or trams at a depot 2 km or more from the line, the planner now
  tells you how far it is and asks whether to buy there, in case you forgot to build a
  depot in town. Build lines makes the lines first and asks once at the end; until you
  agree, those lines have no vehicles. If you agree, it does not ask again for the same
  line and depot until you close the planner. Replacing vehicles does not ask.

### Changed
- A train station can no longer be the hub, as no bus or tram can stop there. In a town
  with no bus terminal and no stop near its station, the planner adds a stop to place on
  the street by the station and makes it the hub. It is a stop like the others: "Place
  stops" builds it, and you can move it before that. A plan you saved with a train station
  as the hub is corrected when you open the planner: the terminal or stop its lines use
  becomes the hub, and the lines in the game stay as they are.

### Fixed
- With a train station as the hub whose lines used a terminal beside it, tram groups on
  the "Custom" route found no way to the hub, so their lines could not be built and no
  trams bought. The terminal was missing from the map too.

## [1.7.1] - 2026-12-28

### Fixed
- Stops built between 1920 and 1939 now have the look the game itself offers in those
  years. They had the one that belongs to 1940 and later.

## [1.7.0] - 2026-12-24

### Added
- Groups can be renamed: press the pencil beside the group's name at the top left of
  the map on the Lines tab. The name shows everywhere in the planner and, once the group
  has a line in the game, is saved with your game. Clear it to go back to "Group 1" and
  so on.
- New lines you build from a group you have named get that name, such as "Springfield
  Harbour Line" instead of "Springfield Group 2". Lines already in the game keep their
  names; only "CW" and "CCW" in a name the planner gave are still corrected when you
  build a loop the other way round (not if you have renamed the group again since).
- Undo does not take back a group's name.

### Changed
- In a group's card, the buttons of the first row now line up at the right. A long group
  name is cut there; point at it to see all of it.

## [1.6.0] - 2026-12-24

### Added
- Stops can be placed by hand on the Stops tab. Press "Add stops" and click a street:
  the stop is added to the plan at the place you point at, and "Place stops" builds it
  there. Before you click, the map shows how many people the stop would newly reach,
  or why it cannot go there.
- Stops can be moved: click a stop, then click where it should go. This works for the
  orange stops still to place and for stops already in the game that no line uses.
- A stop's right-click menu has a new entry to delete it, also for a stop already in
  the game when no line uses it.
- The hub cannot be deleted, nor moved once it is in the game. Station buildings cannot
  be moved or deleted.
- A stop in the game that will be deleted shows in red, and the old place of one that
  will be moved as a white outline. Nothing changes in the game until you press the
  button at the bottom, which then says how many stops it adds, moves and deletes.
  Moving and deleting cost money, and Undo cannot bring a deleted stop back.
- Stops you added or moved stay where you put them when you choose another placement
  option or open the planner again. The options count the people they reach, and
  do not put a stop back where you deleted one.
- A line over the map says what the mouse buttons do.

### Changed
- When the game refuses a stop, "Place stops" now goes on with the others and lists the
  stops that were not placed, moved or deleted, each with its reason.
- An excluded stop can no longer be put back when its section of the street has another
  stop by now, because a section takes only one.

### Fixed
- With a mod that makes traffic drive on the left, new tram track on roads with two or
  more lanes each way is laid in the lane by the kerb, not by the middle of the road.
- "CW" and "CCW" on a loop's lines now say the way each line really runs, also when you
  put the stops in the opposite order: in the line's name (corrected when you build the
  group again), the icons, the menus and the warnings. A name you gave a line yourself
  stays. A loop that is nearly a straight line has no clear way round: its line is called
  CW, and with lines both ways the first is CW and the second CCW.

## [1.5.0] - 2026-12-22

### Added
- A tram-only stop outside the town, such as a light rail station, now works in a
  tram line: the planner reads the streets and the track up to about 900 m past
  the area it reads around the town (less for some of them when several stops lie
  far out on different sides). When one is farther away, the group's card
  says "... is too far from the town to look up its route" and no longer calls
  the stops next to it "not connected by road".
- While the hub stop is not placed yet, a line to a tram-only stop shows a dash for
  the number of streets to lay track on. The number shows once the hub is placed.

### Changed
- When a tram depot already reaches the line on track, no track is laid on a
  shorter street that has none. This changes ordinary towns too: before, the
  planner laid the shortest way to the depot even when the trams could already get
  there by a longer one. Streets on the way the trams already have can still get the
  catenary.

### Fixed
- No track is laid any more on a street that only passes over or beside a tram-only
  stop, where that stop is the end or the first stop of a line, or where its
  way cannot be looked up.
- The way from a tram depot is found through tram-only streets and through stations
  the trams can pass. Before, a depot that leaves by a tram-only street could get
  track on a street beside it that did not even lead to the depot.
- A group that starts at a tram-only stop off the streets no longer says that no road
  is near the hub when its trams have a way.

Thanks to sebastiankessel, whose pull request (#1) pointed out three of the cases
fixed here.

## [1.4.0] - 2026-12-22

### Added
- The Line Manager shows an "Open the planner" icon button left of the
  auto-rename button (A+) when one bus or tram line the planner works with is
  selected. It opens that town's planner on the Lines tab with the line's group
  chosen, as the button in the line window does.
- The planner now works with stops that only trams can use, such as the base
  game's Underground Stop. They are on the map and count towards the coverage, and
  the tram lines that stop there appear as groups. A tram-only stop goes into
  tram groups only (the planner tells you when you try to put it into a bus
  group), a group that has one cannot be switched to bus, and it cannot be the
  hub. The "Open the planner" button is in its window too. You connect the
  ramps and the track down to an underground stop yourself.

### Changed
- Where a line stops twice at the same stop, the small menu that asks which of
  the two to use now has a solid background like the vehicle menu: the map and
  text behind it no longer show through.

## [1.3.0] - 2026-12-21

### Added
- Opened from a stop's or a vehicle's window, the planner marks that stop's or
  vehicle's row in the list it opens with a light background and, where the game
  supports it, scrolls the list to it. The mark stays until you work on another
  row or group, change the plan, switch the tab or close the planner.
- Right-click a vehicle in a line's vehicle list for a menu: sell that vehicle
  (no confirmation), replace that one vehicle with the vehicle chosen below
  "Build lines", or send it to the line of the selected group or of the newest
  group. A loop both ways gets it on the line with fewer vehicles.

### Changed
- Whether a tram depot reaches a built tram line is now checked only when you
  buy trams: the group's card no longer shows "No tram depot connected", and a
  purchase that finds no depot says so in its message as before. Keeping the
  planner open no longer stalls every 10 seconds in a town with many tram lines.
- The groups keep the order they were made in: saving and loading no longer
  swaps them. A group read from a line made in the Line Manager is placed after
  the groups the planner already knows.
- Testing tools: the record now tells how long opening the planner, its first
  draw, each reading of the streets and the reads every 2 seconds take.

### Fixed
- The "Track cut" row and the "Track could not be laid" row no longer run past
  the right edge of the group's card at the large font.
- Japanese: the replace confirmation no longer puts a space before の after the
  line's name, and its first sentence breaks after 編成を, not inside a word.
- Japanese: the lifespan icon's tooltip says 耐用期限, the game's own word in the
  age's tooltip beside it.
- With Age of Mobility's vehicle ageing on, a line's replace button now also
  replaces the vehicles of the chosen consist that have reached their lifespan
  (its tooltip says how many); before, they were left on a line that also ran
  another consist, and a line of only that consist could not be replaced.
- Testing tools: a second read-only command sent while another one waits now
  fails at once with a message that another read is in progress, instead of
  making the first one end with a wrong reason.
- Replacing the vehicles of a tram line, or adding one with +, no longer works
  out every line's route again when no track or catenary was laid; in a large
  town each press took more than a second.
- Opening the planner, or its lines tab, no longer looks for the routes of the
  player's other bus and tram lines that run elsewhere in the game, far from
  the town.
- Opening the planner is faster in a large town: the stops' numbers are counted
  without going over all the town's buildings again for each stop, and a saved
  plan's placement options are worked out once. Opened again on a town whose
  streets and plan have not changed, the routes of the groups on the Custom
  route are not searched again but taken from the last time, and are the same.
- Testing tools: opening the planner and the reads every 2 seconds now record
  which of their steps took the time, and the state shows these times (they
  were in the record only).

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
