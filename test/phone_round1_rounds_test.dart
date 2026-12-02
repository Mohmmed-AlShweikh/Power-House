import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/rounds/overview.dart';
import 'package:generator_portal/models/generator_model.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/providers/auth_provider.dart';
import 'package:generator_portal/providers/tenant_provider.dart';
import 'package:generator_portal/theme/portal_theme.dart';
import 'support/billing_fixture.dart';
import 'support/multi_auth_fixture.dart';

void main() {
  for (final state in ['manual', 'linked']) {
    testWidgets('subscriber menu has one correct link action: $state',
        (t) async {
      final f = BillingFixture();
      await f.seed();
      final auth = MultiAuthFixture(AuthState(
          user: PhoneUser('o'),
          profile: UserProfile(
              uid: 'o',
              name: 'مالك',
              generatorId: 'g',
              role: UserRole.admin,
              createdAt: DateTime(2026)),
          loading: false,
          startupResolved: true));
      await t.pumpWidget(ProviderScope(
          overrides: [
            firestoreProvider.overrideWithValue(f.db),
            authProvider.overrideWith((_) => auth),
            tenantAccessProvider.overrideWithValue(const AsyncData(
                GeneratorAccount(
                    id: 'g',
                    name: 'مولد',
                    sector: 'حي',
                    status: GeneratorApproval.approved)))
          ],
          child: MaterialApp(
              theme: buildPortalTheme(Brightness.light),
              home: Scaffold(
                  body: SubscriberOverviewCard(id: 's', data: {
                'name': 'اسم',
                'number': '1',
                'address': 'حي',
                'phone': '',
                'previousMilli': 20000,
                'userId': state == 'manual' ? '' : 'c',
                'linkPending': state == 'pending',
                'readerUid': 'o'
              })))));
      await t.pumpAndSettle();
      await t.tap(find.byType(PopupMenuButton<String>));
      await t.pumpAndSettle();
      expect(find.text('فك ربط الاشتراك'),
          state == 'linked' ? findsOneWidget : findsNothing);
      expect(find.text('إسناد قارئ'), findsOneWidget);
      expect(find.text('تعديل'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
