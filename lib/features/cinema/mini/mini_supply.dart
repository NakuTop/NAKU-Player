/// Describes only complete forward bytes. Old disk blocks are neither added
/// to this number nor turned into a fictitious wall-clock playback duration.
String? miniSupplyLabel(int bytes, String? reader) {
  final amount = (bytes.clamp(0, 2 << 30) / (1 << 20));
  final state = switch (reader) {
    'disk-floor' => '磁盘空间不足',
    'disk-unavailable' => '仅使用内存',
    'shared-limit' => '家庭缓存已满',
    'ram-limit' || 'disk-limit' => '已达预读上限',
    'pinned' => '等待缓存释放',
    'retry' => '正在重试',
    'boundary' => '等待后续区间',
    'stabilizing' => '定位中',
    'reusing' => '复用已有缓存',
    'eof' => '已读到片尾',
    'filling' || 'priming' => '预读中',
    _ => '',
  };
  if (state.isEmpty && amount == 0) return null;
  return [
    if (amount > 0) '${amount.toStringAsFixed(amount < 1 ? 1 : 0)} MiB',
    if (state.isNotEmpty) state,
  ].join(' · ');
}

/// The TV may hold seconds of parsed samples while the server already has
/// much more data. Distinguish these bottlenecks only with fresh evidence.
String? miniWaitReason({
  required int ahead,
  required int originIdle,
  required int pending,
  required int localIdle,
  required bool reading,
  required int sampleAge,
  required String? state,
}) {
  if (!reading || sampleAge < 0 || sampleAge > 5500 || localIdle < 1500)
    return null;
  if (ahead >= 4 << 20) return '服务器有缓存，等待局域网传输';
  if (pending > 0 && originIdle >= 2000) return '服务器正在等片源返回数据';
  if (pending == 0 && state == 'boundary') return '正在接续缓存区间';
  return null;
}
