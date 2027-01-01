String resolveNotificationRoute(String doctype, String name) {
  if (doctype == 'Material Request') return '/material-request';
  if (doctype == 'Stock Entry') return '/material-request?tab=1';
  if (doctype == 'Staff Order') {
    return '/orders/${Uri.encodeComponent(name)}';
  }
  return '/document/${Uri.encodeComponent(doctype)}/${Uri.encodeComponent(name)}';
}
