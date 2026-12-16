import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/tenant_provider.dart';
import 'repository.dart';

final distributionRepositoryProvider = Provider(
  (ref) => DistributionRepository(ref.watch(tenantStoreProvider)),
);
