import 'package:flutter/services.dart';
import 'package:poker_credits/model/sound_cues.dart';

/// Vibration cues. Flutter's own `HapticFeedback`, so no plugin; a no-op where the device has
/// no vibration motor.
class Haptics {
  /// [enabled] is asked every time, so the Settings switch takes effect at once.
  const Haptics({this.enabled = _always, this.foreground = _always});

  final bool Function() enabled;

  /// Whether the app is in front; a phone in a pocket stays still.
  final bool Function() foreground;

  static bool _always() => true;

  /// Two firm pulses: it is your turn.
  Future<void> yourTurn() async {
    if (!enabled()) return;
    await HapticFeedback.heavyImpact();
    await Future<void>.delayed(const Duration(milliseconds: 140));
    await HapticFeedback.heavyImpact();
  }

  /// A light tick for a deliberate button press.
  Future<void> tap() async {
    if (enabled()) await HapticFeedback.selectionClick();
  }

  /// A pulse for the few moments that deserve one, driven by the same cues as the sounds so the two
  /// never disagree about what just happened: all-in (heavy), your pot (two firm pulses), the game
  /// won (a rising run), you are out (one long heavy one), blinds up (a tick). Ordinary chips and
  /// cards stay silent here: a buzz for every bot action would be noise.
  Future<void> forCue(SoundCue cue) async {
    if (!enabled() || !foreground()) return;
    switch (cue) {
      case SoundCue.allIn:
        await HapticFeedback.heavyImpact();
      case SoundCue.win:
        await HapticFeedback.mediumImpact();
        await Future<void>.delayed(const Duration(milliseconds: 90));
        await HapticFeedback.mediumImpact();
      case SoundCue.gameWon:
        await HapticFeedback.heavyImpact();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await HapticFeedback.mediumImpact();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await HapticFeedback.heavyImpact();
      case SoundCue.out:
        await HapticFeedback.heavyImpact();
      case SoundCue.levelUp:
        await HapticFeedback.selectionClick();
      default:
        return;
    }
  }
}
