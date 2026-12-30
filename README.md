# Tennis Analyzer

Analyzes videos of your tennis on your own Mac or iPhone. It finds your serves, groundstrokes and volleys, measures your motion and speed, scores each stroke, and tells you what to work on first. It works with a camera behind you, beside you, or diagonally behind you. Nothing is uploaded: there is no account and no server, and it works without the internet.

## Start on the Mac

Open `build/TennisAnalyzer.app`. To build it again after changing the code:

```bash
scripts/build_mac_app.sh
```

Each release build also creates or refreshes `build/TennisAnalyzer-<version>.zip`. The script removes local debug paths, signs the app locally, extracts the ZIP and checks the signature, executable and version before publishing the files to `build/`. Debug builds leave the release ZIP alone.

For the next release, run `./scripts/build_mac_app.sh --version 1.12` with the desired version. A new version increments the build number and updates `Xcode/Version.xcconfig`, shared by the Mac script and both Xcode configurations. Rebuilding the same version keeps its build number. Older versions keep their own ZIPs.

1. Drag a video into the window, or press ⌘O.
2. Look at the picture under **The court**. The app looks for the court's lines by itself and draws them in yellow. If they are wrong or missing, see [The court](#the-court).
3. Enter your height.
4. Click **Analyze**.

No video at hand? **Try an Example** on the home page opens serves or a rally played by a drawn figure.

The analysis takes about as long as the clip (1080p at 60 pictures a second, on an M3 Pro). Cut long recordings down to the part you want to see, but leave at least 1.5 seconds before each stroke. You can keep using the app meanwhile. Later changes, such as your height or a stroke's type, take a moment only.

## What you find where

| Page | What it shows |
|---|---|
| **Home** | What to work on next, your sessions with pictures and scores, personal bests |
| **Overview** | Score, what to work on first with an exercise, what already works, how far you turn, and every check averaged over your strokes |
| **Serve** | Each serve step by step, your toss, your rhythm, how alike your serves are, where they landed |
| **Strokes** | Every stroke with a picture of each phase, its measurements and their targets |
| **Speed** | How fast the ball left the racket on every stroke, how high it crossed the net, where it landed; and how fast your hand was |
| **Movement** | How far and how fast you ran, and where on the court |
| **Progress** | Scores and speeds from session to session |
| **Compare** | Two strokes side by side, in step: choose the kind of stroke, then the videos, yours or Djokovic's |
| **Learn from Djokovic** | Four minutes of Novak Djokovic in slow motion, next to your own strokes, and what to copy first |
| **How to Film** | Where to put the camera, and what each place can show |
| **Storage** | How much room your videos take, where they are, and how to make room |

**Analysis** starts on when you open a session. Turn it off below the video for uninterrupted playback with a plain scrubber. This hides the drawings, measurements, stroke labels, key moments and analysis panel. It also ends any stroke loop or skip setting. Turn it back on to see your selected tab and drawing layers again at the current playback position. The Game scoreboard stays visible either way.

Under the video are the key moments of the stroke: click one to go there. The eye button chooses what is drawn on the video. If a stroke was named wrongly, pick the right type at the top of its page and the scores are worked out again.

**New Session → What to analyze → Play only → Find Rallies** scans the recording and pauses at **Review Rallies**. The app saves your draft as you edit. You can leave and reopen the session before deciding what to keep. Sessions waiting for review stay out of progress charts.

- **Game** starts points on a detected serve. When you receive, the app looks for a high launch from the opposite baseline and an incoming ball. For a serve with no return, a racket sound or a measured bounce helps confirm the launch. For best results, film from a fixed position behind the baseline with court lines and both players in view, and leave ball tracking on. A hidden server, missing calibration or an untracked ball can cost a point.
- **Training** allows rallies and drills to start without a serve. The app uses the ball’s flight and player movement to keep exchanges together across missed contacts. Slow handoffs and ball pickups can be difficult to distinguish from soft shots.
- **Tight**, **Balanced** and **Relaxed** control how much time stays around play. Crossfade blends picture and sound for 0.3 seconds between clips.

All clip times refer to the original recording. Use **Preview** to watch a rally or uncheck it to leave it out.

- **Edit** lets you drag either end, type a time like `4:46.250`, or step through the video one frame at a time and choose **Set Start** or **Set End**. **Go** jumps to a boundary. **Preview Rally** plays the selection.
- **Merge with next** restores the entire gap between two checked clips. The combined rally plays continuously, with no transition or analysis break inside it.
- **Add Rally** works even when detection finds nothing. You can also start in a specific gap using the button beside **Merge with next**. Overlapping or touching selections join automatically when saved.
- **Undo** reverses the last change. **Reset** runs detection again with the current options. Changing mode or timing also rebuilds the list.

Choose **Analyze Play** to render the cut and rebuild the timeline, movement and scores from the selected frames. Only the active version counts toward progress. Adding footage does not guarantee the app can identify every stroke in it. Choose **Use Full Video** to keep the original analysis instead.

For an existing session use the scissors or **More → Analyze Play Only**. To revise a cut, choose **More → Re-cut Full Video**. Cuts made with this editor reopen with their saved time ranges. Older cuts start with fresh suggestions. **Replace Cut** replaces the previous shortened movie and its analysis edits. **More → Restore Full Video** removes the cut and returns to the full session.

### Game scoreboard

Open a **Play only → Game** cut. Keep both serves, the last bounce and any reply in Review Rallies. Two attempts at one point can be in the same clip or consecutive clips. Keep separate points in separate clips. The scoreboard starts at 0–0. The dot marks the server, green shows games, and yellow shows points. Completed sets appear beside the names.

Select the scoreboard or rally number to open **Scorecard**.

1. Enter the names, verify who serves first, and select one set, best of three or best of five. A new card starts with Player 2 serving if the app recognizes an opponent serve in the opening clip.
2. **Advantage** is the default. At 40–40, win two consecutive points to take the game. Choose **No-Ad** for a single deciding point at 40–40. The choice applies to all games in this recording. At 6–6, tiebreaks go to seven or optionally ten in the deciding set. Both require a two-point lead.
3. **Score rallies automatically** starts on. The analyzed player starts as Player 1. Set this to the player whose body the app follows. Turn on **Switch players at changeovers** if a fixed camera keeps following the same end when players change sides. This changes the assignment after odd games in each set and every six points during a tiebreak.
4. In the rally list, **Auto** gives the reason for a call. Review unscored rallies in order, especially when changing ends. Select a time to save and jump there. Use **+** beside a name during playback or choose the winner in the list to make a correction. **Clear Result** leaves a disputed rally unscored until you decide. **Use Automatic Result** removes your override.
5. Corrections and rule changes recalculate all later scores. Automatic calls appear after the decisive play. The score follows the movie when you seek or replay, even with Analysis off.

#### Serves and corrections

The first detected fault leaves the score unchanged and shows **2nd serve**. A second confirmed fault awards the point to the receiver and adds one to the server’s double-fault total. The app checks the serving end, timing in the original recording when available, and the server’s position when visible. A long gap, conflicting serving ends or multiple points in one clip may require review.

Use the rally menu or the scorecard to correct a service call. For a missed first attempt in its own clip, choose **First fault**. **Service let** repeats the current serve and preserves an earlier fault. **Double fault** awards one point to the current receiver, even if the recording missed the first attempt. **No Point** skips the clip and resets the serve count. For both attempts in one clip, select the outcome of the whole point.

The service and point rules follow [ITF Rules of Tennis, rules 20–24](https://www.itftennis.com/media/7221/2026-rules-of-tennis-english.pdf#page=12). For automatic review the app pairs attempts 1.6 to 35 seconds apart in real time. This timing window is a detection heuristic. You can correct a longer delay in the scorecard.

#### What the app can see

With a calibrated view from behind the baseline, the app checks whether the ball drops down the net and whether play continues. When a serve is partly hidden, a new launch on the same diagonal 2.2 to 20 seconds later can help confirm a first fault. Removing a clip breaks that link. For close calls at the far corners, keep the bounce and the receiver’s reaction in view.

If earlier points are missing and the same player stays tracked, a visible serve can update the server marker. The app leaves the missing points unscored. Check them in order before relying on game or set totals. With **Switch players at changeovers** on, a server conflict still needs your review.

The app checks singles lines, observed bounces, net clearance, return flights and the time available for a reply. Two successive bounces on the same end can settle a point even if the second bounce goes out. Stroke ratings never determine the winner. A hidden opponent, missed contact or inaccurate court can still lead to wrong calls. Check close lines, net cords, foot faults and lets manually. If the app flags a server mismatch, check who served first and which player the camera follows before correcting individual points.

Manual choices stay with this Game cut on your device. When you replace it in Game mode, the app carries over edits for matching clips and rechecks the new video. Review any new, split or merged rallies. Switching to Training or restoring the full video removes the scorecard. The playback Analysis switch and the export settings are independent.

### Sharing

**Share → Play only** uses your saved rallies, including manual edits, transitions and sound. From a full recording you can also choose **Game** or **Training** here to make a quick cut without changing the session.

- **Include scoreboard** starts on in Game mode. The video shows the player names, server, points, games and sets as the match progresses. Saved Game cuts use your scorecard, including automatic calls, corrections and scoring rules. A quick Game cut starts with default names, automatic scoring and advantage.
- **Review score** lets you check unscored rallies, edit names, change scoring rules or correct results for this export only. Choose **Apply**. To keep changes for future exports, edit the session’s **Scorecard** before opening Share.
- **Include body analysis** starts off. Turn it on to choose the body, ball flight, hand path and stroke labels. Turn both switches off for a clean copy. Training supports analysis without a scoreboard.

Choose **Create**, then preview the movie and select **Save** or **Share**. The selected overlays are part of the video and visible in any player.

**Share** also makes a slow-motion clip of one stroke, a video of only the strokes, a copy of the whole video with the analysis drawn on it, a summary picture, or a table with all numbers (CSV or JSON).

When a new version of the app measures better, it goes over your older sessions by itself the next time it starts, and reads the videos again where that helps. Your settings, corrections and notes stay.

## What a number means on your body

**Pink** shows which part of the body an angle or a distance belongs to: thigh, knee and shin for the knee angle, the line through your shoulders for the shoulder turn, the way from your hips forward to your hand for the contact in front of you. The number stands next to it.

- **On a stroke's page** every picture shows one of its checks. Click another check to see that one, and the picture to see it large on the video, stopped at the moment it was measured. Angles stay on the body when you play on. The ✕ next to the name takes the mark off.
- **On Compare** click a line with a pink circle in the table, or choose from **Show on body**. Both videos stop where it was measured, and both bodies show it.
- **On Learn from Djokovic** the pictures under what to copy show it on you and on him, and the film does when it stops at a moment. In the table with all numbers, too, a click on a line with a pink circle shows it.

Turns of the shoulders and hips, and knees that point towards the camera, look different in the picture than they are. There a small drawing shows the angle from above or from the side.

## How far you turn

The card **How far you turn** on the Overview page shows your shoulders and hips from above, just before you swing, next to Djokovic's. The page of each stroke has the same numbers for that stroke.

- **0°** means that you face the net, **90°** that you stand sideways. Beyond 90° your back turns to the net.
- **Targets:** shoulders at least 80°. Hips at least 60° on the forehand and 50° on the backhand.
- **Hip–shoulder separation**, the difference between the two, has no target. It is too small compared with how exact both are.
- **How exact it is:** the average of several strokes is good to about 10°. A single stroke can be further off, and a ≈ in front of the number says where that is likely.

For comparison: [six professionals](https://www.jssm.org/jssm-09-643.xml%3EFulltext) measured in a laboratory turned their shoulders 106° and their hips 83° on the forehand. College players turned their shoulders 80 to 87° on the two-handed backhand ([table with this and other studies](https://jssm.org/tablejssm-14-194.xml/table001.xml)).

Earlier versions said something else. Seen from the side, shoulders turned 40° look just as wide as shoulders turned 140°. Up to version 1.3 the app took the smaller turn, and so told players whose back already faced the net to turn more. Version 1.4 left such values out. Now the app looks more closely at about 14 pictures of each stroke, estimates how the body lies in space, and also uses where the arms are.

## Make things larger or smaller

- **Drag the small gray bars.** The one next to the video makes it wider and the details narrower, the one below it gives the room to the video or to the key moments. Pictures, charts, courts, the film and the videos on Compare have one, too. Double-click a bar for the usual size.
- **Large video:** the button with two arrows on the video gives it the whole window, and brings the details back.
- **View** in the menu bar has the same as commands: a larger or smaller video, the details on or off, and all sizes back to usual.
- **Windows that open on top**, such as the settings of a video or the marking of the court, can be dragged at their edges.

The app remembers every size.

## Comparing two strokes

1. At the top of **Compare**, choose the kind of stroke: forehand, backhand, serve and so on. **Any stroke** lets you put two different ones next to each other.
2. Choose a video for A and one for B. The list has yours, Djokovic's and the examples, and says what is in each.
3. Click one of the strokes below the video's name.

The buttons above do common choices in one click: you and Djokovic, your best and your weakest, your first and your latest video, and swapping A and B.

If you came from a video, or from **Learn from Djokovic**, a bar at the top says so. Its **Back** button (⌘[) returns you to where you were: the same stroke, the same moment of the video, the page scrolled as you left it.

## Your files

The app copies every video you import into a folder of its own and keeps the results next to it. The original stays where it was. On the Mac the folder is `~/Library/Application Support/TennisAnalyzer/Sessions`; on the iPhone it is inside the app. The page **Storage** (⌘5) shows how large each video is, opens the folder in the Finder, and makes room:

- **Remove Video, Keep Results…** deletes only the app's copy of the video. Scores, numbers and progress stay, and the strokes are drawn without the picture. With the original you can put the video back at any time.
- **Delete…** deletes the copy and everything that was measured in it.

If the original is on the same disk, macOS stores the two only once. Deleting one of them then frees almost nothing; the room is free when both are gone. The app says so when that is the case.

Nothing in the app needs the internet. Three things reach beyond it, and only when you start them: a clip you share goes where you send it, the links to the sources of Djokovic's videos open in your browser, and a video that is still in iCloud is downloaded by the system when you choose it.

## The court

The lines of the court tell the app how far away everything is. With them, ball speeds are exact to a few percent, and it can show where each ball landed. Without them, speeds are rough and marked with a ≈.

When you import a video, the app finds the lines by itself in most cases. Check that the yellow lines lie on the court's lines. If not:

- **Mark the Court…** (or **Move Lines…**) opens a picture of your video. Click four points where lines meet; the app says which one it wants next. Is it not in the picture? Pick another on the small map. The lens under the pointer helps you to hit the line, and the yellow lines then jump onto the painted ones.
- **Don't Use It** does without the court.

Later you find the same under **Settings of this video**.

## Serves

If a video shows only serves, choose **Serves only** when you import it. The app then can't mistake a serve for a smash. Three serves or more in one video also show how repeatable your serve is.

| Phase | What is measured | Target, for a player of 1.80 m |
|---|---|---|
| Toss | How far the ball falls before the hit | at most 81 cm |
| | Time from the hand to the hit | at least 0.65 s |
| | Hit in front of the front foot | 22 to 90 cm |
| | Hit beside the front foot (minus: tossing side) | −47 to 11 cm |
| | Reach of the tossing arm | at least 1.89 m |
| Trophy position | Knee angle | 95 to 135° |
| | Shoulder tilt | at least 12° |
| | Hitting elbow above the shoulder, and its angle | −9 to 25 cm, 65 to 120° |
| Drive and hit | Push from the legs | at least 11 cm |
| | Time from the deepest knee bend to the hit | up to 0.75 s |
| | Height of the ball at the hit | at least 2.56 m |
| | Arm extension | at least 85% |
| Finish | Move into the court | at least 18 cm |
| | Hand at the end of the swing | no higher than 1.26 m |

The targets are wider than what professionals do, and they grow with your height. For comparison, the toss drawing shows professionals: ball up to 1.84 times their height, hit at 1.50 times their height, a good half metre into the court, about one second after it left the hand. Sources:

- [Reid, Whiteside & Elliott 2011](https://ojs.ub.uni-konstanz.de/cpa/article/view/4850/4490): toss and hitting point of six professionals
- [Jacquier-Bret & Gorce 2024](https://www.frontiersin.org/articles/10.3389/fspor.2024.1432030/full): joint angles from 27 studies
- [USPTA, 3D data on pro tossing](https://www.uspta.com/USPTA/Membership/Member_Resources/ADDvantage_Articles/3D_Data_Weight_In_On_Pro_Tossing.aspx): drop of the ball, height of the hit
- [Wheatley, Rhythm on the serve](https://www.tennisplayer.net/members/classiclessons/nick_wheatley/1-2_rhythm_serve): when the legs start to push

What counts as steady or not in **Repeatability** is this app's own judgement.

## Learn from Djokovic

**Learn from Djokovic** in the sidebar plays a film of about four minutes: serves, forehands and backhands, first at full speed, then stroke by stroke in slow motion, stopping at the moments that matter. The app has measured his motion like yours, except for how far he turns: that was read from the pictures by eye ([how](Reference/README.md#how-far-he-turns)). Below the film are the same moments of your own strokes, what he does differently, what to copy first, and all numbers next to each other. On the page of each of your strokes you see him at the same moment, too, and can play both side by side.

The film is made of five clips from the US Open 2012 that may be used freely under certain conditions. Four of them are for non-commercial use only. The authors and the conditions are named under the film and in [Reference/README.md](Reference/README.md). The clips have 24 pictures a second: enough for the positions of the body, too few for the speed of the hand, so that is not compared.

To add somebody else, import a video and choose **Somebody to learn from** under **Who is playing?** That can be a professional you filmed at a tournament, or your coach. These videos are measured like yours but never count as your sessions.

## Film it well

**The best place is a back corner of the court:** about 6 m behind the baseline and 6 m to one side of the middle, just outside the doubles line. Both corners work; the one on the side where you hit your forehand (the right one if you play right-handed) shows a little more of how your shoulders turn. From there your body never hides the ball, the lines of the court are easy to find, and the swing, the contact point, the shoulder turn and the knees can all be seen. The page **How to Film** in the app shows it as a drawing, and every finished video says what would make the next one easier to measure.

| | |
|---|---|
| **Height** | 1.6 to 3 m, clipped to the fence or on a tripod. If somebody films by hand, the app follows how the camera turns, and speeds get a little less exact. |
| **Phone** | Sideways, normal lens (1×). The 0.5× lens makes the ball too small. |
| **Video** | 1080p or 4K at 60 pictures a second. 120 or 240 is better still, above all for serves. At 30 a fast hand is only a blur. |
| **In the picture** | Your feet, the net and the near half of the court, with room above you for the toss. |
| **Light** | Bright. A fast shutter keeps the hand and the ball sharp. |

**Slo-mo clips:** bring over the original. In Photos on the Mac use **File → Export → Export Unmodified Original**; with AirDrop switch on **Options → All Photos Data**. If a clip was already saved slowed down, set **Recorded in slow motion** to how much slower it plays.

## What each camera position shows

| | Back corner | Behind the middle | Side | From the net |
|---|---|---|---|---|
| Strokes found and named | all | all | all | nearly all |
| Ball speed, typical error | 0.6% | 1.2% | 2 to 4% | up to 20% |
| Landing spot, typical error | 0.15 m | 0.15 m | 0.3 to 0.5 m | 0.4 to 0.8 m |
| Technique that can be measured | 81 to 94% | 79 to 86% | 83 to 94% | 80 to 94% |
| **Serve:** hit in front of the front foot, move into the court | good | with the court | best | rough |
| **Serve:** toss to the left or right | with the court | best | with the court | good |
| Contact in front of the body, arm extension | good | not measured | best | not measured |
| Knee angle | good | good for serves, else fair | best, for serves fair | good for serves, else fair |
| Shoulder and hip turn, typical error | 6 to 7° | 5 to 7° | 6° | 6° |

These errors come from the app's own simulated player and ball, filmed from 181 places at 60 pictures a second, with a court whose lines can be seen; those of the turn from nine places. On real footage, ball speeds have been checked from two places so far, behind the middle and a back corner, and strokes from the side as well (see [How far it has been checked](#how-far-it-has-been-checked)).

The app works out the camera position by itself. If it gets it wrong, set it under **Settings of This Video**. Measurements a position can't show are left out of the score, and uncertain ones are marked *hard to see from here*. A single stroke can lack a number too: a hand hidden behind the body or feet below the picture are not guessed. The page of the stroke then says what is missing and why.

## How to read the numbers

- **Measured technique** uses the visible checks. The app gives 75% of the weight to all scored checks together and 25% to the weakest phase. It uses the weighted root mean square of the shortfalls from 100 so larger misses matter more. The deduction next to each phase is its share of the total points lost. Expand the phase to see individual measurements, targets and missing checks.
- **Overall** starts with measured technique. A likely miss can cap the score at 54. A score of 90 or higher requires a clearly tracked in-bounds bounce. Uncertain classification, hidden contact and incomplete tracking can also limit the rating. The visibility limit is 35 plus 65 times the fraction of weighted checks captured. Only the lowest applicable limit counts. The app shows the difference separately from technique faults. These are estimates for coaching.
- **What worked** and **Work on** highlight a reliable check that met its target and a priority for improvement when the measurements support one. Select a check to see the motion. **How the points add up** explains the calculation. In the session overview, the overall score averages individual stroke ratings. Phase averages use only strokes where that phase could be measured.
- **Work on this first** goes by your averages. If none of them is off, it names what goes wrong in at least one of ten strokes, and in how many.
- **Marks** next to a measurement: a full check mark means on target, an outlined one just off it and nothing to worry about, an exclamation mark something to work on. A dotted circle has no target, it is for your information.
- **Ball speed** is the speed off the racket, as radar guns show it. The app follows the ball through the air to its bounce and works out the flight that fits, with gravity, air drag and spin. Without the court's lines only the first moments of the flight and your height tell the speed; such values carry a ≈ and can be 10 to 20% off.
- **Hand speed** is the hitting hand, not the racket. The racket head moves about twice as fast.
- **Running speed and distance** are estimates unless the court was found or marked.

## On the iPhone

You need Xcode from the App Store.

1. Open `Xcode/TennisAnalyzer.xcodeproj`.
2. Select the project, then **Signing & Capabilities**, and choose your team. A free Apple ID works; the app then has to be installed again every 7 days. If Xcode says the bundle identifier is taken, change it to one of your own.
3. Connect the iPhone, select it at the top, and press Run. The first time, the iPhone asks you to turn on Developer Mode and to trust your certificate.

The app is the same as on the Mac, with videos from Photos or Files, and clips can be saved to Photos from the share menu. An analysis pauses while you use another app and goes on when you come back; keep the app open while it writes a video. After adding or removing files in `Sources/TennisAnalyzerApp`, run `python3 scripts/make_xcode_project.py`.

## Command line

```bash
swift run -c release tennis-cli analyze ~/Movies/forehands.mov --height 182
```

`tennis-cli reference` works out the results for the videos in `Reference/`, which come with the app.

Useful options: `--view back|side-back|side`, `--hand right|left`, `--content serves|rally`, `--slowmo 4`, `--lens 26`, `--csv FILE`, `--json FILE`, `--overlay FILE.mov`, `--clips FOLDER` (a slow-motion clip of every stroke). `tennis-cli help` lists all of them.

## How it works

All of the analysis is written from scratch in Swift, without third-party libraries. The one ready-made part is Apple's body-pose detector (Vision), which is built into macOS and iOS. It marks 19 points of the body in a picture, and in a few pictures of each stroke it also estimates how the body lies in space. Everything after that is this project's own code.

| Folder | What it does |
|---|---|
| `Sources/TennisKit/Video` | Reads frames, turned and HDR recordings included; hears the ball being hit; follows a camera that moves |
| `Sources/TennisKit/Pose` | Follows the players, zooms in on you, knows you again when you come back into the picture, repairs mixed-up arms and legs, looks more closely at how the body lies in space |
| `Sources/TennisKit/Court` | Finds the court's lines and the net in the picture and from them where the camera stands; marks made by hand |
| `Sources/TennisKit/Ball` | Finds the ball, joins its flight, finds contacts and bounces, fits the 3D flight over the court |
| `Sources/TennisKit/Analysis` | Camera position, strokes and their phases, serves and tosses, measurements, scores, tips and exercises, the comparison with somebody else |
| `Sources/TennisKit/Render` | Draws the analysis on the video, close-ups and clips, cuts the film to learn from |
| `Sources/TennisKit/Simulation` | A simulated player and ball with known truth, for tests and demos |
| `Sources/TennisAnalyzerApp` | The app for Mac and iPhone |
| `Sources/TennisCLI` | The command-line tool |

Run the tests with:

```bash
scripts/test.sh
```

## How far it has been checked

- **Automatic match scoring** has been tested with simulated rallies and edited analysis records, including double faults at both ends, service lets, double bounces, manual corrections, skipped clips and no-ad deciding points. Accuracy on full matches with independently verified winners has yet to be measured.

- **Real videos:** four clips from the same player with 15 strokes, three filmed from behind the middle and one from a back corner, at 30 and 60 pictures a second. Looked at picture by picture, all 15 are found with the right type and nothing else is taken for a stroke. The 14 speeds that could be checked are within 4% of a careful evaluation by hand, half of them within 1%. Each clip was run twice, with the player's settings and with everything automatic. Of these 30 strokes version 1.1 had missed 7 and named 2 wrongly, and it had reported 22 that were none.
- **Knee angles:** on 85 strokes from five of the player's clips, half of them lie within 7° and four in five within 11° of what Apple's pose estimate in space says, which is an estimate itself. Up to version 1.3 the app showed knees about 23° too bent. The correction was found with these clips, so they are no independent test.
- **How far you turn:** the shoulders of 31 of the player's strokes were read from the pictures by eye. Eight of them weren't used to adjust the app and were read before its answer was known: it was 6° off on average and 12° at most. On the other 23 it was 4° and 11°. Such readings are themselves good to about 10° only. On Djokovic's forehands, in dark clothes and at 24 pictures a second, the app came out about 8° too low, which is why his turns are the ones read by eye.
- **The moment of the hit:** where the hit can be heard, the app goes by the sound. Going by the motion alone, it was 0.03 s off on average on 85 of the player's strokes, and never more than 0.15 s.
- **Changed copies of these clips:** the same strokes are still found if the video is mirrored, has half as many pictures, or a third of the ball sightings is missing.
- **A camera that moves:** in five sets of copies made to look like filmed by hand, 74 of 75 strokes are found with the right type. In the missing one, the player was half out of the picture. Speeds are typically 2% off, 11% at most, and up to 30% where the app marks them with a ≈.
- **Djokovic's clips:** all 20 strokes are found with the right type and nothing else, although the clips have only 24 pictures a second and other people are in the picture. The app was improved with these clips and with the four above, so they are no independent test.
- **Simulation:** from behind, a back corner and the side, all strokes, their types and the camera position are recognized, also in clips cut close around one stroke, and also when you leave the picture between strokes. From the net some strokes stay without a name.
- **The court:** in 1,000 simulated pictures from all around it was never put in a wrong place, and in 200 pictures without a court none was "found".
- **Serves in simulation:** for right- and left-handers from five camera positions, toss height is within about 30 cm, the height of the hit within 13 cm, the knee angle within 12°, and the timing within about 0.1 s of the truth.
- **Phone recordings:** upright, upside-down and HDR versions of the same clip give the same results. (Made from simulated clips, not filmed.)
- **Not checked:** nothing has been compared with a radar gun or a coach yet, and other players, courts and camera positions only in simulation.
- **iPhone:** the code compiles against Apple's iOS interfaces, but has not run on an iPhone yet.

## Limits

- One player per analysis. If the app follows the wrong person, use **Point Yourself Out** in the settings of the video. If you leave the picture and somebody of your size comes in instead, they are taken for you.
- The camera may turn and zoom, but whoever holds it should stay in one place.
- Spin and the racket are not measured.
- The ball is found by its yellow-green color. Other colors, a busy yellow background or poor light can hide it; the strokes are then found from your motion alone.
