enum MediaKind { local, network }

class MediaEntry {
  const MediaEntry({
    required this.title,
    required this.source,
    required this.kind,
  });

  final String title;
  final String source;
  final MediaKind kind;

  bool get isNetwork => kind == MediaKind.network;
}
