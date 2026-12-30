# The Djokovic film

The videos behind **Learn from Djokovic** in the app. The app cuts them into one film of about four minutes, with slow motion and the measured body drawn on it.

Each folder holds three files:

| File | What it is |
|---|---|
| `video.mp4` | The clip, without sound, 1280 × 720 at 24 pictures a second |
| `clip.json` | Who plays, the exact moment and type of every stroke, how far he turns for it, the lines of the court or the lens, and the credit |
| `report.json` | The finished analysis, so that the app can show it at once |

## Credits

| Folder | Original | By | Licence |
|---|---|---|---|
| `1-practice` | [2012 US Open Djokovic point](https://commons.wikimedia.org/wiki/File:2012_US_Open_Djokovic_point.webm) | JC (CaliTennis.com) | [CC BY-SA 2.0](https://creativecommons.org/licenses/by-sa/2.0/) |
| `2-long-point` | [Djokovic Wins The Point](https://www.flickr.com/photos/joeshlabotnik/7952775342/) | Joe Shlabotnik | [CC BY-NC-SA 2.0](https://creativecommons.org/licenses/by-nc-sa/2.0/) |
| `3-serve-rally` | [Djokovic Playing](https://www.flickr.com/photos/joeshlabotnik/7952794652/) | Joe Shlabotnik | [CC BY-NC-SA 2.0](https://creativecommons.org/licenses/by-nc-sa/2.0/) |
| `4-serve-backhand` | [Djokovic Loses The Point](https://www.flickr.com/photos/joeshlabotnik/7952782148/) | Joe Shlabotnik | [CC BY-NC-SA 2.0](https://creativecommons.org/licenses/by-nc-sa/2.0/) |
| `5-return` | [Djokovic Returns A Serve](https://www.flickr.com/photos/joeshlabotnik/7952763310/) | Joe Shlabotnik | [CC BY-NC-SA 2.0](https://creativecommons.org/licenses/by-nc-sa/2.0/) |

All five were filmed at the US Open in 2012 and changed for this app: cut, converted, sound removed. The app draws its analysis over them.

**If you pass the app on,** these terms come along: name the authors as above, keep the same licences, and earn no money with it, because four of the five clips are for non-commercial use only. Neither the authors nor Novak Djokovic have anything to do with this app. To leave the clips out, take this folder away before you build; everything else works without it.

## How far he turns

The app measures these videos like any other, all but one thing: how far his shoulders and hips turn before each of the 18 forehands and backhands was read from the pictures by eye (`turn` in `clip.json`, in degrees from facing the net). At 24 pictures a second, in dark clothes and in front of a crowd, the app takes a chest that is turned a little past the camera for one that faces it squarely. On his forehands it came out about 8° too low that way.

What was read: where the seams on the sides of his shirt and shorts are, the collar, and how wide his shoulders look, all against the direction the camera looks in. That direction comes from the lines of the court in three clips. In the long point it was worked out from the same court, and the return was matched to the long point by the grandstand behind him. The long point and the return were filmed with a long lens, `fieldOfView` in `clip.json`.

These readings are good to about 10° for a single stroke. They are not a measurement in a laboratory.

## Changing something

After a change to `clip.json`, or to how the app measures, work out the results again. It takes about a minute:

```bash
swift run -c release tennis-cli reference
```

To add a clip, make another folder with `video.mp4` and `clip.json` and run the same command. The strokes listed in `clip.json` are taken as they are. Leave `strokes` out and the app finds them by itself, and leave `turn` out and it measures how far the player turns.
