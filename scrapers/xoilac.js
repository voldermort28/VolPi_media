const axios = require('axios');
const cheerio = require('cheerio');
const config = require('../config');
const domainManager = require('../services/domainManagerService');

let resolvedBaseUrl = null;
const recentMatchesMemory = new Map(); // Lưu trận đã thấy (tối đa 14h) phục vụ hàng Đã kết thúc 10h

function getBaseUrl() {
  if (resolvedBaseUrl) return resolvedBaseUrl;
  return config.getConfig().xoilacBaseUrl || 'https://xoilaczhz.cc';
}

const USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
const MOBILE_UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1';

let cachedMatches = [];
let lastCacheTime = 0;

function clearCache() {
  cachedMatches = [];
  lastCacheTime = 0;
  resolvedBaseUrl = null;
}

function parseXoilacTime(timeStr, statusText = '') {
  if (!timeStr && !statusText) return { isLive: false, isFinished: false, ts: 0 };

  const combined = `${timeStr || ''} ${statusText || ''}`.toLowerCase();

  const isFinished = combined.includes('hết giờ') ||
                     combined.includes('kết thúc') ||
                     /\bft\b/i.test(combined) ||
                     combined.includes('finished');

  const isLive = !isFinished && (
    combined.includes('đang diễn ra') ||
    combined.includes('trực tiếp') ||
    combined.includes('live') ||
    combined.includes('hiệp') ||
    combined.includes("'") ||
    combined.includes('phút') ||
    combined.includes('bù giờ') ||
    combined.includes('hoãn') ||
    combined.includes('delay') ||
    combined.includes('pen') ||
    combined.includes('11m')
  );

  const m = (timeStr || '').match(/(\d{1,2}):(\d{2})\s*[-/]\s*(\d{1,2})[\./-](\d{1,2})/);
  if (!m) return { isLive, isFinished, ts: isLive ? Date.now() : 0 };

  const hour = parseInt(m[1], 10);
  const min = parseInt(m[2], 10);
  const day = parseInt(m[3], 10);
  const month = parseInt(m[4], 10); // 1-12
  if (hour > 23 || min > 59 || month < 1 || month > 12 || day < 1 || day > 31) {
    return { isLive, isFinished, ts: isLive ? Date.now() : 0 };
  }

  // Always compute current year/month in Vietnam timezone (GMT+7), independent of server OS TZ
  const vnNow = new Date(Date.now() + 7 * 60 * 60 * 1000);
  const vnYear = vnNow.getUTCFullYear();
  const vnMonth = vnNow.getUTCMonth() + 1;
  let year = vnYear;
  if (vnMonth === 12 && month === 1) year += 1;
  else if (vnMonth === 1 && month === 12) year -= 1;

  // IMPORTANT: Xoilac times are ALWAYS in Vietnam timezone (GMT+7).
  const mm = String(month).padStart(2, '0');
  const dd = String(day).padStart(2, '0');
  const hh = String(hour).padStart(2, '0');
  const ii = String(min).padStart(2, '0');
  const isoStr = `${year}-${mm}-${dd}T${hh}:${ii}:00+07:00`;
  const ts = new Date(isoStr).getTime();

  return { isLive, isFinished, ts: Number.isNaN(ts) ? 0 : ts };
}

function getTeamPriority(match) {
  const q = ` ${match.homeTeam} ${match.awayTeam} ${match.title} ${match.slug} ${match.league || ''} `.toLowerCase();
  
  // 1. Việt Nam Football (Level 1 - Supreme Highlight)
  const vnKeywords = [
    'việt nam', 'viet nam', 'vietnam', 'u23 việt nam', 'u22 việt nam', 'u19 việt nam', 'u21 việt nam',
    'đt việt nam', 'đội tuyển việt nam', 'đt nữ việt nam',
    'v-league', 'vleague', 'v.league', 'v league', 'cúp quốc gia', 'hạng nhất quốc gia',
    'nam định', 'hà nội fc', 'clb hà nội', 'công an hà nội', 'cahn',
    'thể công', 'viettel', 'hagl', 'hoàng anh gia lai', 'sông lam nghệ an', 'slna',
    'thanh hóa', 'bình định', 'hải phòng', 'bình dương', 'becamex', 'tp.hồ chí minh', 'tp hcm',
    'đà nẵng', 'quảng nam', 'hà tĩnh', 'hồng lĩnh hà tĩnh', 'khánh hòa', 'pvf'
  ];

  if (vnKeywords.some((k) => q.includes(k))) {
    return {
      level: 1,
      isFamous: true,
      isVietnam: true,
      tag: '⭐ [VIỆT NAM]',
      badgeText: '⭐ BÓNG ĐÁ VIỆT NAM ⭐',
      color: '#dc2626',
      badgeBg: '#7f1d1d',
      textColor: '#fde047',
    };
  }

  // 1b. Manchester United (Level 1 - Supreme User Favorite)
  if (
    q.includes('manchester united') ||
    q.includes('manchester utd') ||
    q.includes('man united') ||
    q.includes('man utd') ||
    q.includes('man u ') ||
    q.includes(' mu ') ||
    q.endsWith(' mu') ||
    q.startsWith('mu ')
  ) {
    return {
      level: 1,
      isFamous: true,
      isVietnam: false,
      tag: '⭐ [MU FAVORITE]',
      badgeText: '⭐ MANCHESTER UNITED ⭐',
      color: '#e11d48',
      badgeBg: '#991b1b',
      textColor: '#fde047',
    };
  }

  // Exclude non-top divisions, youth leagues, women's secondary leagues, and esports
  const leagueLower = (match.league || '').toLowerCase();
  const isLowerOrWomenLeague = leagueLower.includes('la liga 2') ||
                               leagueLower.includes('segunda') ||
                               leagueLower.includes('hypermotion') ||
                               leagueLower.includes('bundesliga 2') ||
                               leagueLower.includes('2. bundesliga') ||
                               leagueLower.includes('serie b') ||
                               leagueLower.includes('serie c') ||
                               leagueLower.includes('ligue 2') ||
                               leagueLower.includes('hạng 2') ||
                               leagueLower.includes('hạng 3') ||
                               leagueLower.includes('u17') ||
                               leagueLower.includes('u19') ||
                               leagueLower.includes('u21') ||
                               (leagueLower.includes('frauen') && !q.includes('việt nam')) ||
                               (leagueLower.includes('women') && !q.includes('việt nam')) ||
                               (leagueLower.includes('nữ') && !q.includes('việt nam'));

  const isEsports = leagueLower.includes('esport') ||
                    leagueLower.includes('dota') ||
                    leagueLower.includes('cs:go') ||
                    leagueLower.includes('cs2') ||
                    leagueLower.includes('counter-strike') ||
                    leagueLower.includes('crossfire') ||
                    leagueLower.includes('đột kích') ||
                    leagueLower.includes('league of legends') ||
                    leagueLower.includes('demacia cup') ||
                    leagueLower.includes('cct') ||
                    leagueLower.includes('esl') ||
                    leagueLower.includes('european pro league') ||
                    leagueLower.includes('lcs') ||
                    leagueLower.includes('lck');

  if (isEsports || isLowerOrWomenLeague) {
    return {
      level: 3,
      isFamous: false,
      isVietnam: false,
      tag: '',
      badgeText: '',
      color: '#334155',
      badgeBg: '#1e293b',
      textColor: '#38bdf8',
    };
  }

  // 1c. Tham chiếu trực tiếp từ tab "Trận Hot" của Xôi Lạc (data-hot="1")
  if (match.isHot) {
    return {
      level: 2,
      isFamous: true,
      isVietnam: false,
      tag: '🔥 [TÂM ĐIỂM]',
      badgeText: '🔥 TRẬN ĐẤU TÂM ĐIỂM 🔥',
      color: '#f59e0b',
      badgeBg: '#854d0e',
      textColor: '#fef08a',
    };
  }

  // 2a. Highlighted Big Clubs & User Favorites (Level 2)
  const bigClubs = [
    { names: ['manchester city', 'man city', 'mancity', ' mc '], label: 'Man City' },
    { names: ['liverpool'], label: 'Liverpool' },
    { names: ['arsenal'], label: 'Arsenal' },
    { names: ['chelsea'], label: 'Chelsea' },
    { names: ['tottenham', 'spurs'], label: 'Tottenham' },
    { names: ['aston villa'], label: 'Aston Villa' },
    { names: ['newcastle'], label: 'Newcastle' },
    { names: ['brighton'], label: 'Brighton' },
    { names: ['brentford'], label: 'Brentford' },
    { names: ['real madrid'], label: 'Real Madrid' },
    { names: ['barcelona', 'barca'], label: 'Barcelona' },
    { names: ['atletico madrid', 'atletico'], label: 'Atletico Madrid' },
    { names: ['bayern munich', 'bayern'], label: 'Bayern Munich' },
    { names: ['dortmund', 'bvb'], label: 'Dortmund' },
    { names: ['leverkusen', 'bayer leverkusen'], label: 'Leverkusen' },
    { names: ['paris saint-germain', 'psg', 'paris sg'], label: 'PSG' },
    { names: ['juventus', 'juve'], label: 'Juventus' },
    { names: ['inter milan'], label: 'Inter Milan' },
    { names: ['ac milan'], label: 'AC Milan' },
    { names: ['as roma', ' roma '], label: 'AS Roma' },
    { names: ['napoli'], label: 'Napoli' },
    { names: ['al nassr', 'al-nassr'], label: 'Al Nassr' },
    { names: ['al hilal', 'al-hilal'], label: 'Al Hilal' },
    { names: ['al ittihad', 'al-ittihad'], label: 'Al Ittihad' },
    { names: ['inter miami'], label: 'Inter Miami' },
    { names: ['benfica'], label: 'Benfica' },
    { names: ['porto'], label: 'Porto' },
    { names: ['sporting lisbon', 'sporting cp'], label: 'Sporting CP' },
  ];

  for (const team of bigClubs) {
    if (team.names.some((n) => q.includes(n))) {
      return {
        level: 2,
        isFamous: true,
        isVietnam: false,
        tag: '🔥 [TÂM ĐIỂM]',
        badgeText: `🔥 TÂM ĐIỂM: ${team.label.toUpperCase()} 🔥`,
        color: '#f59e0b',
        badgeBg: '#854d0e',
        textColor: '#fef08a',
      };
    }
  }

  // 2b. Major National Teams (Strictly matched on team names, never on league name)
  const nationalTeams = [
    { names: ['đt anh', 'tuyển anh', 'england'], label: 'ĐT Anh' },
    { names: ['đt pháp', 'tuyển pháp', 'france'], label: 'ĐT Pháp' },
    { names: ['đt đức', 'tuyển đức', 'germany'], label: 'ĐT Đức' },
    { names: ['đt ý', 'tuyển ý', 'italy'], label: 'ĐT Ý' },
    { names: ['đt tây ban nha', 'tuyển tây ban nha', 'spain'], label: 'ĐT Tây Ban Nha' },
    { names: ['đt bồ đào nha', 'tuyển bồ đào nha', 'portugal'], label: 'ĐT Bồ Đào Nha' },
    { names: ['đt hà lan', 'tuyển hà lan', 'netherlands'], label: 'ĐT Hà Lan' },
    { names: ['đt bỉ', 'tuyển bỉ', 'belgium'], label: 'ĐT Bỉ' },
    { names: ['đt argentina', 'tuyển argentina', 'argentina'], label: 'ĐT Argentina' },
    { names: ['đt brazil', 'tuyển brazil', 'brazil'], label: 'ĐT Brazil' },
    { names: ['đt nhật bản', 'tuyển nhật bản', 'japan'], label: 'ĐT Nhật Bản' },
    { names: ['đt hàn quốc', 'tuyển hàn quốc', 'korea'], label: 'ĐT Hàn Quốc' },
    { names: ['đt ai cập', 'tuyển ai cập', 'ai cập', 'egypt'], label: 'ĐT Ai Cập' },
    { names: ['đt ma rốc', 'tuyển ma rốc', 'ma rốc', 'morocco'], label: 'ĐT Ma Rốc' },
    { names: ['đt nam phi', 'nam phi', 'south africa'], label: 'ĐT Nam Phi' },
    { names: ['đt senegal', 'senegal'], label: 'ĐT Senegal' },
    { names: ['đt nigeria', 'nigeria'], label: 'ĐT Nigeria' },
    { names: ['đt mali', 'mali'], label: 'ĐT Mali' },
  ];

  const teamsOnly = ` ${match.homeTeam || ''} ${match.awayTeam || ''} `.toLowerCase();
  for (const team of nationalTeams) {
    if (team.names.some((n) => teamsOnly.includes(n) || (match.title && match.title.toLowerCase().includes(n)))) {
      return {
        level: 2,
        isFamous: true,
        isVietnam: false,
        tag: '🔥 [TÂM ĐIỂM]',
        badgeText: `🔥 TÂM ĐIỂM: ${team.label.toUpperCase()} 🔥`,
        color: '#f59e0b',
        badgeBg: '#854d0e',
        textColor: '#fef08a',
      };
    }
  }

  // 2b. Major & Famous Leagues Worldwide (Level 2)
  const majorLeagues = [
    { names: ['premier league', 'ngoại hạng anh', 'epl', 'fa cup', 'cúp fa', 'carabao', 'efl cup', 'cúp liên đoàn anh'], label: 'Ngoại Hạng Anh' },
    { names: ['champions league', 'cúp c1', 'uefa champions', 'ucl'], label: 'UEFA Champions League' },
    { names: ['europa league', 'cúp c2', 'uefa europa', 'uel'], label: 'UEFA Europa League' },
    { names: ['conference league', 'cúp c3', 'uefa conference', 'uecl'], label: 'UEFA Conference League' },
    { names: ['siêu cúp châu âu', 'uefa super cup'], label: 'UEFA Super Cup' },
    { names: ['la liga', 'vđqg tây ban nha', 'copa del rey', 'cúp nhà vua', 'supercopa'], label: 'La Liga' },
    { names: ['serie a', 'vđqg ý', 'coppa italia', 'cúp ý', 'supercoppa italiana'], label: 'Serie A' },
    { names: ['bundesliga', 'vđqg đức', 'dfb-pokal', 'cúp qg đức', 'dfl-supercup'], label: 'Bundesliga' },
    { names: ['ligue 1', 'vđqg pháp', 'coupe de france', 'cúp qg pháp'], label: 'Ligue 1' },
    { names: ['world cup', 'vòng loại world cup', 'world cup qualifiers'], label: 'World Cup' },
    { names: ['uefa euro', 'vòng loại euro', 'euro 2024', 'euro 2028', 'cúp euro'], label: 'UEFA Euro' },
    { names: ['nations league', 'uefa nations'], label: 'UEFA Nations League' },
    { names: ['copa america'], label: 'Copa America' },
    { names: ['asian cup', 'afc asian cup', 'afc champions league', 'cúp c1 châu á', 'cúp c2 châu á', 'shopee cup', 'aff cup', 'asean cup', 'sea games', 'olympic'], label: 'Giải Châu Á / ĐNÁ' },
    { names: ['afcon', 'cúp châu phi', 'african cup', 'can 20', 'can 202'], label: 'Cúp Châu Phi (CAN)' },
    { names: ['concacaf', 'gold cup'], label: 'CONCACAF Gold Cup' },
    { names: ['giao hữu quốc tế', 'international friendly'], label: 'Giao Hữu Quốc Tế' },
    { names: ['saudi pro league', 'saudi league', 'vđqg ả rập xê út', 'roshn'], label: 'Saudi Pro League' },
    { names: ['mls', 'major league soccer', 'nhà nghề mỹ'], label: 'Major League Soccer' },
  ];

  for (const lg of majorLeagues) {
    if (lg.names.some((n) => q.includes(n))) {
      return {
        level: 2,
        isFamous: true,
        isVietnam: false,
        tag: '🔥 [TÂM ĐIỂM]',
        badgeText: `🔥 ${lg.label.toUpperCase()} 🔥`,
        color: '#0284c7',
        badgeBg: '#0369a1',
        textColor: '#e0f2fe',
      };
    }
  }

  // 3. Normal / Obscure / Minor league match (Level 3 - Khu vực 2)
  return {
    level: 3,
    isFamous: false,
    isVietnam: false,
    tag: '',
    badgeText: '',
    color: '#334155',
    badgeBg: '#1e293b',
    textColor: '#38bdf8',
  };
}

async function getLiveMatches() {
  if (Date.now() - lastCacheTime < 60000 && cachedMatches.length > 0) {
    return cachedMatches;
  }

  try {
    let baseUrl = getBaseUrl();
    let res;
    try {
      res = await axios.get(baseUrl, {
        headers: {
          'User-Agent': USER_AGENT,
          'Accept-Language': 'vi,en-US;q=0.9,en;q=0.8',
        },
        timeout: 10000,
        maxRedirects: 5,
      });
    } catch (primaryErr) {
      const healedOrigin = await domainManager.tryRecoverOnError('xoilac');
      if (!healedOrigin) throw primaryErr;
      baseUrl = healedOrigin;
      resolvedBaseUrl = healedOrigin;
      res = await axios.get(healedOrigin, {
        headers: {
          'User-Agent': USER_AGENT,
          'Accept-Language': 'vi,en-US;q=0.9,en;q=0.8',
        },
        timeout: 10000,
        maxRedirects: 5,
      });
    }

    if (res.request && res.request.res && res.request.res.responseUrl) {
      try {
        const u = new URL(res.request.res.responseUrl);
        resolvedBaseUrl = u.origin;
      } catch (e) {}
    }

    const currentBaseUrl = resolvedBaseUrl || baseUrl;
    if (resolvedBaseUrl && resolvedBaseUrl !== baseUrl) {
      domainManager.reportRedirect('xoilac', resolvedBaseUrl, res.data).catch(() => {});
    }
    domainManager.harvestMirrors('xoilac', res.data, currentBaseUrl);
    const $ = cheerio.load(res.data);
    const matches = [];
    const seenSlugs = new Set();

    function parseCheerioCards($doc, isHotSource = false) {
      $doc('a[href*="/truc-tiep/"]').each((_, el) => {
        const $link = $doc(el);
        const href = $link.attr('href') || '';
        if (!href.startsWith('/truc-tiep/') || href.includes('/link/')) return;

        const $card = $link.closest('.grid-match-item, .grid-matches__item, .grid-match, div[class*="grid-match"]');

        // STRICT FILTER: ONLY FOOTBALL MATCHES (Exclude Basketball, Tennis, Badminton, Volleyball, Esports...)
        const dataSport = ($card.attr('data-sport') || '').toLowerCase().trim();
        if (dataSport && dataSport !== 'football') return;

        const cardClass = ($card.attr('class') || '').toLowerCase();
        if (cardClass.includes('dota') || cardClass.includes('tennis') || cardClass.includes('basketball') ||
            cardClass.includes('volleyball') || cardClass.includes('badminton') || cardClass.includes('esport')) {
          return;
        }

        const hrefLower = href.toLowerCase();
        if (hrefLower.includes('basketball') || hrefLower.includes('tennis') || hrefLower.includes('badminton') ||
            hrefLower.includes('volleyball') || hrefLower.includes('esports') || hrefLower.includes('dota')) {
          return;
        }

        const title = $link.attr('title') || '';
        
        let time = $card.find('.grid-match__date').text().trim() ||
                   $card.find('.time, .t_time').attr('data-time') ||
                   $card.find('.time, .t_time').text().trim();
        
        const league = $card.find('.grid-match__league, .grid-match__league-name').first().text().trim() || 'Bóng đá';
        const homeTeam = $card.find('.grid-match__team--home-name, .team--home .team-name, .home-team').first().text().trim() || 'Đội nhà';
        const awayTeam = $card.find('.grid-match__team--away-name, .team--away .team-name, .away-team').first().text().trim() || 'Đội khách';
        let homeLogo = $card.find('.team-logo-group-home-logo img, .team--home img, .home-logo img').first().attr('src') ||
                       $card.find('.team-logo-group-home-logo img, .team--home img, .home-logo img').first().attr('data-src') || '';
        let awayLogo = $card.find('.team-logo-group-away-logo img, .team--away img, .away-logo img').first().attr('src') ||
                       $card.find('.team-logo-group-away-logo img, .team--away img, .away-logo img').first().attr('data-src') || '';

        if (homeLogo && homeLogo.startsWith('//')) homeLogo = 'https:' + homeLogo;
        else if (homeLogo && homeLogo.startsWith('/')) homeLogo = currentBaseUrl + homeLogo;
        if (awayLogo && awayLogo.startsWith('//')) awayLogo = 'https:' + awayLogo;
        else if (awayLogo && awayLogo.startsWith('/')) awayLogo = currentBaseUrl + awayLogo;

        // STRICT FILTER 2: Check logo URLs for esports / non-football games
        const logoText = `${homeLogo} ${awayLogo}`.toLowerCase();
        if (logoText.includes('/dota') || logoText.includes('/csgo') || logoText.includes('/cs2') ||
            logoText.includes('/lol/') || logoText.includes('/crossfire') || logoText.includes('/esport')) {
          return;
        }

        if (!time && title) {
          const matchTime = title.match(/lúc\s+(\d{1,2}:\d{2})\s+ngày\s+(\d{1,2}\/\d{1,2})/i);
          if (matchTime) {
            time = `${matchTime[1]} - ${matchTime[2]}`;
          }
        }

        const statusText = $card.find('.grid-match__status, .match-status, .badge, .time-status, .live-badge').text().trim();
        const matchSlug = href.replace('/truc-tiep/', '').replace(/\/$/, '');
        if (!matchSlug) return;

        if (seenSlugs.has(matchSlug)) {
          if (isHotSource) {
            const existing = matches.find((m) => m.slug === matchSlug);
            if (existing) {
              existing.isHot = true;
              if (existing.priority && existing.priority.level > 2) {
                existing.priority.level = 2;
                existing.isFamous = true;
              }
            }
          }
          return;
        }

        // STRICT FILTER 3: Non-football keywords in league, teams, slug
        const allSportText = `${league} ${homeTeam} ${awayTeam} ${matchSlug} ${title}`.toLowerCase();
        const nonFootballPatterns = [
          'esport', 'dota', 'blast slam', 'stake ranked', 'winline', 'fox legacy',
          'cs:go', 'cs2', 'counter-strike', 'league of legends', 'emea masters',
          'crossfire', 'đột kích', 'demacia cup', 'cct 20', 'esl pro league', 'european pro league',
          'valorant', 'pubg', 'arena of valor', 'tốc chiến', 'liên quân',
          'bóng rổ', 'basketball', 'nba', 'cba', 'vba',
          'tennis', 'quần vợt', 'atp', 'wta',
          'badminton', 'cầu lông', 'bwf',
          'volleyball', 'bóng chuyền', 'vnl',
          'bóng bàn', 'table tennis', 'ittf',
          'boxing', 'mma', 'ufc', 'one championship',
          'billiards', 'bi-a', 'snooker', 'pool 9',
          'f1', 'formula', 'đua xe', 'motogp',
          'baseball', 'bóng chày', 'mlb',
          'rugby', 'bóng bầu dục', 'nfl'
        ];
        if (nonFootballPatterns.some((p) => allSportText.includes(p))) return;

        // Check date in slug (e.g. luc-1000-ngay-26-09-2026): drop stale matches from days ago
        const slugDateMatch = matchSlug.match(/ngay-(\d{1,2})-(\d{1,2})-(\d{4})/);
        if (slugDateMatch) {
          const sDay = parseInt(slugDateMatch[1], 10);
          const sMonth = parseInt(slugDateMatch[2], 10) - 1;
          const sYear = parseInt(slugDateMatch[3], 10);
          const slugDate = new Date(sYear, sMonth, sDay);
          const now = new Date();
          const diffDays = (now - slugDate) / (1000 * 60 * 60 * 24);
          if (diffDays > 1.5) return;
        }

        const timeParsed = parseXoilacTime(time, statusText);

        // STRICT FILTER 4: Retain finished matches within 10 hours of finish (~12h from kickoff)
        let matchIsFinished = !!timeParsed.isFinished;
        if (timeParsed.ts > 0) {
          const now = Date.now();
          const elapsedMin = (now - timeParsed.ts) / (60 * 1000);
          if (elapsedMin > 0) {
            // Standard match: 45m H1 + 15m HT + 45m H2 + ~15m stoppage = 120m (150m if site marks live)
            if (elapsedMin > (timeParsed.isLive ? 150 : 120)) {
              matchIsFinished = true;
            }
            // Drop matches finished more than 10 hours ago (> 12h since kickoff)
            if (elapsedMin > 720) {
              return;
            }
          }
        } else if (matchIsFinished) {
          return;
        }

        // Tham chiếu trực tiếp tab "Trận Hot" của Xôi Lạc (data-hot="1" hoặc nguồn hot filter)
        const dataHot = $card.attr('data-hot');
        const isXoilacHot = isHotSource || dataHot === '1' || dataHot === 1;

        const matchObj = {
          id: `xoilac:${matchSlug}`,
          slug: matchSlug,
          title: '',
          homeTeam,
          awayTeam,
          homeLogo,
          awayLogo,
          league,
          time: time || 'Đang diễn ra',
          href: `${currentBaseUrl}${href}`,
          isHot: isXoilacHot,
        };

        const priority = getTeamPriority(matchObj);
        matchObj.priority = priority;
        matchObj.isFamous = !!priority.isFamous || isXoilacHot;
        matchObj.isVietnam = !!priority.isVietnam;

        const fullTitle = `${homeTeam} vs ${awayTeam}`;
        const prefix = priority.tag ? `${priority.tag} ` : '';
        const timeStr = time ? `[${time}] ` : '';
        matchObj.title = `${prefix}${timeStr}${fullTitle} (${league})`;

        matchObj.isLive = !matchIsFinished && timeParsed.isLive;
        matchObj.isFinished = matchIsFinished;
        matchObj.matchTimestamp = timeParsed.ts;

        seenSlugs.add(matchSlug);
        matches.push(matchObj);
      });
    }

    // 1. Fetch & parse "Trận Hot" filter tab (to capture all 26 hot matches including upcoming ones)
    try {
      const resHot = await axios.get(`${currentBaseUrl}/sport/football/filter/hot`, {
        headers: {
          'User-Agent': USER_AGENT,
          'Accept-Language': 'vi,en-US;q=0.9,en;q=0.8',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': currentBaseUrl + '/',
        },
        timeout: 6000,
      });
      if (resHot.data && resHot.data.success && resHot.data.data && Array.isArray(resHot.data.data.htmls)) {
        const hotHtml = resHot.data.data.htmls.join('\n');
        parseCheerioCards(cheerio.load(hotHtml), true);
      }
    } catch (e) {}

    // 2. Parse Homepage (Live / ongoing matches)
    parseCheerioCards($, false);

    // Helper to identify matches currently ongoing (45p H1 + 15p HT + 45p H2 + ~13p stoppage = 118m; 145m if isLive)
    const isOngoingMatch = (m) => {
      if (m.isFinished) return false;
      if (!m.matchTimestamp) return !!m.isLive;
      const elapsed = (Date.now() - m.matchTimestamp) / (60 * 1000);
      return elapsed >= -5 && elapsed <= (m.isLive ? 145 : 118);
    };

    const isFinishedMatch = (m) => {
      if (m.isFinished) return true;
      if (!m.matchTimestamp) return false;
      const elapsed = (Date.now() - m.matchTimestamp) / (60 * 1000);
      return elapsed > (m.isLive ? 150 : 120);
    };

    // Remember all seen matches (14h rolling window) so recently finished matches remain available for 10h
    const nowMs = Date.now();
    for (const m of matches) {
      if (m.matchTimestamp > 0) {
        recentMatchesMemory.set(m.slug, { ...m, seenAt: nowMs });
      }
    }
    for (const [k, v] of recentMatchesMemory.entries()) {
      if (nowMs - (v.matchTimestamp || v.seenAt || 0) > 14 * 60 * 60 * 1000) {
        recentMatchesMemory.delete(k);
      }
    }

    // Helper functions for ranking
    const isGrassLeague = (m) => {
      if (m.isVietnam) return false;
      if (m.priority && (m.priority.level === 1 || m.priority.level === 2)) return false;
      if (m.isFamous || m.isHot) return false;
      return true;
    };

    const getGroupRank = (m) => {
      if (isFinishedMatch(m)) return 3;
      if (isGrassLeague(m)) return 2;
      return 1;
    };

    const getImportanceScore = (m) => {
      if (m.priority && m.priority.level === 1) return 10;
      if (m.isVietnam) return 20;
      const isPlOrC1 = /premier league|ngoại hạng anh|\bepl\b|champions league|cúp c1|uefa champions|\bucl\b/i.test(`${m.league || ''} ${m.title || ''}`);
      if (isPlOrC1) return 30;
      if (m.isHot) return 40;
      if (m.isFamous) return 50;
      return 70;
    };

    // Sort:
    // 1. Group Rank: Main matches (1) -> Grass leagues (2) -> Finished matches (3)
    // 2. Ongoing/Live matches first
    // 3. Chronological schedule from nearest to furthest (từ gần nhất đến xa nhất)
    // 4. Same kickoff time: More important matches first
    matches.sort((a, b) => {
      const gA = getGroupRank(a);
      const gB = getGroupRank(b);
      if (gA !== gB) return gA - gB;

      const aOngoing = isOngoingMatch(a) || a.isLive;
      const bOngoing = isOngoingMatch(b) || b.isLive;
      if (aOngoing && !bOngoing) return -1;
      if (!aOngoing && bOngoing) return 1;

      const tA = a.matchTimestamp || 0;
      const tB = b.matchTimestamp || 0;
      if (tA > 0 && tB > 0 && tA !== tB) {
        return tA - tB;
      }
      if (tA > 0 && tB <= 0) return -1;
      if (tA <= 0 && tB > 0) return 1;

      const impA = getImportanceScore(a);
      const impB = getImportanceScore(b);
      if (impA !== impB) return impA - impB;

      return 0;
    });

    cachedMatches = matches;
    lastCacheTime = Date.now();
    return matches;
  } catch (err) {
    console.error('Error fetching Xôi Lạc matches:', err.message);
    return cachedMatches;
  }
}

async function searchMatches(query) {
  const allMatches = await getLiveMatches();
  if (!query) return allMatches;

  const q = query.toLowerCase().trim();
  return allMatches.filter(
    (m) =>
      m.title.toLowerCase().includes(q) ||
      m.homeTeam.toLowerCase().includes(q) ||
      m.awayTeam.toLowerCase().includes(q) ||
      m.league.toLowerCase().includes(q)
  );
}

async function getMatchDetails(slug) {
  const allMatches = await getLiveMatches();
  const matchInfo = allMatches.find((m) => m.slug === slug);

  if (matchInfo) {
    return {
      id: `xoilac:${slug}`,
      slug,
      name: matchInfo.title,
      time: matchInfo.time,
      league: matchInfo.league,
      homeTeam: matchInfo.homeTeam,
      awayTeam: matchInfo.awayTeam,
      homeLogo: matchInfo.homeLogo,
      awayLogo: matchInfo.awayLogo,
      priority: matchInfo.priority || getTeamPriority(matchInfo),
      description: `🏆 Giải đấu: ${matchInfo.league}\n⏱️ Thời gian: ${matchInfo.time}\n⚽ Trận đấu: ${matchInfo.homeTeam} vs ${matchInfo.awayTeam}\n📺 Trực tiếp từ Xôi Lạc TV với bình luận tiếng Việt.`,
      genres: [matchInfo.league, 'Trực Tiếp Bóng Đá', 'Xôi Lạc TV'],
      type: 'tv',
    };
  }

  return {
    id: `xoilac:${slug}`,
    slug,
    name: `Trận đấu ${slug.replace(/-/g, ' ')}`,
    description: `Trực tiếp từ Xôi Lạc TV`,
    genres: ['Trực Tiếp Bóng Đá', 'Xôi Lạc TV'],
    type: 'tv',
  };
}

async function getMatchStreams(slug) {
  const streams = [];
  const baseUrl = resolvedBaseUrl || getBaseUrl();
  const matchUrl = `${baseUrl}/truc-tiep/${slug}/`;

  try {
    const pageRes = await axios.get(matchUrl, {
      headers: {
        'User-Agent': USER_AGENT,
        'Accept-Language': 'vi,en-US;q=0.9,en;q=0.8',
      },
      timeout: 10000,
      maxRedirects: 5,
    });

    const finalMatchUrl = (pageRes.request && pageRes.request.res && pageRes.request.res.responseUrl)
      ? pageRes.request.res.responseUrl
      : matchUrl;

    try {
      resolvedBaseUrl = new URL(finalMatchUrl).origin;
    } catch (e) {}

    const streamMatch = pageRes.data.match(/var\s+list_stream\s*=\s*(\[[\s\S]*?\]);/);
    if (!streamMatch) return [];

    const listStream = JSON.parse(streamMatch[1]);

    // Parse channel labels from page (e.g. .player-link with data-link)
    const $ = cheerio.load(pageRes.data);
    const channelLabels = {};
    $('.player-link').each((_, el) => {
      const idx = $(el).attr('data-link');
      const label = $(el).text().trim();
      if (idx !== undefined && label) {
        channelLabels[idx] = label;
      }
    });

    const seenUrls = new Set();

    for (let i = 0; i < listStream.length; i++) {
      const channelUrls = listStream[i];
      if (!channelUrls || channelUrls.length === 0) continue;

      const rawLabel = channelLabels[i];
      let displayLabel = `Kênh #${i + 1}`;
      if (rawLabel) {
        displayLabel = rawLabel.toUpperCase().includes('BLV') || rawLabel.toUpperCase().includes('KÊNH')
          ? rawLabel
          : `BLV ${rawLabel}`;
      }

      for (let j = 0; j < channelUrls.length; j++) {
        let chanEmbedUrl = channelUrls[j];
        if (!chanEmbedUrl || typeof chanEmbedUrl !== 'string') continue;
        if (chanEmbedUrl.startsWith('//')) {
          chanEmbedUrl = 'https:' + chanEmbedUrl;
        } else if (chanEmbedUrl.startsWith('/')) {
          chanEmbedUrl = (resolvedBaseUrl || baseUrl) + chanEmbedUrl;
        }

        try {
          const embedRes = await axios.get(chanEmbedUrl, {
            headers: {
              'Referer': finalMatchUrl,
              'User-Agent': MOBILE_UA,
            },
            timeout: 7000,
          });

          const m = embedRes.data.match(/var\s+urlStream\s*=\s*["']([^"']+)["']/i) ||
                    embedRes.data.match(/["'](https?:\/\/[^"']+\.m3u8[^"']*)["']/i);
          if (m) {
            let sUrl = m[1];
            sUrl = sUrl.replace(/\.flv(\?|$)/i, '.m3u8$1');

            if (!seenUrls.has(sUrl)) {
              seenUrls.add(sUrl);
              const backupTag = channelUrls.length > 1 && j > 0 ? ` (Dự phòng ${j})` : '';

              streams.push({
                name: 'Xôi Lạc TV',
                title: `${displayLabel}${backupTag} - Tiếng Việt (Full HD)`,
                url: sUrl,
                behaviorHints: {
                  notWebReady: false,
                  proxyHeaders: {
                    request: {
                      'User-Agent': MOBILE_UA,
                      'Referer': chanEmbedUrl,
                    },
                  },
                },
              });
              break; // Found working stream for this channel entry
            }
          }
        } catch (e) {
          // Continue trying next channel embed URL
        }
      }
    }
  } catch (err) {
    console.error(`Error fetching streams for ${slug}:`, err.message);
  }

  return streams;
}

function getRecentFinishedMatches(hours = 10) {
  const now = Date.now();
  const windowMs = hours * 60 * 60 * 1000;
  const durationMs = 120 * 60 * 1000;
  const out = [];
  for (const m of recentMatchesMemory.values()) {
    if (!m || !m.matchTimestamp) continue;
    const elapsedMin = (now - m.matchTimestamp) / (60 * 1000);
    const finished = m.isFinished || elapsedMin > (m.isLive ? 150 : 120);
    if (!finished) continue;
    const sinceFinished = now - (m.matchTimestamp + durationMs);
    if (sinceFinished >= -30 * 60 * 1000 && sinceFinished <= windowMs) {
      out.push({ ...m, isFinished: true, isLive: false });
    }
  }
  out.sort((a, b) => (b.matchTimestamp || 0) - (a.matchTimestamp || 0));
  return out;
}

module.exports = {
  getLiveMatches,
  getRecentFinishedMatches,
  searchMatches,
  getMatchDetails,
  getMatchStreams,
  getTeamPriority,
  getBaseUrl,
  clearCache,
  USER_AGENT,
};
