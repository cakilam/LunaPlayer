enum MediaKind { local, network }

class MediaEntry {
  const MediaEntry({
    required this.title,
    required this.source,
    required this.kind,
    this.audioSource,
  });

  final String title;
  final String source;
  final MediaKind kind;
  final String? audioSource;

  bool get isNetwork => kind == MediaKind.network;

  MediaEntry copyWith({
    String? title,
    String? source,
    MediaKind? kind,
    String? audioSource,
  }) {
    return MediaEntry(
      title: title ?? this.title,
      source: source ?? this.source,
      kind: kind ?? this.kind,
      audioSource: audioSource ?? this.audioSource,
    );
  }
}
