String normalizeDisplayName(String? value) {
  final normalized = value?.trim() ?? '';
  if (normalized.isEmpty || RegExp(r'^[_\-–—]+$').hasMatch(normalized)) {
    return 'مستخدم النظام';
  }
  return normalized;
}

String commentAuthorLabel({String? rawAuthor, String? resolvedName}) {
  final resolved = normalizeDisplayName(resolvedName);
  if (resolved != 'مستخدم النظام') return resolved;
  return normalizeDisplayName(rawAuthor);
}
