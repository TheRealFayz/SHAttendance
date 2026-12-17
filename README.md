# SHAttendance

> [!WARNING]
> **End of life.** SHAttendance is no longer maintained. It has been merged into **[SHRaidOrganizer](https://github.com/TheRealFayz/SHRaidOrganizer)**, which now includes raid attendance tracking. Please use SHRaidOrganizer instead. This repository is kept for reference only.

Raid attendance for OctoWoW and other 1.12 clients. It counts how many times each player has come to each raid, so you can limit loot to the players who show up. For example, 3 or more Blackwing Lairs to roll on the BWL trinkets.

## How the count works

Every raid is counted on its own. Coming to Molten Core does nothing for your Blackwing Lair count.

- Each raid night a player comes to adds 1 to their count for that raid.
- Missing a raid night does not lower the count, as long as they come back in time.
- Missing a set number of raid nights **in a row** (4 by default) puts their count back to 0. The next raid they come to makes it 1.

With the default of 4: a player who comes once, misses 3, comes, misses 2 and comes again is at 3. If they then miss 4 in a row they are back at 0.

Both numbers can be changed at any time in Settings, and either rule can be turned off. With guild sync on, only the guild master can change them:

- **Raids needed to roll on restricted loot**: 3 by default. Turn it off and everyone can roll, while counts are still kept.
- **Missed raids in a row that reset the count**: 4 by default. Turn it off and missed raids never reset anything.

Counts are worked out from the full history every time, so changing a setting, adding someone who was forgotten or deleting a raid night is always reflected right away.

## Recording raid nights

Nothing needs to be done in most cases. When you enter a raid with a raid group, a raid night starts for that raid, and everyone in the raid group is marked present: each time the group changes and once a minute. Anyone who was in the group at any point during the night counts.

- Going back in later that night (after a wipe run, or MC then BWL then MC) carries on the same raid night instead of starting a new one.
- A raid night ends by itself after 12 hours, or when you end it on the **Raid night** tab.
- Someone on the bench who is not in the group can be added by name.
- With **Only count players inside** on, players in the group but outside the raid are left out.
- When you join a raid group (or log in already in one), a box asks **Is this a <your guild> raid?** Yes records every raid you enter with that group. No records none of them (`/shatt start` records one after all). The answer lasts until you leave the raid group. Going back in later that night, or joining a raid night another officer already started, doesn't ask again. The question can be turned off in Settings.

Anyone running the addon in the raid records it. With guild sync on, every officer's records are combined.

## Changing attendance by hand

- **Set a player's count**: click any player on the Attendance tab and type their count. Raids after that count on top of it, and missed raids after it still reset it. Leave it empty to go back to the recorded raid nights. Players with a count set by hand show "set" beside it.
- **Add a player**: on the Attendance tab, use **Add a player or set a starting count** and type a name and a count, like `Fayz 3`. This is the easy way to bring in attendance from before the addon.
- **Add players to a raid night**: on the Raid night tab, or open a night on the History tab. A whole raid can be pasted at once, separated by spaces, commas or new lines (up to 2000 characters).
- **Add a past raid night**: on the History tab, type its date as MM/DD/YYYY (like `12/01/2026`), then who was there.
- **Take a player off a raid night**: shift-click them in that night's list.
- **Delete a raid night**, like a pug that shouldn't count: for tonight's, use **Delete this raid night (a pug)** on the Raid night tab or `/shatt delete`. For an older one, open it on the History tab. Everyone's counts are worked out again without it, and it won't start again by itself that night.

All of these are shared through guild sync.

## Guild sync

Raid nights are shared with guild members who have the addon, over the hidden guild addon channel. The guild master decides which ranks share, on the **Guild sync** tab. It lists the ranks your guild has, so they can tick Officers only, everyone, or anything in between. Everyone else's addon follows that choice, and the guild master's loot rule too, so every officer sees the same counts.

- A player's rank is read from the guild roster, not from what their addon says, so only the chosen ranks can add or change anything.
- When two officers record the same raid night it becomes one raid night with everyone either of them saw.
- Players added, taken off, or raid nights deleted are shared too, and a deleted raid night doesn't come back from someone else's copy.
- It syncs by itself. At login, and every few minutes after a change, the addon sends a one-line summary. Anyone whose records differ sends only the missing raids, so both sides end up with everything. During a raid, new players are shared as they are marked present.
- Until the guild master's addon has shared a choice, the top two ranks (guild master and the rank below) share.
- Only the guild master can change these settings. Everyone else follows them, and guild sharing stays on for them.
- If someone didn't update, the guild master can press **Sync now** on the Guild sync tab. It sends the settings and every raid night to everyone online, and has them send back anything only they have.

## More than one account

All characters on one account already share the same records. To share between accounts on the same PC, SHAttendance does what SHAlts does: with SuperWoW installed, it keeps a small text file in your game folder (`Imports\SHAttendanceSync.txt`). Every account that runs from the same game folder reads and writes that file, so every character on every account sees the same raid nights, counts and settings. Two game windows open at once pick up each other's changes within a few seconds.

Log in once on each account and the rest takes care of itself. It can be turned off on the Guild sync tab. Without SuperWoW the addon still works; each account just keeps its own records (guild sync still shares them between players).

## Using it

Open the window with the minimap button or `/shatt`. Pick a raid from the dropdown at the top, then use the tabs down the right edge:

- **Attendance**: everyone who has come to the raid, with their count. Players who can roll are listed first. Hover a player for their history: raid nights attended, missed in a row and a mark for each of the last raid nights.
- **Raid night**: who is here tonight, with buttons to take attendance, add a player or end the night. When no raid night is going you can start one for any raid.
- **History**: every past raid night for the raid. Click one to see who was there, add a player, or delete it. Shift-click a player to take them off that night.
- **Guild sync**: which guild ranks share attendance, who has been heard from, and Sync now for the guild master.
- **Settings**: the loot rule, how raid nights are recorded and the minimap button.

While in a raid, hovering a player shows their count for that raid on their tooltip. The search box filters players by name.

## Commands

`/shatt`, `/shattendance` or `/attendance`:

| Command | What it does |
| --- | --- |
| `/shatt` | Open or close the window |
| `/shatt start [raid]` | Start a raid night (the raid you are in if no name is given) |
| `/shatt take` | Mark everyone in the raid group present now |
| `/shatt end` | End the raid night |
| `/shatt delete` | Delete tonight's raid night, like a pug |
| `/shatt add <names>` | Mark players present at tonight's raid night |
| `/shatt set <raid> <name> <count>` | Set a player's count by hand (no number clears it) |
| `/shatt remove <name>` | Take a player off tonight's raid night |
| `/shatt check <name>` | Show a player's count for every raid |
| `/shatt report [raid]` | Post who can roll in raid chat |
| `/shatt ping` | List guild members who have the addon, and whether they are sharing |
| `/shatt debug` | Show guild sync details, for troubleshooting |

Raid names can be short: `bwl`, `mc`, `ony`, `zg`, `aq20`, `aq40`, `es`, `naxx`.

## Installing

Put the `SHAttendance` folder in `Interface\AddOns`. The folder must be named `SHAttendance`.
