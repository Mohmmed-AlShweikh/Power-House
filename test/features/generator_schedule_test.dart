import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:generator_portal/models/generator_schedule.dart';
import 'package:generator_portal/services/firebase_service.dart';
import 'package:generator_portal/providers/data_provider.dart';
import 'package:generator_portal/views/screens/admin/generator_settings_sheet.dart';
import 'package:generator_portal/views/widgets/generator_schedule_panel.dart';

import '../support/billing_fixture.dart';

class _ControlledScheduleService extends FirebaseService {
  _ControlledScheduleService(FirebaseFirestore db)
      : super.forTesting(db, () => 'o');

  final pending = Completer<void>();
  int calls = 0;

  @override
  Future<void> updateOperatingSchedule(GeneratorSchedule schedule) async {
    calls++;
    await pending.future;
    return super.updateOperatingSchedule(schedule);
  }
}

void main() {
  test('adjacent hours group without omitting gaps or midnight', () {
    const base = GeneratorSchedule(0);
    final schedule = base.toggle(9).toggle(10).toggle(23);
    expect(schedule.periods, [
      (start: 8, end: 9, operating: false),
      (start: 9, end: 11, operating: true),
      (start: 11, end: 23, operating: false),
      (start: 23, end: 24, operating: true),
      (start: 24, end: 25, operating: false),
    ]);
    expect(base.periods.single, (start: 8, end: 25, operating: false));
    expect(GeneratorSchedule.fromStorage(null), isNull);
    expect(GeneratorSchedule.fromStorage(131072), isNull);
  });

  test('new hour slots preserve the legacy mask and noon', () {
    final legacy = GeneratorSchedule.fromStorage(1 | (1 << 3))!;
    expect(legacy.operatesAt(8), isFalse);
    expect(legacy.operatesAt(9), isTrue);
    expect(legacy.operatesAt(12), isTrue);
    expect(legacy.operatesAt(0), isFalse);
    final updated = legacy.toggle(8).toggle(24);
    expect(updated.operatingHours, 98313);
    expect(updated.operatesAt(8), isTrue);
    expect(updated.operatesAt(9), isTrue);
    expect(updated.operatesAt(12), isTrue);
    expect(updated.operatesAt(0), isTrue);
    expect(updated.periods.last, (start: 24, end: 25, operating: true));
    expect(scheduleHourLabel(24), '12:00 منتصف الليل');
    expect(scheduleHourLabel(12), '12:00 م');
  });

  testWidgets(
    'read-only panel displays periods and distinguishes all-off from unset',
    (tester) async {
      Future<void> display(GeneratorSchedule? schedule) => tester.pumpWidget(
            MaterialApp(
              home: Scaffold(body: GeneratorSchedulePanel(schedule: schedule)),
            ),
          );
      await display(null);
      expect(find.text('جدول التشغيل غير محدد بعد'), findsOneWidget);
      await display(const GeneratorSchedule(0));
      expect(find.text('توقف'), findsOneWidget);
      expect(find.textContaining('1:00 ص'), findsOneWidget);
      expect(find.text('تعديل'), findsNothing);
    },
  );

  test(
    'schedule-only edit preserves billing and owner can atomically save both',
    () async {
      final fixture = BillingFixture();
      await fixture.seed();
      final service = FirebaseService.forTesting(fixture.db, () => 'o');
      final consumer = FirebaseService.forTesting(fixture.db, () => 'c');
      final generator = fixture.db.collection('generators').doc('g');
      final billing = fixture.db.collection('billingSettings').doc('g');
      final initialBilling = (await billing.get()).data();
      await service.updateOperatingSchedule(const GeneratorSchedule(3));
      expect((await generator.get()).data()!['operatingHours'], 3);
      expect((await billing.get()).data(), initialBilling);
      await expectLater(
        consumer.updateOperatingSchedule(const GeneratorSchedule(0)),
        throwsStateError,
      );
      await expectLater(
        service.updatePricePerKwh(-1, schedule: const GeneratorSchedule(2)),
        throwsA(isA<Exception>()),
      );
      expect((await generator.get()).data()!['operatingHours'], 3);
      await service.updatePricePerKwh(3, schedule: const GeneratorSchedule(4));
      expect((await generator.get()).data()!['operatingHours'], 4);
      expect((await billing.get()).data()!['priceAgorot'], 300);
    },
  );
  testWidgets('saving owner hours updates a listening schedule card', (
    tester,
  ) async {
    final fixture = BillingFixture();
    await fixture.seed();
    final generator = fixture.db.collection('generators').doc('g');
    final service = FirebaseService.forTesting(fixture.db, () => 'o');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          firebaseServiceProvider.overrideWithValue(service),
          generatorProvider.overrideWith(
            (ref) => generator.snapshots().map(
                  (doc) => GeneratorState(
                    schedule: GeneratorSchedule.fromStorage(
                      doc.data()?['operatingHours'],
                    ),
                  ),
                ),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              return Scaffold(
                body: GeneratorSchedulePanel(
                  schedule: ref.watch(generatorProvider).valueOrNull?.schedule,
                  onEdit: () => showGeneratorSettings(context, ref),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعديل'));
    await tester.pumpAndSettle();
    for (final label in ['8:00 ص', '9:00 ص', '12:00 منتصف الليل']) {
      final hour = find.widgetWithText(FilterChip, label);
      await tester.ensureVisible(hour);
      await tester.tap(hour);
      await tester.pumpAndSettle();
    }
    final save = find.text('حفظ التعديلات');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await generator.get()).data()!['operatingHours'], 98305);
    expect(find.text('8:00 ص – 10:00 ص'), findsOneWidget);
    expect(find.text('12:00 منتصف الليل – 1:00 ص'), findsOneWidget);
    expect(find.text('تشغيل'), findsNWidgets(2));
    expect(find.text('توقف'), findsOneWidget);
  });

  testWidgets('schedule save gives feedback and blocks repeated presses',
      (tester) async {
    final fixture = BillingFixture();
    await fixture.seed();
    final service = _ControlledScheduleService(fixture.db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          firebaseServiceProvider.overrideWithValue(service),
          generatorProvider.overrideWith(
            (ref) => Stream.value(const GeneratorState()),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: ref.watch(generatorProvider).hasValue
                    ? () => showGeneratorSettings(context, ref)
                    : null,
                child: const Text('تعديل الإعدادات'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعديل الإعدادات'));
    await tester.pumpAndSettle();
    final hour = find.widgetWithText(FilterChip, '8:00 ص');
    await tester.ensureVisible(hour);
    await tester.tap(hour);
    await tester.pumpAndSettle();
    final save = find.byType(FilledButton);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(find.text('جارٍ الحفظ…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await tester.tap(save);
    expect(service.calls, 1);
    service.pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('تم حفظ التعديلات.'), findsOneWidget);
  });
}
