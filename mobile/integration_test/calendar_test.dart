import 'package:ai_assistant/office_calendar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const mode = String.fromEnvironment('CALENDAR_FIXTURE');
  final date = DateTime(2027, 2, 18);
  testWidgets('EventKit source isolation, conflicts, gaps and day boundaries', (
    t,
  ) async {
    final calendars = await readCalendars();
    final work = calendars.singleWhere((s) => s.name == 'QA One');
    final personal = calendars.singleWhere((s) => s.name == 'QA Two');
    expect(work.id, isNot(personal.id));
    final events = await readEvents([work], date);
    expect(events.map((e) => e.title), ['Night', 'Design', 'Review', 'Lunch']);
    expect(events.first.start, DateTime(2027, 2, 17, 23, 30));
    expect(events.first.end, DateTime(2027, 2, 18, 0, 30));
    expect(events[1].location, 'QA Room');
    expect(events[1].overlaps(events[2]), isTrue);
    expect(events[1].overlaps(events[3]), isFalse);
    expect(
      openings(
        events,
        date,
      ).map((g) => '${clockTime(g.start)}-${clockTime(g.end)}'),
      ['11:00-12:00', '13:00-18:00'],
    );
    final combined = await readEvents([work, personal], date);
    expect(combined, hasLength(5));
    expect(combined.singleWhere((e) => e.source.id == personal.id).all, isTrue);
    expect(openings(combined, date), isEmpty);
    await expectLater(
      readEvents([CalendarSource('missing', 'gone', 'gone')], date),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'selection'),
      ),
    );
  }, skip: mode != 'grant');
  testWidgets('revoked EventKit access yields neither sources nor meetings', (
    t,
  ) async {
    expect(await officeChannel.invokeMethod<bool>('access', false), isFalse);
    await expectLater(readCalendars(), throwsFormatException);
    for (final method in ['sources', 'events']) {
      await expectLater(
        officeChannel.invokeMethod(method),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'denied'),
        ),
      );
    }
  }, skip: mode != 'revoke');
}
