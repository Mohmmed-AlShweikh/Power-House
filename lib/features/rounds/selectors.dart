import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../views/widgets/portal_keyboard.dart';
import '../billing_shared/widgets.dart';
import '../metering/providers.dart';

Future<String?> chooseReader(BuildContext context) =>
    showPortalFormDialog<String>(
        context: context,
        builder: (_) => Consumer(
            builder: (context, ref, _) => AlertDialog(
                    scrollable: true,
                    title: const Text('إسناد القراءة'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      ListTile(
                          title: const Text('صاحب المولد'),
                          onTap: () => Navigator.pop(
                              context, ref.read(authProvider).user!.uid)),
                      FeatureData(
                          value: ref.watch(meterStaffProvider),
                          retry: () => ref.invalidate(meterStaffProvider),
                          builder: (s) =>
                              Column(mainAxisSize: MainAxisSize.min, children: [
                                for (final d in s.docs
                                    .where((d) => d.data()['active'] == true))
                                  ListTile(
                                      title: Text(d.data()['name']),
                                      onTap: () => Navigator.pop(context, d.id))
                              ]))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('إلغاء'))
                    ])));
