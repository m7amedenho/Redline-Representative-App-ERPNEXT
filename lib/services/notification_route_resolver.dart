String resolveNotificationRoute(String doctype, String name) {
  if (doctype == 'Material Request' || doctype == 'Stock Entry') {
    return '/material-request';
  }
  if (doctype == 'Staff Order') {
    return '/orders/${Uri.encodeComponent(name)}';
  }
  return '/document/${Uri.encodeComponent(doctype)}/${Uri.encodeComponent(name)}';
}
