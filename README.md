# BAR Advisor

A voice advisor for [Beyond All Reason](https://www.beyondallreason.info/). It watches your own units and income and
reminds you, by voice and in a small panel, of things that are easy to forget mid-game: idle constructors, teching up,
anti-air, an anti-nuke, a long-range plasma cannon, energy storage and converting surplus energy.

It is meant for remembering, not as orders: every reminder is something a good player would have thought of anyway. It
plays sounds, prints a console line and lists the active reminders in a panel, and nothing else. It gives no orders and
reads only what you can see yourself (your own units and income), so it can be used wherever user widgets are allowed,
including multiplayer.

## Reminders

| Reminder | Comes up when | Repeats every |
| --- | --- | --- |
| Commander idle | the commander has had no orders for 30 s | 30 s |
| Tech 1 constructor idle | a tech 1 constructor has had no orders for 30 s | 30 s |
| Tech 2 constructor idle | a tech 2 constructor has had no orders for 30 s | 30 s |
| Consider tech 2 | metal income has held at 30/s or more for 60 s, or 14 minutes have passed, and no tech 2 factory is started | 120 s |
| Consider tech 3 | a tech 2 factory is finished, metal income has held at 90/s or more for 60 s, and no tech 3 factory is started | 120 s |
| Build anti-air | from minute 3, while you have fewer than 2 anti-air units | 60 s |
| Build anti-nuke | from minute 25, or once metal income has held at 80/s or more for 60 s, until an anti-nuke has a missile ready | 60 s |
| Consider long-range plasma cannon | a tech 2 constructor is finished, income has held at 50 metal/s and 750 energy/s or more for 60 s, your storage holds a shot (see below), and no long-range cannon is started | 120 s |
| Build energy storage | from minute 6 while energy storage is below 7000; earlier when stored energy stays near your share level (see below) while storage is below 7000; or when a long-range plasma cannon is due or started but your storage can't hold a shot | 60 s |
| Consider energy converters | stored energy has stayed within 5% of storage below your share level for 60 s | 60 s |

Guarding or assisting counts as an order, so a constructor helping a factory is not idle. Nano turrets are never
reported: they often wait behind the front as repair stations on purpose. Only builders that can build a metal
extractor count as constructors, so rez bots, resurrection subs, minelayers and spies are never reported either.

Income thresholds must hold for 60 s, because reclaiming a wreck makes income spike for a moment. They are chosen so
that the next step costs about 90 s of income: a tech 2 lab (2600 metal) at 30 metal/s, an Experimental Gantry
(8000 metal) at 90 metal/s. The anti-nuke threshold is the income at which an equal opponent could afford a nuke. A
long-range plasma cannon (Cortex Basilisk 4600 metal, 67000 energy) costs about 90 s of income at 50 metal/s and
750 energy/s. Like tech 3, it is an option, not a must, so it has no time fallback.

Energy above your share level (the slider in the top bar, 95% of storage by default) goes to your allies, or is lost
when they are full or you have none. Energy converters start converting at a lower level (their own slider, 75% by
default), so energy that stays near the share level means your converters can't keep up with your surplus. The
reminder follows both sliders: it reads your current share level.

You start with 1000 energy storage; one energy storage building adds 6000. Until you have built one, stored energy
near the share level asks for energy storage instead of converters: at 175 metal it is the cheaper fix, and it gives
you room to bank energy for big purchases.

A long-range plasma cannon fires only when the whole energy of a shot is in storage at that moment: 6000 for the
Cortex Basilisk and the Legion Olympus (one 3-shot salvo), 5000 for the Armada Basilica. Without that it doesn't fire
at all. Firing non-stop costs about 375 energy/s, less than half a fusion reactor; the storage is the real limit. Your
converters keep storage near their level and energy above the share level goes to your allies, so only storage up to
the lower of the two sliders counts: at the default 75% you need 8000 storage, e.g. one energy storage and one fusion
reactor (2500). With less, "Build energy storage" plays instead of the cannon reminder, and also while a long-range
cannon you already started could not fire. Rapid-fire long-range cannons (Vulcan, Buzzsaw, Starfall) count as started
cannons too; they need far more energy per shot than this check asks for.

Only one announcement plays every 10 s. When several reminders are due, the one that is most overdue (time past its
own interval) plays and the others wait for later slots, so no reminder can crowd out the rest.

## Panel

The panel lists every active reminder, with two icon buttons per row; hover one for its name:

- **Snooze 5 min** (yellow clock with a 5) hides the reminder and silences its voice line for 5 minutes of game time. Then it comes back if
  its condition still holds.
- **Dismiss** (red cross) hides and silences it for the rest of the game, e.g. the idle commander while you keep it parked.

Neither is saved: every game starts with all reminders. The panel is hidden while no reminder is listed. Drag it by
anything but its buttons to move it; its position is saved.

Rows never jump under your mouse:

- A new reminder is added at the end of the list.
- A reminder that is no longer active (resolved, snoozed or dismissed) stays in its place, dimmed, for at least a
  second, and is removed only while your mouse is off the panel.
- A row's buttons work only once it has been in the same place for a second; until then the row is dimmed. Rows move
  when one above them is removed. The buttons come before the text, so a longer or shorter text doesn't move them, and
  neither do more rows or dragging.

Only the panel's title row is kept on screen, so that you can always drag it back. Near the right or bottom edge of the
screen, long texts or rows that don't fit run off it: move the panel to see them.

## Widgets

The advisor is three widgets, each with its own entry in the widget list (F11):

| Widget | File | Does |
| --- | --- | --- |
| Advisor API | `api_advisor.lua` | Decides which reminders are active, keeps what you dismissed or snoozed, shares both as `WG.advisor` |
| Advisor Voice | `snd_advisor.lua` | Plays the voice lines, one every 10 s |
| Advisor Panel | `gui_advisor.lua` | Shows the panel |

Advisor Voice and Advisor Panel can be turned off on their own. Without Advisor API both do nothing.

## Install

1. Clone this repository into `LuaUI/Widgets/` of your BAR data directory:
   ```
   cd <BAR data dir>/LuaUI/Widgets
   git clone https://github.com/backbone81/bar-advisor.git
   ```
   so that you get `LuaUI/Widgets/bar-advisor/api_advisor.lua` and the other two widgets. (Without git: download the
   repository as a zip and unpack it to the same place.)
2. Start BAR, open the widget list (F11) and make sure "Advisor API", "Advisor Voice" and "Advisor Panel" are enabled.

To update, run `git pull` in `LuaUI/Widgets/bar-advisor/`.

BAR loads every `.lua` file in a folder directly under `LuaUI/Widgets/` as a widget, and nothing deeper. So the
repository root holds only the widgets; the voice lines and the script that makes them are in `sounds/`, the panel's
button icons in `images/`.

Advisor API removes itself while you spectate a live game, so the others do nothing then. When you watch a replay,
Advisor Voice stays silent and only writes `[reminder]` lines to the log (see Testing), and the panel shows the
reminders of the team you watch.

## Settings

All settings are constants at the top of the widget files. Edit them there and reload the widget:

- `api_advisor.lua`: the thresholds, e.g. `IDLE_SECONDS`, `TECH2_METAL_PER_SECOND`, `ANTIAIR_MINUTES`,
  `LRPC_METAL_PER_SECOND`, `ENERGY_STORAGE_MINUTES`.
- `snd_advisor.lua`: `VOLUME` (0.7 like BAR's own voice notifications; at most 1.0), and how often each reminder
  repeats and which wins a tie (`ANNOUNCEMENTS`).
- `gui_advisor.lua`: `SNOOZE_MINUTES`. The snooze icon shows the minutes: change `images/snooze.png` with it.
- `images/snooze.png`, `images/dismiss.png`: the button icons, any size (drawn square). Edit them in any image
  editor and reload the widget.

## Voice lines

Each reminder plays a voice line from `sounds/`, named after what it says (e.g. `sounds/build_anti_air.wav`). If a file
is missing, a game sound plays instead. How the lines were made and how to re-create or change one is described in
[`sounds/README.md`](sounds/README.md).

## Testing

When you watch a replay with the widgets enabled, the advisor follows every team (each player and each AI has one; Gaia,
the map's neutral team, is left out) and, instead of playing sounds, logs a line per announcement to `infolog.txt` in
your BAR data directory:

```
[reminder] f=<frame> team=<teamID> ai=<0|1> key=<key> idle=<idle builders> name=<player or AI name>
```

The lines show how often each reminder would have played for each team in that game. To see them for one team:

```
grep "\[reminder\].* team=0 " infolog.txt
```
