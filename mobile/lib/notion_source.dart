String? notionPageId(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.toString().length > 2048 ||
      ![
        'notion.so',
        'notion.site',
      ].any((h) => uri.host == h || uri.host.endsWith('.$h'))) {
    return null;
  }
  final match = RegExp(
    r'(?:^|[/\-])([a-fA-F0-9]{32}|[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12})/?$',
  ).firstMatch(uri.path);
  return match?[1]?.replaceAll('-', '').toLowerCase();
}
