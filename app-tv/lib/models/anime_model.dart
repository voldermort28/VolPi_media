class AnimeModel {
  final String id;
  final String name;
  final String poster;
  final String background;
  final String description;
  final List<String> genres;
  final String type;
  final List<EpisodeModel> episodes;

  AnimeModel({
    required this.id,
    required this.name,
    required this.poster,
    this.background = '',
    required this.description,
    this.genres = const [],
    this.type = 'series',
    this.episodes = const [],
  });

  factory AnimeModel.fromJson(Map<String, dynamic> json) {
    final List<String> genreList = [];
    if (json['genres'] is List) {
      for (final g in json['genres'] as List) {
        if (g != null) genreList.add(g.toString());
      }
    }

    final List<EpisodeModel> eps = [];
    if (json['videos'] is List) {
      for (final v in json['videos'] as List) {
        if (v is Map) {
          eps.add(EpisodeModel.fromJson(Map<String, dynamic>.from(v)));
        }
      }
    }

    final poster = (json['poster'] ?? '').toString();
    final background = (json['background'] ?? '').toString();
    return AnimeModel(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      poster: poster,
      background: background.isNotEmpty ? background : poster,
      description: (json['description'] ?? '').toString(),
      genres: genreList,
      type: (json['type'] ?? 'series').toString(),
      episodes: eps,
    );
  }

  AnimeModel copyWithEpisodes(List<EpisodeModel> newEpisodes) {
    return AnimeModel(
      id: id,
      name: name,
      poster: poster,
      background: background,
      description: description,
      genres: genres,
      type: type,
      episodes: newEpisodes,
    );
  }
}

class EpisodeModel {
  final String id;
  final int season;
  final int episode;
  final String title;
  final String thumbnail;
  final String overview;

  EpisodeModel({
    required this.id,
    required this.season,
    required this.episode,
    required this.title,
    required this.thumbnail,
    this.overview = '',
  });

  factory EpisodeModel.fromJson(Map<String, dynamic> json) {
    final epNum = json['episode'] is int ? json['episode'] as int : int.tryParse(json['episode']?.toString() ?? '1') ?? 1;
    return EpisodeModel(
      id: (json['id'] ?? '').toString(),
      season: json['season'] is int ? json['season'] as int : int.tryParse(json['season']?.toString() ?? '1') ?? 1,
      episode: epNum,
      title: (json['title'] ?? json['name'] ?? 'Tập $epNum').toString(),
      thumbnail: (json['thumbnail'] ?? '').toString(),
      overview: (json['overview'] ?? '').toString(),
    );
  }
}
