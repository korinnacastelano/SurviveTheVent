# Survive the Vent: exhibit program

Everything that runs the exhibit is in this folder.

| File | What it is |
|---|---|
| `survive_the_vent.m` | The one MATLAB program: the game, and dev mode (the belt bench dashboard). |
| `main.py`, `link.py` | The Pico W program. It answers the game's commands over USB or WiFi and serves the tablet game. |
| `index.html.gz` | The tablet game (a web page), built from `survive_the_vent.m`. Lives on the Pico. |
| `assets/` | Pictures and the Monocraft font. |
| `tablet/` | Source of the tablet page (`tablet_template.html`), its two small fonts and a keep-awake clip. |
| `sim/` | A simulated Pico and the tests. |
| `calibration/` | What the dashboard saves. |

## Why there are two ways to show the game

MATLAB runs on Windows, macOS and Linux. It does not run on Android or iPad: MATLAB Mobile and MATLAB
Online run the code on MathWorks' servers, which need internet and cannot reach the Pico. So:

- **On a laptop or a Windows tablet:** run `survive_the_vent` in MATLAB.
- **On the Android tablet:** the Pico serves the same game as a web page, and the tablet's browser shows it.
  No MATLAB, no internet, no app to install. The page is made from the MATLAB file's own questions, stages
  and pictures (`survive_the_vent("build")`), so the two can't drift apart.

Either way the link is WiFi straight to the Pico, which runs its own network:
**SurviveTheVent**, password **miamivice**, Pico at **192.168.4.1**.

## One time: put the program on the Pico (needs the USB cable)

1. Plug the Pico into a computer with MATLAB.
2. In MATLAB, in this folder: `survive_the_vent("build")`, then `survive_the_vent("dev")`.
3. Click **upload bench build**. It copies `main.py`, `link.py` and `index.html.gz` and restarts the Pico.
4. Calibrate if needed, click **save to pico**, close the window, unplug.

Repeat steps 2 and 3 after changing a question or the page.

## Running it on the Android tablet

1. Power the exhibit. Wait about 10 seconds.
2. On the tablet: Settings, WiFi, join **SurviveTheVent** (password `miamivice`). Android says the network
   has no internet: choose **stay connected** (and "don't ask again"). If the tablet has mobile data, turn
   it off, or Android may send the browser there instead.
3. Open Chrome and type `http://192.168.4.1` with the `http://` in front. If Chrome warns that the site
   is not secure, continue: the page never leaves the exhibit.
4. The game resets the exhibit and shows START. The first tap makes it full screen and keeps the screen on.
5. Worth doing once: Chrome menu, **Add to Home screen**, so it opens with one tap. In Settings, Display,
   set the screen timeout as long as it goes. Settings, Security, **App pinning** keeps visitors in the game.

**Dev mode on the tablet:** on the START screen, tap the top left corner 5 times. It has jog, stops, settings,
drill, arcade button lamps, game commands and save to pico. "back to the game" returns.

If the page says "No link to the exhibit", the tablet dropped off SurviveTheVent: rejoin it. The game picks
up where it was.

## Running it in MATLAB (laptop or Windows tablet)

1. Install `assets/Monocraft.ttf` and `assets/Monocraft-Bold.ttf` (double click each), then restart MATLAB.
2. Plug the Pico in, or join SurviveTheVent.
3. `survive_the_vent("Fullscreen", true)`

**Dev mode:** on the START screen tap the top left corner 5 times, or press Ctrl+D. The game hands the Pico
to the dashboard; close the dashboard to come back. `survive_the_vent("dev")` opens the dashboard alone.
Over WiFi the dashboard does everything except upload and restart, which need USB.

`survive_the_vent("test")` plays one game by itself with no hardware.

## Tests (no hardware)

From `sim/`:

```
python3 sim_pico.py ../main.py --tcp 47123 &        then in MATLAB: addpath('..'); test_bench('tcp:127.0.0.1:47123', tempname)
python3 test_tablet_link.py                         the Pico's WiFi link
python3 sim_wifi.py ../main.py &                    a Pico with WiFi on this computer: the tablet game is at http://127.0.0.1:8080
node test_tablet_page.mjs                           plays the tablet game and its dev mode in headless Chrome
```

## The tablet app (`tablet_app/`)

**Survive the Vent** on the tablet's home screen is a small Android app that opens the game the Pico serves. It
joins the WiFi network SurviveTheVent by itself, fills the screen, keeps the screen on, plays sound without a
first tap, and pins itself so visitors can't leave (tap **Got it** when Android says the app is pinned; to leave,
hold Back and Home together). While it can't reach the exhibit it says so and keeps trying.

To rebuild and install it (tablet on USB with USB debugging on): `./tablet_app/build.sh`, then
`adb install -r tablet_app/SurviveTheVent.apk`. The game itself lives on the Pico, so changing questions or sounds
never needs a new app, only "upload bench build".

**Tablet settings changed for the expo (undo afterward):** every saved WiFi network except SurviveTheVent was
forgotten; Android's internet check is off (`adb shell settings delete global captive_portal_mode` turns it back
on); the pen's floating button is hidden (Settings, Lenovo Pen, or `adb shell settings put secure pen_set_show_button 1`).
