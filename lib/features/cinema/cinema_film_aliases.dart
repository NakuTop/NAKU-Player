import 'cinema_media_identity.dart';
import 'cinema_public_films.dart';
import 'cinema_models.dart';
import 'cinema_seasons.dart';

// A shared spelling can name two different films. Only unambiguous aliases
// expand the discovery query. Provider rows still need their own evidence.
final _filmAliasIndex = () {
  final result = <String, String?>{};
  for (final entry in cinemaPublicFilms.entries) {
    for (final name in entry.value.$3) {
      final key = cinemaPunctuationKey(name);
      if (key.isEmpty) continue;
      result.update(
        key,
        (old) => old == entry.key ? old : null,
        ifAbsent: () => entry.key,
      );
    }
  }
  return result;
}();

typedef CinemaIndexedFilm = MapEntry<String, (String, String, List<String>)>;
CinemaIndexedFilm? cinemaFilmForAlias(String query) {
  final subject = _filmAliasIndex[cinemaPunctuationKey(query)];
  final film = cinemaPublicFilms[subject];
  return subject == null || film == null ? null : MapEntry(subject, film);
}

bool cinemaMatchesIndexedFilm(CinemaTitle title, CinemaIndexedFilm? film) {
  if (film == null || !RegExp(r'电影|電影|片$').hasMatch(title.category)) {
    return false;
  }
  if (title.imdbId.isNotEmpty && title.imdbId != film.value.$1 ||
      title.doubanId.isNotEmpty && title.doubanId != film.key) {
    return false;
  }
  return (title.year == film.value.$2 ||
          title.imdbId == film.value.$1 ||
          title.doubanId == film.key) &&
      film.value.$3.any((name) => cinemaMatchesWorkQuery(title, name));
}
