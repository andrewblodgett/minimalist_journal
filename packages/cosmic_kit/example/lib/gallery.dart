/// The gallery's one page.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

class Gallery extends StatefulWidget {
  const Gallery({super.key, required this.window, required this.desktop});

  final AppWindow window;
  final DesktopThemeWatcher desktop;

  @override
  State<Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<Gallery> {
  var _settings = const LookSettings();

  @override
  Widget build(BuildContext context) => CosmicApp(
    title: 'COSMIC kit',
    window: widget.window,
    desktop: widget.desktop,
    settings: _settings,
    child: Column(
      children: [
        TitleBar(
          window: widget.window,
          child: Row(
            children: [
              const SizedBox(width: 22),
              const Expanded(child: Text('COSMIC kit')),
              WindowButtons(window: widget.window, onClose: widget.window.close),
            ],
          ),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 230, child: _OnTheWindow()),
              Expanded(
                child: Panel(
                  rounded: false,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LookSection(
                          settings: _settings,
                          desktop: widget.desktop.theme,
                          onChanged: (settings) => setState(() => _settings = settings),
                        ),
                        const _Section('Text and colors'),
                        const _TextSamples(),
                        const _Section('Controls'),
                        const _Controls(),
                        const _Section('Raised'),
                        const _RaisedSample(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: 24, bottom: 8), child: SectionTitle(title));
}

/// What is drawn straight on the glass, where gray text gives way to ink if it
/// could not be read.
class _OnTheWindow extends StatefulWidget {
  const _OnTheWindow();

  @override
  State<_OnTheWindow> createState() => _OnTheWindowState();
}

class _OnTheWindowState extends State<_OnTheWindow> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: look.density.small,
        children: [
          const SectionTitle('On the window'),
          Text('Ink', style: look.type.text),
          Text('Detail', style: TextStyle(color: look.colors.detail)),
          Text('Faint', style: TextStyle(color: look.colors.faint)),
          Text('Accent', style: TextStyle(color: look.colors.accentText)),
          TextLink('A link', onTap: () {}),
          BoxedField(controller: _search, hint: 'A field'),
        ],
      ),
    );
  }
}

class _TextSamples extends StatelessWidget {
  const _TextSamples();

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: look.density.extraSmall,
      children: [
        Text('Page title', style: look.type.pageTitle),
        Text('Item title', style: look.type.itemTitle),
        Text('Interface text', style: look.type.text),
        Text('Small: dates, notes, counts', style: look.type.small),
        Wrap(
          spacing: 16,
          children: [
            for (final (name, color) in [
              ('Faint', colors.faint),
              ('Accent', colors.accentText),
              ('Error', colors.error),
              ('Warning', colors.warning),
              ('Success', colors.success),
            ])
              Text(name, style: TextStyle(color: color)),
          ],
        ),
      ],
    );
  }
}

class _Controls extends StatefulWidget {
  const _Controls();

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  final _text = TextEditingController();
  var _on = true;
  num _count = 3;
  var _amount = 40.0;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Look.of(context).density.small,
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 6,
        children: [
          Button('Main action', kind: ButtonKind.primary, onTap: () {}),
          HoverTip(
            message: 'A tip',
            child: Button('Another', onTap: () {}),
          ),
          const Button('Not now', onTap: null),
          Button('Only words', kind: ButtonKind.text, onTap: () {}),
        ],
      ),
      ConfirmLink('Delete', confirm: 'Click again to delete', onConfirmed: () {}),
      Toggle(label: 'On or off', value: _on, onChanged: (on) => setState(() => _on = on)),
      Stepper(
        value: _count,
        min: 0,
        max: 10,
        step: 1,
        onChanged: (count) => setState(() => _count = count),
      ),
      SizedBox(
        width: 260,
        child: ValueSlider(
          value: _amount,
          min: 0,
          max: 100,
          step: 1,
          onChanged: (amount) => setState(() => _amount = amount),
        ),
      ),
      BoxedField(controller: _text, width: 260, hint: 'Right-click for a menu'),
    ],
  );
}

class _RaisedSample extends StatelessWidget {
  const _RaisedSample();

  @override
  Widget build(BuildContext context) => MenuPanel(
    highlighted: 0,
    groups: [
      [
        MenuItem('Highlighted', () {}, detail: 'Ctrl+H'),
        MenuItem('Chosen', () {}, checked: true),
        MenuItem('Not chosen', () {}, checked: false),
      ],
      [const MenuItem('Not available', null)],
    ],
  );
}
