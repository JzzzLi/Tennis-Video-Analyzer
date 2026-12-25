# Tennis Analyzer

Analyzes videos of your tennis on your own Mac or iPhone. It finds your serves, groundstrokes and volleys, measures your motion and speed, scores each stroke, and tells you what to work on first. It works with a camera behind you, beside you, or diagonally behind you. Nothing is uploaded: there is no account and no server, and it works without the internet.

## Start on the Mac

Open `build/TennisAnalyzer.app`. To build it again after changing the code:

```bash
scripts/build_mac_app.sh
```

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
| **Overview** | Score, what to work on first with an exercise, what already works |
| **Serve** | Each serve step by step, your toss, your rhythm, how alike your serves are, where they landed |
| **Strokes** | Every stroke with a picture of each phase, its measurements and their targets |
| **Speed** | How fast the ball left the racket on every stroke, how high it crossed the net, where it landed; and how fast your hand was |
| **Movement** | How far and how fast you ran, and where on the court |
| **Progress** | Scores and speeds from session to session |
| **Compare** | Two strokes side by side, in step: choose the kind of stroke, then the videos, yours or Djokovic's |
| **Learn from Djokovic** | Four minutes of Novak Djokovic in slow motion, next to your own strokes, and what to copy first |
| **How to Film** | Where to put the camera, and what each place can show |
| **Storage** | How much room your videos take, where they are, and how to make room |

Under the video are the key moments of the stroke: click one to go there. The eye button chooses what is drawn on the video. If a stroke was named wrongly, pick the right type at the top of its page and the scores are worked out again.

**Share** makes a slow-motion clip of one stroke, a video of only the strokes, a copy of the whole video with the analysis drawn on it, a summary picture, or a table with all numbers (CSV or JSON).

When a new version of the app measures better, it goes over your older sessions by itself the next time it starts, and reads the videos again where that helps. Your settings, corrections and notes stay.

## Comparing two strokes

1. At the top of **Compare**, choose the kind of stroke: forehand, backhand, serve and so on. **Any stroke** lets you put two different ones next to each other.
2. Choose a video for A and one for B. The list has yours, Djokovic's and the examples, and says what is in each.
3. Click one of the strokes below the video's name.

The buttons above do common choices in one click: you and Djokovic, your best and your weakest, your first and your latest video, and swapping A and B.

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

**Learn from Djokovic** in the sidebar plays a film of about four minutes: serves, forehands and backhands, first at full speed, then stroke by stroke in slow motion, stopping at the moments that matter. The app has measured his motion like yours. Below the film are the same moments of your own strokes, what he does differently, what to copy first, and all numbers next to each other. On the page of each of your strokes you see him at the same moment, too, and can play both side by side.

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
| Technique that can be measured | 77 to 93% | 78 to 83% | 76 to 93% | 74 to 93% |
| **Serve:** hit in front of the front foot, move into the court | good | with the court | best | rough |
| **Serve:** toss to the left or right | with the court | best | with the court | good |
| Knees, contact in front of the body, arm extension | good | not measured | best | not measured |
| Shoulder and hip turn, typical error | 1 to 2° | 2° | 2 to 3°, but often not shown | 3°, sometimes not shown |

These errors come from the app's own simulated player and ball, filmed from 181 places at 60 pictures a second, with a court whose lines can be seen. On real footage, ball speeds have been checked from two places so far, behind the middle and a back corner, and strokes from the side as well (see [How far it has been checked](#how-far-it-has-been-checked)).

The app works out the camera position by itself. If it gets it wrong, set it under **Settings of This Video**. Measurements a position can't show are left out of the score, and uncertain ones are marked *hard to see from here*. A single stroke can lack a number too: a hand hidden behind the body or feet below the picture are not guessed, and from the side a full shoulder turn can look just like a small one.

## How to read the numbers

- **Scores** say how many of your body's positions are in the ranges that coaches recommend and Djokovic's strokes keep to. Pace, depth and steadiness don't count, so a high score doesn't mean there is nothing left to gain. Styles differ: use scores to follow your own progress, not as a verdict.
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

All of the analysis is written from scratch in Swift, without third-party libraries. The one ready-made part is Apple's body-pose detector (Vision), which is built into macOS and iOS. It marks 19 points of the body in a picture. Everything after that is this project's own code.

| Folder | What it does |
|---|---|
| `Sources/TennisKit/Video` | Reads frames, turned and HDR recordings included; follows a camera that moves |
| `Sources/TennisKit/Pose` | Follows the players, zooms in on you, knows you again when you come back into the picture, repairs mixed-up arms and legs |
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

- **Real videos:** four clips from the same player with 15 strokes, three filmed from behind the middle and one from a back corner, at 30 and 60 pictures a second. Looked at picture by picture, all 15 are found with the right type and nothing else is taken for a stroke. The 14 speeds that could be checked are within 4% of a careful evaluation by hand, half of them within 1%. Each clip was run twice, with the player's settings and with everything automatic. Of these 30 strokes version 1.1 had missed 7 and named 2 wrongly, and it had reported 22 that were none.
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
