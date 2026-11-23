String resolveNotificationRoute(String doctype, String name) {
  if (doctype == 'Material Request' || doctype == 'Stock Entry') {
    return '/material-request';
  }
  return '/document/${Uri.encodeComponent(doctype)}/${Uri.encodeComponent(name)}';
}
