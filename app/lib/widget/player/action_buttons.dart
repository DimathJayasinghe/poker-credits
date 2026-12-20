import 'dart:async';

import 'package:flutter/material.dart';
import 'package:poker_credits/theme/tokens.dart';
import 'package:poker_credits/util/strings.dart';
import 'package:poker_credits/widget/brutal/brutal_button.dart';
import 'package:poker_protocol/poker_protocol.dart';

/// Fold, check or call, raise. Built only from what the server allows in `TURN_PROMPT.legal`:
/// no rule is decided here, a button the server did not offer simply does not exist.
class ActionButtons extends StatefulWidget {
  const ActionButtons({
    super.key,
    required this.legal,
    required this.enabled,
    required this.onFold,
    required this.onCheck,
    required this.onCall,
    required this.onRaise,
    this.buttonHeight = BrutalMetrics.tapPlayer,
    this.gap = BrutalMetrics.gapM,
    this.oneRow = false,
    this.compact = false,
  });

  final LegalActions legal;

  /// False while the link is down: nothing can be sent then.
  final bool enabled;
  final VoidCallback onFold;
  final VoidCallback onCheck;
  final VoidCallback onCall;
  final VoidCallback onRaise;

  /// Height of every button, and the space between them; a short screen asks for less.
  final double buttonHeight;
  final double gap;

  /// All three buttons in one row (fold, call or check, raise) instead of raise above the other
  /// two: half the height, for a screen that has little.
  final bool oneRow;

  /// Narrow cells: less padding, so a label stays on one line.
  final bool compact;

  /// The height the three buttons take together, so the space can be kept while they are not shown.
  static double heightFor({double buttonHeight = BrutalMetrics.tapPlayer, double gap = BrutalMetrics.gapM}) => 2 * buttonHeight + gap;

  /// How long the first tap on a free-check FOLD stays armed.
  static const Duration foldArmedFor = Duration(seconds: 3);

  @override
  State<ActionButtons> createState() => _ActionButtonsState();
}

class _ActionButtonsState extends State<ActionButtons> {
  Timer? _disarm;
  bool _foldArmed = false;

  @override
  void dispose() {
    _disarm?.cancel();
    super.dispose();
  }

  void _foldTapped() {
    // Facing a bet, one tap folds. When checking is free, folding gives the hand away for nothing, so
    // the first tap only arms the button and a second tap within a few seconds folds: a slip of the
    // thumb next to CHECK costs nothing. The server still decides what is legal.
    if (!widget.legal.canCheck || _foldArmed) {
      _disarm?.cancel();
      if (_foldArmed) setState(() => _foldArmed = false);
      widget.onFold();
      return;
    }
    setState(() => _foldArmed = true);
    _disarm?.cancel();
    _disarm = Timer(ActionButtons.foldArmedFor, () {
      if (mounted) setState(() => _foldArmed = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final legal = widget.legal;
    final enabled = widget.enabled;
    final buttonHeight = widget.buttonHeight;
    final compact = widget.compact;
    final gap = widget.gap;
    VoidCallback? guard(bool allowed, VoidCallback action) => enabled && allowed ? action : null;
    // With a free check the fold button is quieter until it is armed; facing a bet it is as before.
    final quietFold = legal.canCheck && !_foldArmed;
    Widget foldButton() => BrutalButton(
      label: legal.canCheck && _foldArmed ? Strings.foldConfirm : Strings.fold,
      kind: quietFold ? BrutalButtonKind.neutral : BrutalButtonKind.danger,
      minHeight: buttonHeight,
      compact: compact,
      onPressed: guard(legal.canFold, _foldTapped),
    );
    final middle = legal.canCheck
        ? BrutalButton(
            label: Strings.check,
            kind: BrutalButtonKind.info,
            minHeight: buttonHeight,
            compact: compact,
            onPressed: guard(true, widget.onCheck),
          )
        : BrutalButton(
            label: '${Strings.call} ${legal.callAmount}',
            kind: BrutalButtonKind.info,
            minHeight: buttonHeight,
            compact: compact,
            onPressed: guard(legal.canCall, widget.onCall),
          );
    if (widget.oneRow) {
      return Row(
        children: <Widget>[
          Expanded(
            child: foldButton(),
          ),
          SizedBox(width: gap),
          Expanded(child: middle),
          SizedBox(width: gap),
          Expanded(
            child: BrutalButton(
              label: Strings.raise,
              kind: BrutalButtonKind.primary,
              minHeight: buttonHeight,
              compact: compact,
              onPressed: guard(legal.canRaise, widget.onRaise),
            ),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        BrutalButton(
          label: Strings.raise,
          kind: BrutalButtonKind.primary,
          heavy: true,
          minHeight: buttonHeight,
          compact: compact,
          onPressed: guard(legal.canRaise, widget.onRaise),
        ),
        SizedBox(height: gap),
        Row(
          children: <Widget>[
            Expanded(
              child: foldButton(),
            ),
            SizedBox(width: gap),
            Expanded(child: middle),
          ],
        ),
      ],
    );
  }
}
