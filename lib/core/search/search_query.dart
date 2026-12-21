final class SearchQuery {
  SearchQuery(String input) : text = input.trim().replaceAll(_space, ' ');

  static final _space = RegExp(r'\s+');
  final String text;
  late final List<String> _terms = text.toLowerCase().split(' ');
  bool get isEmpty => text.isEmpty;
  bool get isNotEmpty => text.isNotEmpty;

  bool matches(Iterable<Object?> fields) {
    if (isEmpty) return true;
    final index = fields.whereType<Object>().join(' ').toLowerCase();
    return _terms.every(index.contains);
  }
}
