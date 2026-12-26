# cosmic_kit

The shared look and window of my desktop apps. Each app imports it, so they look
like one family, and a fix or a change to the look is made once.

By default an app looks like COSMIC's own, and follows COSMIC's settings as you
change them:

| From COSMIC | What it sets |
| --- | --- |
| Theme colors | the window, panels, menus, buttons, switches, text, accent, errors and warnings |
| Frosted glass | whether windows are glass, how solid the window and its panels are, and whether maximized windows stay glass |
| Roundness | the window's corners, buttons, fields, panels |
| Interface density | spacing |
| Interface font | everything but what an app sets in its own fonts |
| Monospace font | source code (`TypeScale.code`) |

How strong the blur is belongs to the compositor: an app can only ask for blur,
not how much. On other desktops, or if you prefer, an app wears one of the
thirteen named themes instead.

## Using it

```dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final window = AppWindow();
  runApp(
    CosmicApp(
      title: 'Hello',
      window: window,
      desktop: DesktopThemeWatcher.standard(),
      settings: const LookSettings(),
      child: Column(
        children: [
          TitleBar(
            window: window,
            child: Align(
              alignment: Alignment.centerRight,
              child: WindowButtons(window: window, onClose: window.close),
            ),
          ),
          const Expanded(child: Panel(rounded: false, child: Center(child: Text('Hello')))),
        ],
      ),
    ),
  );
}
```

The window itself is opened by `linux/runner/main.cc`, which is all an app needs
in `linux/runner` besides its `CMakeLists.txt`. Copy both from `example/`, and
change the title and sizes.

Widgets take their colors, fonts and spacing from `Look.of(context)`. Save an
app's `LookSettings` with `toJson`, and put `LookSection` on its settings page, with
the app's own settings in `SettingSection`s after it.

Sizes, spacing and colors of the widgets are libcosmic's: where its code gives a
number (a switch is 48 by 24, a line of text 21), that number is used here.

## Glass and panels

Quiet gray text cannot be read on thin glass over a bright wallpaper. So a look
belongs to a *surface*: the window, a `Panel` on it, or something `Raised` over
the page. On each, `colors.detail` and `colors.faint` are only as gray as stays
readable with the worst possible wallpaper behind the window (4.5:1, tested). On
the window that can mean not gray at all, so put anything with quiet text in it
in a `Panel`. `Panel(clear: true)` keeps the gray but leaves out the panel's
background, for glass as clear as the window's. It gives up that promise.

The accent comes in two colors for the same reason: `accent` is exactly
COSMIC's, for fills and underlines, and `accentText` is the one to write in.

## Developing

`example/` is a gallery of every part. It needs Flutter 3.50 and
`clang cmake ninja-build pkg-config libgtk-3-dev libwayland-dev`.

```bash
cd example && flutter run -d linux
```

```bash
flutter analyze && dart format -l 100 lib test example/lib example/test && flutter test
```

`lib/src/desktop` reads COSMIC's theme files, `lib/src/look` turns them into
colors and type, `lib/src/window` and `linux/` are the window, and
`lib/src/widgets` is the rest.

The window buttons' icons are System76's
[cosmic-icons](https://github.com/pop-os/cosmic-icons), unchanged, under
[CC BY-SA 4.0](assets/icons/LICENSE).
