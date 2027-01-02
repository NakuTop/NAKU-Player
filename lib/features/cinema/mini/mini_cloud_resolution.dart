import '../cinema_bluray.dart';
import '../cinema_cloud_quark.dart' show QuarkFile;

/// A regular Full HD track is still manual-only. Both peers require an
/// independently matched disc release and a verified frame for the new lane.
bool validMiniResolution(
  String value,
  bool supplemental, {
  bool bluRay1080 = false,
}) {
  if (!RegExp(r'^[1-9]\d{2,3}×[1-9]\d{2,3}$').hasMatch(value)) return false;
  final dimensions = value.split('×');
  final width = int.parse(dimensions.first), height = int.parse(dimensions.last);
  if (bluRay1080) return !supplemental && cinemaBluRayFrame(width, height);
  return width >= 240 &&
      height >= 144 &&
      width <= 8192 &&
      height <= 4320 &&
      (supplemental || QuarkFile.isOriginalFrame(width, height));
}
