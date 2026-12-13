# Why the coach failed its one job, and what replaces it

Audit of 9 Dec 2026. Sources: the live store and coach journal (copied read-only), every coach doc in `docs/plans` and `docs/audits`, and published research (section 5). Numbers are from the user's own data unless a citation says otherwise.

## 1. The verdict in one paragraph

The coach exists to get the user back to their goal: "How can we get someone back? That should be the primary role of the focus coach" (`plans/2026-10-17-coach-rescue-loop-design.md`). By that measure it failed. In the last 33 days it showed 271 things. Only **4 were drift rescues**. **40 of 48 block starts happened with no prompt.** Learning time fell from **12.9 h a week (2–8 Nov) to 0.4 h (8–9 Dec)**. These causes stacked:

- **Wrong objective.** It was built to avoid annoying, not to win the day.
- **Too many gates.** About 25 gates were stacked in series.
- **Wrong hours.** It was fenced into hours the user doesn't work in.
- **Blind sensing.** It went blind when the user changed browsers and never noticed.
- **A learner that never learned.** It never left warm-up.
- **Admin, not intervention.** It spent its voice on planning chores.
- **Only soft tools.** Every lever was a panel that can be ignored. The research says the levers that move behaviour are friction at the moment of temptation, and commitments made in advance.

## 2. What the data shows

### 2.1 The outcome: own work rose, then collapsed

Learning hours (the user's #1 project) per week, from completed focus sessions:

| Week from | 12 Oct | 20 Oct | 26 Oct | **2 Nov** | 9 Nov | 17 Nov | 23 Nov | 1 Dec | 8 Dec |
|---|---|---|---|---|---|---|---|---|---|
| Learning h | 1.2 | 3.9 | 8.9 | **12.9** | 7.8 | 7.2 | 6.6 | 2.3 | 0.4 |
| Blocks | 2 | 9 | 25 | **30** | 12 | 10 | 13 | 5 | 3 |

The peak (about 1.8 h a day, close to the 2–2.5 h goal) came in the two weeks after goals with deadlines, daily tasks and the start card shipped (28 Oct). The decline began the week after 6 Nov. On that one day coach v6, v7 and all five v8 phases shipped, including "calm surfaces", which took the hook, the lever and the quote off the popover. This is a correlation from one person, not proof of cause. Novelty fading and a work-heavy month fit the curve too.

### 2.2 Where the time went instead (outside blocks, `ActivityHour`)

| Week | Known pulls (X, YouTube, streaming) | Cra, tab unread | AI tools (Claude, Cursor, Antigravity) | In blocks |
|---|---|---|---|---|
| 2 Nov | 0.8 h | none | 4.6 h | 4.0 h |
| 9 Nov | 0.9 | none | 2.7 | 6.6 |
| 17 Nov | 3.8 | 1.5 | 6.9 | 6.0 |
| 23 Nov | 1.4 | 3.4 | 7.7 | 4.2 |
| 1 Dec | 1.0 | 5.2 | 5.9 | 1.9 |
| 8 Dec | 0.1 | **7.4** | 4.0 | 0.9 |

"Known pulls" falls only because the pulls moved into Cra, which the app could not read. On 9 Dec, once Cra was readable, X showed up again at once (6 min in the first hour). AI tools took 4–8 h a week outside blocks: this is the pseudo-productivity the v2 design names as "the real enemy".

### 2.3 The coach: silent when it mattered, busy with chores

Coach journal, 7 Nov – 9 Dec:

- **Silence won 1,453 times out of 1,724.**
- **Why it stayed quiet:**
  - outside your windows: 484
  - quiet hours: 334
  - daily cap: 276
  - calendar busy: 121
  - away: 104
  - screen share: 45
- **What it showed (271 items):**
  - pseudo-work check: 60
  - landing cue: 35
  - stretch nudge: 32
  - quick question: 30
  - start card: 27
  - "Back at…?": 23
  - plan tomorrow: 20
  - planned cue: 19
  - return panel: 10
  - idle prompt: 11
  - **drift rescue: 4**
- **What it got:** 48 starts. 40 on your own, 7 after a prompt, 1 from the return panel.

On-screen attempts since 12 Oct: 219 panels. 83 were ignored, 67 snoozed, 47 unseen, 9 dismissed, and **10 led to a start (4.6%)**.

**Wrong hours.** Prompts clustered at 07, 12, 14 and 18–19, the edges of the declared windows (07–09, 12–15, 18–19, 00–01). Own-work blocks since 6 Nov start mostly at **23:00–01:00 (25 of 49)**. Only 14 prompts in two months fell between 22:00 and midnight. Quiet hours begin at 00:30, inside the real working window.

**The learner never learned.** The v5 contextual bandit logged **19 decisions in 6 weeks**, against a warm-up of 15–40. It never left its fixed starting rate of 0.7. The size learner "always says 25" (v6 S7). The "Is the coach helping?" numbers needed 20+ decisions, so they never appeared.

## 3. Root causes, from the design itself

### 3.1 It optimised the wrong thing

Every version measured the prompt (seen, credited, started within 20 min), never the day: own-work minutes against the goal. Silence cost nothing in that metric, and annoyance cost a complaint. So every complaint about noise added a gate, and every complaint about silence added an exemption to a gate. The design docs show this cycle six times (03-22 → 03-25, v2 → v3, v4 → clarity fixes, audit 10-30 → v6, v8 → coach guard). **A coach that is judged only when it speaks learns to stay quiet.**

### 3.2 Gates in series multiply

About 25 independent gates had to pass at once. Among them: windows, quiet hours, daily cap with held slots, 2-h spacing, calendar, screen share, presence, sticky panel, bandit silent arm, warm-up, rescue-only-in-good-window, drift-only-when-pacing-pressure, one question a day, and calm surfaces. Even if each passes 90% of the time, 25 of them in series pass about 7% (0.9^25 ≈ 0.07). The journal agrees: 84% silence, and drift rescues came to 1.5% of what it showed.

### 3.3 The fence was in the wrong place

Declared windows were meant to be "a starting belief, not a fence" (v6), but outside them "no decision point is logged" stayed in the code. The user's real hours (23–01) fell outside the windows, and partly inside quiet hours.

### 3.4 Sensing failed silently

Domain tracking depended on a fixed list of browser bundle ids. When the user moved to Cra (about 20 Nov), 15 h of browsing in 14 days became one opaque app, and no alarm fired. A coach that can't see should say so. This one assumed "neutral".

### 3.5 Sophistication without data

A contextual bandit needs hundreds of decisions per context. One person yields one or two eligible moments a day, after the gates. Its own rules kept it from learning ("hard limits are never learned", v5 §2.3.4), so it added latency and complexity with no learned benefit. For a sample of one, plain rules the user can see and adjust beat a learner that never trains.

### 3.6 The voice went to chores

After v4 the docs turn to goals, tasks, the notch, onboarding, the land-and-return cycle and life analytics. The live surfaces filled with admin (landing, stretch, plan tomorrow, quick questions, weekly review). Admin crowded out the one job.

### 3.7 Only soft levers, and all of them ignorable

Every intervention was a panel that hides itself, can be snoozed, and never costs anything to ignore. Website blocking exists (`BlockingHelper`) but only during a running block, which is exactly when it is least needed. Commitments with stakes, friction when a pull opens, and accountability to another person were never built.

### 3.8 The builder's trap

44 design docs and 69 commits since 12 Oct, many in the evening hours meant for interview prep. The user's own note names building productivity apps instead of the real work as the trap. The app became part of the pseudo-productivity it was built to stop.

## 4. What "the soul" should be

> **When you said you would do the work and you aren't, the coach makes the pull harder and the work easier, every time, at once, at any hour, in any browser. It is judged only by whether the day hit the commitment.**

## 5. What the research says

Summarised from a literature review on 9 Dec 2026. Items marked [unverified] could not be checked against the source.

**Prompts are weak and fade.**
- HeartSteps, the trial the v5 bandit copied (Klasnja et al. 2019, *Ann Behav Med*, doi:10.1093/abm/kay067): a suggestion raised short-term steps by about 14% (not significant). The effect **decayed linearly: +66% on day 1, +16% by day 21, −21% by day 42** (reanalysis in Qian et al. 2022, *Psych Methods*).
- Bidargaddi et al. 2018 (*JMIR mHealth*, N=1,255): tailored prompts raised engagement by 3.9%.
- Prompts can trigger cheap actions (opening an app). There is little evidence they trigger costly ones, like 25 minutes of hard work. Our 0.6% → 4.6% start rate is what the literature predicts.
- Nahum-Shani et al. 2018 (doi:10.1007/s12160-016-9830-8): push only when the person is **vulnerable and receptive**, otherwise a prompt is a burden.

**Friction at the moment of temptation works best.**
- "one sec" (Grüning et al. 2023, *PNAS*, doi:10.1073/pnas.2213114120, N=280): app openings fell **57%** in 6 weeks.
  - **The dismiss option and the delay did the work.**
  - **The deliberation message did not.**
  - The lead author works for the company; no independent replication was found.
- HabitLab (Kovacs et al. 2019, *CHI*): more interventions cut goal-site time by 8% on Chrome and 37% on Android, with **no shift to other sites**. Rotating interventions nearly doubled uninstalls (Kovacs 2018), which an explanation halved.
- GoalKeeper (Kim et al. 2019, *IMWUT*): lockouts beat warnings but frustrate more.
- InteractOut (CHI 2024): input friction was accepted more than timed lockouts (62% vs 36%).
- Okeke 2018: punishment works only while it runs.

**Commitments set while calm bite, for those who choose them.**
- CARES (Giné et al. 2010, doi:10.1257/app.2.4.213): only 11% took a deposit contract. Being offered it raised success by >35% relative.
- Halpern et al. 2015 (*NEJM*): deposits beat rewards by 13 pp among those who took them.
- Demand for binding commitment is low, so **offer it, never force it**.
- (Ariely & Wertenbroch 2002 on self-imposed deadlines was reported retracted in Sep 2026: not used here.)

**If-then plans work, if they name a replacement.**
- Implementation intentions: d = 0.65 across 94 tests (Gollwitzer & Sheeran 2006). MCII/WOOP: g ≈ 0.28–0.34.
- **"If X, then I will *not*…" backfires** (Adriaanse 2011). Plans must name what to do instead.
- Redirection, which takes you from the pull to the goal's page, is an automated implementation intention (Lyngs et al. 2019, *CHI*).

**Repetition kills response.**
- In clinical reminders, acceptance fell about 30% per repeat in the same encounter (Ancker et al. 2017, analogous setting).
- Never repeat an ignored prompt in the same moment. Lower frequency as response falls (the HeartSteps V2 logic).

**Accountability with monitoring helps.**
- Peer groups with public goals and monitoring raised savings 3.7× (Kast et al. 2018). Text check-ins kept about 80% of the effect.
- STEP UP (*JAMA IM* 2019): only competition lasted after the program. Passive "supporters" who got reports did not.
- Body doubling: no controlled trial exists.

**Quotes: no RCT shows they change behaviour.**
- The best arms of the 54-arm gym megastudy (Milkman et al. 2021, *Nature*) were concrete: planning prompts, reminders, rewards for coming back after a miss. Not inspirational ones.
- Experts could not predict which arms would work, so measure, don't assume.

**Not covered by any study: pseudo-productivity** (long AI-tool sessions, building your own tools). It looks like work, so blocking can't target it. It needs our own n-of-1 measurement.

## 6. The new strategy: "the contract"

One metric, set in advance, enforced at the moment of temptation, measured honestly.

### 6.1 The only metric

- **Learning minutes and completed blocks against the day's contract.** The coach is scored by days the contract was met.
- **"Silent drift" minutes.** A pull, or an unclassified app, during protected time with no intervention within 2 minutes. Target: 0.
- Both are shown weekly. Nothing else counts as coach success (prompt counts, seen rates, calm).

### 6.2 Commit while calm: the contract

Once a day, at the evening's first arrival or in the morning, one card:

- **Blocks.** "Tomorrow: Learning 2 × 50 at 22:00 and 23:00." Times come from when you actually start, prefilled.
- **Protected time.** Those blocks plus 30 minutes before each.
- **If-then plan with a replacement.** You write it once, then it is prefilled: "When I open X in protected time, I will open my problem list" (a URL).
- **Optional binding.** Hard-block the pulls during protected time. Optional stake: a message to a buddy if the contract is missed. Offered, never forced. Expect most days to be soft.

This replaces the plan card, plan tomorrow, "Back at…?", the planned-start cue and the weekly priorities.

### 6.3 Friction at the moment of temptation (the core)

**In protected time, or after 19:00 while behind:** the moment a pull is frontmost (X, YouTube, streaming, any site or app you marked a distraction), act immediately, not after 8 minutes.

1. **Redirect if you opted in.** Point the tab at your replacement URL. Cra, Chromium browsers and Safari all let a script set the tab's URL.
2. **Otherwise, a full-screen pause.**
   - It waits 10 s, then shows two buttons: **"Start 25 on <task>"** (primary, which also opens the replacement URL) or **"Open anyway, 5 min"**.
   - "Open anyway" is rate-limited: 2 per evening, each one counted against the contract and visible in the menu bar.
   - The text is one line: the contract number ("Learning 0 of 100 · 22:14"). No quote wall.
3. **Hard block if you chose binding.** The pulls are blocked at the hosts level for the protected window (`BlockingHelper`, extended from blocks to protected time).

**Pseudo-work in protected time:** 20 minutes of AI tools, or the FocusFlow repo open in a terminal or editor, brings a softer check: "Claude, 20 min in Learning time. For Learning?" Yes counts it as a block (log it). No starts the block.

### 6.4 Outside protected time

The coach guard built on 9 Dec stays:

- 8 minutes on a pull while behind brings an interrupt.
- Unclear time brings "Where's this time going?"
- An hour with no block while behind brings the hourly check.
- After 2 ignored interrupts, the pause screen.

Ignored prompts are never repeated within 10 minutes. The quote line is demoted to a small caption.

### 6.5 See everything, or say you can't

- **Any browser:** `BrowserCatalog` plus generic tab reading (done 9 Dec).
- **Sensing check:** if more than 30 minutes a day go to something the coach can't classify or read, the menu bar says so ("I can't see Cra") until it is fixed or answered.

### 6.6 Rules you can read, not a learner that never trains

- Drop the contextual bandit from every intervention decision. Keep plain rules, shown in Settings in one sentence each.
- Adapt only what the data supports:
  - protected times, from observed starts
  - block size, from what you finish
  - which pulls get friction, from what you open

### 6.7 Accountability (optional, consent each time)

- At 23:59, a one-line result drafted to a person you choose: "Learning 50/100, contract missed". You send it, or opt in to auto-send.
- A weekly competitive partner if one is available.
- Nothing is ever sent without your OK.

### 6.8 The gates that remain

These are the only things that hold friction and interrupts:

- **Screen share:** a real capture only.
- **Sleep:** learned from your last activity, not a fixed 00:30.
- **A running block.**
- **Away from the desk.**

There is no daily cap on friction. It only fires because you opened a pull.

### 6.9 How we will know (n-of-1, honest)

- **Baseline:** the last 3 weeks: 6.6, 2.3 and 0.4 Learning hours a week.
- **For 2 weeks, randomise friction by day** (on 80% of days, off 20%). The difference in Learning minutes and pull minutes is the coach's measured effect.
- **Target:** at least 10 Learning hours a week, and silent drift at 0.
- **If it misses:** change the lever, not the copy.

### 6.10 Guard against the builder's trap

- Build only 6.2, 6.3 and 6.5.
- Then **freeze FocusFlow features for 14 days.** No new design docs during protected time.
- Judge only by Learning hours.

## 7. What stays, what goes

| Keep | Cut or demote |
|---|---|
| Coach guard: interrupt, ask, hourly, pause after 2 ignored (9 Dec) | Contextual bandit for prompt decisions (19 decisions in 6 weeks) |
| `BrowserCatalog` and generic tab reading | Declared windows as a fence on speaking (they become *protected* time) |
| Menu-bar push with the score ("175m to go") | Daily cap of 3 with held slots (admin only, if any) |
| Pace ring, Today, goals, tasks, Reminders sync | Landing cue, stretch nudge, "Back at…?", plan tomorrow, weekly review invite (opt-in only) |
| Block-end window, +10 laps | Quick questions beyond 1 a week |
| `BlockingHelper` (extend to protected time) | Quote wall; quotes become a small caption |
| Coach journal (add "silent drift") | "Calm surfaces" rule that the popover never speaks |
| Day ledger and Your week (read-only insight) | Calendar-busy silence (only a detected call holds the hourly check) |
