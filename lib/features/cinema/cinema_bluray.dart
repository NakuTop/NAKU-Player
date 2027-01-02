// Release metadata can nominate a disc edition. It never proves video size.
final _disc = RegExp(
  r'(?<![a-z])(?:blu[ ._-]?ray(?:[ ._-]?(?:rip|remux))?|bd[ ._-]?(?:rip|remux|mv|iso|25|50|66|100)|br[ ._-]?rip|bd(?=[ ._-]*(?:1080p|1920[x×]1080)))(?![a-z])|[蓝藍]光(?!资源|資源|影视|影視|线路|線路)(?:原[盘盤])?',
  caseSensitive: false,
);
final _fullHD = RegExp(
  r'(?<!\d)(?:1080[ ._-]*p|1920\s*[x×]\s*1080)(?!\d)',
  caseSensitive: false,
);
final _differentSource = RegExp(
  r'(?<![a-z])(?:web[ ._-]?(?:dl|rip)?|hdtv|dvd(?:rip)?|hdcam|camrip|tc|cam|sample|trailer|teaser|up[ ._-]?scal(?:e[d]?|ing))(?![a-z])|(?<!\d)(?:(?:360|480|540|576|720|1440)[pi]|1080i|1280[x×]720)(?!\d)|花絮|预告|預告|升频|升頻|解说|解說|片段|抢先|枪版',
  caseSensitive: false,
);

bool cinemaBluRaySource(String text) =>
    _disc.hasMatch(text) && !_differentSource.hasMatch(text);
bool cinemaBluRay1080Label(String value) =>
    _fullHD.hasMatch(value) && cinemaBluRaySource(value);

// Scope-cropped features keep 1920 active columns. Academy transfers can
// have a narrower picture with all 1080 lines. A 720p track never qualifies.
bool cinemaBluRayFrame(int width, int height) =>
    width == 1920 && height >= 768 && height <= 1080 ||
    height == 1080 && width >= 1440 && width <= 1920;
