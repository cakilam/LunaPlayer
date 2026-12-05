String formatDuration(Duration duration) {
  final safeDuration = duration.isNegative ? Duration.zero : duration;
  final hours = safeDuration.inHours;
  final minutes = safeDuration.inMinutes
      .remainder(60)
      .toString()
      .padLeft(2, '0');
  final seconds = safeDuration.inSeconds
      .remainder(60)
      .toString()
      .padLeft(2, '0');

  if (hours > 0) {
    return '$hours:$minutes:$seconds';
  }
  return '$minutes:$seconds';
}

String mediaTitleFromSource(String source) {
  final trimmed = source.trim();
  if (trimmed.isEmpty) {
    return '未命名媒体';
  }

  final uri = Uri.tryParse(trimmed);
  String candidate;

  if (uri != null && uri.scheme.isNotEmpty) {
    if (uri.scheme == 'file') {
      candidate = uri.toFilePath();
    } else if (uri.pathSegments.isNotEmpty) {
      candidate = uri.pathSegments.last;
    } else {
      candidate = uri.host;
    }
  } else {
    candidate = trimmed;
  }

  candidate = candidate.replaceAll('\\', '/');
  candidate = candidate.split('/').last.split('?').first;
  if (candidate.isEmpty) {
    candidate = uri?.host ?? trimmed;
  }

  try {
    candidate = Uri.decodeComponent(candidate);
  } on FormatException {
    // Keep the original text if a server returns an invalid percent escape.
  } on ArgumentError {
    // Uri.pathSegments may already decode names; decoding twice is harmless
    // except when Dart rejects the already-decoded input.
  }

  return candidate.trim().isEmpty ? '未命名媒体' : candidate.trim();
}

String sourceHost(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null || uri.host.isEmpty) {
    return '网络媒体';
  }
  return uri.host;
}

bool isHlsSource(String source) {
  final uri = Uri.tryParse(source);
  return uri != null && uri.path.toLowerCase().endsWith('.m3u8');
}

String? validateNetworkMediaAddress(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    return '请输入播放地址';
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) {
    return '地址需要以 http:// 或 https:// 开头';
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return '当前只支持 http:// 或 https:// 地址';
  }
  if (uri.host.isEmpty) {
    return '播放地址缺少有效的主机名';
  }
  return null;
}
