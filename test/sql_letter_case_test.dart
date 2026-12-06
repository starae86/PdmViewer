import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/ui/views/sql_letter_case.dart';

void main() {
  test(
    'changes SQL syntax but preserves literals, quoted identifiers and comments',
    () {
      const sql = '''-- Mixed Case Header
Create Table MyTable (
  MyColumn VARCHAR(20) DEFAULT 'MiXeD',
  "QuotedName" int, `BackTick` text
); /* Comment ABC */''';
      final lower = convertSqlLetterCase(sql, SqlLetterCase.lower);
      expect(lower, contains('create table mytable'));
      expect(lower, contains("varchar(20) default 'MiXeD'"));
      expect(lower, contains('"QuotedName" int, `BackTick` text'));
      expect(lower, startsWith('-- Mixed Case Header'));
      expect(lower, contains('/* Comment ABC */'));
      final upper = convertSqlLetterCase(lower, SqlLetterCase.upper);
      expect(upper, contains('CREATE TABLE MYTABLE'));
      expect(upper, contains("DEFAULT 'MiXeD'"));
    },
  );

  test('preserves doubled and backslash-escaped quotes and date masks', () {
    const sql =
        r"select 'Don''t Change', 'a\'B', TO_CHAR(sysdate,'yyyymmddHH24miss') from Dual";
    final upper = convertSqlLetterCase(sql, SqlLetterCase.upper);
    expect(upper, contains(r"'Don''t Change', 'a\'B'"));
    expect(upper, contains("TO_CHAR(SYSDATE,'yyyymmddHH24miss') FROM DUAL"));
  });

  test('preserves Oracle alternative quotes and PostgreSQL dollar strings', () {
    const sql =
        r"SELECT q'[Keep 'Mixed' Text]', q'!Also 'Mixed'!', $$Begin Mixed; End$$, $body$Body ABC$body$ FROM MyTable";
    final lower = convertSqlLetterCase(sql, SqlLetterCase.lower);
    expect(lower, startsWith("select q'[Keep 'Mixed' Text]'"));
    expect(
      lower,
      contains(
        r"q'!Also 'Mixed'!', $$Begin Mixed; End$$, $body$Body ABC$body$",
      ),
    );
    expect(lower, endsWith('from mytable'));
  });

  test('handles nested block comments and incomplete fragments safely', () {
    expect(
      convertSqlLetterCase(
        'SELECT /* Outer /* Inner */ Outer */ ABC',
        SqlLetterCase.lower,
      ),
      'select /* Outer /* Inner */ Outer */ abc',
    );
    expect(
      convertSqlLetterCase("select 'Unclosed ABC", SqlLetterCase.upper),
      "SELECT 'Unclosed ABC",
    );
    expect(convertSqlLetterCase('', SqlLetterCase.lower), '');
  });
}
