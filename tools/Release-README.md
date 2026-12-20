# Discord Games

1. Extract the entire ZIP to a folder on your Windows PC.
2. Double-click **Start Discord Games.cmd**. Do not open files inside `app`.
3. Follow the on-screen steps to import your quests.
4. Choose your quests and start. Claim rewards in Discord when ready.

PowerShell 7 is included; no installation is required.

For multiple quests, the next game starts automatically. You may minimize the
main window, but keep it open until the queue finishes. Activity windows start
minimized and restore to a compact 330×175 window; restore the activity window
if Discord isn't counting.

Release packages from v1.3.1 onward update themselves from GitHub Releases when
launched. Your quests, local data, games and bundled runtime stay untouched.
Offline launches just start the installed version.

Upgrading from v1.2.0 or older: extract this ZIP over your old folder. On first
launch your quests and saved progress move into `app` automatically, and the old
`Launch.cmd` now opens **Start Discord Games.cmd**. Later releases update automatically.

Runs include a 30-second safety buffer, with 30–60 seconds between games.
A finished run does not verify Discord completion—check progress in Discord.

The `app` folder contains the application, runtime, and your local quest data.
Keep it beside the launcher. Do not share it after importing your personal data.
For technical details, see `app/HOW_IT_WORKS.md`.
