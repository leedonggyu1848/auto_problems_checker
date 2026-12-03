import 'dart:convert';

import 'package:material_ui/material_ui.dart';

const _key = Color(0xff1f5f8b),
    _string = Color(0xff2e6b3a),
    _number = Color(0xffa35a00),
    _literal = Color(0xff7b3fa0),
    _punct = Color(0xff7a857e),
    _reviewBg = Color(0xffffe08a);

const jsonTextStyle = TextStyle(
  fontFamily: 'Menlo',
  fontFamilyFallback: ['Courier New', 'monospace'],
  fontSize: 13,
  height: 1.45,
  color: Color(0xff20362d),
);

final _token = RegExp(
  r'("(?:[^"\\]|\\.)*")(\s*:)?|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|\b(true|false|null)\b|([{}\[\],])',
);

/// Colors JSON text: keys, strings, numbers, literals and punctuation, with
/// the `"review"` key of questions awaiting a check highlighted. Invalid JSON is still colored token by
/// token so it can be edited.
List<TextSpan> jsonSpans(String text) {
  final spans = <TextSpan>[];
  var last = 0;
  for (final m in _token.allMatches(text)) {
    if (m.start > last) {
      spans.add(TextSpan(text: text.substring(last, m.start)));
    }
    if (m.group(1) != null) {
      final isKey = m.group(2) != null;
      final value = m.group(1)!;
      spans.add(
        TextSpan(
          text: value,
          style: isKey && value == '"review"'
              ? const TextStyle(
                  color: Color(0xff7a4a00),
                  backgroundColor: _reviewBg,
                  fontWeight: FontWeight.bold,
                )
              : isKey
              ? const TextStyle(color: _key, fontWeight: FontWeight.w600)
              : const TextStyle(color: _string),
        ),
      );
      if (isKey) {
        spans.add(
          TextSpan(
            text: m.group(2),
            style: const TextStyle(color: _punct),
          ),
        );
      }
    } else if (m.group(3) != null) {
      spans.add(
        TextSpan(
          text: m.group(3),
          style: const TextStyle(color: _number),
        ),
      );
    } else if (m.group(4) != null) {
      spans.add(
        TextSpan(
          text: m.group(4),
          style: const TextStyle(color: _literal),
        ),
      );
    } else {
      spans.add(
        TextSpan(
          text: m.group(5),
          style: const TextStyle(color: _punct),
        ),
      );
    }
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return spans;
}

/// Re-indents valid JSON; returns null when the text does not parse.
String? prettyJson(String text) {
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
  } on FormatException {
    return null;
  }
}

/// A text controller that shows its JSON with syntax colors while editing.
class JsonEditingController extends TextEditingController {
  JsonEditingController({super.text});
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // Keep the platform's composing underline while an IME is composing.
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(style: style, children: jsonSpans(text));
  }
}

/// Read-only, selectable view of JSON with syntax colors.
class JsonViewDialog extends StatelessWidget {
  final String text;
  const JsonViewDialog(this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final pretty = prettyJson(text) ?? text;
    return Dialog(
      child: SizedBox(
        width: 900,
        height: 720,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '채점 기준 JSON',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: '닫기',
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Container(
                width: double.infinity,
                color: const Color(0xfff7f8f5),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: SelectableText.rich(
                    TextSpan(style: jsonTextStyle, children: jsonSpans(pretty)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
