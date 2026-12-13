# Getting started with FocusFlow

FocusFlow helps you start the work that matters to you, one short block at a time. It lives in your menu bar and around your MacBook's notch.

This guide takes about five minutes to read. Setting the app up takes three questions.

---

## 1. Install it

You need macOS 26 (Tahoe) or later.

Pick one way:

- **Homebrew:** run these two commands.

  ```bash
  brew tap goyal-chintan/focusflow
  ```

  ```bash
  brew install --cask focusflow
  ```

- **Download:** get the latest `.dmg` from [Releases](https://github.com/goyal-chintan/focus-flow/releases/latest). Drag FocusFlow into Applications. The first time, right-click the app and choose **Open**.
- **From source:** see [Option 3 in the README](../README.md#option-3--build-from-source).

FocusFlow has no Dock icon. Look for its icon in the menu bar at the top of the screen.

---

## 2. Meet your coach

The first time you open FocusFlow, your coach introduces itself, full screen. FocusFlow is a coach for your goals: it learns when you work best, shows up at the right moment with one small step, and keeps track of your goal for you. Setting it up takes about a minute:

| Screen | The coach asks | Why |
|---|---|---|
| **Your direction** | "What do you want to make happen in the next few months?" Tap a goal, such as "Land a better job", or type your own. Add why it matters, if you like. | It becomes your #1. On hard days, the coach reminds you of your why. |
| **Your measure** | "How will we know it's working?" Something to count, how many and by when, plus the very first step. "Decide later" skips the number. | The coach tracks the number and turns it into a small step each day. |
| **Your rhythm** | "When are you at your best?" The times you are usually free, and time a day. | The coach speaks up only in these times, at most 3 times a day. |
| **Your coach** | "How should I talk to you?" Gentle, Data or Challenger. You see its plan for you. | You pick the voice that gets you moving. |

The last button depends on the time:

- **In one of your times:** press **Start now** to start on your first step.
- **Otherwise:** press **Done**. The coach plans to show up at the start of your next time.

You can press **Skip** at any time. Nothing is saved until the last screen.

**To see it again:** open Settings (⌘,) → **General** → **Getting started** → **Show Tour**. Your answers are filled in.

---|---|---|
| **What do you want more time for?** | Name the thing, for example "Interview prep", or tap a suggestion. Optionally add one line on why it matters. | It becomes your #1. The coach quotes your why back to you on hard days. |
| **When can you work on it?** | Pick the times you are usually free, for example "Late night 22:00–00:00", and how much time a day. | These times guide routine start prompts. Drift reminders and check-ins are separate. |
| **What's the first step?** | Type one small, concrete step, for example "Solve 2 easy problems". You can also track a number toward a date, for example "60 problems in 1 month". Both are optional. | When the coach asks you to start, it names this step. |
| **Here's your plan** | Check the plan and choose how the coach talks to you: Gentle, Data or Challenger. | You see what the coach will say, in your words. |

The last button depends on the time:

- **In one of your times:** press **Start now** to start a block on your step.
- **Otherwise:** press **Done**. FocusFlow plans a block at the start of your next time and shows up then.

You can press **Skip** at any time. Nothing is saved until the last screen.

**To see the tour again:** open Settings (⌘,) → **General** → **Getting started** → **Show Tour**. Your answers are filled in.

---|---|---|
| **Welcome** | Read three lines. | You learn what the app does. |
| **What matters most** | Name your #1 thing, for example "Interview prep". Choose its kind and how much time a day you want for it. | Everything else in the app points at your #1. |
| **One result** | Say what you will count, how many, and by when. For example "60 practice problems in 1 month". You can skip this. | The app turns it into one small step a day. |
| **Your coach** | Choose Gentle, Data or Challenger. You see what each one would say to you. | You pick the tone that gets you moving. |
| **First block** | Turn the notch display on or off. Then press **Start 5 minutes**. | Starting is the habit. Five minutes is enough. |

You can press **Skip** at any time. Nothing is saved until the last step.

**To see the tour again:** open Settings (⌘,) → **General** → **Getting started** → **Show Tour**.

---

## 3. Set up your projects and goals

### Add a project

A project is anything you want time for, for example "Interview prep", "Office" or "Side project".

1. Open the main window: click the menu bar icon, then the chart button at the top.
2. In the sidebar, click **+** beside **Projects**.
3. Fill in the cards, top to bottom:

| Card | What to enter |
|---|---|
| Name, icon, color | A short name you will recognise in the menu bar. |
| What kind of work is it? | **Personal** or **Learning** counts as your own work. **Work** is your job. The honest split keeps them apart. |
| Priority | **#1** is where most of your focus should go. The coach starts there. When you take a rank, the others move down one. |
| Why it matters | One line. It shows on the project, so hard days have a reason. |
| Daily time target | How much focus this project should get on a normal day, for example 2h. Turn on **Weekdays only** for office work. |
| Goal (new projects only) | Optional. You can also add goals later in the Goals tab. |
| Focus protection | Optional. Which apps and sites to block, and how strict the coach is during blocks. |

4. Click **Save**.

Every project is listed in the sidebar under **Projects**, with its time this week. To change one, select it and click **Edit**. To rank projects, give each one a priority. Its daily target adds to your daily goal (Goals → Daily goal).

### Add a goal

A goal has a deadline and one or more **key results**: things you can count. For example "Interview-ready by 28 Nov" with "60 LeetCode questions" and "10 SQL sets".

1. In the main window, click **Goals**, then **New goal**.
2. Pick the project, the deadline, and the key results with their targets.
3. Click **Save**.

The goal card then shows your pace: **ahead**, **on pace** or **behind**, and how many a day you need. To log progress, click **+1** on the key result, or tick a task linked to it (see below).

---

## 4. Every day

### Plan the day

Open **Today** in the main window. Under **Today's tasks**, write the 3–5 things that would make today a good day. Keep each one small: "2 LeetCode questions" beats "prep".

- **Link a task to a goal.** Pick it in the **Goal** menu next to the field. Ticking the task then adds to that key result.
- **Add what your goals need.** The chips under **From your goals** are the steps that keep your goals on pace, for example "+ 3 LeetCode questions". Click one to add it as a linked task.

Tasks come in two kinds, and each row says which:

| You see | It means | When you click it |
|---|---|---|
| ○ a plain circle | A one-off task | It is done (✓). If it is linked to a goal, it adds 1 to the goal. |
| ⊕ a ring with a plus, and "1 of 3" | A counted task, for example "LeetCode questions, 3 today" | It adds 1 to the goal and the ring fills. The task is done when you reach today's number. |

After every click, a green line says exactly what was logged, for example "+1 LeetCode · today 2 of 3 · goal 15 of 60". Click **Undo** on it if you clicked by mistake. You can also right-click a counted task and choose **Take back 1**.
- **Unfinished yesterday?** Click **Bring them over**. Yesterday's list stays as it was, so its count stays honest.
- **Right-click a task** to move it to the top or to tomorrow, or to delete it.

You see "2 of 5 done" on Today, in the menu bar panel and on the notch.

**What the ring tracks.** The ring on the menu bar panel and the notch shows your ★ #1 project (the project ranked first) against your daily goal, for example "★ Learning · 50m of 2h30". Time on other projects, such as Office, does not fill it. It shows on its own line instead ("26m on other projects today"). Without a #1 project, the ring counts your own work, or every block.

**Tasks and today's lever.** Once a goal has a task for today, that task is today's commitment. The lever shows the task's counter, and it disappears when the task is done.

### Start a block

A block is a short, timed stretch of focus. Start with 5, 15 or 25 minutes. The size the coach suggests is already selected. Longer blocks are fine once you're moving.

You can start a block from three places:

- **The menu bar icon:** click a task's name to make it the block's goal (it gets a **Next block** tag), choose a size, and press **Start**. Clicking the circle in front of a task ticks it, which is not the same thing.
- **The notch:** move the pointer over the black area around the notch. Click **5**, **15** or **25 min**. The block starts on your next task.
- **Anywhere:** press **⌃⌥Space** (Control + Option + Space). It starts a short block on your next task. With nothing planned, it starts a short block whose job is to find the next step.

### While a block runs

- The notch shows a ring and the time left.
- Move the pointer over the notch to pause, add 5 minutes, or **Finish**.
- Tick the block's task there when it's done, or click ⊕ to add 1 to a counted task. If the project has a goal, **+1** logs one more item.

### When the coach speaks

The coach can offer a small card when you're at your Mac and not already in a block. After 8 distracting minutes in 15, a reminder can repeat every 10 minutes, even outside your usual windows or after the routine prompt limit. It never takes over the screen or redirects a tab.

**Settings → Coach → Help me start** turns these idle reminders on or off. Quiet hours take priority over learned habits. **Not now** pauses reminders for the chosen time. **Done for today** and **Really done** put the coach off duty until the next 05:00 local time, even across midnight or a restart. Quiet hours still apply afterward. Starting another block resumes coaching. If you choose a **Back at…** time instead, the coach waits until then.

An optional **Evening plan** in the popover tracks only blocks you explicitly commit to. Leaving it unanswered does nothing. This is separate from blocking profiles you choose for focus blocks.

- Click **5**, **15** or **25 min** to start. The card says which task the block is for.
- Click **Not now, because…** and pick a reason. The coach uses your answer:

| Your reason | What the coach does next |
|---|---|
| Busy with work | It stays quiet for an hour. |
| Too tired | It stays quiet for an hour. In the evening, it waits until tomorrow. |
| It feels too big | It offers a 5-minute block instead. |
| I don't know the next step | It offers a 5-minute block to find the next step. |

The coach learns which moments and which sizes work for you. It gets better after a week or two of use.

### When a block ends: log it

A small window opens. It logs the block against your plan, top to bottom:

1. **Did you finish it?** If the block was for a task, click **Done** or **Not yet**. For a counted task it asks **How many did you do?** and shows − and +.
2. **Tasks:** tick anything else you finished. Type in **Add something you finished** for work you hadn't planned. Type in **Next step** to add a task for later.
3. **Goal:** the key-result bars move as you tick. **+1** logs progress that isn't a task.
4. **What did this block produce?** Shipped, Moved it forward, or Busywork. The coach learns from this.

Then take the break you earned, start the next block, or click **Done for today**. Everything saves as you click. Blocks shorter than one minute are not saved.

---

## 5. See the truth

- **Today:** your own work against your daily goal, and where the day went: for example "6h tracked · 1h on your #1 · 15% own work". When a project is marked Work, the daily goal counts only your own work. Under **Distractions today**, click **Distraction** or **It's work** on each app or site.
- **Goals:** the daily goal (what it counts, shown beside the number, and its size: the sum of your projects' daily targets, or a fixed number), each goal's pace, and how many a day you need.
- **Insights:** four questions for 7 days, 30 days or 8 weeks (one control at the top): When do I focus best? What derails me? Real work or busywork? Did I do what I said? The coach's suggestions wait under **What derails me?**.
- **Settings → Coach → How the coach is doing:** how often a prompt led to a start, compared with no prompt.
- **History:** the days you showed up.

---

## 6. Where things are

| I want to… | Go to |
|---|---|
| Plan today's tasks | Main window → Today → Today's tasks |
| Start a block fast | ⌃⌥Space from anywhere, ⌘↩ in the menu bar panel, or the notch |
| Add or rank projects | Main window → sidebar → Projects → + |
| Add a goal | Main window → Goals → New goal |
| Log goal progress | +1 on the goal, or tick a linked task |
| Change the coach's tone | Settings → Coach → Style |
| Stop the coach asking | Settings → Coach → Help me start |
| Set quiet hours | Settings → Coach → Limits |
| Hide the notch display | Settings → General → Menu bar & notch |
| Set my daily goal | Main window → Goals → Daily goal |
| See the tour again | Settings → General → Getting started → Show Tour |
| Check permissions, Calendar and Reminders | Settings → Permissions & Sync |
| Mark an app as a distraction or as work | Today or Insights → Distraction / It's work; rules in Settings → Distractions |

---

## 7. Privacy

Everything stays on your Mac. There is no account and no cloud. Your data is in `~/Library/Application Support/FocusFlow/`.

Some features ask for macOS permissions, for example Calendar or browser Automation. Each one is optional. The [README](../README.md#permissions) says why each one is needed.

---

## 8. Common questions

**The coach never speaks.**
Check **Settings → Coach → Starting and Limits**, including **Help me start**, **On-screen prompts** and quiet hours. Idle reminders wait while you're away, already in a block, sharing privately, snoozed or off duty. Calendar availability and the routine prompt limit affect routine suggestions, not drift reminders.

**Where does the quote at the top come from?**
It is your line for the day. It shows on the menu bar panel, on the notch and at the top of Today. It stays the same all day; click it for another. One day it is a question from Dan Koe's "How to fix your entire life in 1 day" (for example "What am I avoiding right now by doing what I'm doing?"). The next day it is a challenging line: Dan Koe, Seneca, "1% better daily", and others like them. To write your own, click **Write your own** on Today. You can add up to five lines, for example "If I don't change today, I'll be in the same place a year from now." Your anti-vision and vision on the Goals tab show there too. Your own lines take every other day.

**I don't have a notch.**
FocusFlow shows a small pill at the top center of the screen instead.

**I closed the tour by mistake.**
Open Settings → General → **Show Tour**.

**Where did weekly priorities go?**
Ranked projects, goals and today's tasks replace them. Your old priorities stay in the data, so past sessions keep their history.

**How do I start over?**
Quit FocusFlow. Move `~/Library/Application Support/FocusFlow/` to the Trash. Open FocusFlow again. Keep a copy of that folder if you might want your history back.

---

Want to help build FocusFlow? Start with the [README](../README.md#run-from-source) and the design notes in [docs/plans](plans/).
