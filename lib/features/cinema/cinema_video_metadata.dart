import 'dart:typed_data';

// Index is relative to all audio tracks (including disabled tracks), as
// expected by FFmpeg 0:a:n. Container tags are never executable arguments.
typedef CinemaAudioStream = ({
  int index, String codec, String language, int channels,
  bool original, bool primary, bool commentary,
});

double? _validRate(double value) =>
    value.isFinite && value >= 1 && value <= 240 ? value : null;

/// Read from the video header, never inferred from titles or bitrate.
class CinemaVideoMetadata {
  const CinemaVideoMetadata(
    this.width,
    this.height,
    this.codec, {
    this.hevcLevelIdc,
    this.dvProfile,
    this.frameRate,
    this.bitDepth,
    this.transfer,
    this.audio = const [],
  });
  final int width, height;
  final String codec;

  /// HEVC general_level_idc, e.g. 183 for Level 6.1.
  final int? hevcLevelIdc;
  // Null means no Dolby declaration. Zero means a Dolby sample entry
  // without a valid profile, so an HDR10 base cannot be assumed.
  final int? dvProfile;
  final double? frameRate;
  /// CICP transfer characteristics (16 = PQ, 18 = HLG).
  final int? bitDepth, transfer;
  final List<CinemaAudioStream> audio;

}

int? _hevcLevel(int idc) {
  const levels = {30, 60, 63, 90, 93, 120, 123, 150, 153, 156, 180, 183, 186};
  return levels.contains(idc) ? idc : null;
}

/// Both Matroska CodecPrivate and ISO BMFF hvcC carry an
/// HEVCDecoderConfigurationRecord. Do not trust a truncated NAL array.
int? _hevcConfigLevel(Uint8List bytes, int start, int end) {
  if (end - start < 23 || bytes[start] != 1) return null;
  final level = _hevcLevel(bytes[start + 12]);
  if (level == null) return null;
  final data = ByteData.sublistView(bytes);
  var at = start + 23;
  for (var arrays = bytes[start + 22]; arrays > 0; arrays--) {
    if (at + 3 > end) return null;
    final count = data.getUint16(at + 1);
    at += 3;
    for (var i = 0; i < count; i++) {
      if (at + 2 > end) return null;
      final length = data.getUint16(at);
      at += 2;
      if (length < 2 || length > end - at) return null;
      at += length;
    }
  }
  return at == end ? level : null;
}

CinemaVideoMetadata? cinemaVideoMetadata(
  Uint8List bytes, {
  bool mp4Tail = false,
}) {
  if (bytes.length < 8) return null;
  try {
    if (bytes[0] == 0x1a &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xdf &&
        bytes[3] == 0xa3) {
      return _matroska(bytes);
    }
    final direct = _mp4(bytes);
    if (direct != null) return direct;
    if (mp4Tail) {
      final data = ByteData.sublistView(bytes);
      for (var at = 4; at + 4 <= bytes.length; at++) {
        if (bytes[at] != 0x6d ||
            bytes[at + 1] != 0x6f ||
            bytes[at + 2] != 0x6f ||
            bytes[at + 3] != 0x76) {
          continue;
        }
        final size = data.getUint32(at - 4);
        if (size >= 8 && size <= bytes.length - at + 4) {
          final found = _mp4(
            Uint8List.sublistView(bytes, at - 4, at - 4 + size),
          );
          if (found != null) return found;
        }
      }
    }
    return _transportStream(bytes);
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}

/// A null header means only that this byte window ended mid-header. Keep
/// invalid VINTs distinct from truncation and unknown sizes (-1).
({int id, int start, int size})? _ebmlHeader(
  Uint8List bytes,
  int cursor,
  int end,
) {
  int? vint({required bool id}) {
    if (cursor >= end) return null;
    if (bytes[cursor] == 0) throw const FormatException();
    final first = bytes[cursor++];
    int marker = 128, width = 1;
    while ((first & marker) == 0) {
      marker >>= 1;
      width++;
    }
    if (width > (id ? 4 : 8)) throw const FormatException();
    if (cursor + width - 1 > end) return null;
    int value = id ? first : first ^ marker;
    bool unknown = !id && value == marker - 1;
    for (var i = 1; i < width; i++) {
      final next = bytes[cursor++];
      value = (value << 8) | next;
      unknown = unknown && next == 255;
    }
    return unknown ? -1 : value;
  }

  final id = vint(id: true);
  if (id == null) return null;
  final size = vint(id: false);
  return size == null ? null : (id: id, start: cursor, size: size);
}

typedef _EbmlElement = ({int id, int start, int end});

Iterable<_EbmlElement> _ebmlChildren(
  Uint8List bytes,
  int start,
  int end, {
  bool includeClusterHeader = false,
  bool strict = false,
}) sync* {
  var at = start;
  for (var n = 0; at < end && n++ < 8192;) {
    final header = _ebmlHeader(bytes, at, end);
    if (header == null) throw const FormatException();
    final (id: id, size: size, start: content) = header;
    if (!strict && id == 0x18538067 && (size < 0 || size > end - content)) {
      yield (id: id, start: content, end: end);
      return;
    }
    if (id == 0x1f43b675 && includeClusterHeader) {
      yield (id: id, start: content, end: end);
      return;
    }
    if (size < 0 || size > end - content) {
      if (strict) throw const FormatException();
      return;
    }
    at = content + size;
    yield (id: id, start: content, end: at);
  }
  if (strict && at != end) throw const FormatException();
}

/// Matroska stores chapter, tag and seek tables at offsets relative to the
/// Segment payload. libmpv may request these before it presents frame one.
/// Only warm explicitly indexed metadata outside the prefix already in flight.
List<({int start, int end})> cinemaMatroskaStartupRanges(
  Uint8List bytes,
  int fileLength,
  int prefixLength,
) {
  final ranges = <({int start, int end})>[];
  if (bytes.length < 12 ||
      ByteData.sublistView(bytes).getUint32(0) != 0x1a45dfa3) {
    return ranges;
  }
  int number(int a, int b) {
    if (b <= a || b - a > 8) return -1;
    int v = 0;
    for (var i = a; i < b; i++) {
      v = (v << 8) | bytes[i];
    }
    return v;
  }

  try {
    final segment = _ebmlChildren(
      bytes,
      0,
      bytes.length,
    ).where((e) => e.id == 0x18538067).firstOrNull;
    if (segment == null) return ranges;
    final offsets = <int>{};
    for (final head in _ebmlChildren(
      bytes,
      segment.start,
      segment.end,
    ).where((e) => e.id == 0x114d9b74)) {
      for (final seek in _ebmlChildren(
        bytes,
        head.start,
        head.end,
      ).where((e) => e.id == 0x4dbb)) {
        int id = -1, relative = -1;
        for (final field in _ebmlChildren(bytes, seek.start, seek.end)) {
          if (field.id == 0x53ab) id = number(field.start, field.end);
          if (field.id == 0x53ac) relative = number(field.start, field.end);
        }
        if (!const {
          0x1c53bb6b,
          0x1254c367,
          0x1043a770,
          0x1654ae6b,
          0x1549a966,
        }.contains(id)) {
          continue;
        }
        if (relative < 0 || relative >= fileLength - segment.start) continue;
        final start = segment.start + relative;
        if (start >= prefixLength) offsets.add(start);
      }
      if (offsets.isNotEmpty) break;
    }
    for (final start in offsets.toList()..sort()) {
      final end = (start + 128 * 1024).clamp(start, fileLength);
      if (ranges.isNotEmpty && start - ranges.last.start < 1024 * 1024) {
        final prior = ranges.removeLast();
        ranges.add((start: prior.start, end: end));
      } else {
        ranges.add((start: start, end: end));
      }
    }
  } on FormatException {
    return [];
  } on RangeError {
    return [];
  }
  return ranges;
}

const _mkvCueWindow = 512 * 1024;
const _mkvCuesId = 0x1c53bb6b;

// Read only unsigned fields used by this index. A second occurrence of a
// singleton field is ambiguous, and unsigned values must fit a native int.
int _mkvUInt(Uint8List bytes, _EbmlElement field, int? previous) {
  final width = field.end - field.start;
  if (previous != null || width < 1 || width > 8) throw const FormatException();
  var value = 0;
  for (var i = field.start; i < field.end; i++) {
    value = (value << 8) | bytes[i];
  }
  if (value < 0) throw const FormatException();
  return value;
}

typedef _MkvSeekIndex = ({
  int base,
  int limit,
  int mediaFrom,
  int? video,
  int? scale,
  ({int start, int end}) range,
});

_MkvSeekIndex? _mkvSeekIndex(Uint8List prefix, int fileLength) {
  if (fileLength < prefix.length) return null;
  final header = _ebmlHeader(prefix, 0, prefix.length);
  if (header == null || header.id != 0x1a45dfa3 || header.size < 0) return null;
  final segment = _ebmlHeader(
    prefix,
    header.start + header.size,
    prefix.length,
  );
  if (segment == null || segment.id != 0x18538067) return null;
  final base = segment.start;
  if (segment.size > fileLength - base) return null;
  final limit = segment.size < 0 ? fileLength : base + segment.size;
  final available = prefix.length.clamp(0, limit);
  int? cues, cuesEnd, scale, video;
  final tracks = <int>{};
  var at = base;
  for (var n = 0; at < available; n++) {
    if (n >= 8192) return null;
    final child = _ebmlHeader(prefix, at, available);
    if (child == null) break;
    if (child.size > limit - child.start) return null;
    if (child.id == 0x1f43b675) break; // Never inspect encoded media as tags.
    if (child.size < 0) return null;
    final end = child.start + child.size;
    if (child.id == _mkvCuesId) {
      if (cuesEnd != null || cues != null && cues != at) return null;
      cues = at;
      cuesEnd = end;
    }
    at = end;
    if (end > available) break;
    final fields = _ebmlChildren(prefix, child.start, end, strict: true);
    if (child.id == 0x114d9b74) {
      for (final seek in fields.where((e) => e.id == 0x4dbb)) {
        int? id, offset;
        for (final e in _ebmlChildren(
          prefix,
          seek.start,
          seek.end,
          strict: true,
        )) {
          if (e.id == 0x53ab) id = _mkvUInt(prefix, e, id);
          if (e.id == 0x53ac) offset = _mkvUInt(prefix, e, offset);
        }
        if (id != _mkvCuesId) continue;
        if (offset == null || offset >= limit - base) return null;
        if (cues != null && cues != base + offset) return null;
        cues = base + offset;
      }
    } else if (child.id == 0x1549a966) {
      if (scale != null) return null;
      for (final e in fields.where((e) => e.id == 0x2ad7b1)) {
        scale = _mkvUInt(prefix, e, scale);
      }
      scale ??= 1000000; // Matroska default, in nanoseconds per segment tick.
      if (scale == 0) return null;
    } else if (child.id == 0x1654ae6b) {
      if (tracks.isNotEmpty) return null;
      for (final entry in fields.where((e) => e.id == 0xae)) {
        int? number, type, enabled;
        for (final e in _ebmlChildren(
          prefix,
          entry.start,
          entry.end,
          strict: true,
        )) {
          if (e.id == 0xd7) number = _mkvUInt(prefix, e, number);
          if (e.id == 0x83) type = _mkvUInt(prefix, e, type);
          if (e.id == 0xb9) enabled = _mkvUInt(prefix, e, enabled);
        }
        if (number == null ||
            number == 0 ||
            type == null ||
            !tracks.add(number)) {
          return null;
        }
        if (type != 1 || enabled == 0) continue;
        if (video != null) return null;
        video = number;
      }
    }
  }
  if (cues == null || cues > limit - 5) return null;
  if (cuesEnd == null && cues < at) return null;
  if (cues <= available - 4 &&
      ByteData.sublistView(prefix).getUint32(cues) != _mkvCuesId) {
    return null;
  }
  final length = ((cuesEnd ?? limit) - cues).clamp(0, _mkvCueWindow);
  return (
    base: base,
    limit: limit,
    mediaFrom: at,
    video: video,
    scale: scale,
    range: (start: cues, end: cues + length),
  );
}

/// Absolute half-open read window for the Cues element, including its header.
({int start, int end})? cinemaMkvCuesRange(Uint8List prefix, int fileLength) {
  try {
    return _mkvSeekIndex(prefix, fileLength)?.range;
  } on FormatException {
    return null;
  }
}

/// Offset of the closest indexed video Cluster at or before [target]. Cues
/// positions count from the Segment payload, never from the start of the file.
int? cinemaMkvResumeOffset(
  Uint8List prefix,
  Uint8List cues,
  int fileLength,
  Duration target,
) {
  if (target.isNegative || target.inMicroseconds > 0x7fffffffffffffff ~/ 1000) {
    return null;
  }
  try {
    final index = _mkvSeekIndex(prefix, fileLength);
    if (index == null || index.video == null || index.scale == null) {
      return null;
    }
    final tick = target.inMicroseconds * 1000 ~/ index.scale!;
    final start = index.range.start;
    final available = cues.length.clamp(0, index.range.end - start);
    final root = _ebmlHeader(cues, 0, available);
    if (root == null ||
        root.id != _mkvCuesId ||
        root.size < 0 ||
        root.size > index.limit - start - root.start) {
      return null;
    }
    final end = root.start + root.size;
    final view = ByteData.sublistView(prefix);
    final readEnd = available.clamp(0, end);
    int? best, lastTime, lastVideoTime, lastCluster;
    var at = root.start;
    while (at < readEnd) {
      final point = _ebmlHeader(cues, at, readEnd);
      if (point == null) break;
      if (point.size < 0 || point.size > end - point.start) return null;
      at = point.start + point.size;
      if (at > readEnd) break; // Never consume an incomplete CuePoint.
      if (point.id != 0xbb) continue;
      int? time, cluster;
      var hasPosition = false;
      for (final field in _ebmlChildren(cues, point.start, at, strict: true)) {
        if (field.id == 0xb3) time = _mkvUInt(cues, field, time);
        if (field.id != 0xb7) continue;
        int? track, position;
        var referencesEarlierFrame = false;
        for (final e in _ebmlChildren(
          cues,
          field.start,
          field.end,
          strict: true,
        )) {
          if (e.id == 0xf7) track = _mkvUInt(cues, e, track);
          if (e.id == 0xf1) position = _mkvUInt(cues, e, position);
          if (e.id == 0xdb) referencesEarlierFrame = true; // CueReference
        }
        if (track == null || track == 0 || position == null) return null;
        hasPosition = true;
        if (track != index.video || referencesEarlierFrame) continue;
        if (position > index.limit - index.base - 5 || cluster != null) {
          return null;
        }
        cluster = index.base + position;
        if (cluster < index.mediaFrom ||
            cluster > start - 5 && cluster < start + end) {
          return null;
        }
        if (cluster <= prefix.length - 4 &&
            view.getUint32(cluster) != 0x1f43b675) {
          return null;
        }
      }
      if (!hasPosition || time == null || lastTime != null && time < lastTime) {
        return null;
      }
      lastTime = time;
      if (cluster == null) continue;
      if (lastVideoTime == time && lastCluster != cluster) return null;
      lastVideoTime = time;
      lastCluster = cluster;
      if (time <= tick) best = cluster;
    }
    // A cut-off table cannot establish the nearest cue beyond its coverage.
    if (end > readEnd ? (lastTime ?? -1) < tick : at != end) return null;
    return best;
  } on FormatException {
    return null;
  }
}

/// Reads a top-level ISO BMFF box header without requiring its payload in RAM.
({int type, int size, int header})? cinemaMp4Box(
  Uint8List data,
  int at,
  int remaining,
) {
  if (at < 0 || remaining < 8 || at + 8 > data.length) return null;
  final view = ByteData.sublistView(data);
  var size = view.getUint32(at), header = 8;
  if (size == 1) {
    if (at + 16 > data.length) return null;
    header = 16;
    size = view.getUint64(at + 8);
  } else if (size == 0) {
    size = remaining;
  }
  if (size < header || size > remaining) return null;
  return (type: view.getUint32(at + 4), size: size, header: header);
}

int? cinemaMp4AfterMedia(Uint8List head, int fileLength) {
  if (head.length < 8 ||
      ByteData.sublistView(head).getUint32(4) != 0x66747970) {
    return null;
  }
  var at = 0;
  for (var i = 0; i < 64; i++) {
    final box = cinemaMp4Box(head, at, fileLength - at);
    if (box == null) return null;
    at += box.size;
    if (box.type == 0x6d646174) return at + 8 <= fileLength ? at : null;
  }
  return null;
}

typedef CinemaOriginalPayload = ({int offset, Duration? duration, bool mp4});

Duration? _mediaDuration(double seconds) =>
    seconds.isFinite && seconds >= 1 && seconds <= 24 * 3600
    ? Duration(microseconds: (seconds * 1000000).round())
    : null;

Duration? cinemaMp4IndexDuration(Uint8List index, {int? remaining}) {
  final box = cinemaMp4Box(index, 0, remaining ?? index.length);
  if (box == null || box.type != 0x6d6f6f76) return null;
  final data = ByteData.sublistView(index);
  for (var at = box.header; at + 8 <= box.size;) {
    final child = cinemaMp4Box(index, at, box.size - at);
    if (child == null || at + child.size > index.length) break;
    if (child.type == 0x6d766864) {
      final begin = at + child.header, end = at + child.size;
      if (begin >= end) break;
      final version = index[begin];
      if (version > 1) break;
      final scaleAt = begin + (version == 1 ? 20 : 12);
      if (scaleAt + (version == 1 ? 12 : 8) > end) break;
      final scale = data.getUint32(scaleAt);
      final ticks = version == 1
          ? data.getUint64(scaleAt + 4)
          : data.getUint32(scaleAt + 4);
      return scale == 0 ? null : _mediaDuration(ticks / scale);
    }
    at += child.size;
  }
  return null;
}

/// A structurally located media payload. Header and attachment bytes alone
/// cannot establish the delivery rate of a 4K video.
CinemaOriginalPayload? cinemaOriginalPayload(Uint8List prefix, int fileLength) {
  if (prefix.length < 12 || fileLength < prefix.length) return null;
  final data = ByteData.sublistView(prefix);
  try {
    if (data.getUint32(0) == 0x1a45dfa3) {
      final segment = _ebmlChildren(
        prefix,
        0,
        prefix.length,
      ).where((element) => element.id == 0x18538067).firstOrNull;
      if (segment == null) return null;
      Duration? duration;
      for (final child in _ebmlChildren(
        prefix,
        segment.start,
        segment.end,
        includeClusterHeader: true,
      )) {
        if (child.id == 0x1f43b675) {
          return (offset: child.start, duration: duration, mp4: false);
        }
        if (child.id != 0x1549a966) continue;
        double? ticks;
        var nanoseconds = 1000000;
        for (final field in _ebmlChildren(prefix, child.start, child.end)) {
          final length = field.end - field.start;
          if (field.id == 0x4489) {
            ticks = switch (length) {
              4 => data.getFloat32(field.start),
              8 => data.getFloat64(field.start),
              _ => null,
            };
          } else if (field.id == 0x2ad7b1 && length > 0 && length <= 4) {
            nanoseconds = 0;
            for (var i = field.start; i < field.end; i++) {
              nanoseconds = (nanoseconds << 8) | prefix[i];
            }
          }
        }
        if (ticks != null) duration = _mediaDuration(ticks * nanoseconds / 1e9);
      }
      // Large attachments can hide the Cluster while Info is already present.
      return (offset: -1, duration: duration, mp4: false);
    }
    if (data.getUint32(4) != 0x66747970) return null;
    int? payload;
    Duration? duration;
    for (var at = 0; at + 8 <= prefix.length;) {
      final box = cinemaMp4Box(prefix, at, fileLength - at);
      if (box == null) break;
      final (:type, :size, :header) = box;
      if (type == 0x6d646174 && size > header) payload ??= at + header;
      final end = at + size;
      if (end > prefix.length) break;
      if (type == 0x6d6f6f76) {
        duration = cinemaMp4IndexDuration(
          Uint8List.sublistView(prefix, at, end),
        );
      }
      at = end;
    }
    return payload == null
        ? null
        : (offset: payload, duration: duration, mp4: true);
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}

// Read only a structured Dolby Vision decoder configuration record. Profile
// 5 has no HDR10 base. Never guess from HEVC, HDR or a filename alone.
/// Read only the video description, not the often multi-MiB seek table.
/// A complete stsd is mandatory. Ancestor boxes may extend beyond the
/// fetched prefix, but never past their declared parent or the real file.
Future<CinemaVideoMetadata?> inspectOriginalMp4(
  Uint8List prefix,
  int size,
  Future<Uint8List> Function(int start, int end) read,
) async {
  if (prefix.length < 8 || prefix.length > size ||
      ByteData.sublistView(prefix).getUint32(4) != 0x66747970) {
    return null;
  }
  const path = [
    0x6d6f6f76, // moov
    0x7472616b, // trak
    0x6d646961, // mdia
    0x6d696e66, // minf
    0x7374626c, // stbl
    0x73747364, // stsd
  ];
  var remaining = 512;
  CinemaVideoMetadata? walk(Uint8List bytes, int at, int end, int level) {
    while (remaining-- > 0 && at + 8 <= bytes.length && at + 8 <= end) {
      final box = cinemaMp4Box(bytes, at, end - at);
      if (box == null) return null;
      final next = at + box.size;
      if (box.type == path[level]) {
        if (level == path.length - 1) {
          if (next > bytes.length) return null;
          return _mp4(Uint8List.sublistView(bytes, at, next));
        }
        final track = walk(bytes, at + box.header, next, level + 1);
        if (track != null) return track;
      }
      at = next;
    }
    return null;
  }

  final head = walk(prefix, 0, size, 0);
  if (head != null) return _mp4Tracks(head, prefix, size);
  final start = cinemaMp4AfterMedia(prefix, size);
  if (start == null || start < prefix.length) return null;
  final end = (start + (96 << 10)).clamp(0, size);
  final tail = await read(start, end);
  if (tail.length != end - start) return null;
  final found = walk(tail, 0, size - start, 0);
  return found == null ? null : _mp4Tracks(found, tail, size - start);
}

int? _dvProfile(Uint8List bytes, int start, int end) {
  // Some muxers omit the optional compatibility byte. Four bytes
  // already identify the profile. Never downgrade DV-only to plain HEVC.
  if (end - start < 4) return null;
  if (bytes[start] != 1 || bytes[start + 3] & 1 == 0) return 0;
  final profile = bytes[start + 2] >> 1;
  return profile > 0 && profile <= 10 ? profile : 0;
}

// A conflicting second declaration cannot authorize base-layer fallback.
int? _mergeDv(int? previous, int? next) =>
    previous != null && next != null && previous != next ? 0 : previous ?? next;

bool _dvBox(int? type) => type == 0x64766343 || type == 0x64767643 ||
    type == 0x64767743; // dvcC, dvvC, dvwC

int? _mkvDvProfile(Uint8List bytes, _EbmlElement mapping) {
  int? kind;
  _EbmlElement? extra;
  for (final part in _ebmlChildren(bytes, mapping.start, mapping.end)) {
    if (part.id == 0x41e7 && part.end - part.start == 4) {
      kind = ByteData.sublistView(bytes).getUint32(part.start);
    }
    if (part.id == 0x41ed) extra = part;
  }
  if (!_dvBox(kind)) return null;
  if (extra == null) return 0;
  return _dvProfile(bytes, extra.start, extra.end) ?? 0;
}

/// Read the first enabled video track from the Tracks header.
CinemaVideoMetadata? _matroska(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int number(int start, int end) {
    if (end == start || end - start > 4) return -1;
    int n = 0;
    for (var i = start; i < end; i++) {
      n = (n << 8) | data.getUint8(i);
    }
    return n;
  }

  for (final segment in _ebmlChildren(
    bytes,
    0,
    bytes.length,
  ).where((e) => e.id == 0x18538067)) {
    for (final tracks in _ebmlChildren(
      bytes,
      segment.start,
      segment.end,
    ).where((e) => e.id == 0x1654ae6b)) {
      final audio = <CinemaAudioStream>[];
      int audioIndex = 0;
      CinemaVideoMetadata? video;
      for (final entry in _ebmlChildren(
        bytes,
        tracks.start,
        tracks.end,
      ).where((e) => e.id == 0xae)) {
        int type = 0, enabled = 1, width = 0, height = 0;
        String codec = '', language = '';
        int channels = 0;
        int? dv, bitDepth, transfer;
        double? fps;
        bool original = false, primary = true, commentary = false;
        _EbmlElement? config;
        for (final field in _ebmlChildren(bytes, entry.start, entry.end)) {
          if (field.id == 0x83) type = number(field.start, field.end);
          if (field.id == 0xb9) enabled = number(field.start, field.end);
          if (field.id == 0x86 && field.end - field.start <= 64) {
            codec = String.fromCharCodes(bytes, field.start, field.end);
          }
          if (field.id == 0x63a2) config = field;
          if (field.id == 0x23e383) {
            final ns = number(field.start, field.end);
            if (ns > 0) fps = _validRate(1e9 / ns);
          }
          if (field.id == 0x88) primary = number(field.start, field.end) == 1;
          if (field.id == 0x55ae) original = number(field.start, field.end) == 1;
          if (field.id == 0x55af) commentary = number(field.start, field.end) == 1;
          if ((field.id == 0x22b59c || field.id == 0x22b59d) &&
              field.end - field.start <= 32) {
            language = String.fromCharCodes(bytes, field.start, field.end);
          }
          if (field.id == 0xe1) {
            for (final part in _ebmlChildren(bytes, field.start, field.end)) {
              if (part.id == 0x9f) channels = number(part.start, part.end);
            }
          }
          if (field.id == 0x41e4) dv = _mergeDv(dv, _mkvDvProfile(bytes, field));
          if (field.id == 0xe0) {
            for (final p in _ebmlChildren(bytes, field.start, field.end)) {
              if (p.id == 0xb0) width = number(p.start, p.end);
              if (p.id == 0xba) height = number(p.start, p.end);
              if (p.id == 0x55b0) {
                for (final c in _ebmlChildren(bytes, p.start, p.end)) {
                  if (c.id == 0x55ba) transfer = number(c.start, c.end);
                  if (c.id == 0x55b2) bitDepth = number(c.start, c.end);
                }
              }
            }
          }
        }
        if (type == 2) {
          if (enabled == 1 && audioIndex < 64) {
            audio.add((index: audioIndex, codec: codec, language: language,
                channels: channels, original: original, primary: primary,
                commentary: commentary));
          }
          audioIndex++;
        }
        if (video == null && type == 1 && enabled == 1 && _validSize(width, height)) {
          final name = switch (codec) {
            'V_MPEGH/ISO/HEVC' => 'HEVC',
            'V_MPEG4/ISO/AVC' => 'H.264',
            'V_AV1' => 'AV1',
            'V_VP9' => 'VP9',
            _ => codec,
          };
          video = CinemaVideoMetadata(
            width,
            height,
            name,
            frameRate: fps,
            bitDepth: bitDepth ?? _hevcDepth(bytes, config?.start, config?.end, name),
            transfer: transfer,
            audio: audio,
            dvProfile: dv,
            hevcLevelIdc: name == 'HEVC' && config != null
                ? _hevcConfigLevel(bytes, config.start, config.end)
                : null,
          );
        }
      }
      if (video != null) return video;
    }
  }
  return null;
}

int? _hevcDepth(Uint8List bytes, int? start, int? end, String name) {
  if (name != 'HEVC' || start == null || end == null ||
      end - start < 23 || bytes[start] != 1) {
    return null;
  }
  return 8 + (bytes[start + 17] & 7);
}

CinemaVideoMetadata? _mp4(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  String tag(int offset) =>
      String.fromCharCodes(bytes.sublist(offset, offset + 4));
  ({int? level, int? profile, int? transfer, int? depth}) sampleConfig(int start, int end) {
    int? level, profile, transfer, depth;
    // VisualSampleEntry has 78 bytes of fixed fields before child boxes.
    var at = start + 78;
    for (var i = 0; at + 8 <= end && i < 4096; i++) {
      final box = cinemaMp4Box(bytes, at, end - at);
      if (box == null) break;
      if (box.type == 0x68766343) {
        level ??= _hevcConfigLevel(bytes, at + box.header, at + box.size);
        depth ??= _hevcDepth(bytes, at + box.header, at + box.size, 'HEVC');
      } else if (box.type == 0x636f6c72 && box.size >= box.header + 10 &&
          const {'nclx','nclc'}.contains(tag(at + box.header))) {
        transfer = data.getUint16(at + box.header + 6);
      } else if (_dvBox(box.type)) {
        profile = _mergeDv(profile, _dvProfile(bytes, at + box.header, at + box.size));
      }
      at += box.size;
    }
    return (level: level, profile: profile, transfer: transfer, depth: depth);
  }

  CinemaVideoMetadata? boxes(
    int start,
    int end,
    int depth, {
    bool samples = false,
  }) {
    if (depth > 8) return null;
    for (
      var offset = start, count = 0;
      offset + 8 <= end && count < 4096;
      count++
    ) {
      var size = data.getUint32(offset);
      var header = 8;
      if (size == 1) {
        if (offset + 16 > end) return null;
        size = data.getUint64(offset + 8);
        header = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < header || size > end - offset) return null;
      final type = tag(offset + 4);
      final child = offset + header;
      if (samples && size >= header + 28) {
        final codec = switch (type) {
          'avc1' || 'avc3' || 'dvav' || 'dva1' => 'H.264',
          'hvc1' || 'hev1' || 'dvh1' || 'dvhe' => 'HEVC',
          'av01' || 'dav1' => 'AV1',
          'vp09' => 'VP9',
          _ => '',
        };
        final width = data.getUint16(child + 24);
        final height = data.getUint16(child + 26);
        if (codec.isNotEmpty && _validSize(width, height)) {
          final config = codec != 'VP9'
              ? sampleConfig(child, offset + size)
              : null;
          return CinemaVideoMetadata(
            width,
            height,
            codec,
            hevcLevelIdc: codec == 'HEVC' ? config?.level : null,
            transfer: config?.transfer,
            bitDepth: config?.depth,
            dvProfile: config?.profile ??
                (const {'dvh1','dvhe','dva1','dvav','dav1'}.contains(type) ? 0 : null),
          );
        }
      }
      final nested = switch (type) {
        'moov' ||
        'trak' ||
        'mdia' ||
        'minf' ||
        'stbl' => boxes(child, offset + size, depth + 1),
        'stsd' when child + 8 <= offset + size => boxes(
          child + 8,
          offset + size,
          depth + 1,
          samples: true,
        ),
        _ => null,
      };
      if (nested != null) return nested;
      offset += size;
    }
    return null;
  }

  final video = boxes(0, bytes.length, 0);
  return video == null ? null : _mp4Tracks(video, bytes, bytes.length);
}

bool _validSize(int width, int height) =>
    width > 0 && height > 0 && width <= 16384 && height <= 16384;

CinemaVideoMetadata? _transportStream(Uint8List bytes) {
  var sync = -1;
  for (
    var offset = 0;
    offset < 65536 && offset + 376 < bytes.length;
    offset++
  ) {
    if (bytes[offset] == 0x47 &&
        bytes[offset + 188] == 0x47 &&
        bytes[offset + 376] == 0x47) {
      sync = offset;
      break;
    }
  }
  if (sync < 0) return null;
  final streams = <int, BytesBuilder>{};
  for (var offset = sync; offset + 188 <= bytes.length; offset += 188) {
    if (bytes[offset] != 0x47 ||
        bytes[offset + 1] & 0x80 != 0 ||
        bytes[offset + 3] & 0xc0 != 0) {
      continue;
    }
    final pid = ((bytes[offset + 1] & 0x1f) << 8) | bytes[offset + 2];
    final control = (bytes[offset + 3] >> 4) & 3;
    if (control == 0 || control == 2) continue;
    var payload = offset + 4;
    if (control == 3) payload += 1 + bytes[payload];
    if (payload >= offset + 188) continue;
    if (bytes[offset + 1] & 0x40 != 0) {
      if (payload + 9 > offset + 188 ||
          bytes[payload] != 0 ||
          bytes[payload + 1] != 0 ||
          bytes[payload + 2] != 1 ||
          bytes[payload + 3] < 0xe0 ||
          bytes[payload + 3] > 0xef) {
        continue;
      }
      payload += 9 + bytes[payload + 8];
      if (payload >= offset + 188) continue;
      if (streams.length >= 32 && !streams.containsKey(pid)) continue;
      streams.putIfAbsent(pid, () => BytesBuilder(copy: false));
    }
    streams[pid]?.add(Uint8List.sublistView(bytes, payload, offset + 188));
  }
  for (final stream in streams.values) {
    final elementary = stream.takeBytes();
    for (var offset = 0; offset + 5 < elementary.length; offset++) {
      if (elementary[offset] != 0 || elementary[offset + 1] != 0) continue;
      final prefix = elementary[offset + 2] == 1
          ? 3
          : elementary[offset + 2] == 0 && elementary[offset + 3] == 1
          ? 4
          : 0;
      if (prefix == 0) continue;
      final header = offset + prefix;
      try {
        CinemaVideoMetadata? result;
        if (elementary[header] & 0x1f == 7) {
          result = _h264(Uint8List.sublistView(elementary, header + 1));
        } else if ((elementary[header] >> 1) & 0x3f == 33 &&
            elementary[header] & 0x80 == 0 &&
            elementary[header + 1] & 7 != 0) {
          result = _hevc(Uint8List.sublistView(elementary, header + 2));
        }
        if (result != null) return result;
      } on FormatException {
        // A malformed NAL must not hide another valid video parameter set.
      }
    }
  }
  return null;
}

class _Bits {
  _Bits(this.bytes);
  final List<int> bytes;
  int offset = 0;
  int read(int count) {
    if (count < 0 || count > 32 || offset + count > bytes.length * 8) {
      throw const FormatException('Truncated SPS');
    }
    var value = 0;
    for (var bit = 0; bit < count; bit++, offset++) {
      value = (value << 1) | ((bytes[offset >> 3] >> (7 - (offset & 7))) & 1);
    }
    return value;
  }

  int ue() {
    var zeroes = 0;
    while (read(1) == 0) {
      if (++zeroes > 24) throw const FormatException('Invalid SPS');
    }
    return (1 << zeroes) - 1 + read(zeroes);
  }

  int se() {
    final value = ue();
    return value.isOdd ? (value + 1) ~/ 2 : -(value ~/ 2);
  }
}

List<int> _rbsp(Uint8List bytes) {
  final rbsp = <int>[];
  for (var index = 0; index < bytes.length && rbsp.length < 4096; index++) {
    if (index >= 2 &&
        bytes[index] == 3 &&
        bytes[index - 1] == 0 &&
        bytes[index - 2] == 0) {
      continue;
    }
    rbsp.add(bytes[index]);
  }
  return rbsp;
}

CinemaVideoMetadata? _hevc(Uint8List bytes) {
  final bits = _Bits(_rbsp(bytes));
  void skip(int count) {
    while (count > 0) {
      final part = count > 32 ? 32 : count;
      bits.read(part);
      count -= part;
    }
  }

  bits.read(4);
  final layers = bits.read(3);
  if (layers > 6) return null;
  bits.read(1);
  skip(88); // general profile, compatibility and constraint flags
  final level = _hevcLevel(bits.read(8));
  final flags = [for (var i = 0; i < layers; i++) (bits.read(1), bits.read(1))];
  if (layers > 0) skip((8 - layers) * 2);
  for (final flag in flags) {
    if (flag.$1 == 1) skip(88);
    if (flag.$2 == 1) skip(8);
  }
  if (bits.ue() > 15) return null;
  var chroma = bits.ue();
  if (chroma > 3) return null;
  if (chroma == 3 && bits.read(1) == 1) chroma = 0;
  var width = bits.ue(), height = bits.ue();
  if (bits.read(1) == 1) {
    final left = bits.ue(),
        right = bits.ue(),
        top = bits.ue(),
        bottom = bits.ue();
    width -= (left + right) * (chroma == 1 || chroma == 2 ? 2 : 1);
    height -= (top + bottom) * (chroma == 1 ? 2 : 1);
  }
  return _validSize(width, height)
      ? CinemaVideoMetadata(width, height, 'HEVC', hevcLevelIdc: level)
      : null;
}

CinemaVideoMetadata? _h264(Uint8List bytes) {
  final bits = _Bits(_rbsp(bytes));
  final profile = bits.read(8);
  bits.read(16);
  bits.ue(); // Sequence parameter set ID.
  var chroma = 1, separate = 0;
  if ([
    100,
    110,
    122,
    244,
    44,
    83,
    86,
    118,
    128,
    138,
    139,
    134,
    135,
  ].contains(profile)) {
    chroma = bits.ue();
    if (chroma > 3) return null;
    if (chroma == 3) separate = bits.read(1);
    bits.ue();
    bits.ue();
    bits.read(1);
    if (bits.read(1) != 0) {
      for (var index = 0; index < (chroma == 3 ? 12 : 8); index++) {
        if (bits.read(1) == 0) continue;
        var last = 8, next = 8;
        for (var item = 0; item < (index < 6 ? 16 : 64); item++) {
          if (next != 0) next = (last + bits.se() + 256) % 256;
          if (next != 0) last = next;
        }
      }
    }
  }
  bits.ue();
  final order = bits.ue();
  if (order == 0) {
    bits.ue();
  } else if (order == 1) {
    bits.read(1);
    bits.se();
    bits.se();
    final count = bits.ue();
    if (count > 256) return null;
    for (var index = 0; index < count; index++) {
      bits.se();
    }
  } else if (order > 2) {
    return null;
  }
  bits.ue();
  bits.read(1);
  final columns = bits.ue() + 1, rows = bits.ue() + 1;
  final frame = bits.read(1);
  if (frame == 0) bits.read(1);
  bits.read(1);
  var left = 0, right = 0, top = 0, bottom = 0;
  if (bits.read(1) != 0) {
    left = bits.ue();
    right = bits.ue();
    top = bits.ue();
    bottom = bits.ue();
  }
  final array = separate != 0 ? 0 : chroma;
  final cropX = array == 0 || array == 3 ? 1 : 2;
  final cropY = (array == 1 ? 2 : 1) * (2 - frame);
  final width = columns * 16 - (left + right) * cropX;
  final height = (2 - frame) * rows * 16 - (top + bottom) * cropY;
  return _validSize(width, height)
      ? CinemaVideoMetadata(width, height, 'H.264')
      : null;
}

/// A large Attachments element directly before media can make a player read
/// tens of MB of fonts and cover art before the first decodable block.
typedef CinemaMkvLayout = ({
  int start,
  int end,
  Uint8List header,
  Uint8List voidHeader,
});

CinemaMkvLayout? cinemaMkvLeadingAttachments(Uint8List prefix, int length) {
  if (prefix.length < 16 ||
      ByteData.sublistView(prefix).getUint32(0) != 0x1a45dfa3) {
    return null;
  }
  try {
    (int, int) vint(int at, {bool id = false}) {
      final b = prefix[at];
      if (b == 0) throw const FormatException();
      final width = 9 - b.bitLength;
      if (id && width > 4) throw const FormatException();
      int value = id ? b : b ^ (0x100 >> width);
      for (int i = 1; i < width; i++) {
        value = (value << 8) | prefix[at + i];
      }
      return (value, width);
    }

    int cursor = 0, segmentSizeAt = 0, segmentWidth = 0;
    bool hasTracks = false;
    final header = Uint8List.fromList(prefix);
    while (cursor < prefix.length) {
      final (id, iw) = vint(cursor, id: true);
      final (size, sw) = vint(cursor + iw);
      final start = cursor + iw + sw, end = start + size;
      if (id == 0x18538067) {
        if (segmentWidth != 0 || size != (1 << (sw * 7)) - 1 && end != length) {
          return null;
        }
        segmentSizeAt = cursor + iw;
        segmentWidth = sw;
        cursor = start;
        continue;
      }
      if (id == 0x1f43b675 || id == 0xbf) return null;
      if (id == 0x1654ae6b && end <= prefix.length) hasTracks = true;
      if (id == 0x114d9b74 && end <= prefix.length) {
        int nextEntry = start;
        for (final seek in _ebmlChildren(prefix, start, end)) {
          final entry = nextEntry;
          nextEntry = seek.end;
          if (seek.id == 0xbf) {
            // This checksum covers the SeekHead we are editing. CRC-32 is
            // optional in Matroska. Preserve the byte layout with a Void.
            if (seek.end - seek.start != 4) return null;
            header.setAll(entry, _mkvVoidHeader(seek.end - entry));
            continue;
          }
          if (seek.id != 0x4dbb) continue;
          for (final field in _ebmlChildren(prefix, seek.start, seek.end)) {
            if (field.id == 0x53ab &&
                field.end - field.start == 4 &&
                ByteData.sublistView(prefix).getUint32(field.start) ==
                    0x1941a469) {
              // Replace the complete obsolete Seek entry with a valid Void.
              // The remaining Seek entries keep their original positions.
              final padding = _mkvVoidHeader(seek.end - entry);
              header.setAll(entry, padding);
            }
          }
        }
      }
      if (id == 0x1941a469 &&
          segmentWidth > 0 &&
          hasTracks &&
          size >= 2 << 20 &&
          end < length &&
          size <= 512 << 20) {
        final span = end - cursor;
        // Append the complete original Attachments at EOF inside the Segment.
        // All original cue/cluster offsets remain valid in the streaming view.
        final (old, _) = vint(segmentSizeAt);
        if (old != (1 << (7 * segmentWidth)) - 1) {
          final updated = old + span;
          if (updated >= (1 << (7 * segmentWidth)) - 1) return null;
          int v = updated;
          for (int j = segmentWidth - 1; j >= 0; j--) {
            header[segmentSizeAt + j] = v & 255;
            v >>= 8;
          }
          header[segmentSizeAt] |= 0x100 >> segmentWidth;
        }
        return (
          start: cursor,
          end: end,
          header: Uint8List.sublistView(header, 0, cursor),
          voidHeader: _mkvVoidHeader(span),
        );
      }
      if (end > prefix.length || end <= cursor) return null;
      cursor = end;
    }
  } on RangeError {
    return null;
  } on FormatException {
    return null;
  }
  return null;
}

Uint8List _mkvVoidHeader(int span) {
  int width = 1;
  while (span - 1 - width >= (1 << (7 * width)) - 1) {
    width++;
  }
  final pad = Uint8List(1 + width)..[0] = 0xec;
  int value = span - pad.length;
  for (int j = width; j > 0; j--) {
    pad[j] = value & 255;
    value >>= 8;
  }
  pad[1] |= 0x100 >> width;
  return pad;
}

/// Permit a small Tags, Chapters or padding element between the relocated
/// attachment and the first Cluster. Never search for magic inside payloads.
bool cinemaMkvStartsWithMedia(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int pos = 0;
  while (pos + 4 <= bytes.length) {
    if (data.getUint32(pos) == 0x1f43b675) return true;
    final first = bytes[pos];
    if (first == 0) return false;
    final width = 9 - first.bitLength;
    if (width > 4 || pos + width >= bytes.length) return false;
    int id = 0;
    for (int i = 0; i < width; i++) {
      id = (id << 8) | bytes[pos++];
    }
    if (!const {0xec, 0x1254c367, 0x1043a770, 0x1c53bb6b}.contains(id)) {
      return false;
    }
    final marker = bytes[pos];
    if (marker == 0) return false;
    final count = 9 - marker.bitLength;
    if (pos + count > bytes.length) return false;
    int size = bytes[pos++] ^ (0x100 >> count);
    for (int i = 1; i < count; i++) {
      size = (size << 8) | bytes[pos++];
    }
    if (size > bytes.length - pos || size == (1 << (7 * count)) - 1) {
      return false;
    }
    pos += size;
  }
  return false;
}

// Optional data inside the same bounded probe. Never fetch a large sample table
// just to obtain fps. Missing or malformed metadata leaves the track usable.
CinemaVideoMetadata _mp4Tracks(CinemaVideoMetadata video, Uint8List b, int size) {
  final d = ByteData.sublistView(b);
  final audio = <CinemaAudioStream>[];
  double? fps;
  int budget = 768;
  Iterable<({int start, int end, String type})> children(int start, int end) sync* {
    for (var at = start; at + 8 <= b.length && at + 8 <= end && budget-- > 0;) {
      final box = cinemaMp4Box(b, at, end - at);
      if (box == null) break;
      yield (start: at + box.header, end: at + box.size,
          type: String.fromCharCodes(b, at + 4, at + 8));
      at += box.size;
    }
  }
  final moov = children(0, size).where((e) => e.type == 'moov').firstOrNull;
  if (moov == null) return video;
  for (final track in children(moov.start, moov.end).where((e) => e.type == 'trak')) {
    final media = children(track.start, track.end).where((e) => e.type == 'mdia').firstOrNull;
    if (media == null) continue;
    String language = '', kind = '', codec = '';
    int scale = 0, channels = 0;
    double? duration;
    for (final part in children(media.start, media.end)) {
      final pos = part.start, end = part.end.clamp(0, b.length);
      if (part.type == 'hdlr' && pos + 12 <= end) {
        kind = String.fromCharCodes(b, pos + 8, pos + 12);
      } else if (part.type == 'mdhd' && pos < end && b[pos] <= 1) {
        final time = pos + (b[pos] == 1 ? 20 : 12);
        final lang = time + (b[pos] == 1 ? 12 : 8);
        if (time + 4 <= end) scale = d.getUint32(time);
        if (lang + 2 <= end) {
          final code = d.getUint16(lang);
          language = String.fromCharCodes([for (final n in [10,5,0]) ((code >> n) & 31) + 96]);
        }
      } else if (part.type == 'minf') {
        final table = children(pos, part.end).where((e) => e.type == 'stbl').firstOrNull;
        if (table == null) continue;
        for (final item in children(table.start, table.end)) {
          final at = item.start, limit = item.end.clamp(0, b.length);
          if (item.type == 'stts' && at + 16 <= limit) {
            // Use a bounded weighted cadence. A single truncated duration
            // must never convert a low frame rate title to a high one.
            final count = d.getUint32(at + 4);
            int samples = 0;
            double ticks = 0;
            for (var i = 0; i < count && i < 512 && at + 16 + i * 8 <= limit; i++) {
              final n = d.getUint32(at + 8 + i * 8), delta = d.getUint32(at + 12 + i * 8);
              if (delta == 0) continue;
              samples += n;
              ticks += n.toDouble() * delta;
            }
            if (samples >= 2) duration = ticks / samples;
          } else if (item.type == 'stsd' && at + 8 <= limit) {
            final entry = children(at + 8, item.end).firstOrNull;
            if (entry != null && entry.start + 18 <= limit && entry.start + 18 <= entry.end) {
              codec = entry.type;
              channels = d.getUint16(entry.start + 16);
            }
          }
        }
      }
    }
    if (kind == 'vide' && scale > 0 && duration != null) {
      fps ??= _validRate(scale / duration);
    } else if (kind == 'soun' && audio.length < 64) {
      audio.add((index: audio.length, codec: codec, language: language,
          channels: channels, primary: audio.isEmpty, original: false, commentary: false));
    }
  }
  return CinemaVideoMetadata(video.width, video.height, video.codec,
      hevcLevelIdc: video.hevcLevelIdc, dvProfile: video.dvProfile,
      frameRate: fps, transfer: video.transfer, bitDepth: video.bitDepth, audio: audio);
}
