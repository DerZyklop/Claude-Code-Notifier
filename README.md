# Claude Code Pulse

A macOS menu bar app. When a Claude Code session needs you or finishes its turn, the app tells you.

![The menu of the app, with two sessions](assets/screenshot.png)

## What you see

| Situation | Menu bar | Notification |
|---|---|---|
| Claude works | A green wave with a moving segment | None |
| A report runs | The wave is purple | None |
| Claude asks you (permission, question, plan approval) | An orange bubble that rings every 20 s | »Claude asks you« |
| Claude finished its turn | The wave stops | »Your turn«, with the start of the last message |
| The setup has a problem | A gap in the wave | None |

- **Menu bar icon:** always 70 pt wide. With two or more sessions, the icon shows their number, for example »×2«.
- **Card:** one row for each session, with its state, title and a time. A return key sign marks the time since your last input. An arrow down to a line marks the time since the start of a session without an input. Sessions that ask you come first.
  With sessions of more than one project, a headline names each project above its sessions. The projects have the
  order of the alphabet.
  Archived sessions are not in the card. A click on a row opens the chat of the session in VS Code. If the session
  asks you or is important, the click also silences it for 3 minutes, or until its state changes. A right-click or a
  ⌃-click on a row opens a submenu next to the card. While the pointer is on a row, a bell with a line
  through it takes the place of the state icon. A click on this bell opens the same submenu, and a second click closes it. The items of the submenu silence only this session: for 3, 15 or 30 minutes,
  or for 1 hour. Other items silence it until the next 09:00, until 09:00 on the next Monday, or until its state changes. A silent session has a pale icon and a pale title. It shows a bell with a line through it and the time until its
  silence ends. For a silent session, the submenu also names the end and has »End Silence«. A silence stays after a restart of the app. A second right-click closes
  the submenu. The arrow keys move through the rows, and Return opens the chat of the highlighted row.
  Between the texts, each row has a wave like the menu bar: green while the session works, purple for a running
  report, and still in a muted menu bar color for the other sessions.
- **Icon rule:** only a row of a short card changes the icon in the menu bar. A row that a card hides behind its fold row
  has no bubble, no red ring and no sound. The wave is the exception: a session that works is behind the fold row, but it
  moves the wave and counts in the number next to the wave. This rule is the same for the session card and the Slack card.
  A silent session has no bubble.
- **Fold row:** the card shows at most 5 sessions, so that the menu stays short. With more sessions, the card keeps
  the sessions that need you most, whatever their project is: first the important sessions that do not work, then the sessions that ask
  you, then the idle sessions. A session that works is always hidden behind the fold row, also with fewer than 5 sessions. The last line of the card is then a gray fold row with a chevron, for example »6 more ⌄«. A silent
  session, also an idle one, is hidden behind the fold row. A session whose silence ends in less than 3 minutes stays on the
  card. So a click on a row, which silences for 3 minutes, moves no session off the card. A hidden silent or working session does not count for the 5 sessions, so the next session moves
  up. One silent or working session is enough for a card with a fold row. An important session that does not work always stays on the card. This is also true for a silent session, and for a card with more than 5 important sessions. An important session that works is like each other session that works. The fold row counts each session that the card leaves out. A
  card with only silent or working sessions says »No sessions to show«. Click the fold row. Then the card shows all
  sessions, each at its place below the subheadline of its project. The fold row stays the last line and says
  »Show less ⌃«. A second click on the fold row hides the sessions again. The card also hides them again when the
  menu closes. End the silence of a session with its bell in the expanded card.
- **Keys:** the arrow keys stop at each session, each Slack item, each Sentry issue and each fold row. Return on a
  fold row shows or hides its rows. → on the row of a report opens its submenu.
- **Search:** press ⌘F in the open menu. A search field shows at the top. While it has a text, the session card, the
  Slack card and the Sentry card show each row that fits the text, also the silent rows and the rows behind a fold row. A Slack item that you set to »Done« and a session that you removed from the card stay out. All words of
  the text must fit. The arrow keys move to the rows, and Return opens the highlighted row. When the menu closes, the
  search ends. While the menu highlights an item without a card, for example »Setup …«, ⌘F does nothing.
- **Notifications:** one for each session. A newer one replaces the older one. A click opens the chat of the session in VS Code, like a
  click on its row.
- **Sound:** the ring of the bubble. It stops after 5 minutes without an answer. The bubble then is gray, as the sign that it is muted. When you open the menu, send a prompt to a session or answer its question, the 5 minutes start again. A new morning overview plays »Funk«
  once. An important session that waits for you plays a sound every 15 s. You choose this sound in the setup window:
  one of three knocks of the app or a sound of macOS. Silent mode and »Sound« › »Off« in »Setup …« › »Outputs« turn all sounds off.
- **Silent mode:** ⌥-click on the icon turns it on for 1 hour, or off. A right-click on the icon opens a menu. Its first item
  turns silent mode on for 30 minutes, or off. The other items turn it on for the same times as the submenu of a row: for 3, 15 or 30 minutes, for 1 hour, until the next 09:00, or until 09:00 on the next Monday. While
  silent mode is on, the header of the card shows »Silent« and the time until it ends. The icon shows the minutes until it ends, for example »30m«, left of the wave. Above 99 minutes, it shows the hours, for example »12h«. No sound plays, and the bubble and the lights do not ring
  in red. The icon is gray: the wave keeps its movement, the bubble is dark gray, and the dot of a new report is black.
  Silent mode stays on after a restart of the app.

## Morning overview

Each run writes a new file with the date as its name, for example `2026-11-05.md`. The file goes into the folder that
you enter in »Setup …« › »Schedules« › »Folder«. Without a folder, the run fails and tells you where to enter it. The
project folder is `~/S/plano`. In the same place, »Plans Folder« and »Reviews Folder« name the plans and the review
reports of the project. The run reads only the `.md` files directly in these two folders, not the files in subfolders.
If a field is empty, the run reads no files of that type. A relative path starts at the project folder. The plans of
Claude Code in `~/.claude/plans` are always included. The file is a short list of open tasks in
seven sections: the open PRs of others, my open PRs, draft PRs, the tickets of the sprint, open branches, cleanup work
and other work. »Cleanup Work« comes directly above »Optional Work«, so the file lists the topics in the order to work on
them. »Open branches« lists only the local branches that no listed PR or ticket covers. In each section, the easiest
tasks come first. Each task has a title line with the links of the PR and the ticket and a short title. Below it,
each next action is a sub-item with a checkbox. A sub-item without a checkbox is no task and gets no ID. If the folder is the root of a git repository, the app adds the dated files to `.git/info/exclude`, so git never stages them.

- **When:** the first start, wake or unlock on a weekday from 6:00 on, or a check every 15 minutes. A file updated
  today from 6:00 on skips the run. The menu has the row »Morning Overview«. A click on the row opens the file. Its submenu has the items »Update Now«,
  »Open« and »Stats«, one below the other. »Update Now« starts a run
  at any time. While a run goes, the row says »Morning Overview – updating …« and the time since the start, and the
  first item is »Stop It!«. After a failure, the first item is »Try Again«. »Automatic Update« in »Setup …« › »Schedules« turns
  the daily run off.
- **Done:** a notification says how many tasks are open. A click on it opens the file in Obsidian, or in VS Code without Obsidian. Until you open
  the file, the menu shows a purple dot behind »Morning Overview« and on »Open« in its submenu. The menu bar also shows
  one, left of the wave. A failure always gets a notification. The row then says »Morning Overview – failed«, and its
  tooltip and its submenu show the reason.
- **Time tracking:** the section »Daily« gets one task for each past day with work, for example
  `🕰️ Zeiterfassung für 08.12.`. Its sub-items are the values for the time tracking of Dr. Plano: date, start, end and
  pause in minutes. The app reads them read-only from the database of Timing.app, from the entries of the project
  »Work«. A day goes from the time of the schedule to the same time on the next date. So work after midnight counts for
  the day before. The start is the start of the first work entry. Each time between the work entries is pause, so the values give the work time that Timing shows, in whole minutes. Dr. Plano takes a pause of at most 180 minutes. So a day with more pause
  shows 180 minutes, and its end is earlier by the minutes above 180. The worked time stays the same. A day with less than 30 minutes of work
  gets no task. If more than 10 % of the recorded time has no project, the task asks you to assign it in Timing first. A
  later run then shows the values. The day that runs gets no task, because its times can still change. A task stays until
  you tick it. The next day's run removes a ticked task. A run of the same day keeps it and adds a note that tells this. A task older than the last day with work gets a 🔥. The first
  run looks at the last 7 days.
- **Unchanged tasks:** Claude writes `KEEP <ID>` for an old task that stays the same, and the app copies the old task
  with its open sub-items. In the PR sections, a task stays the same only for a PR with no change since the last run:
  no commit, also no local one, and no comment, task, build, merge conflict, review, review report or turn. For this,
  the app saves the state of each open PR. Some `.md` names in a PR task do not count: the names of no plan, project
  file, memory file or uncommitted file of this Mac. An example is a file that a PR comment names. A task whose sub-items are all ticked goes away. While a run is
  active, the app does not give new IDs in the old file. So each ID names the same task for the app and for Claude.
  Claude does not read an unchanged plan or review report again. Unchanged means: no change to the file, and no new
  commits on its PR or branch since the old file. A merged PR, a commit on `origin` and a moved file count as a change. A changed 🚫 or a ticket
  that is done now also makes Claude write the task again. For this, the app saves the newest commit of each open PR
  after each run that wrote a file.
- **Unchanged tasks without files:** in »Open Branches« and »Optional Work«, a task without a plan or report can stay
  the same too. It must name a branch, a worktree, an open PR or a session, and none of them changed. For this, the
  app saves the state of each branch, worktree, session and ticket, and of the memory. These count as a change: a new
  commit or uncommitted change, a new session message, a new Jira status, and a new PR of the branch or the ticket. A
  change of a named PR counts as in the PR sections. A ticket in the sprint, an archived session and a change of the
  memory count too.
- **New review:** a review report is a file `<PR>-<name>.md` in the »Reviews Folder« that names its »reviewed
  commit« or »reviewed at« commit. If no report of the PR names its newest commit, the app adds »Run `/nn-review #<PR>`
  again« to the PR, without Claude. It is the first next action, or the one after the merge of a merge conflict. If no
  commit after the reviewed commit is from you, your own PR does not get it. The app reads the authors of the
  commits from Bitbucket. A PR that you approved does not get it.
- **⌛ in PR titles:** each run puts one ⌛ at the start of the Bitbucket title of your PR for each full workday that the
  PR waits for a reviewer. A workday has 24 hours of Monday to Friday. With the signs, the description of the PR gets a first line that tells what they mean. The line goes away with the signs. Only a change or a comment of you starts the
  count again. A comment or a change of a reviewer does not. A change of only the description does not count either.
  A rename of the app and a merge of the target branch, for example of `dev`, are no change either. For this, the app saves the change time and the newest commit of each of your
  PRs after each run. When the next step is yours or the PR is a draft, the app removes the signs. A PR without a
  reviewer gets no sign. Bitbucket removes each reviewer that a change leaves out, so the app sends the reviewers with
  the new title. If a rename fails, a notification gives the reason, and the run continues. If you merge the PR before the
  next run, the merge commit keeps the signs of the title. The overview shows one ⌛ before the link of such a PR.
- **Links:** Claude writes short refs, for example `[#1234]`, `[PROJ-123]` and `[plan.md]`, and the app makes the
  links. So Claude writes less text, and no link has a wrong URL. A ticket ref needs a project key of Jira, so that
  for example `[UTF-8]` stays text.
- **File texts:** the JSON has the text of each plan and report that Claude must read, at most 50 KB for each file and
  150 KB in total. The JSON also has the old overview and the index of the Claude memory of the project. So Claude
  needs fewer reads, and each read is one turn less.
- **Outdated files:** the app finds the plans and reports that »Cleanup Work« needs. An outdated file has no open PR
  that names it, and one of these facts is true: its review PR is closed, a ticket is done, a branch is merged or gone,
  or all its steps are done. Only a plan has steps, because the checkboxes of a review report are no steps. If the PR of a report was declined, the app writes »Delete <file>« itself, because the code
  never reached `dev`. Claude checks the findings of the other outdated files, at most 5 files in one run. A file with an
  open task in »Cleanup Work« needs no check. A file with an open task in »Optional Work« needs no check either.
  The exceptions are a changed file, and a file that was not outdated at the last run. A checked file that no task
  names, for example a plan of another project, needs no new check until it changes. For this, the app saves the outdated files after each run
  that wrote a file. If the file of a »Delete <file>« task is gone, the task leaves »Cleanup Work«. The same applies
  to a file that is no plan or report of the folders any more.
- **Stats:** after each run, also after a failure or a stop, the app writes `stats.md` in the same folder. It shows the
  time of each step of the last run, for example the Bitbucket requests and the Claude run, and its share of the total.
  »Stats« below »Open« in the submenu of »Morning Overview« opens the file.
- **Sources:**
  - The newest dated file in the folder. Done tasks leave it.
  - The open PRs on Bitbucket, with their newest comments. The repo comes from the remote `origin`. Claude does not
    get the tasks of a PR, and not the comments of a task with their replies. You see them in the PR, so no next action repeats
    them. The title line of the PR is the reminder.
  - The PR comments on Bitbucket that mention you, from 0:00 of yesterday on. If yesterday is no day of the schedule,
    the time starts at 0:00 of the last day of the schedule, for example of Friday on a Monday. After a
    holiday, for example, the newest overview of an earlier day can be older than that. Then the time starts at 0:00
    of the day of that overview. The app writes the mentions into »Mentions« right below »My Notes«, without Claude. Each task
    links to the comment and shows its author, its time and the start of its text. A mention of an earlier day also
    shows its weekday, or its date after 7 days. A comment of an app, for example of the pipeline, does not count.
    For this, the app reads the new comments of each PR that changed in that time, at most 200 PRs. Merged and
    declined PRs count too. A ticked task keeps its tick in each later overview. An open task of an
    older mention stays in the next overviews until you tick it. If the time has no mention, the overview
    has no »Mentions«. A mention in a PR description or in a commit comment is not in it.
  - The Jira tickets of the open sprint, with their states and »blocks« links. »Cleanup Work« also lists your tickets
    that are »In Progress« or »Untested« and in no sprint.
  - The plans and the review reports of the two folders, uncommitted and unpushed work in every worktree, the plans in `~/.claude/plans`, the Claude
    memory of the project and the titles of recent sessions.

The prompt is `Resources/morning-overview-prompt.md`. The app fetches the PRs and the Jira tickets itself. For this,
the login shell must set these variables:

- `BITBUCKET_API_EMAIL` and `BITBUCKET_API_TOKEN`. The app sends GET requests to Bitbucket. The only other request is a
  PUT request for the ⌛ signs in the titles of your PRs, so the token needs the scope `write:pullrequest:bitbucket`.
  For »Mentions«, the app reads your account ID, so the token also needs the scope `read:user:bitbucket`.
- `JIRA_API_TOKEN`: an Atlassian API token with scopes for the app Jira. Create it on
  id.atlassian.com/manage-profile/security/api-tokens with »Create API token with scopes«, and give it only the scope
  `read:jira-work`. The token expires after at most 365 days. Before that date, make a new one. The app uses the email
  in `JIRA_API_EMAIL`, else the one in `BITBUCKET_API_EMAIL`.
- `JIRA_SITE`, for example `drplano.atlassian.net`. Without it, the app takes the site of a ticket link that Claude
  wrote in the old overview. A new, empty folder has no such link.

The app reads the Jira tickets with GET requests, and with POST requests to `issue/bulkfetch` that only read. If Jira
fails, the run continues, and the overview says »Jira not available« and the reason. If a network error stops Jira and the
Bitbucket requests work, the app tries the Jira requests once more. The app gets the state of each ticket in a PR
title, a branch name, a plan or a session title. It also gets the state of each ticket in the name of a plan or
review report, or in the old overview. Then the app runs
`claude -p` through the login shell, and Claude only reads:

- `--tools Read,Grep,Glob,Bash` leaves out every tool that writes.
- `--restricted` ignores the settings files, so their allow rules do not apply.
- `--permission-mode dontAsk` refuses every call that is not on the allow list, without a prompt. Only reads of the
  project folders are on it, and of the »Plans Folder« and »Reviews Folder« outside the project folder. Bash runs only the commands that Claude Code knows as read-only, for example `git status`.
- `--strict-mcp-config` starts no MCP server, also not the servers in the `.mcp.json` of the project.

Claude prints the overview, and the app writes the file. The run never gets `BITBUCKET_API_TOKEN`, `JIRA_API_TOKEN` or
`SLACK_USER_TOKEN`.
If a Bitbucket request fails, the run fails without writing an overview. This includes the request for the details of
one PR. So missing PR data cannot look like a successful update.

## Sentry issues

Below the Slack card and above the session card, the »Sentry« card shows the issues of one filter of the Sentry issue
list. Its header has the count of the issues, for example »12 issues«. The card lists the 5 issues with the most
events in the period of the filter. Each issue shows its title, its events and its users in that period. A dot in
front of the title shows the level: red for an error, yellow for a warning, blue for an info, and gray for the others. A click on an issue opens it in the browser.
Above the issues, the card lists the 3 newest feedback of users that are not resolved, from the projects and the environments of the filter. The query and the period of the filter do not count for the feedback. A feedback shows the message of the user, with a speech bubble in front of it. The header always has the count of all such feedback behind the count of the issues, for example »12 issues · 0 feedback«. A feedback counts for the dot in the menu bar, and you silence it like an issue.
The card hides a silent issue. A gray fold row with a chevron names the count, for example »2 silent ⌄«. A click on the fold row shows the silent issues at their places, and a second click hides them again. A card with only silent issues says »✓ Inbox empty«.
With more issues, the last line names the count of the others, for example »7 more in Sentry ›«. A click on another
place of the card opens the issue list with the filter, in the same order. The app updates the card
every 5 minutes. When the menu opens and the data of the card is older than 1 minute, the app also updates the card. If the card has
issues, the icon in the menu bar shows one dot at its left end. This dot is left of the purple dot of a new report. The dot has the
color of the most urgent issue of the card: red, then yellow, then blue, then gray.

The arrow keys move through the issues, and Return opens the highlighted issue.

While the pointer is on an issue, a bell shows at its right end. A click on the bell, a right-click or a ⌃-click on
the issue opens a submenu that silences
this issue: for 3, 15 or 30 minutes, or for 1 hour. Other items silence it until the next 09:00, until 09:00 on the next Monday, or until it has new events. A silent issue stays in the card. It is gray, and it shows the bell with the time until its
silence ends. It does not count for the dot in the menu bar. For a silent issue, the submenu also names the end and
has »End Silence«. A new event ends only the silence without a time. A silence stays after a restart of the app.

This card needs the issue list and a token:

- The issue list: the URL of the issue list with your filter, as the browser shows it. Enter it in »Setup …«, in the
  tab »Sentry«. The app uses the parameters `query`, `project`, `environment`, `statsPeriod`, `start`, `end` and `utc`.
  If the field is empty, the app uses the variable `SENTRY_ISSUES_URL` of the login shell.
- `SENTRY_AUTH_TOKEN`: a personal token of Sentry with the scope `event:read`. Create it in Sentry in »User Settings«,
  »Personal Tokens«. A filter with `assigned:me` needs a personal token, because an organization token has no user.

The app sends two GET requests to the host of the URL. From the first, it reads the count from the header `X-Hits` and the issues from
the body. The second gets the feedback, with the query `issue.category:feedback is:unresolved`. The counts of 5 and 3 are `shownIssues` and `shownFeedback` in `Sources/Sentry.swift`. Sentry stops the
count at 1000, and the header then shows »1000+ issues«. If the issue list or the token is not set, or the request fails, the card names the reason. The run of
Claude never gets `SENTRY_AUTH_TOKEN`.

## Work goal

The first line of the menu is a small bar for your work of the last 7 days. The full width of the bar is the goal of
30 hours. Behind the bar, a text shows the hours that are missing to the goal, for example »8.5 h left«. If the goal is reached, a check mark is in its place. The 7 days are today and the 6 days
before it. A day goes from the time of the schedule of the morning overview to the same time on the next date, like
in the time tracking.

Each day with work is one segment of the bar, the oldest on the left. The color of a segment names its source:

| Day | Hours | Color |
|---|---|---|
| A day with a working time in Dr. Plano | The paid time of its working times: end − start − pause | Teal |
| A past Monday, Tuesday, Wednesday or Thursday without a working time | 8 hours, as an assumption | Yellow |
| Today without a working time | The work that Timing.app recorded so far, in the project »Work« | Dark teal |
| Each other day without a working time | None | – |

- **Assumption:** the 8 hours hold for each such day, also for one or more days between two days with a working time.
  Enter the day in Dr. Plano, and the next update shows its real hours.
- **Today:** the work time of Timing, like in the time tracking. A gap between two work entries is no work.
- **Details:** hold the pointer over the bar. Then a second view opens next to the menu. It has one row for each of
  the 7 days, with a bar, the hours and the source of the day. Below the rows, it names the missing hours, and the
  time of the data is its last line.
- **Goal reached:** the teal segments are green. The icon in the menu bar is blurred, and the app plays no sound.
- **Year:** below the bar, a second bar shows your overwork or underwork of the year, with its hours behind it, for
  example »−20.7 h«. A line in the center is zero. Underwork goes from the line to the left, in orange. Overwork goes
  to the right, in green. A half of the bar is 30 hours. It is the ledger of your work rule in Dr. Plano, as in the work rule tracker, from 1 January to now.
  The app uses the rule with the shortest period that keeps a ledger, for example the target hours of the week.
  The text shows the ledger before the period that runs, because the full target of that period counts from its
  start. In the second view, labels below its bar name the side of the underwork, zero and the side of the
  overwork.
  The app adds the work of the 7 days that Dr. Plano does not have yet: the 8 hours of each assumption, and the work
  of today from Timing. So a day that you did not enter yet does not look like underwork. The second view names these hours. The same request gives the working
  times and the ledger. If Dr. Plano has no such rule for you, the text is not there.
- **Login:** enter your email of Dr. Plano in »Setup …« › »Work Goal«. The app never asks for your password. The tab
  shows a `security` command with a copy button. Run it in the Terminal. macOS then asks for the password and stores
  it in your login keychain, and the app reads it from there, see »Keychain« below. Without an email, the first
  line of the menu is the item »Work Goal – Set Up Dr. Plano …«. The email goes into the settings file.
- **Requests:** the app asks the backend of Dr. Plano at most once per hour, also after a restart of the app. If
  less than 8 hours are missing to the goal, it asks every 15 minutes. If less than 2 hours are missing, it also asks
  each time you open the menu. If the goal is reached, it asks once per hour again. After a failure, it waits 1 hour. A click on the arrow
  behind the bars asks now. It
  reads the working times of the page »Auswertung« with GET requests and changes nothing. After a failure, the bar
  keeps the older data and shows an orange warning sign, and the second view names the reason.
- **API version:** the backend only answers a request with its exact API version. The app reads the version from the
  branch `origin/master` of the project folder `~/S/plano`, with `git show`. When the backend refuses the version, the
  app runs `git fetch origin master` and tries one more time.

## Keychain

The app can read each secret from the login keychain of macOS. It never writes to the keychain: you add each item
in the Terminal, so the app never sees a secret that you type. It uses the program `/usr/bin/security` for this,
because each build of the app has a new signature, and the keychain would ask for your Mac password after each build.
Each other program of your user can read these items in the same way. But the secret is in no file of your dotfiles
and in no variable of each process.

- **Dr. Plano:** the item `Claude Code Pulse – Dr. Plano`, with your email as the account. The setup window shows the
  command that adds it.
- **Tokens:** for `BITBUCKET_API_TOKEN`, `JIRA_API_TOKEN`, `SLACK_USER_TOKEN` and `SENTRY_AUTH_TOKEN`, the app first
  looks for an item of the keychain. Only without it, the app reads the variable of the login shell. Add an item with
  this command, which asks for the token:

  ```sh
  security add-generic-password -U -T /usr/bin/security -a "$USER" -s "Claude Code Pulse – SLACK_USER_TOKEN" -w
  ```

  Then remove the variable from the file of your login shell, if no other tool needs it.

## Usage of your accounts

Below the card of the Slack response time, a card shows the limits of your Claude accounts. The card shows only the
account that the VS Code sessions use. With more accounts, its last line is a gray hint, for example »2 more ›«. Hold
the pointer over the card. Then the full list with all accounts opens next to the menu, as for the session card. If no
account has the login of VS Code, the card shows all accounts. A click on a row of the card opens the usage page of
claude.ai, `https://claude.ai/new#settings/usage`. The page shows the account that the browser is logged in to.

Each account has one line with its name
and the reset time, and below it one bar. The upper half of the bar shows the weekly limit. Below it, a thin part
shows the Fable limit. Only an account with a limit of 5 hours has a second thin part for it, in blue. From 80 % on,
a part is red. Hover over the bar to see the percentages, and the time until the reset of the 5 hours. Hover over the name to see the full
email.
A »VS Code« tag marks the account that the VS Code sessions use. In the full list, that account comes first. The other
accounts follow by their reset time, the soonest first.

- **Keyboard:** while a limit of the VS Code account is almost used, the key rows of the NuPhy keyboard show a steady red. At 95 %, the bottom row is red, from Ctrl to the right arrow key. Each further percent adds the row above it:
  the Shift row at 96 %, the Caps Lock row at 97 % and the Tab row at 98 %. The number row follows at 99 %, and the top row at 100 %. The red shows above all other lights but the red ring. Turn it off with »Usage on the Key Rows« in the tab
  »Outputs« of the setup window. The light follows the last update of the data, see »When« below.
- **Accounts:** each folder `~/.claude-*` with a `.claude.json` in it. Each account has its own folder,
  `~/.claude-<email>`. The default folder `~/.claude` holds the login of VS Code. It only decides which account gets
  the »VS Code« tag. It is on the list only while no other folder has its account. Then »Add Folder …« in the Accounts
  tab gives the account its own folder.
- **Add an account:** click »Accounts …« in the card, type the email of the account, then click »Add Account …«. The
  app creates the folder `~/.claude-<email>` and runs `claude auth login` for it, which opens the login page of Claude.
  If you log in with another email, the app logs out of the new folder and deletes it. If another folder has the
  same account, the app removes that folder, as »Remove an account« tells. An account without a login gets »Log In«.
- **Rename a folder:** a folder that the app created with another name, for example `~/.claude-account-1`, gets
  »Rename Folder …«. Claude Code keeps a login under the path of its folder. Thus the app creates `~/.claude-<email>`,
  starts a new login for it, and then removes the old folder.
- **Remove an account:** the minus button in the Accounts tab. For a folder that the app created, the app logs out and
  deletes the folder. Any other folder, for example `~/.claude`, only leaves the list.
- **How:** the app runs `claude -p` with a prompt of one token for each account, and reads the limits from its
  output. The run uses Fable, because only a Fable request gets the Fable limit. Without Fable, it uses Haiku. The
  app never reads a login token. The run skips all hooks, so it does not show as a session.
- **When:** the app updates the data once at its start. A click on the arrow in the card updates it too. If you open
  the menu and the data is older than 10 minutes, the app updates it.
- **Cost:** each update uses less than 1000 tokens of Fable, so a little of the Fable limit.
- **Remove:** delete `Sources/AccountUsage.swift`, `Sources/AccountUsageCard.swift`, `Sources/AccountsView.swift`
  and `Tests/AccountUsageTests.swift`. Then remove `addUsageCard(to:)` in `Sources/StatusMenu.swift` and the tab
  `SetupTab.accounts` in `Sources/HookSetup.swift`.

## Slack replies

At the top of the menu, the »Slack« card lists the conversations that wait for your reply. It looks like the session
card. The card shows at most 3 conversations, the alarms first, and the merges, the channel posts and the reactions last. With more conversations, its last
line is a gray fold row with a chevron, for example »7 more ⌄«. A click on the fold row shows all conversations
in their order, as for the session card.

Each item names the person,
the place and the age of the newest message. Below it, the item shows the start of that message. Hover over the item
to see all messages since your last one. A click on the item opens the newest message in the Slack app. Without the
Slack app, the click opens the message in the browser. The menu stays open after the click. The click also silences the conversation for 3 minutes, like a
click on the row of a session. A click on a merge, a channel post or a reaction of a colleague silences nothing. The icon of an item is a filled orange bubble. While the conversation is silent, the icon is a
dark outline.

- **Stays until »Done«:** an item stays in the list until you click »Done«. A reply, a reaction or a read in Slack
  does not remove it, and its age does not either. The rules below only decide which messages come into the list. The
  list stays after a restart of the app. A filter removes the items that it hides, see »Filters«.
- **Waits for you:** a conversation of yours in which a person wrote after your last message. A message of a bot does not count.
- **Yours:** a DM or a group DM, a thread with a message of yours, or a message that mentions you.
- **Reaction:** an emoji reaction of yours on a message answers it, and the older messages of its conversation. This
  also holds for an unread post in a channel, also in #feueralarm and #bitbucket-merge-watch. An answered message does
  not come into the list. An item that is already in the list stays.
- **Answered:** a later message of yours in the same thread. Outside threads, a later message of yours anywhere in the DM
  counts too, and in a channel, a later message of yours outside threads.
- **No reply needed:** a message with fewer than 15 characters and no »?«, for example »ok« or »merged«.
- **Channels:** each post of another person or a bot in a channel of yours that you did not read in Slack waits. This
  includes a short message. An answer in a thread does not count. Its item comes last, with a gray »#« as its icon.
  Like a merge, it has no light, no sound and no place in the bubble. A post that mentions you reminds you as usual.
  The app reads the 500 newest messages of all channels, so an older unread post can be missing.
- **Filters:** the »Slack« tab in the setup window sets which unread channel messages show. When the tab opens,
  it reads your channels from Slack. A DM, a thread of yours and a mention of you always wait.
  - **Channels:** each channel has a mode. »All Posts« is the default. »Only Mentions« keeps the posts that mention
    you, @here, @channel or @everyone. »Off« hides all unread messages of the channel, also in #feueralarm and
    #bitbucket-merge-watch. »Add Filter« opens a field for a text to block in this channel only. A channel
    can have more than one text. The rules of »Blocked Texts« apply.
  - **Hide Posts of Bots and Apps:** hides the posts of bots and apps. An alarm and a merge stay.
  - **Blocked Texts:** a post or a merge that contains one of the texts does not show. The case does not count. An
    alarm stays.
- **#feueralarm:** each unread message in #feueralarm is an alarm. It waits like a message in #general, and it is as
  important as an important session. Its item comes first, with a red bubble with an exclamation mark. The red lights
  stay on, and the sound of an important session plays every 15 s. A click on the item turns them off for 3 minutes. When you click »Done«,
  they end. The channels are `alarmChannels` in `Sources/SlackReplies.swift`.
- **#bitbucket-merge-watch:** each unread message in #bitbucket-merge-watch is a merge. A post of yours in this channel
  does not read the merges before it: Slack moves its read mark to your post, but the app keeps the mark from before.
  After you read a later post of another person in Slack, no older merge comes into the list. Its item comes last, with gray
  merge arrows as its icon. The item names the merge, for example »@Mui merged pull request #12«, and below it the
  title and the branches of the pull request. A merge is only in the list: it has no light, no sound and no place in the
  bubble. You can silence it like each other item, see »Silence«. Each merge has its own silence, so a new merge
  shows in the card while an older one is silent. When you click »Done«, the item goes. The channels are
  `mergeChannels` in `Sources/SlackReplies.swift`.
- **Reaction of a colleague:** a reaction of another person on a message of yours is an item too, for example
  »Mui · #dev · 5m«. Below it, the item shows your message. Its icon is the emoji of the reaction, for example 👍.
  More emojis come after the name. An emoji of your workspace has no picture in the app: it stays a name after the
  person, and without a real emoji the icon is a gray face. The item is only in the list,
  like a merge: it has no light, no sound and no place in the bubble. You can silence it too. A new reaction on the
  same message ends the silence. A removed reaction does not. The app reads the reactions of your
  20 newest messages with a reaction. Slack names no time for a reaction, so the age counts from the update that saw
  it first. The first update shows no reactions, because all of them are old. An emoji of your workspace shows as
  its name, for example »:party-parrot:«. Without the scope `reactions:read`, the list has no reactions.
- **Done:** the button on the right removes the item, and the menu stays open. If another person
  writes a new message in the conversation, the item comes back.
- **Failure:** an orange line with a warning sign names the reason of a failed search in Slack. The line is in the card, below the conversations. Its
  tooltip has the full text.
- **Silence:** the card hides a silent conversation behind its fold row »N more ⌄«. A conversation whose silence ends in less than 3 minutes stays on the card. A card with only silent conversations says »✓ Inbox empty«. A silent conversation plays no sound and does not count in the bubble. Its item has pale texts and shows a bell with a line
  through it and the time until the silence ends. A right-click or a ⌃-click on an item opens the same submenu as the
  row of a session. While the pointer is on an item, the item shows the bell, and a click on the bell opens the submenu
  too. The items of the submenu silence only this conversation: for 3, 15 or 30 minutes, or for 1 hour. Other items silence it until the next 09:00, until 09:00 on the next Monday, or until a new message comes. For a silent conversation, the submenu also names the end and has »End Silence«. A new message of
  another person in the conversation ends each silence. A silence stays after a restart of the app. A merge, a channel
  post and a reaction of a colleague have the same bell and the same submenu. They play no sound and do not count in the bubble,
  so their silence only hides them behind the fold row.
- **Keys:** the arrow keys stop at each item. ← and → move the focus ring between the item and »Done«, and Return
  presses the one with the ring. The arrow keys also stop at the fold row, and Return on it shows or hides the
  other conversations.
- **When:** at the start of the app, every 5 minutes and after a wake. If the list is older than 1 minute, an open of
  the menu also updates it. The app searches the messages of the last 7 days.
- **Reminder:** while a conversation waits, the app reminds you in three ways. You set them in the »Slack« section of
  the »Outputs« tab in the setup window. The reminder stays on until you click »Done«.
  - **Lights:** an orange mark on the keyboard and the blink(1). It uses the areas of »Waiting« until you choose
    other ones. A silent conversation does not light it.
  - **Sound:** a sound every 15 seconds, like the one of an important session. It is »Soft Knock« until you choose another one or »Off«. An
    important session that waits plays its own sound instead. The sound follows the »Sound« setting, silent mode and
    the Focus of macOS. If each waiting conversation is silent, no sound plays.
  - **Bubble:** the orange bubble of the menu bar counts the waiting conversations too, but not the silent
    ones. A Slack conversation does not let the bubble ring.

The app uses the token of DiDi, see below. Without `SLACK_USER_TOKEN`, the menu has no Slack card.

## Slack response time

Below the session card, a card shows how long persons wait for you in Slack. The usage card is below it, see
»Usage of your accounts«. It is a chart with one column for each
week. The height of a column is the average wait of the week. The header
names the average of the waits of the last 14 days, for example »avg 42 min«. Hover over it to see the averages of the last 14 days, the last month and the last 3 months. Each average has the number of its waits. Below each column is its calendar week, for example »KW50«. Hover over a column to see
its week, its average, its longest wait and the number of your responses. A week without a response has a gray dot. While the pointer is on the card, each column shows how good its average is: green up to 1 hour, yellow above 1 hour, red above 2 hours. Without `SLACK_USER_TOKEN`, the menu has no such card.

- **Wait:** the time from a message of a person to your response. The same messages count as in the Slack card, see
  »Yours«, »Answered« and »No reply needed« above. A message of a bot does not count.
- **Response:** your reply or your emoji reaction. The earlier one counts.
- **One wait:** several messages before one response are one wait. It starts with the oldest of them.
- **Core hours:** only the time from 10:30 to 17:00 of Monday to Friday counts. A message at 22:00 with a reply at
  10:45 on the next workday is a wait of 15 minutes. A wait belongs to the week of its first core minute, so a message
  of Friday evening belongs to the next week. A wait without core time does not count, for example a chat in the
  evening. The hours are `coreStartMinute` and `coreEndMinute` in `Sources/SlackResponseTime.swift`.
- **Time of a reaction:** Slack names no time for a reaction. So the app uses the time of the update that sees the
  reaction first. This time is usually at most 5 minutes late. After a failed update or a short sleep of the Mac, it
  can be up to 10 core minutes late. If the app did not read Slack for more than 10 core minutes before that update,
  the reaction has no time. Then its wait counts only with a reply of yours that came before the reaction for sure. This also
  holds for the first update.
- **Done:** a message that you remove with »Done« starts no wait.
- **Not in the chart:** a message without a response, an unread message of #general that does not mention you, and
  the channels of the alarms and the merges.
- **Weeks:** the chart shows all weeks from your first recorded wait to this week. While a column is wide enough,
  it has its calendar week below it, for example »KW50«. In the narrowest menu, this is up to 6 weeks. With more
  weeks, »KW« is one time at the left, and each column has only the number. With more than 14 weeks in the narrowest
  menu, only each second or later week has its number, counted from this week. A wider menu has room for more
  labels. The numbers are the ISO weeks, as in a German calendar.
- **Weeks or months:** left of the average, the header names what a column is: »weeks« or »months«. Click the text to
  change it. The app keeps your choice. Without a choice, each column is a week, and with more than 55 weeks a month.
  The chart shows the newest 55 weeks or months. The labels name the months, and the year in place of January.
- **Colleagues:** the last line of the card is the hint »Colleagues ›«. Hold the pointer over the card. Then a second
  view opens next to the menu, with the same card for Masoud, for Milad and for Mui. The names are `names` in
  `Sources/SlackColleagues.swift`: each one is a word of the display name or of the full name of an active person in
  Slack. The rules are the same as for your waits, with two limits. Your Slack token reads only the conversations
  that you can read, so a DM of a colleague with another person does not count. Slack names the reactions only for
  you, so only a reply of a colleague ends a wait. For this reason, do not compare the numbers of a colleague with
  your numbers.
- **Read of the colleagues:** no separate process reads the data. The app reads it while it runs, after an update of
  the Slack card without a failure, and only when the start of your own history is complete. A read gets the last 7
  days. For a colleague without a full history, it then reads the last 730 days in parts of 61 days, the newest
  first. This takes a long time, because the app waits 12 seconds before each request. The app keeps the time down to
  which the history is complete, so a later read goes on from there, also after a start of the app. The next read
  starts at the earliest one hour after the end of the last one. While the history is not complete, the header of the
  card names the state in place of the average, for example »Reads history 122/730 d …«, »No Slack update« or »Read
  failed«. Its tooltip names the reason. Each colleague has a file, for example `slack-response-times-mui.json`, in
  the folder of your history. The log has each step:
  `log show --last 1h --predicate 'category == "SlackColleagues"'`.
- **Scale:** the y axis names minutes and hours. Above 6 hours it names core days: »1 d« is 6.5 hours. A column that
  is much higher than the other columns is cut, with a small gap near its top. Its tooltip names the real time.
- **History:** each update reads only the last 7 days of Slack. So the app keeps each wait in
  `~/Library/Application Support/local.claude-code-notifier.app/slack-response-times.json`. It never removes a wait
  that started more than 7 days ago. A newer wait follows what Slack shows now. For example, it goes away after you remove your reaction. If the app cannot read the file, it renames the file to `slack-response-times.broken.json`
  and starts a new one.
- **Start of the history:** a new history starts with the waits of the last 730 days, which are 24 months. The app
  reads them from Slack one time, after its first update, in 12 parts with the newest first. The chart shows the
  time of a part after the app read that part. The read is slow, about 8 pages of 100 messages in a minute. Slack allows only about 20 searches in a minute, and the updates of the Slack card need some of them. With many messages,
  it takes 30 minutes or more. A history with a shorter start gets the 730 days too. If the read fails, the app
  tries again after an hour. A reaction from before the first update has no time, so in these months mostly your
  replies end a wait. The app keeps your »Done« marks for 730 days. Without its mark, a message that you removed
  with »Done« can still start a wait in these months. The read removes each stored wait of more than 7 days, because
  no rule gives such a wait. To start again, quit the app and delete the file. The app then reads the 730 days
  again.
- **Limits:** a holiday and a vacation day count as a workday. A message that is older than 7 days at the time of your response gives no wait. If newer messages wait for the same response, the wait starts with the oldest message of the last
  7 days. An answer to an old message of a past week changes the column of that week. A search of Slack can have more than 500 messages in 7 days. Then the app records only the waits of the days that it read in full.
- **Remove:** delete `Sources/SlackResponseTime.swift`, `Sources/SlackResponseCard.swift`,
  `Tests/SlackResponseTimeTests.swift` and `Tests/SlackResponseCardTests.swift`. Then remove
  `responseFlyout` and `addResponseCard(to:)` in `Sources/StatusMenu.swift`. Also delete `Sources/SlackColleagues.swift` and `Tests/SlackColleaguesTests.swift`. In `Sources/SlackReplies.swift`, remove `colleagues`, `responses`,
  `responseTimes`, `places`, `history`, `historyPause`, `filling`, `fillFailed` and `doneMarks`. Also remove `record(_:me:now:since:complete:)`, `waitRules`, `keep(_:)`, `times(of:known:calendar:)` and
  `fillHistory(_:me:now:)`. Remove the tests of all of them in `Tests/SlackRepliesTests.swift`. Only they use the parameters `pages`,
  `pause` and `withChannels` and the result `complete` of `SlackReplies.search`, and `pause` with `searchRetries` in
  `Sources/Slack.swift`.

## DiDi

The app writes the DiDi file into the same folder: the summary of the current sprint. A sprint starts on Tuesday at 11:00.
Each time of the schedule starts a new file, with the ISO calendar week of that time in its name, for example
`didi-2026-KW48.md`. A run before the next time of the schedule writes the same file again. The files of the past weeks stay.
The file has three sections:

- **Merges:** each PR that you wrote and that was merged in the sprint. The title line starts with the emoji of its
  kind: ✨ feature, 👌 improvement, 🐛 bugfix, ⚡️ performance, 🧹 maintenance, 🧪 tests, 📝 docs. Then it has the
  links of the PR and the ticket, as in the morning overview. Then it has a title for colleagues who are not
  developers. Claude writes this title in plain words. Without it, the line has the title of the PR. Up to 3
  highlights from the description and the review comments are its sub-items. The Jira site of the ticket link comes from the morning overview.
- **Slack:** up to 10 special things from the Slack messages of the sprint, in channels and in DMs. Each one links to
  its message.
- **Notes:** your own text. Each run keeps it. In a file that the app did not write, all text below the title counts as
  notes.

- **When:** the first start, wake or unlock on a Tuesday from 6:00 on. A run before 11:00 covers the full sprint of the
  last week. The menu has the row »DiDi«. It works like the row »Morning Overview«: it shows a run, a failure and the
  purple dot, and its submenu has the items »Update Now« and »Open«, one below the other. »Update Now« covers the
  current sprint until now.
- **Backup:** before each write, the app copies the old file to
  `~/Library/Application Support/local.claude-code-notifier.app/didi/`, one file for each sprint.
- **Safety:** the app fetches all data with GET requests. Claude gets no tool and no MCP server, runs in an empty
  folder, and only answers in a fixed JSON shape. The app writes each line of the file itself. It refuses an answer
  that names a PR that is not in the data. It leaves out a Slack point with a message that is not in the data, and
  the file names the number of these points.

The prompt is `Resources/didi-prompt.md`. For Slack, the login shell must set `SLACK_USER_TOKEN`. Without it, the
update fails and does not change the file. To get the token:

1. On api.slack.com/apps, create an app »From scratch« in your workspace.
2. Add the User Token Scopes `search:read`, `users:read`, `channels:read`, `groups:read`, `im:read`, `mpim:read` and `reactions:read`.
3. Install the app in the workspace. A workspace admin can have to approve it.
4. Put `export SLACK_USER_TOKEN=xoxp-…` into the file with the `BITBUCKET_API_*` variables, for example `~/.zprofile`
   or `~/.zshenv`. The app reads the login shell, which does not read `~/.zshrc`.

## Setup

1. Move `build/Claude Code Pulse.app` to `/Applications` or `~/Applications`.
2. Open the app, and allow notifications.
3. Follow the setup window. It shows the hook block to add to `~/.claude/settings.json`, with a copy button. The app
   never changes this file.
4. Restart the open Claude Code sessions. Claude Code reads the hooks only at the start of a session.
5. Optional: select »Launch at Login« in the menu.
6. Optional: run `npm run install-extension`, and reload VS Code. The extension in `vscode-extension/` tells the app
   which Claude tab you look at. The app then closes the notifications of that session, and sends none for it while
   the tab stays in front. This only works for a Claude tab in the editor area, not for Claude in the sidebar.
   The extension also tells the app which VS Code windows are open. A click on a row in the card then opens the chat
   in the window of the session. Without the extension, VS Code opens the folder of the session, and it can open a
   new window for it.

If the wave shows a gap later, select »… – Open Setup …« with the warning sign at the top of the menu. The app honors `CLAUDE_CONFIG_DIR`.

## How it works

Claude Code hooks send each event with `curl` to `http://127.0.0.1:47823/event`. If the app does not run, the hook
fails silently after at most 1 s.

| Hook | State |
|---|---|
| `SessionStart` | your turn, no notification. The last activity stays the time of the last prompt or answer. |
| `UserPromptSubmit`, `PostToolUse` | working |
| `PreToolUse` for `AskUserQuestion\|ExitPlanMode` | asks you |
| `Notification` | asks you, one notification for each question or plan |
| `Stop`, `StopFailure` | your turn |
| `SubagentStart`, `SubagentStop` | working, and the count of subagents in the row |
| `SessionEnd` | removed from the card, no notification |

Every 3 s, the app also reads these sources:

- **Transcripts:** the marker `[Request interrupted by user]` sets the session to »your turn«. Claude Code runs no
  hook for an interrupt.
- **`~/.claude/sessions`:** the app adds sessions that started before the app, and follows a newer status.
- **VS Code database:** the app reads `hiddenSessionIds` read-only, and removes archived sessions from the card.
- **Child processes:** a session with a running background shell command counts as working.

A session with a subagent that runs after the turn also counts as working. The menu bar counts each session once,
also with more subagents.

The app accepts only requests on the loopback interface with the header `X-Claude-Hook`. It refuses requests from
web pages.

## Files on your Mac

- `~/Library/Preferences/local.claude-code-notifier.app.plist` holds the settings that differ from the default.
- macOS keeps the notification permission, the login item and an empty Metal cache folder.
- The login keychain holds the password of Dr. Plano, and the tokens that you added, see »Keychain«. The settings
  file holds the email, your working times of the last 7 days and your user ID of Dr. Plano.
- The app writes no logs and no caches. Its only files are the morning overviews and `stats.md` in the folder of the setting, and DiDi in the project folder.
- `~/Library/Application Support/local.claude-code-notifier.app/slack-response-times.json` holds the waits of the
  Slack response time, see above. The settings file holds the times of your Slack reactions of the last 7 days, in
  `seenOwnSlackReactions`, `ownSlackReactionsAfter` and `ownSlackReactionsRead`. It also holds the messages that you
  removed with »Done« in the last 730 days, in `slackResponseDoneMarks`. The days that the start of the history read are in `slackResponseHistoryFilled`.
- `~/Library/Application Support/local.claude-code-notifier.app/morning-overview/` holds the last overview that the app
  wrote. It also holds these files of the last run. `pull-request-heads.json` has the newest commit of each open PR,
  and `pull-request-states.json` has the state of each open PR. `outdated-files.json` has the outdated plans and
  reports, and the names of all plans and reports. `named-states.json` has the state of each branch, worktree, session
  and ticket, and of the memory. `last-run.json` and `last-run-input.json` hold the
  command and the input of the Claude run, without tokens. The same files of DiDi are in the folder `didi`.
- `python3 scripts/replay-last-run.py default medium low` runs the last Claude run again with each effort level, at
  the same time. It writes each answer and a table with the time into the folder `replay`, and never the overview.
  Each replay uses the usage of your Claude plan.

To remove the app, delete it. Then delete the settings file with `rm`. Do not use `defaults delete`, because it
leaves an empty file.

## Build

```bash
npm run start
```

This command builds the app with `build.sh` and restarts it. The build needs only the Xcode Command Line Tools. It
runs the unit tests first. If a test fails, the build stops. The build files stay in `build/` and `.build/`. To use an SDK
other than macOS 26, set `SDK=<path>`.

## Limits

- Every user account on the Mac can reach port 47823. Another account can send fake events or, while the app does
  not run, read your hook data. On a Mac with one user, this is not a problem.
- A click on a notification brings VS Code to the front, but not always the window of the session.
- Claude Code sends the permission `Notification` only after 6 s. If you answer faster, you get no notification.
- The project folder of the morning overview is always `~/S/plano`. Only Bitbucket gives PR data.
- `build.sh` signs each build ad hoc, so each build has a new code signature. A network filter such as Little Snitch
  can block a new build until you allow it again. Then the morning overview fails with a network error.
