import '../../widgets/generator_schedule_panel.dart';
import '../../../features/rounds/subscription_activation.dart';
import '../../widgets/profile_edit_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/alert_model.dart';
import '../../../models/bill_model.dart';
import '../../../features/rounds/models.dart';
import '../../../features/rounds/providers.dart';
import '../../../features/billing_settings/models.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/data_provider.dart';
import '../../../theme/portal_tokens.dart';
import '../../../theme/portal_theme.dart';
import '../../widgets/portal_components.dart';
import '../../widgets/notification_bell.dart';

class HomeTab extends ConsumerWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final profile = auth.profile;
    final uid = profile?.uid ?? '';
    final linked = ref.watch(myActivatedSubscriberProvider).valueOrNull;
    final name = linked?['name'] as String? ?? profile?.name ?? 'زائر';
    final address = linked?['address'] as String? ?? profile?.address ?? '';
    final theme = Theme.of(context);

    final generator = settledValue<GeneratorState?>(
      ref.watch(generatorProvider),
      null,
    );
    final unitName = generator?.unitName ?? 'وحدة';
    final currentPrice = generator?.pricePerKwh ?? 2.0;

    final billsAsync = ref.watch(billsProvider(uid));
    final alertsAsync = ref.watch(alertsProvider(uid));
    final consumptionAsync = ref.watch(consumptionProvider(uid));

    final now = DateTime.now();
    final currentMonth = currentMonthArabic(now);
    final cycleState = auth.user == null
        ? const AsyncData(<CycleBill>[])
        : ref.watch(publishedCycleBillsProvider);
    final roundBills = cycleState.valueOrNull ?? const <CycleBill>[];
    final manualBills = billsAsync.valueOrNull ?? const <Bill>[];
    final currentManual = manualBillsWithoutCycleDuplicates(
      manualBills,
      roundBills,
    ).where((b) => b.month == currentMonth && b.year == now.year);
    final currentRound = roundBills.where(
      (b) => b.date.month == now.month && b.date.year == now.year,
    );
    final summary = tallyMonthlyBills(manualBills, roundBills, now);
    final hasInvoices = currentManual.isNotEmpty || currentRound.isNotEmpty;
    final loadingBills = billsAsync.isLoading || cycleState.isLoading;
    final totalKwh = hasInvoices
        ? '${(currentManual.fold<double>(0, (sum, b) => sum + b.kwh) + currentRound.fold<double>(0, (sum, b) => sum + ((b.snapshot['differenceMilli'] as num? ?? 0) / 1000))).toStringAsFixed(0)} $unitName'
        : '${loadingBills ? '…' : '—'} $unitName';
    final billed = summary.unpaidAgorot + summary.paidAgorot;
    final billAmount = hasInvoices
        ? '₪ ${billed % 100 == 0 ? billed ~/ 100 : formatFixed(billed, 2)}'
        : '₪ ${loadingBills ? '…' : '—'}';

    final dailyKwh = consumptionAsync.when(
      data: (c) => c.dailyUsage > 0
          ? '${c.dailyUsage.toStringAsFixed(1)} $unitName'
          : '— $unitName',
      loading: () => '… $unitName',
      error: (_, __) => '— $unitName',
    );

    final ampereLimit = profile?.ampereLimit ?? 0;
    final ampereStr = ampereLimit > 0 ? '$ampereLimit A' : '—';

    final recentAlerts = alertsAsync.when(
      data: (alerts) => alerts.take(3).toList(),
      loading: () => <AppAlert>[],
      error: (_, __) => <AppAlert>[],
    );
    final alertsLoading = alertsAsync.isLoading;

    final unreadCount = alertsAsync.when(
      data: (a) => a.where((x) => !x.read).length,
      loading: () => 0,
      error: (_, __) => 0,
    );

    return Theme(
      data: buildPortalTheme(theme.brightness),
      child: Builder(
        builder: (context) {
          final palette = Theme.of(context).colorScheme;
          return Scaffold(
            body: Column(
              children: [
                PortalIdentityBar(
                  title: 'الرئيسية',
                  subtitle:
                      '${_greeting()}، $name${address.isNotEmpty ? '\n$address' : ''}',
                  actions: [NotificationBell(iconColor: palette.onSurface)],
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      PortalTokens.gutter,
                      PortalTokens.sm,
                      PortalTokens.gutter,
                      PortalTokens.navClearance +
                          MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      GeneratorSchedulePanel(schedule: generator?.schedule),
                      if (linked == null) const ContactCompletionPrompt(),
                      PortalSection('الاستهلاك الشهري ($currentMonth)'),
                      PortalMetricPair(
                        first: PortalMetric(
                          label: 'هذا الشهر',
                          value: totalKwh,
                          icon: Icons.electric_bolt_outlined,
                        ),
                        second: PortalMetric(
                          label: 'الفاتورة',
                          value: billAmount,
                          icon: Icons.receipt_long_outlined,
                        ),
                      ),
                      const PortalSection('تفاصيل الاشتراك'),
                      PortalPanel(
                        child: Column(
                          children: [
                            PortalDataRow(
                              label: 'الاستهلاك اليومي',
                              value: dailyKwh,
                              icon: Icons.today_outlined,
                            ),
                            const Divider(height: PortalTokens.line),
                            PortalDataRow(
                              label: 'حد الأمبير',
                              value: ampereStr,
                              icon: Icons.speed_outlined,
                            ),
                            const Divider(height: PortalTokens.line),
                            PortalDataRow(
                              label: 'سعر $unitName',
                              value: '₪ ${currentPrice.toStringAsFixed(2)}',
                              icon: Icons.payments_outlined,
                            ),
                          ],
                        ),
                      ),
                      PortalSection(
                        'آخر التنبيهات',
                        trailing: unreadCount > 0
                            ? PortalStatusChip(
                                label: '$unreadCount',
                                tone: PortalTone.warning,
                                icon: Icons.notifications_outlined,
                              )
                            : null,
                      ),
                      PortalPanel(
                        child: alertsLoading
                            ? const PortalLoadingState()
                            : recentAlerts.isEmpty
                                ? const PortalEmptyState(
                                    'لا توجد تنبيهات',
                                    icon: Icons.notifications_none,
                                  )
                                : Column(
                                    children: recentAlerts
                                        .map((a) => _AlertItem(alert: a))
                                        .toList(),
                                  ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _greeting() {
  final h = DateTime.now().hour;
  if (h >= 5 && h < 12) return 'صباح الخير';
  if (h >= 12 && h < 17) return 'مساء النور';
  if (h >= 17 && h < 21) return 'مساء الخير';
  return 'تصبح على خير';
}

class _AlertItem extends StatelessWidget {
  final AppAlert alert;
  const _AlertItem({required this.alert});

  IconData get _icon => switch (alert.type) {
        AlertType.generatorOn => Icons.power,
        AlertType.generatorOff => Icons.power_off,
        AlertType.lowFuel => Icons.local_gas_station,
        AlertType.newBill || AlertType.paymentSubmitted || AlertType.roundReadingsComplete => Icons.receipt,
        AlertType.receiptApproved => Icons.check_circle,
        AlertType.receiptRejected => Icons.cancel,
        AlertType.newSubscriber => Icons.person_add,
        AlertType.complaint => Icons.report,
        AlertType.newOwnerRequest => Icons.person_add_alt_1,
        AlertType.newConsumerRequest => Icons.person_add,
        AlertType.requestApproved => Icons.check_circle,
        AlertType.requestRejected => Icons.cancel,
        AlertType.passwordReset => Icons.lock_reset,
      };

  String _timeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inDays > 1) return 'قبل ${diff.inDays} أيام';
    if (diff.inDays == 1) return 'أمس';
    if (diff.inHours > 1) return 'قبل ${diff.inHours} ساعات';
    if (diff.inHours == 1) return 'قبل ساعة';
    if (diff.inMinutes > 1) return 'قبل ${diff.inMinutes} دقائق';
    return 'الآن';
  }

  @override
  Widget build(BuildContext context) => PortalRecordRow(
        title: alert.title,
        subtitle: alert.body,
        icon: _icon,
        trailing: _timeAgo(alert.createdAt),
        statusLabel: alert.read ? 'مقروء' : 'جديد',
        statusTone: alert.read ? PortalTone.stopped : PortalTone.warning,
      );
}
