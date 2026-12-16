import '../models/user_model.dart';

/// Startup is unresolved until Firebase's first event and role lookup complete.
/// Form submission loading alone must not unmount login/registration forms.
String? authRedirect({
  required String path,
  required bool startupResolved,
  required bool loading,
  required bool loggedIn,
  required UserProfile? profile,
  bool needsRegistration = false,
  bool pendingReaderEnrollment = false,
  bool tenantLoading = false,
  bool tenantAvailable = true,
  bool accountError = false,
}) {
  if (!startupResolved || (loggedIn && profile == null && loading)) {
    return path == '/splash' ? null : '/splash';
  }
  if (loggedIn && needsRegistration) {
    final enrollment = pendingReaderEnrollment
        ? '/reader-registration-retry'
        : '/onboarding';
    return path == enrollment ? null : enrollment;
  }
  if (loggedIn && accountError) {
    return path == '/account-status' ? null : '/account-status';
  }
  if (loggedIn && profile != null) {
    if (profile.role != UserRole.superAdmin) {
      if (profile.approvalStatus != ApprovalStatus.approved ||
          (profile.role == UserRole.consumer &&
              profile.subscriptionStatus != SubscriptionStatus.active)) {
        return path == '/account-status' ? null : '/account-status';
      }
      if (tenantLoading) return path == '/splash' ? null : '/splash';
      if (!tenantAvailable) {
        return path == '/account-status' ? null : '/account-status';
      }
    }
    final correctPath = switch (profile.role) {
      UserRole.superAdmin => '/super_admin',
      UserRole.admin => '/admin',
      UserRole.consumer => '/consumer',
      UserRole.meterReader => '/reader',
    };
    final allowed = profile.role == UserRole.superAdmin
        ? <String>{'/super_admin', '/generator-requests'}
        : <String>{
            correctPath,
            if (profile.role == UserRole.admin) ...['/billing-settings','/meter-staff','/rounds','/finance','/distribution']
          };
    if(profile.role == UserRole.admin && (path.startsWith('/round/') || path.startsWith('/bill-sharing/') || path == '/cycle-statement')) return null;
    if(profile.role == UserRole.consumer && path == '/cycle-statement') return null;
    return allowed.contains(path) ? null : correctPath;
  } else if (!loading &&
      path != '/login' &&
      path != '/register' &&
      path != '/forgot-password') {
    return '/login';
  }
  return null;
}
