class MatchModel {
  final String id;
  final String slug;
  final String title;
  final String time;
  final String league;
  final String homeTeam;
  final String awayTeam;
  final String homeLogo;
  final String awayLogo;
  final String poster;
  final String description;
  final bool isVietnam;
  final bool isMuFavorite;
  final bool isFavorite;
  final bool isFamous;
  final bool isMajorLeague;
  final bool isHot;
  final bool isEsports;
  final String favoriteBadgeText;
  final bool isLive;
  final int matchTimestamp;
  final String source;
  final String score;

  // Pre-compiled RegExp & lookup tables (allocated once, not per-match or per-sort comparison)
  static final RegExp _prefixRe = RegExp(r'^(xoilac|socolive|gavang|vebo):');
  static final RegExp _leagueRe = RegExp(r'🏆\s*([^•\n]+)');
  static final RegExp _timeDescRe = RegExp(r'⏱️\s*([^\n]+)');
  static final RegExp _vsRe = RegExp(r'⚽\s*([^v]+)\s+vs\s+([^\n]+)');
  static final RegExp _muRe = RegExp(r'(^|\s)mu(\s|$)');
  static final RegExp _mcRe = RegExp(r'(^|\s)mc(\s|$)');
  static final RegExp _c1Re = RegExp(r'(^|[\s\[(])c1([\s\])]|$)');
  static final RegExp _dateTimeRe = RegExp(r'(\d{1,2}):(\d{2})\s*[-/ ]\s*(\d{1,2})[\./-](\d{1,2})');
  static final RegExp _timeOnlyRe = RegExp(r'(\d{1,2}):(\d{2})');

  static const List<String> _nonEnglishPlCountries = [
    'kuwait', 'ai cập', 'egypt', 'belarus', 'nga', 'russia',
    'scotland', 'israel', 'ukraine', 'ireland', 'wales', 'canada',
    'úc', 'australia', 'kazakhstan', 'singapore', 'thái', 'thai',
    'indo', 'ấn độ', 'india', 'nam phi', 'hàn quốc', 'korea', 'qatar',
    'uae', 'saudi', 'iraq', 'armenia', 'georgia', 'azerbaijan',
  ];

  // Instance-level caches to avoid repeated RegExp / DateTime parsing during O(N log N) sorting
  DateTime? _cachedStartTime;
  bool _startTimeComputed = false;
  bool? _cachedPlOrC1;

  MatchModel({
    required this.id,
    required this.slug,
    required this.title,
    required this.time,
    required this.league,
    required this.homeTeam,
    required this.awayTeam,
    required this.homeLogo,
    required this.awayLogo,
    required this.poster,
    required this.description,
    this.isVietnam = false,
    this.isMuFavorite = false,
    this.isFavorite = false,
    this.isFamous = false,
    this.isMajorLeague = false,
    this.isHot = false,
    this.isEsports = false,
    this.favoriteBadgeText = '',
    this.isLive = false,
    this.matchTimestamp = 0,
    this.source = '',
    this.score = '',
  });

  factory MatchModel.fromJson(Map<String, dynamic> json) {
    final String rawTitle = json['name'] ?? json['title'] ?? '';
    final String desc = json['description'] ?? '';
    final String id = json['id'] ?? '';
    final String slug = (json['slug'] != null && json['slug'].toString().isNotEmpty)
        ? json['slug']
        : id.replaceFirst(_prefixRe, '');

    String detectedSource = json['source'] ?? '';
    if (detectedSource.isEmpty) {
      if (id.startsWith('gavang:')) {
        detectedSource = 'gavang';
      } else if (id.startsWith('vebo:')) {
        detectedSource = 'vebo';
      } else if (id.startsWith('socolive:')) {
        detectedSource = 'socolive';
      } else if (id.startsWith('xoilac:')) {
        detectedSource = 'xoilac';
      }
    }

    String league = json['league'] ?? 'Bóng đá';
    String time = json['time'] ?? 'Đang diễn ra';
    String home = json['homeTeam'] ?? '';
    String away = json['awayTeam'] ?? '';

    if (home.isEmpty || away.isEmpty) {
      if (desc.isNotEmpty) {
        final leagueMatch = _leagueRe.firstMatch(desc);
        if (leagueMatch != null) league = leagueMatch.group(1)!.trim();

        final timeMatch = _timeDescRe.firstMatch(desc);
        if (timeMatch != null) time = timeMatch.group(1)!.trim();

        final vsMatch = _vsRe.firstMatch(desc);
        if (vsMatch != null) {
          home = vsMatch.group(1)!.trim();
          away = vsMatch.group(2)!.trim();
        }
      }
    }
    final String homeLogo = json['homeLogo'] ?? '';
    final String awayLogo = json['awayLogo'] ?? '';
    final String logoText = '$homeLogo $awayLogo'.toLowerCase();
    final String leagueLower = league.toLowerCase();

    final String allText = '$rawTitle $desc $league $home $away'.toLowerCase();

    // Check Esports (Dota 2, CS:GO, LOL, Crossfire, etc.)
    final bool esportsDetected = allText.contains('esport') ||
        allText.contains('dota') ||
        allText.contains('cs:go') ||
        allText.contains('cs2') ||
        allText.contains('counter-strike') ||
        allText.contains('crossfire') ||
        allText.contains('đột kích') ||
        allText.contains('league of legends') ||
        allText.contains('demacia cup') ||
        allText.contains('cct') ||
        allText.contains('esl') ||
        allText.contains('european pro league') ||
        allText.contains('lcs') ||
        allText.contains('lck') ||
        allText.contains('valorant') ||
        allText.contains('pubg') ||
        allText.contains('arena of valor') ||
        allText.contains('tốc chiến') ||
        allText.contains('liên quân') ||
        logoText.contains('/dota') ||
        logoText.contains('/csgo') ||
        logoText.contains('/cs2') ||
        logoText.contains('/lol/') ||
        logoText.contains('/crossfire') ||
        logoText.contains('/esport');

    // Exclude lower division leagues and women leagues (except ĐT Nữ Việt Nam)
    final bool isLowerOrWomenLeague = leagueLower.contains('la liga 2') ||
        leagueLower.contains('segunda') ||
        leagueLower.contains('hypermotion') ||
        leagueLower.contains('bundesliga 2') ||
        leagueLower.contains('2. bundesliga') ||
        leagueLower.contains('serie b') ||
        leagueLower.contains('serie c') ||
        leagueLower.contains('ligue 2') ||
        leagueLower.contains('hạng 2') ||
        leagueLower.contains('hạng 3') ||
        leagueLower.contains('u17') ||
        leagueLower.contains('u19') ||
        leagueLower.contains('u21') ||
        (leagueLower.contains('frauen') && !allText.contains('việt nam')) ||
        (leagueLower.contains('women') && !allText.contains('việt nam')) ||
        (leagueLower.contains('nữ') && !allText.contains('việt nam'));

    // Check Vietnam Football & Vietnamese Clubs
    final bool isVn = json['isVietnam'] == true ||
        rawTitle.contains('⭐ [VIỆT NAM]') ||
        rawTitle.contains('BÓNG ĐÁ VIỆT NAM') ||
        rawTitle.contains('ĐỘI TUYỂN VIỆT NAM') ||
        allText.contains('việt nam') ||
        allText.contains('viet nam') ||
        allText.contains('vietnam') ||
        allText.contains('đt việt nam') ||
        allText.contains('đội tuyển việt nam') ||
        allText.contains('tuyển việt nam') ||
        allText.contains('u23 việt nam') ||
        allText.contains('u22 việt nam') ||
        allText.contains('u21 việt nam') ||
        allText.contains('u20 việt nam') ||
        allText.contains('u19 việt nam') ||
        allText.contains('u17 việt nam') ||
        allText.contains('u16 việt nam') ||
        allText.contains('nữ việt nam') ||
        allText.contains('futsal việt nam') ||
        allText.contains('v-league') ||
        allText.contains('vleague') ||
        allText.contains('v.league') ||
        allText.contains('v league') ||
        allText.contains('cúp quốc gia') ||
        allText.contains('cúp qg việt nam') ||
        allText.contains('siêu cúp quốc gia') ||
        allText.contains('hạng nhất quốc gia') ||
        allText.contains('hạng nhì quốc gia') ||
        allText.contains('aff cup') ||
        allText.contains('aff suzuki') ||
        allText.contains('mitsubishi electric') ||
        allText.contains('asean cup') ||
        allText.contains('asean championship') ||
        allText.contains('shopee cup') ||
        allText.contains('asean club') ||
        (allText.contains('world cup') && allText.contains('việt nam')) ||
        (allText.contains('asian cup') && allText.contains('việt nam')) ||
        (allText.contains('sea games') && allText.contains('việt nam')) ||
        allText.contains('nam định') ||
        allText.contains('thép xanh nam định') ||
        allText.contains('hà nội fc') ||
        allText.contains('clb hà nội') ||
        allText.contains('công an hà nội') ||
        allText.contains('cahn') ||
        allText.contains('thể công') ||
        allText.contains('viettel') ||
        allText.contains('hagl') ||
        allText.contains('hoàng anh gia lai') ||
        allText.contains('sông lam nghệ an') ||
        allText.contains('slna') ||
        allText.contains('thanh hóa') ||
        allText.contains('đông á thanh hóa') ||
        allText.contains('bình định') ||
        allText.contains('quy nhơn bình định') ||
        allText.contains('hải phòng') ||
        allText.contains('bình dương') ||
        allText.contains('becamex') ||
        allText.contains('tp.hồ chí minh') ||
        allText.contains('tp hcm') ||
        allText.contains('tphcm') ||
        allText.contains('đà nẵng') ||
        allText.contains('shb đà nẵng') ||
        allText.contains('quảng nam') ||
        allText.contains('hà tĩnh') ||
        allText.contains('hồng lĩnh hà tĩnh') ||
        allText.contains('khánh hòa') ||
        allText.contains('bình phước') ||
        allText.contains('trường tươi') ||
        allText.contains('ninh bình') ||
        allText.contains('phù đổng') ||
        allText.contains('long an') ||
        allText.contains('bà rịa vũng tàu') ||
        allText.contains('đồng tháp') ||
        allText.contains('hòa bình') ||
        allText.contains('huế') ||
        allText.contains('pvf');

    // Separate team names from league & description to avoid league names (e.g. Hạng 2 Argentina)
    // falsely triggering national team matching (e.g. ĐT Argentina)
    final String teamsOnly = ' $home $away '.toLowerCase();
    final String teamsAndTitle = ' $home $away $rawTitle '.toLowerCase();

    // Check Manchester United
    final bool isMu = rawTitle.contains('⭐ [MU') ||
        rawTitle.contains('⭐ MANCHESTER') ||
        teamsAndTitle.contains('manchester united') ||
        teamsAndTitle.contains('man utd') ||
        teamsAndTitle.contains('man united') ||
        _muRe.hasMatch(teamsAndTitle);

    // Check User Favorite Clubs (e.g. Man City, Liverpool, Arsenal, Real Madrid, Barca...)
    final List<Map<String, dynamic>> favoriteClubs = [
      {'keys': ['manchester city', 'man city', 'mancity'], 'label': 'MAN CITY'},
      {'keys': ['liverpool'], 'label': 'LIVERPOOL'},
      {'keys': ['arsenal'], 'label': 'ARSENAL'},
      {'keys': ['chelsea'], 'label': 'CHELSEA'},
      {'keys': ['tottenham', 'spurs'], 'label': 'TOTTENHAM'},
      {'keys': ['aston villa'], 'label': 'ASTON VILLA'},
      {'keys': ['newcastle'], 'label': 'NEWCASTLE'},
      {'keys': ['brighton'], 'label': 'BRIGHTON'},
      {'keys': ['brentford'], 'label': 'BRENTFORD'},
      {'keys': ['real madrid'], 'label': 'REAL MADRID'},
      {'keys': ['barcelona', 'barca'], 'label': 'BARCELONA'},
      {'keys': ['atletico madrid', 'atletico'], 'label': 'ATLETICO'},
      {'keys': ['bayern munich', 'bayern'], 'label': 'BAYERN MUNICH'},
      {'keys': ['dortmund', 'bvb'], 'label': 'DORTMUND'},
      {'keys': ['leverkusen', 'bayer leverkusen'], 'label': 'LEVERKUSEN'},
      {'keys': ['paris saint-germain', 'psg', 'paris sg'], 'label': 'PSG'},
      {'keys': ['juventus', 'juve'], 'label': 'JUVENTUS'},
      {'keys': ['inter milan', 'inter'], 'label': 'INTER MILAN'},
      {'keys': ['ac milan', 'milan'], 'label': 'AC MILAN'},
      {'keys': ['as roma', 'roma'], 'label': 'ROMA'},
      {'keys': ['napoli'], 'label': 'NAPOLI'},
      {'keys': ['al nassr', 'al-nassr'], 'label': 'AL NASSR'},
      {'keys': ['al hilal', 'al-hilal'], 'label': 'AL HILAL'},
      {'keys': ['al ittihad', 'al-ittihad'], 'label': 'AL ITTIHAD'},
      {'keys': ['inter miami'], 'label': 'INTER MIAMI'},
    ];

    // Check Major National Teams (STRICTLY matched against teamsOnly to prevent domestic league false positives!)
    final List<Map<String, dynamic>> favoriteNationalTeams = [
      {'keys': ['đt anh', 'tuyển anh', 'england'], 'label': 'ĐT ANH'},
      {'keys': ['đt pháp', 'tuyển pháp', 'france'], 'label': 'ĐT PHÁP'},
      {'keys': ['đt đức', 'tuyển đức', 'germany'], 'label': 'ĐT ĐỨC'},
      {'keys': ['đt ý', 'tuyển ý', 'italy'], 'label': 'ĐT Ý'},
      {'keys': ['đt tây ban nha', 'tuyển tây ban nha', 'spain'], 'label': 'ĐT TÂY BAN NHA'},
      {'keys': ['đt bồ đào nha', 'tuyển bồ đào nha', 'portugal'], 'label': 'ĐT BỒ ĐÀO NHA'},
      {'keys': ['đt hà lan', 'tuyển hà lan', 'netherlands'], 'label': 'ĐT HÀ LAN'},
      {'keys': ['đt bỉ', 'tuyển bỉ', 'belgium'], 'label': 'ĐT BỈ'},
      {'keys': ['đt argentina', 'tuyển argentina', 'argentina'], 'label': 'ĐT ARGENTINA'},
      {'keys': ['đt brazil', 'tuyển brazil', 'brazil'], 'label': 'ĐT BRAZIL'},
      {'keys': ['đt nhật bản', 'tuyển nhật bản', 'japan'], 'label': 'ĐT NHẬT BẢN'},
      {'keys': ['đt hàn quốc', 'tuyển hàn quốc', 'korea'], 'label': 'ĐT HÀN QUỐC'},
      {'keys': ['đt ai cập', 'tuyển ai cập', 'ai cập', 'egypt'], 'label': 'ĐT AI CẬP'},
      {'keys': ['đt ma rốc', 'tuyển ma rốc', 'ma rốc', 'morocco'], 'label': 'ĐT MA RỐC'},
      {'keys': ['đt nam phi', 'nam phi', 'south africa'], 'label': 'ĐT NAM PHI'},
      {'keys': ['đt senegal', 'senegal'], 'label': 'ĐT SENEGAL'},
      {'keys': ['đt nigeria', 'nigeria'], 'label': 'ĐT NIGERIA'},
      {'keys': ['đt mali', 'mali'], 'label': 'ĐT MALI'},
    ];

    bool matchFavorite = isVn || isMu;
    String badgeText = '';

    if (isVn) {
      badgeText = 'BÓNG ĐÁ VIỆT NAM';
    } else if (isMu) {
      badgeText = 'MANCHESTER UNITED';
    } else {
      // 1. Check Clubs against teamsAndTitle
      for (final item in favoriteClubs) {
        final List<String> keys = List<String>.from(item['keys']);
        for (final k in keys) {
          if (teamsAndTitle.contains(k)) {
            matchFavorite = true;
            badgeText = item['label'];
            break;
          }
        }
        if (matchFavorite) break;
      }
      if (!matchFavorite) {
        if (_mcRe.hasMatch(teamsAndTitle)) {
          matchFavorite = true;
          badgeText = 'MAN CITY';
        }
      }

      // 2. Check National Teams STRICTLY against teamsOnly (home & away team names)
      if (!matchFavorite) {
        for (final item in favoriteNationalTeams) {
          final List<String> keys = List<String>.from(item['keys']);
          for (final k in keys) {
            if (teamsOnly.contains(k) || rawTitle.toLowerCase().contains(k)) {
              matchFavorite = true;
              badgeText = item['label'];
              break;
            }
          }
          if (matchFavorite) break;
        }
      }
    }

    // Never consider lower division or esports as favorite match!
    if (isLowerOrWomenLeague || esportsDetected) {
      matchFavorite = false;
      badgeText = '';
    }

    // Check Major / Famous Worldwide Leagues
    final List<String> majorLeagueKeywords = [
      'premier league', 'ngoại hạng anh', 'epl', 'fa cup', 'cúp fa', 'carabao', 'efl cup',
      'champions league', 'cúp c1', 'uefa champions', 'ucl',
      'europa league', 'cúp c2', 'uefa europa', 'uel',
      'conference league', 'cúp c3', 'uefa conference', 'uecl',
      'siêu cúp châu âu', 'super cup',
      'la liga', 'vđqg tây ban nha', 'copa del rey', 'cúp nhà vua', 'supercopa',
      'serie a', 'vđqg ý', 'coppa italia', 'cúp ý', 'supercoppa italiana',
      'bundesliga', 'vđqg đức', 'dfb-pokal', 'cúp qg đức', 'dfl-supercup',
      'ligue 1', 'vđqg pháp', 'coupe de france', 'cúp qg pháp',
      'world cup', 'vòng loại world cup', 'uefa euro', 'vòng loại euro', 'euro 2024', 'euro 2028', 'cúp euro',
      'nations league', 'copa america', 'asian cup', 'afc champions league', 'cúp c1 châu á', 'cúp c2 châu á',
      'shopee cup', 'aff cup', 'asean cup', 'sea games', 'olympic',
      'afcon', 'cúp châu phi', 'african cup', 'can 20', 'can 202',
      'concacaf', 'gold cup', 'giao hữu quốc tế', 'international friendly',
      'saudi pro league', 'saudi league', 'mls', 'major league soccer', 'nhà nghề mỹ'
    ];

    bool isMajorLeague = false;
    if (!isLowerOrWomenLeague && !esportsDetected) {
      for (final lk in majorLeagueKeywords) {
        if (allText.contains(lk)) {
          isMajorLeague = true;
          break;
        }
      }
    }

    final bool isOtherConfederation = leagueLower.contains('caf') ||
        leagueLower.contains('africa') ||
        leagueLower.contains('châu phi') ||
        leagueLower.contains('concacaf') ||
        leagueLower.contains('bắc mỹ') ||
        leagueLower.contains('afc') ||
        leagueLower.contains('châu á') ||
        leagueLower.contains('ofc') ||
        (leagueLower.contains('women') && !isVn) ||
        (leagueLower.contains('nữ') && !isVn);

    final bool isUefaC1 = !isOtherConfederation && (
        leagueLower.contains('uefa champions') ||
        leagueLower.contains('cúp c1') ||
        leagueLower.contains('c1 châu âu') ||
        leagueLower.contains('ucl') ||
        (leagueLower.contains('champions league') && !isOtherConfederation) ||
        _c1Re.hasMatch(leagueLower)
    );

    final bool isEnglishPl = (
        allText.contains('premier league') ||
        allText.contains('ngoại hạng anh') ||
        allText.contains('epl') ||
        allText.contains('english premier league')
    ) && !_nonEnglishPlCountries.any((c) => leagueLower.contains(c));

    final bool isPlOrC1 = !esportsDetected && !isLowerOrWomenLeague && (isEnglishPl || isUefaC1);

    final bool isHotFromScraper = json['isHot'] == true ||
        (json['priority'] is Map && (json['priority']['level'] == 1 || json['priority']['level'] == 2));
    final bool isFavoriteMatch = !esportsDetected && !isLowerOrWomenLeague && matchFavorite;

    final bool isFamousMatch = !esportsDetected && !isLowerOrWomenLeague && (
        isHotFromScraper ||
        json['isFamous'] == true ||
        isVn ||
        isMu ||
        isFavoriteMatch ||
        isMajorLeague ||
        isPlOrC1
    );

    final bool isHotMatch = !esportsDetected && !isLowerOrWomenLeague && (
        isHotFromScraper ||
        isFavoriteMatch ||
        isFamousMatch ||
        isPlOrC1 ||
        rawTitle.contains('🔥') ||
        rawTitle.toLowerCase().contains('tâm điểm')
    );

    final bool live = json['isLive'] == true ||
        rawTitle.contains('🟢') ||
        rawTitle.contains('🔴') ||
        time.toLowerCase().contains('đang diễn ra') ||
        time.toLowerCase().contains('trực tiếp');

    final int ts = json['matchTimestamp'] is int
        ? json['matchTimestamp']
        : (int.tryParse(json['matchTimestamp']?.toString() ?? '') ?? 0);

    final String score = json['score'] ?? (json['scores'] != null && json['scores'] is Map ? '${json['scores']['home'] ?? 0} - ${json['scores']['away'] ?? 0}' : '');

    return MatchModel(
      id: id,
      slug: slug,
      title: rawTitle,
      time: time,
      league: league,
      homeTeam: home,
      awayTeam: away,
      homeLogo: homeLogo,
      awayLogo: awayLogo,
      poster: json['poster'] ?? json['background'] ?? '',
      description: desc,
      isVietnam: isVn && !esportsDetected,
      isMuFavorite: isMu && !esportsDetected && !isLowerOrWomenLeague,
      isFavorite: isFavoriteMatch,
      isFamous: isFamousMatch,
      isMajorLeague: isMajorLeague,
      isHot: isHotMatch,
      isEsports: esportsDetected,
      favoriteBadgeText: badgeText,
      isLive: live,
      matchTimestamp: ts,
      source: detectedSource,
      score: score,
    );
  }

  /// Parses match kickoff time into local DateTime (cached per instance).
  DateTime? get matchStartTime {
    if (_startTimeComputed) return _cachedStartTime;
    _startTimeComputed = true;

    // 1. Try parsing time string with date: e.g. "22:55 - 04.10" or "22:55 04/10"
    final m = _dateTimeRe.firstMatch(time);
    if (m != null) {
      final hour = int.parse(m.group(1)!);
      final min = int.parse(m.group(2)!);
      final day = int.parse(m.group(3)!);
      final month = int.parse(m.group(4)!);
      final now = DateTime.now();
      int year = now.year;
      if (now.month == 12 && month == 1) year++;
      _cachedStartTime = DateTime(year, month, day, hour, min);
      return _cachedStartTime;
    }

    // 2. Try parsing time string with only hour:minute: e.g. "22:55"
    final mTime = _timeOnlyRe.firstMatch(time);
    if (mTime != null) {
      final hour = int.parse(mTime.group(1)!);
      final min = int.parse(mTime.group(2)!);
      final now = DateTime.now();
      _cachedStartTime = DateTime(now.year, now.month, now.day, hour, min);
      return _cachedStartTime;
    }

    // 3. Fallback to matchTimestamp
    if (matchTimestamp > 0) {
      _cachedStartTime = DateTime.fromMillisecondsSinceEpoch(matchTimestamp);
      return _cachedStartTime;
    }

    return null;
  }

  /// Calculates elapsed minutes since kickoff. Returns null if start time is unknown.
  int? get elapsedMinutes {
    final start = matchStartTime;
    if (start == null) return null;
    return DateTime.now().difference(start).inMinutes;
  }

  /// Returns true if the match is currently ongoing (within 90 mins of kickoff, or live within 110 mins).
  bool get isOngoingNow {
    final elapsed = elapsedMinutes;
    if (elapsed == null) return isLive;
    // Between -5 min (countdown to kickoff) and 95 min (match in progress), or isLive up to 110 min
    if (elapsed >= -5 && elapsed <= (isLive ? 110 : 95)) {
      return true;
    }
    return false;
  }

  /// Returns true if the match started > 100-115 min ago (already finished / 2 tiếng trước)
  bool get isFinishedMatch {
    final elapsed = elapsedMinutes;
    if (elapsed == null) return false;
    return elapsed > (isLive ? 115 : 100);
  }

  /// Human-readable match minute label, e.g. "Phút 45'", "Hiệp 2", or "TRỰC TIẾP"
  String get liveMinuteLabel {
    final elapsed = elapsedMinutes;
    if (elapsed == null || elapsed < 0) return 'TRỰC TIẾP';
    if (elapsed <= 45) return "Phút $elapsed'";
    if (elapsed <= 60) return "Hiệp 2";
    if (elapsed <= 90) return "Phút $elapsed'";
    return "Phút 90+'";
  }

  /// Returns true if this match belongs to Premier League (Ngoại Hạng Anh) or UEFA Champions League (Cúp C1)
  bool get isPremierLeagueOrC1 {
    if (_cachedPlOrC1 != null) return _cachedPlOrC1!;
    final l = league.toLowerCase();
    final bool isOtherConfederation = l.contains('caf') ||
        l.contains('africa') ||
        l.contains('châu phi') ||
        l.contains('concacaf') ||
        l.contains('bắc mỹ') ||
        l.contains('afc') ||
        l.contains('châu á') ||
        l.contains('ofc') ||
        (l.contains('women') && !isVietnam) ||
        (l.contains('nữ') && !isVietnam);

    final bool isUefaC1 = !isOtherConfederation && (
        l.contains('uefa champions') ||
        l.contains('cúp c1') ||
        l.contains('c1 châu âu') ||
        l.contains('ucl') ||
        (l.contains('champions league') && !isOtherConfederation) ||
        _c1Re.hasMatch(l)
    );

    final bool isEnglishPl = (
        l.contains('premier league') ||
        l.contains('ngoại hạng anh') ||
        l.contains('epl') ||
        l.contains('english premier league')
    ) && !_nonEnglishPlCountries.any((c) => l.contains(c));

    _cachedPlOrC1 = isEnglishPl || isUefaC1;
    return _cachedPlOrC1!;
  }

  /// Returns true if this match belongs to a grass/minor league.
  /// NOTE: Matches involving Vietnam are NEVER considered grass leagues.
  bool get isGrassLeague {
    if (isVietnam) return false;
    if (isMuFavorite) return false;
    if (isPremierLeagueOrC1) return false;
    if (isHot) return false;
    if (isMajorLeague) return false;
    if (isFamous) return false;
    if (isFavorite) return false;
    return true;
  }

  /// High-level group rank:
  /// Group 1: Main matches (Major Leagues, Hot, Famous, Vietnam, MU)
  /// Group 2: Grass leagues (Lower/Minor divisions)
  /// Group 3: Finished matches (FT)
  int get groupRank {
    if (isFinishedMatch) return 3;
    if (isGrassLeague) return 2;
    return 1;
  }

  /// Tie-breaker score within the same time slot (Lower score = higher importance)
  int get importanceScore {
    if (isMuFavorite) return 10;
    if (isVietnam) return 20;
    if (isPremierLeagueOrC1) return 30;
    if (isHot) return 40;
    if (isMajorLeague || isFamous || isFavorite) return 50;
    return 70;
  }

  /// Priority score for backward compatibility
  int get priorityScore => groupRank * 100 + importanceScore;

  /// Sorts a list of matches:
  /// 1. Group Rank: Main matches (1) -> Grass leagues (2) -> Finished matches (3)
  /// 2. Within each group: Ongoing/Live matches (0) first, then upcoming (1)
  /// 3. Chronological schedule from nearest to furthest (từ gần nhất đến xa nhất)
  /// 4. In case of identical kickoff time: More important matches first
  static void sortByPriority(List<MatchModel> matches) {
    matches.sort((a, b) {
      // 1. Group Rank
      final gA = a.groupRank;
      final gB = b.groupRank;
      if (gA != gB) return gA.compareTo(gB);

      // 2. Ongoing matches first
      final ongoingA = a.isOngoingNow ? 0 : 1;
      final ongoingB = b.isOngoingNow ? 0 : 1;
      if (ongoingA != ongoingB) return ongoingA.compareTo(ongoingB);

      // 3. Chronological kickoff time (từ gần nhất đến xa nhất)
      final timeA = a.matchStartTime?.millisecondsSinceEpoch ?? a.matchTimestamp;
      final timeB = b.matchStartTime?.millisecondsSinceEpoch ?? b.matchTimestamp;
      if (timeA > 0 && timeB > 0 && timeA != timeB) {
        return timeA.compareTo(timeB);
      }
      if (timeA > 0 && timeB <= 0) return -1;
      if (timeA <= 0 && timeB > 0) return 1;

      // 4. Same kickoff time: More important matches first
      final impA = a.importanceScore;
      final impB = b.importanceScore;
      if (impA != impB) return impA.compareTo(impB);

      return 0;
    });
  }
}

class StreamChannel {
  final String name;
  final String title;
  final String url;
  final Map<String, String> headers;

  StreamChannel({
    required this.name,
    required this.title,
    required this.url,
    this.headers = const {},
  });

  factory StreamChannel.fromJson(Map<String, dynamic> json) {
    final Map<String, String> hdrs = {};
    if (json['behaviorHints'] != null &&
        json['behaviorHints']['proxyHeaders'] != null &&
        json['behaviorHints']['proxyHeaders']['request'] != null) {
      final reqHeaders = json['behaviorHints']['proxyHeaders']['request'] as Map<String, dynamic>;
      reqHeaders.forEach((k, v) {
        hdrs[k] = v.toString();
      });
    }

    return StreamChannel(
      name: json['name'] ?? 'Xôi Lạc TV',
      title: json['title'] ?? 'Kênh phát sóng (Full HD)',
      url: json['url'] ?? '',
      headers: hdrs,
    );
  }
}
