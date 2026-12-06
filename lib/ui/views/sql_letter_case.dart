enum SqlLetterCase { upper, lower }

final _dollarQuote = RegExp(r'\$(?:[a-zA-Z_][a-zA-Z_0-9]*)?\$');

/// Convert SQL syntax without changing literal values or quoted identifiers.
String convertSqlLetterCase(String sql, SqlLetterCase letterCase) {
  final output = StringBuffer();
  String convert(String text) => letterCase == SqlLetterCase.upper
      ? text.toUpperCase()
      : text.toLowerCase();
  var index = 0;
  var plainStart = 0;
  while (index < sql.length) {
    int? end;
    final char = sql[index];
    if (sql.startsWith('--', index)) {
      final newline = sql.indexOf('\n', index + 2);
      end = newline < 0 ? sql.length : newline;
    } else if (sql.startsWith('/*', index)) {
      var depth = 1;
      var cursor = index + 2;
      while (cursor < sql.length && depth > 0) {
        if (sql.startsWith('/*', cursor)) {
          depth++;
          cursor += 2;
        } else if (sql.startsWith('*/', cursor)) {
          depth--;
          cursor += 2;
        } else {
          cursor++;
        }
      }
      end = cursor;
    } else if ((char == 'q' || char == 'Q') &&
        index + 2 < sql.length &&
        sql[index + 1] == "'" &&
        (index == 0 || !_identifierPart(sql.codeUnitAt(index - 1)))) {
      final opening = sql[index + 2];
      final closing =
          const {'[': ']', '{': '}', '(': ')', '<': '>'}[opening] ?? opening;
      final close = sql.indexOf("$closing'", index + 3);
      end = close < 0 ? sql.length : close + 2;
    } else if (char == "'" || char == '"' || char == '`') {
      var cursor = index + 1;
      while (cursor < sql.length) {
        if (sql[cursor] == r'\' && cursor + 1 < sql.length) {
          cursor += 2;
        } else if (sql[cursor] == char) {
          cursor++;
          if (cursor < sql.length && sql[cursor] == char) {
            cursor++;
          } else {
            break;
          }
        } else {
          cursor++;
        }
      }
      end = cursor;
    } else if (char == r'$' &&
        (index == 0 || !_identifierPart(sql.codeUnitAt(index - 1)))) {
      final tag = _dollarQuote.matchAsPrefix(sql, index)?.group(0);
      if (tag != null) {
        final close = sql.indexOf(tag, index + tag.length);
        end = close < 0 ? sql.length : close + tag.length;
      }
    }
    if (end == null) {
      index++;
      continue;
    }
    output.write(convert(sql.substring(plainStart, index)));
    output.write(sql.substring(index, end));
    index = end;
    plainStart = end;
  }
  output.write(convert(sql.substring(plainStart)));
  return output.toString();
}

bool _identifierPart(int char) =>
    char >= 65 && char <= 90 ||
    char >= 97 && char <= 122 ||
    char >= 48 && char <= 57 ||
    char == 95 ||
    char == 36;
