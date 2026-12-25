import 'package:kazumi/features/cinema/cinema_classic_sources.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_playback_candidates.dart';

/// Keep UI tests with a fake repository off the real public catalogue.
class EmptyPublicLibrary extends CinemaClassicSources {
  @override
  Future<List<CinemaPublicVideo>> titleVideos(CinemaTitle work) async => const [];

  @override
  Future<List<CinemaPlaybackCandidate>> search(CinemaTitle work) async =>
      const [];
}
