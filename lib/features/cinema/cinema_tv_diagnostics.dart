import 'package:flutter/material.dart';

/// Samples share Media3's monotonic clock. A seek, new item or resume starts
/// another segment, so skipped decoding work cannot look like late rendering.
class CinemaTVDiagnostics extends ChangeNotifier {
  int? _segment, _decoder, _previousDrops, _previousRendered;
  int _time = -1, _entered = 0, _lastIssueAt = -1;
  String _phase = '', _lastIssue = '';
  int? _previousShortWait;
  bool _bufferRanLow = false;
  String status = '等待读取播放信息';
  String recent = '';
  int? aheadMs, drops, totalRendered, totalDropped;
  bool decoderActive = false;
  int queuedVideoInputs = 0;
  final _refillAge = Stopwatch();
  int _refillMs = 0;
  int refillTargetMs = 0;
  bool get waitingForNativeRefill => _phase == 'buffering' &&
      _refillMs > 0 && _refillAge.elapsedMilliseconds < _refillMs;
  double? fps, hz, outputFps;
  double _rate = 1;

  bool get positioning => _phase == 'seeking';
  bool get waitingForPlayback => _phase == 'buffering' || positioning;

  String? get cadence {
    final source = fps, display = hz;
    if (source == null || display == null || _phase != 'playing') return null;
    final ratio = display / (source * _rate);
    if ((ratio - ratio.round()).abs() < .025) return null;
    return '屏幕刷新率与播放帧率不成整数倍';
  }

  void sample(Map raw) {
    final int? now = raw['time'] as int?, segment = raw['segment'] as int?;
    final phase = raw['phase'];
    if (now == null || segment == null || phase is! String || now < _time) {
      return;
    }
    final gap = now - _time;
    final decoder = raw['decoder'] as int?, count = raw['dropped'] as int?;
    final rendered = raw['rendered'] as int?;
    totalRendered = rendered;
    totalDropped = count;
    final reset = _segment != segment || gap > 4500;
    final changed = reset || phase != _phase;
    if (reset ||
        phase == 'paused' ||
        phase == 'seeking' ||
        phase == 'starting') {
      _previousShortWait = null;
    }
    if (reset) _lastIssueAt = -1;
    // A short rebuffer can begin and end between periodic samples. The native
    // state transitions carry their own timestamps and buffer measurements.
    if (!reset &&
        _phase == 'buffering' &&
        phase == 'playing' &&
        _bufferRanLow) {
      final duration = now - _entered;
      if (duration >= 250) {
        if (duration >= 1000 ||
            (_previousShortWait != null &&
                now - _previousShortWait! <= 10000)) {
          _lastIssue = '片源数据供应不足';
          _lastIssueAt = now;
        }
        _previousShortWait = now;
      }
    }
    if (changed) {
      _entered = now;
      _bufferRanLow = false;
    }
    aheadMs = raw['ahead'] as int?;
    _refillMs = (raw['refillMs'] as int? ?? 0).clamp(0, 34000);
    refillTargetMs = phase == 'buffering'
        ? (raw['refillTargetMs'] as int? ?? 0).clamp(0, 28000)
        : 0;
    _refillAge..reset()..start();
    decoderActive = raw['decoderActive'] == true;
    queuedVideoInputs = raw['queuedVideoInputs'] as int? ?? 0;
    if (phase == 'buffering' && (aheadMs ?? 9999) <= 1000) {
      _bufferRanLow = true;
    }
    double? positive(String key) {
      final n = (raw[key] as num?)?.toDouble();
      return n != null && n.isFinite && n > 0 ? n : null;
    }

    fps = positive('fps');
    hz = positive('hz');
    _rate = positive('rate') ?? 1;
    final previous = _previousDrops;
    final previousRendered = _previousRendered;
    drops =
        !changed &&
            phase == 'playing' &&
            decoder != null &&
            _decoder == decoder &&
            count != null &&
            previous != null &&
            count >= previous &&
            rendered != null &&
            previousRendered != null &&
            rendered >= previousRendered &&
            gap >= 500
        ? count - previous
        : null;
    outputFps = drops != null
        ? (rendered! - previousRendered!) * 1000 / gap
        : null;
    _phase = phase;
    status = switch (phase) {
      'seeking' => '正在定位',
      'starting' => '等待首帧',
      'paused' => '已暂停',
      'ended' => '播放结束',
      'buffering' when now - _entered >= 1000 && (aheadMs ?? 9999) <= 1000 =>
        '片源数据供应不足',
      'buffering' => '正在缓冲',
      'playing'
          when (drops ?? 0) >= 3 &&
              now - _entered >= 1500 &&
              (aheadMs ?? 0) >= 2000 =>
        '视频输出掉帧',
      'playing' => '正在播放',
      _ => '等待播放',
    };
    if (status == '视频输出掉帧' || status == '片源数据供应不足') {
      _lastIssue = status;
      _lastIssueAt = now;
    }
    recent =
        phase == 'playing' &&
            status != _lastIssue &&
            _lastIssueAt >= 0 &&
            now - _lastIssueAt <= 20000
        ? _lastIssue
        : '';
    _segment = segment;
    _decoder = decoder;
    _previousDrops = count;
    _previousRendered = rendered;
    _time = now;
    notifyListeners();
  }
}

class CinemaTVPlaybackInfo extends StatelessWidget {
  const CinemaTVPlaybackInfo({
    super.key,
    required this.diagnostics,
    this.action,
    this.original = false,
    this.offline = false,
    this.miniSupply,
  });
  final CinemaTVDiagnostics diagnostics;
  final String Function()? action;
  final bool original, offline;
  final String? Function(bool waiting)? miniSupply;
  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xED1C1C20),
    borderRadius: BorderRadius.circular(14),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: ListenableBuilder(
          listenable: diagnostics,
          builder: (context, _) {
            final d = diagnostics;
            String number(double v) =>
                v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text((d.status == '片源数据供应不足' ? miniSupply?.call(true) : null) ??
                    d.status, style: Theme.of(context).textTheme.titleMedium),
                if (d.recent.isNotEmpty) Text('刚才 · ${d.recent}'),
                if (action != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      '确认键 · ${action!()}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: Color(0xffaddefa),
                      ),
                    ),
                  ),
                if (action == null &&
                    (d.status == '片源数据供应不足' || d.recent == '片源数据供应不足'))
                  Text(
                    offline
                        ? '本地文件读取未跟上'
                        : original
                        ? '可尝试同集其他原画版本'
                        : '可比较同集其他线路',
                  ),
                if (action == null &&
                    (d.status == '视频输出掉帧' || d.recent == '视频输出掉帧'))
                  const Text('可尝试兼容编码或较低画质'),
                const SizedBox(height: 8),
                if (d.aheadMs case final a?)
                  Text('可播缓冲  ${(a / 1000).toStringAsFixed(1)} 秒'),
                if (miniSupply?.call(false) case final supply?) Text('Mini  $supply'),
                if (d.drops case final v?) Text('本次采样掉帧  $v 帧'),
                if (d.fps case final f?) Text('片源帧率  ${number(f)} fps'),
                if (d.outputFps case final f?) Text('渲染输出  ${number(f)} fps'),
                if (d.hz case final h?) Text('屏幕刷新率  ${number(h)} Hz'),
                if (d.cadence case final c?) Text(c),
              ],
            );
          },
        ),
      ),
    ),
  );
}
