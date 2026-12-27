import 'package:flutter/material.dart';
import '../models/answer_basis.dart';

/// A small tag that says how an answer was made.
class AnswerBasisLabel extends StatelessWidget {
  final AnswerBasis basis;
  const AnswerBasisLabel(this.basis, {super.key});

  @override
  Widget build(BuildContext context) {
    final care = basis.needsCare;
    final textColor = care ? Colors.brown.shade900 : Colors.teal.shade900;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: care ? Colors.amber.shade100 : Colors.teal.shade50,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(care ? Icons.info_outline : Icons.menu_book, size: 14, color: textColor),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              basis.label,
              style: TextStyle(fontSize: 12, color: textColor, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// One line of English or Amharic. Word-by-word text made by a program is drawn
/// smaller and named as such, so nobody takes it for a translation.
class GlossLine extends StatelessWidget {
  final String language;
  final String text;
  final bool isMachine;
  const GlossLine({super.key, required this.language, required this.text, required this.isMachine});

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    if (!isMachine) return SelectableText('$language: $text', style: const TextStyle(fontSize: 13));
    return SelectableText(
      '$language, word by word: $text',
      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}

/// One quiet line under an answer that says why an online service gave none.
class OnlineProblemLine extends StatelessWidget {
  final String text;
  const OnlineProblemLine(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cloud_off_outlined, size: 14, color: color),
          const SizedBox(width: 5),
          Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: color))),
        ],
      ),
    );
  }
}

/// Shows the letter count of a text box only when it is nearly full.
Widget? countWhenNearlyFull(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) {
  if (maxLength == null || currentLength < maxLength * 0.9) return null;
  return Text('$currentLength of $maxLength', style: const TextStyle(fontSize: 12));
}
