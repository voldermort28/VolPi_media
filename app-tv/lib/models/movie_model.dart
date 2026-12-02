class MovieModel {
  final String id;
  final String rawId;
  final String title;
  final String poster;
  final String ribbon;
  final String description;
  final List<String> genres;
  final List<String> cast;

  MovieModel({
    required this.id,
    required this.rawId,
    required this.title,
    required this.poster,
    this.ribbon = '',
    this.description = '',
    this.genres = const [],
    this.cast = const [],
  });

  factory MovieModel.fromJson(Map<String, dynamic> json) {
    final String fullId = (json['id'] ?? '').toString();
    final String raw = (json['rawId'] ??
            fullId
                .replaceFirst('vlxx:', '')
                .replaceFirst('viet69:', '')
                .replaceFirst('xnhau:', '')
                .replaceFirst('qmh:', '')
                .replaceFirst('heoav:', '')
                .replaceFirst('phe69:', ''))
        .toString();

    final List<String> genreList = [];
    if (json['genres'] is List) {
      for (final g in json['genres'] as List) {
        if (g != null) genreList.add(g.toString());
      }
    }

    final List<String> castList = [];
    if (json['cast'] is List) {
      for (final c in json['cast'] as List) {
        if (c != null) castList.add(c.toString());
      }
    }

    return MovieModel(
      id: fullId,
      rawId: raw,
      title: (json['name'] ?? json['title'] ?? 'Phim $raw').toString(),
      poster: (json['poster'] ?? '').toString(),
      ribbon: (json['ribbon'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      genres: genreList,
      cast: castList,
    );
  }
}
