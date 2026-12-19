Map<String, dynamic> paymentSubmittedAlert({
  required String generatorId,
  required String ownerUid,
  required String sourceId,
  int? legacyVersion,
}) {
  return {
    'generatorId': generatorId,
    'userId': ownerUid,
    'sourceId': sourceId,
    if (legacyVersion != null) 'legacyVersion': legacyVersion,
    'title': 'دفعة جديدة بانتظار المراجعة',
    'body': 'راجع الدفعة من صفحة الفواتير.',
    'type': 'paymentSubmitted',
    'read': false,
    'createdAt': DateTime.now().millisecondsSinceEpoch,
  };
}
