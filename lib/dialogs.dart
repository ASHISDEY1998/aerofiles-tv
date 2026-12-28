import 'dart:async';

import 'package:flutter/material.dart';

import 'main.dart';
import 'server.dart';
import 'system.dart';
import 'transfer.dart';

/// One line of a menu.
typedef Choice<T> = (IconData icon, String label, T value);

/// A menu. The first line has the focus, so the harmless one belongs there.
Future<T?> choose<T>(
  BuildContext context,
  String title,
  List<Choice<T>> choices, {
  String text = '',
  int focus = 0,
}) => showDialog<T>(
  context: context,
  builder: (context) => Dialog(
    child: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Stays in sight above a long list
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(text, style: const TextStyle(fontSize: 14, color: Colors.white70)),
            ),
          const SizedBox(height: 12),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              // A line far down only gets the focus if it is in sight
              controller: ScrollController(initialScrollOffset: focus < 5 ? 0 : (focus - 2) * 54),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                for (final (i, (icon, label, value)) in choices.indexed)
                  TvRow(
                    icon: icon,
                    title: label,
                    autofocus: i == focus,
                    onPressed: () => Navigator.pop(context, value),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

Future<void> tell(BuildContext context, String title, [String text = '']) =>
    choose<void>(context, title, [(Icons.check, 'OK', null)], text: text);

Future<bool> confirm(BuildContext context, String title, String text, String yes) async =>
    await choose<bool>(context, title, [
      (Icons.close, 'Cancel', false),
      (Icons.delete, yes, true),
    ], text: text) ??
    false;

/// With [words] the keyboard suggests words and may have a microphone; not for addresses and logins.
Future<String?> askText(
  BuildContext context,
  String label,
  String text, {
  bool secret = false,
  bool words = false,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextBox(label: label, text: text, secret: secret, words: words),
);

/// Runs [job] behind a progress bar with a Cancel button. True when all of it was done.
Future<bool> runTransfer(
  BuildContext context,
  String title,
  Future<void> Function(Transfer transfer) job,
) async {
  final transfer = Transfer();
  final navigator = Navigator.of(context);
  Object? problem;
  final shown = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Progress(title: title, transfer: transfer),
  );
  unawaited(System.stayAwake(true));
  try {
    await job(transfer);
  } catch (e) {
    problem = e;
  }
  unawaited(System.stayAwake(false));
  navigator.pop();
  await shown;
  transfer.dispose();
  if (problem != null && problem is! Cancelled && context.mounted) {
    await tell(context, 'It did not work', explain(problem, changing: true));
  }
  return problem == null;
}

class _Progress extends StatefulWidget {
  const _Progress({required this.title, required this.transfer});

  final String title;
  final Transfer transfer;

  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  bool _stopping = false;

  void _stop() {
    widget.transfer.cancel();
    setState(() => _stopping = true);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false, // Back would hide it while it goes on; Cancel ends it
    child: Dialog(
      child: Container(
        width: 460,
        padding: const EdgeInsets.all(20),
        child: ListenableBuilder(
          listenable: widget.transfer,
          builder: (_, _) {
            final t = widget.transfer;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(t.current, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: t.fraction, minHeight: 6),
                const SizedBox(height: 6),
                Text(
                  t.totalBytes == 0 ? '' : '${sizeText(t.doneBytes)} of ${sizeText(t.totalBytes)}',
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
                const SizedBox(height: 12),
                TvRow(
                  icon: Icons.close,
                  title: _stopping ? 'Stopping…' : 'Cancel',
                  autofocus: true,
                  onPressed: _stop,
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _TextBox extends StatefulWidget {
  const _TextBox({
    required this.label,
    required this.text,
    required this.secret,
    required this.words,
  });

  final String label;
  final String text;
  final bool secret, words;

  @override
  State<_TextBox> createState() => _TextBoxState();
}

class _TextBoxState extends State<_TextBox> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    alignment: Alignment.topCenter, // The keyboard covers the lower half
    title: Text(widget.label, style: const TextStyle(fontSize: 18)),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _text,
        autofocus: true,
        obscureText: widget.secret,
        autocorrect: false,
        enableSuggestions: widget.words,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
    ),
  );
}
