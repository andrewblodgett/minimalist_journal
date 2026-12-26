/// Things shown over the page until you answer or click away from them.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../look/palette.dart';
import 'buttons.dart';
import 'menu.dart';
import 'surfaces.dart';

/// Shows what [builder] gives over the whole app, dimming the rest with
/// [barrier]. It is given `close`, to call with the answer. Escape or a click
/// outside closes it without one. The keyboard goes back to where it was.
Future<T?> showOver<T>(
  BuildContext context, {
  Color barrier = clear,
  required Widget Function(BuildContext context, void Function([T? answer]) close) builder,
}) {
  final look = Look.of(context);
  final focusBefore = FocusManager.instance.primaryFocus;
  final answered = Completer<T?>();
  late final OverlayEntry entry;
  void close([T? answer]) {
    if (answered.isCompleted) return;
    entry
      ..remove()
      ..dispose();
    if (focusBefore?.context?.mounted ?? false) focusBefore!.requestFocus();
    answered.complete(answer);
  }

  entry = OverlayEntry(
    builder: (context) => LookScope(
      look: look,
      child: DefaultTextStyle(
        style: look.type.text,
        child: FocusScope(
          autofocus: true,
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
            child: Stack(
              children: [
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (_) => close(),
                    child: ColoredBox(color: barrier),
                  ),
                ),
                builder(context, close),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  Overlay.of(context).insert(entry);
  return answered.future;
}

/// Opens a menu with its corner at [position] on the screen. Up and Down move
/// through the choices, from [highlighted] on, and Return takes one. The menu
/// closes before a choice acts.
Future<void> showMenuAt(
  BuildContext context,
  Offset position,
  List<List<MenuItem>> groups, {
  int? highlighted,
}) => showOver<void>(
  context,
  builder: (context, close) => Positioned.fill(
    child: CustomSingleChildLayout(
      delegate: PlaceAt(position),
      child: _KeyboardMenu(
        highlighted: highlighted,
        groups: [
          for (final group in groups)
            [
              for (final item in group)
                item.withAction(
                  item.onTap == null
                      ? null
                      : () {
                          close();
                          item.onTap!();
                        },
                ),
            ],
        ],
      ),
    ),
  ),
);

/// Where to open a menu below [context]'s widget.
Offset belowWidget(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(box.size.bottomLeft(const Offset(0, 4)));
}

class _KeyboardMenu extends StatefulWidget {
  const _KeyboardMenu({required this.groups, this.highlighted});

  final List<List<MenuItem>> groups;
  final int? highlighted;

  @override
  State<_KeyboardMenu> createState() => _KeyboardMenuState();
}

class _KeyboardMenuState extends State<_KeyboardMenu> {
  late int? _highlighted = widget.highlighted;

  List<MenuItem> get _items => [for (final group in widget.groups) ...group];

  void _move(int by) {
    final choosable = [
      for (final (index, item) in _items.indexed)
        if (item.onTap != null) index,
    ];
    if (choosable.isEmpty) return;
    final at = choosable.indexOf(_highlighted ?? -1);
    final next = at < 0 ? (by > 0 ? 0 : choosable.length - 1) : (at + by) % choosable.length;
    setState(() => _highlighted = choosable[next]);
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
      const SingleActivator(LogicalKeyboardKey.enter): () {
        if (_highlighted case final index?) _items[index].onTap?.call();
      },
    },
    child: Focus(
      autofocus: true,
      child: MenuPanel(groups: widget.groups, highlighted: _highlighted),
    ),
  );
}

/// Asks a question with a few [answers], such as "Delete this card?", in a
/// dialog like COSMIC's. Gives the index of the answer, or null if dismissed.
Future<int?> ask(
  BuildContext context, {
  required String title,
  required String detail,
  required List<String> answers,
  int defaultAnswer = 0,
}) => showOver<int>(
  context,
  barrier: const Color(0x66000000),
  builder: (context, close) => Center(
    child: _Dialog(
      title: title,
      detail: detail,
      actions: [
        for (final (index, answer) in answers.indexed)
          Focus(
            autofocus: index == defaultAnswer,
            skipTraversal: true,
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.enter) {
                return KeyEventResult.ignored;
              }
              close(index);
              return KeyEventResult.handled;
            },
            child: Button(
              answer,
              kind: index == defaultAnswer ? ButtonKind.primary : ButtonKind.normal,
              onTap: () => close(index),
            ),
          ),
      ],
    ),
  ),
);

class _Dialog extends StatelessWidget {
  const _Dialog({required this.title, required this.detail, required this.actions});

  final String title;
  final String detail;
  final List<Widget> actions;

  static const _width = 480.0;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context).on(Surface.raised);
    final density = look.density;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _width),
      child: Raised(
        radius: look.corners.dialog,
        padding: EdgeInsets.all(density.medium),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: look.type.pageTitle),
            SizedBox(height: density.extraSmall),
            Text(detail),
            SizedBox(height: density.large),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: density.extraSmall,
              runSpacing: density.extraSmall,
              children: actions,
            ),
          ],
        ),
      ),
    );
  }
}
