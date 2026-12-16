import 'package:flutter/material.dart';
import 'package:html/parser.dart' show parse;

class PlanDescriptionWidget extends StatelessWidget {
  final String content;
  const PlanDescriptionWidget({super.key, required this.content});
  @override
  Widget build(BuildContext context) {
    final document = parse(content.replaceAll(
        RegExp(r'<br\s*/?>|</(?:li|p|div)>', caseSensitive: false), '\n'));
    for (final element in document.querySelectorAll('script, style')) {
      element.remove();
    }
    final lines = (document.body?.text ?? '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    final color = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Icon(Icons.check_rounded,
                      size: 16, color: color.primary)),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(line,
                      style: TextStyle(
                          color: color.onSurfaceVariant, height: 1.45))),
            ]),
          ),
      ],
    );
  }
}
