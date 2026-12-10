enum DynamicRangeKind { hdr10, hlg, dolbyVision }

class DynamicRangeInfo {
  const DynamicRangeInfo({
    required this.kind,
    this.dolbyVisionProfile,
    this.dolbyVisionLevel,
    this.primaries,
    this.transfer,
  });

  final DynamicRangeKind kind;
  final String? dolbyVisionProfile;
  final String? dolbyVisionLevel;
  final String? primaries;
  final String? transfer;

  bool get isDolbyVision => kind == DynamicRangeKind.dolbyVision;

  String get badgeLabel {
    switch (kind) {
      case DynamicRangeKind.hdr10:
        return 'HDR10';
      case DynamicRangeKind.hlg:
        return 'HLG';
      case DynamicRangeKind.dolbyVision:
        final profile = dolbyVisionProfile?.trim();
        return profile == null || profile.isEmpty ? 'DV' : 'DV P$profile';
    }
  }

  String get detailLabel {
    final details = <String>[];
    switch (kind) {
      case DynamicRangeKind.hdr10:
        details.add('HDR10');
      case DynamicRangeKind.hlg:
        details.add('HLG HDR');
      case DynamicRangeKind.dolbyVision:
        final profile = dolbyVisionProfile?.trim();
        final level = dolbyVisionLevel?.trim();
        details.add(
          profile == null || profile.isEmpty
              ? 'Dolby Vision'
              : 'Dolby Vision Profile $profile',
        );
        if (level != null && level.isNotEmpty) {
          details.add('Level $level');
        }
    }
    if (primaries != null && primaries!.trim().isNotEmpty) {
      details.add(primaries!.trim().toUpperCase());
    }
    if (transfer != null && transfer!.trim().isNotEmpty) {
      details.add(transfer!.trim().toUpperCase());
    }
    return details.join(' | ');
  }
}

DynamicRangeInfo? detectDynamicRange({
  String? primaries,
  String? transfer,
  double? signalPeak,
  String? dolbyVisionProfile,
  String? dolbyVisionLevel,
}) {
  final normalizedPrimaries = primaries?.trim().toLowerCase();
  final normalizedTransfer = transfer?.trim().toLowerCase();
  final profile = _normalizeDolbyVisionProfile(dolbyVisionProfile);
  final level = _normalizePositiveNumber(dolbyVisionLevel);
  final isDolbyVision =
      profile != null ||
      (normalizedPrimaries?.contains('dolby') ?? false) ||
      (normalizedTransfer?.contains('dolby') ?? false) ||
      (normalizedPrimaries?.contains('dovi') ?? false) ||
      (normalizedTransfer?.contains('dovi') ?? false);

  if (isDolbyVision) {
    return DynamicRangeInfo(
      kind: DynamicRangeKind.dolbyVision,
      dolbyVisionProfile: profile,
      dolbyVisionLevel: level,
      primaries: primaries,
      transfer: transfer,
    );
  }

  final isPq =
      normalizedTransfer == 'pq' ||
      normalizedTransfer == 'smpte-st2084' ||
      normalizedTransfer == 'st2084' ||
      normalizedTransfer == 'smpte2084';
  final isHlg =
      normalizedTransfer == 'hlg' ||
      normalizedTransfer == 'arib-std-b67' ||
      normalizedTransfer == 'bt.2100-hlg';
  final hasWideGamut =
      normalizedPrimaries == 'bt.2020' ||
      normalizedPrimaries == 'bt2020' ||
      normalizedPrimaries == 'bt.2100';

  if (isPq) {
    return DynamicRangeInfo(
      kind: DynamicRangeKind.hdr10,
      primaries: primaries,
      transfer: transfer,
    );
  }
  if (isHlg) {
    return DynamicRangeInfo(
      kind: DynamicRangeKind.hlg,
      primaries: primaries,
      transfer: transfer,
    );
  }
  if (hasWideGamut && (signalPeak ?? 0) > 100) {
    return DynamicRangeInfo(
      kind: DynamicRangeKind.hdr10,
      primaries: primaries,
      transfer: transfer,
    );
  }
  return null;
}

DynamicRangeInfo? detectDynamicRangeFromFfmpegOutput(String output) {
  final lower = output.toLowerCase();
  final hasDolbyVision =
      lower.contains('dolby vision') ||
      lower.contains('dovi') ||
      lower.contains('dolbyvision') ||
      RegExp(r'\bdv(?:he|h1|av)\.\d').hasMatch(lower);
  if (hasDolbyVision) {
    final dovi = RegExp(
      r'dovi configuration record[^\r\n]*?profile:\s*(\d+(?:\.\d+)?)'
      r'[^\r\n]*?level:\s*(\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(output);
    final profileMatch = RegExp(
      r'(?:dolby vision|dovi)[^\r\n]*?profile[:\s]+(\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(output);
    final codecTag = RegExp(
      r'\bdv(?:he|h1|av)\.(\d{1,2})(?:\.(\d+))?',
      caseSensitive: false,
    ).firstMatch(output);
    return DynamicRangeInfo(
      kind: DynamicRangeKind.dolbyVision,
      dolbyVisionProfile: _normalizeDolbyVisionProfile(
        dovi?.group(1) ?? profileMatch?.group(1) ?? codecTag?.group(1),
      ),
      dolbyVisionLevel: _normalizePositiveNumber(
        dovi?.group(2) ?? codecTag?.group(2),
      ),
      primaries: lower.contains('bt2020') || lower.contains('bt.2020')
          ? 'bt.2020'
          : null,
      transfer: 'dolbyvision',
    );
  }

  final hasHlg =
      lower.contains('arib-std-b67') ||
      lower.contains('bt.2100-hlg') ||
      lower.contains('transfer=hlg');
  if (hasHlg) {
    return const DynamicRangeInfo(
      kind: DynamicRangeKind.hlg,
      primaries: 'bt.2020',
      transfer: 'hlg',
    );
  }

  final hasPq =
      lower.contains('smpte2084') ||
      lower.contains('smpte-st2084') ||
      lower.contains('st2084') ||
      lower.contains('transfer=pq');
  final hasBt2020 = lower.contains('bt2020') || lower.contains('bt.2020');
  if (hasPq && hasBt2020) {
    return const DynamicRangeInfo(
      kind: DynamicRangeKind.hdr10,
      primaries: 'bt.2020',
      transfer: 'pq',
    );
  }
  return null;
}

String? _normalizeDolbyVisionProfile(String? value) {
  final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(value ?? '');
  final profile = match?.group(1);
  if (profile == null || profile.contains('.')) {
    return profile;
  }
  return int.tryParse(profile)?.toString() ?? profile;
}

String? _normalizePositiveNumber(String? value) {
  final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(value ?? '');
  final number = match?.group(1);
  if (number == null || number.contains('.')) {
    return number;
  }
  return int.tryParse(number)?.toString() ?? number;
}
