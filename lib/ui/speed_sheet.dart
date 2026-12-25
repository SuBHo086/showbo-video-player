import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../engine/playback_engine.dart';
import 'tokens.dart';
import 'lang.dart';

const minSpeed = 0.25, maxSpeed = 4.0, speedStep = 0.05;
const speedPresets = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0];

double roundSpeed(double v) => ((v.clamp(minSpeed, maxSpeed)) * 100).round() / 100;

/// "1×", "1.5×", "1.15×": at most two decimals, no trailing zeros.
String formatSpeed(double v) {
  final r = (v * 100).round() / 100;
  return '${r == r.roundToDouble() ? r.toInt() : r.toString()}×';
}

/// Quick controls for the playback speed: a number box with − and +, a slider, preset buttons and reset, plus
/// shortcuts to the other player options. A card at the side on large screens and in landscape, a bottom sheet in portrait.
class SpeedSheet extends StatefulWidget {
  const SpeedSheet({super.key, required this.engine, required this.onPicture, required this.onTracks, required this.onClose, this.showOptions = true});
  final PlaybackEngine engine;
  final VoidCallback onPicture, onTracks, onClose;
  final bool showOptions; // the Picture and Audio rows; left out on a short landscape screen

  @override
  State<SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<SpeedSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String? _error;

  PlaybackEngine get e => widget.engine;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _set(double v) {
    setState(() => _error = null);
    e.setRate(roundSpeed(v));
  }

  void _commit() {
    final n = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    if (n == null || n < minSpeed || n > maxSpeed) {
      setState(() => _error = 'Use a speed from 0.25 to 4');
      return;
    }
    _set(n);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: e,
      builder: (context, _) {
        final rate = e.rate;
        if (!_focus.hasFocus && _error == null) {
          final r = roundSpeed(rate);
          final shown = (r * 100).round() % 10 == 0 ? r.toStringAsFixed(1) : r.toStringAsFixed(2);
          if (_text.text != shown) _text.text = shown;
        }
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.25, 0, Tokens.pad * 1.25, Tokens.pad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Playback speed', style: tt.titleSmall)),
                    IconButton(tooltip: tr('Close'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.close_rounded), onPressed: widget.onClose),
                  ],
                ),
                Row(
                  children: [
                    IconButton.outlined(
                      tooltip: tr('Slower'),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.remove_rounded),
                      onPressed: rate > minSpeed ? () => _set(rate - speedStep) : null,
                    ),
                    const SizedBox(width: Tokens.gap),
                    Expanded(
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        textAlign: TextAlign.center,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                        onChanged: (_) => setState(() => _error = null),
                        onSubmitted: (_) => _commit(),
                        decoration: const InputDecoration(isDense: true, suffixText: '×', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: Tokens.gap),
                    IconButton.outlined(
                      tooltip: tr('Faster'),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.add_rounded),
                      onPressed: rate < maxSpeed ? () => _set(rate + speedStep) : null,
                    ),
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(_error!, style: tt.bodySmall?.copyWith(color: cs.error)),
                  ),
                Slider(
                  value: roundSpeed(rate),
                  min: minSpeed,
                  max: maxSpeed,
                  divisions: ((maxSpeed - minSpeed) / speedStep).round(),
                  label: formatSpeed(rate),
                  onChanged: _set,
                ),
                LayoutBuilder(
                  builder: (context, box) {
                    final w = (box.maxWidth - Tokens.gap * 3) / 4;
                    return Wrap(
                      spacing: Tokens.gap,
                      runSpacing: Tokens.gap,
                      children: [
                        for (final p in speedPresets)
                          SizedBox(
                            width: w,
                            child: ChoiceChip(
                              label: SizedBox(
                                width: double.infinity,
                                child: Text(formatSpeed(p), textAlign: TextAlign.center),
                              ),
                              padding: EdgeInsets.zero,
                              labelPadding: EdgeInsets.zero,
                              selected: roundSpeed(rate) == p,
                              onSelected: (_) => _set(p),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: roundSpeed(rate) == 1 ? null : () => _set(1), child: const Text('Reset to 1×')),
                ),
                if (widget.showOptions) ...[
                  const Divider(height: 1),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Picture & sound'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: widget.onPicture,
                  ),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Audio & subtitles'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: widget.onTracks,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
