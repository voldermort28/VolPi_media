const axios = require("axios");
const cheerio = require("cheerio");
const config = require("../config");

const USER_AGENT =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

const VN_OFFSET_MS = 7 * 60 * 60 * 1000;
const MATCH_DURATION_MS = 120 * 60 * 1000; // 90p + 15p nghỉ giữa giờ + ~15p bù giờ

const ESPN_BASE = "https://site.api.espn.com/apis/site/v2/sports/soccer";

const ESPN_LEAGUES = {
  epl: { code: "eng.1", label: "Ngoại Hạng Anh", isMajor: true, isPlOrC1: true },
  c1: { code: "uefa.champions", label: "UEFA Champions League", isMajor: true, isPlOrC1: true },
  laliga: { code: "esp.1", label: "La Liga", isMajor: true, isPlOrC1: false },
  seriea: { code: "ita.1", label: "Serie A", isMajor: true, isPlOrC1: false },
  bundesliga: { code: "ger.1", label: "Bundesliga", isMajor: true, isPlOrC1: false },
};

const LEAGUE_NAME_VI = {
  "english premier league": "Ngoại Hạng Anh",
  "premier league": "Ngoại Hạng Anh",
  "uefa champions league": "UEFA Champions League",
  "uefa europa league": "UEFA Europa League",
  "uefa conference league": "UEFA Conference League",
  "english fa cup": "FA Cup",
  "fa cup": "FA Cup",
  "english carabao cup": "Carabao Cup",
  "spanish laliga": "La Liga",
  "laliga": "La Liga",
  "italian serie a": "Serie A",
  "german bundesliga": "Bundesliga",
  "french ligue 1": "Ligue 1",
};

const VIETNAM_KEYWORDS = [
  "việt nam", "viet nam", "vietnam", "v-league", "vleague", "v.league", "v league",
  "cúp quốc gia", "hạng nhất quốc gia", "nam định", "hà nội fc", "clb hà nội",
  "công an hà nội", "cahn", "thể công", "viettel", "hagl", "hoàng anh gia lai",
  "sông lam nghệ an", "slna", "thanh hóa", "bình định", "hải phòng", "bình dương",
  "becamex", "tp.hồ chí minh", "tp hcm", "đà nẵng", "quảng nam", "hà tĩnh", "khánh hòa", "pvf",
];

// Caches
let scheduleCache = { data: null, fetchedAt: 0 };
let finishedCache = { data: [], fetchedAt: 0 };
let uclRoundCache = { data: [], fetchedAt: 0 };
let inFlightSchedulePromise = null;
let inFlightFinishedPromise = null;

// Optional provider registered by xoilacScraper to avoid circular require
let xoilacFinishedProvider = null;

function registerXoilacFinishedProvider(fn) {
  if (typeof fn === "function") {
    xoilacFinishedProvider = fn;
  }
}

/**
 * Convert UTC epoch ms to Vietnam (GMT+7) date parts regardless of OS timezone.
 */
function toVnParts(epochMs) {
  const shifted = new Date(epochMs + VN_OFFSET_MS);
  return {
    year: shifted.getUTCFullYear(),
    month: shifted.getUTCMonth() + 1,
    day: shifted.getUTCDate(),
    hour: shifted.getUTCHours(),
    minute: shifted.getUTCMinutes(),
  };
}

function pad2(n) {
  return String(n).padStart(2, "0");
}

/**
 * Formats UTC epoch ms into Vietnam time: "HH:mm - dd/MM"
 */
function formatVnTime(epochMs) {
  if (!epochMs || epochMs <= 0) return "";
  const p = toVnParts(epochMs);
  return `${pad2(p.hour)}:${pad2(p.minute)} - ${pad2(p.day)}/${pad2(p.month)}`;
}

/**
 * Returns "YYYY-MM-DD" in Vietnam timezone (GMT+7).
 */
function getVnDateKey(epochMs) {
  const p = toVnParts(epochMs);
  return `${p.year}-${pad2(p.month)}-${pad2(p.day)}`;
}

/**
 * Returns "YYYYMMDD" in UTC for ESPN ?dates= query param.
 */
function formatUtcYyyymmdd(epochMs) {
  const d = new Date(epochMs);
  return `${d.getUTCFullYear()}${pad2(d.getUTCMonth() + 1)}${pad2(d.getUTCDate())}`;
}

function localizeLeagueName(rawName, fallback = "Bóng đá") {
  if (!rawName) return fallback;
  const lower = String(rawName).trim().toLowerCase();
  return LEAGUE_NAME_VI[lower] || String(rawName).trim();
}

function isMuTeamName(text) {
  const t = ` ${text || ""} `.toLowerCase();
  return (
    t.includes("manchester united") ||
    t.includes("manchester utd") ||
    t.includes("man utd") ||
    t.includes("man united")
  );
}

function parseEspnEvent(event, leagueFallback = "Bóng đá", { isScheduleOnly = true, roundLabel = "", isPlOrC1 = false, isMajor = true } = {}) {
  try {
    const comp = Array.isArray(event.competitions) ? event.competitions[0] : null;
    if (!comp || !Array.isArray(comp.competitors) || comp.competitors.length < 2) return null;

    const home = comp.competitors.find((c) => c.homeAway === "home") || comp.competitors[0];
    const away = comp.competitors.find((c) => c.homeAway === "away") || comp.competitors[1];

    const homeTeam = (home.team && (home.team.displayName || home.team.shortDisplayName || home.team.name)) || "Đội nhà";
    const awayTeam = (away.team && (away.team.displayName || away.team.shortDisplayName || away.team.name)) || "Đội khách";

    const getLogo = (c) => {
      if (!c || !c.team) return "";
      if (typeof c.team.logo === "string" && c.team.logo) return c.team.logo;
      if (Array.isArray(c.team.logos) && c.team.logos[0] && c.team.logos[0].href) return c.team.logos[0].href;
      return "";
    };

    const homeLogo = getLogo(home);
    const awayLogo = getLogo(away);

    const ts = event.date ? Date.parse(event.date) : 0;
    if (!ts || Number.isNaN(ts)) return null;

    const rawLeague =
      (event.league && (event.league.name || event.league.shortName)) ||
      (event.seasonType && event.seasonType.name && leagueFallback === "Bóng đá" ? event.seasonType.name : null) ||
      leagueFallback;
    const league = localizeLeagueName(rawLeague, leagueFallback);

    const statusObj = comp.status || event.status || {};
    const statusType = statusObj.type || {};
    const state = String(statusType.state || "").toLowerCase();
    const completed = statusType.completed === true || state === "post";
    const inProgress = state === "in";

    let score = "";
    if (completed || inProgress) {
      const hs = home.score !== undefined && home.score !== null ? (typeof home.score === "object" ? home.score.displayValue : String(home.score)) : "";
      const as = away.score !== undefined && away.score !== null ? (typeof away.score === "object" ? away.score.displayValue : String(away.score)) : "";
      if (hs !== "" && as !== "") {
        score = `${hs} - ${as}`;
      }
    }

    const isMu = isMuTeamName(homeTeam) || isMuTeamName(awayTeam);

    return {
      id: `sched:${event.id}`,
      slug: `sched-${event.id}`,
      title: `${homeTeam} vs ${awayTeam}`,
      name: `${homeTeam} vs ${awayTeam}`,
      homeTeam,
      awayTeam,
      homeLogo,
      awayLogo,
      league,
      time: formatVnTime(ts),
      matchTimestamp: ts,
      score,
      isLive: inProgress,
      isFinished: completed,
      isMuFavorite: isMu,
      isFavorite: isMu,
      isFamous: isMajor || isMu,
      isMajorLeague: isMajor,
      isPremierLeagueOrC1: isPlOrC1 || league === "Ngoại Hạng Anh" || league === "UEFA Champions League",
      isVietnam: false,
      isHot: isMu,
      isEsports: false,
      isScheduleOnly,
      roundLabel,
      source: "schedule",
    };
  } catch (e) {
    return null;
  }
}

async function fetchJson(url, timeoutMs = 8000) {
  const res = await axios.get(url, {
    headers: { "User-Agent": USER_AGENT, Accept: "application/json" },
    timeout: timeoutMs,
  });
  return res.data;
}

/**
 * Fetch next 10 upcoming Manchester United matches across ALL competitions (Vietnam time GMT+7).
 */
async function fetchMuUpcoming(limit = 10) {
  try {
    const data = await fetchJson(`${ESPN_BASE}/all/teams/360/schedule?fixture=true`, 9000);
    const events = Array.isArray(data && data.events) ? data.events : [];
    const now = Date.now();
    const results = [];

    for (const ev of events) {
      const parsed = parseEspnEvent(ev, "Manchester United", {
        isScheduleOnly: true,
        roundLabel: "Lịch 10 trận sắp tới",
        isMajor: true,
      });
      if (!parsed) continue;
      if (parsed.isFinished) continue;
      if (parsed.matchTimestamp > now - 15 * 60 * 1000) {
        parsed.isMuFavorite = true;
        results.push(parsed);
      }
    }

    results.sort((a, b) => a.matchTimestamp - b.matchTimestamp);
    return results.slice(0, limit);
  } catch (err) {
    console.error("[ScheduleService] MU upcoming fetch failed:", err.message);
    return [];
  }
}

/**
 * Fetch next round fixtures for leagues with date-list calendars (EPL, La Liga, Serie A, Bundesliga).
 */
async function fetchEspnCalendarNextRound(leagueKey, cfg) {
  try {
    const baseData = await fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard`, 8000);
    const now = Date.now();
    const todayVnKey = getVnDateKey(now);

    const calendar =
      baseData &&
      Array.isArray(baseData.leagues) &&
      baseData.leagues[0] &&
      Array.isArray(baseData.leagues[0].calendar)
        ? baseData.leagues[0].calendar
        : [];

    // Filter string ISO dates in calendar that could hold matches >= today (start from yesterday UTC to cover early morning VN)
    const minUtcDate = formatUtcYyyymmdd(now - 24 * 60 * 60 * 1000);
    const futureCalDates = [];
    for (const entry of calendar) {
      if (typeof entry !== "string") continue;
      const ms = Date.parse(entry);
      if (!ms || Number.isNaN(ms)) continue;
      const ymd = formatUtcYyyymmdd(ms);
      if (ymd >= minUtcDate && !futureCalDates.some((x) => x.ymd === ymd)) {
        futureCalDates.push({ ymd, ms });
      }
    }
    futureCalDates.sort((a, b) => a.ms - b.ms);

    // Group contiguous matchdays (gap <= 3 days) into rounds; find first round that has matches after today VN (or upcoming)
    const rounds = [];
    for (const d of futureCalDates) {
      const lastRound = rounds[rounds.length - 1];
      if (!lastRound || d.ms - lastRound[lastRound.length - 1].ms > 3.5 * 24 * 60 * 60 * 1000) {
        rounds.push([d]);
      } else {
        lastRound.push(d);
      }
    }

    // Try up to first 2 candidate rounds to find one with upcoming future matches
    const collected = new Map();
    for (const roundDates of rounds.slice(0, 2)) {
      const sliceDates = roundDates.slice(0, 4);
      const responses = await Promise.all(
        sliceDates.map((d) =>
          fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard?dates=${d.ymd}`, 7500).catch(() => null)
        )
      );

      for (const resp of responses) {
        const events = Array.isArray(resp && resp.events) ? resp.events : [];
        for (const ev of events) {
          const parsed = parseEspnEvent(ev, cfg.label, {
            isScheduleOnly: true,
            roundLabel: "Vòng tiếp theo",
            isPlOrC1: cfg.isPlOrC1,
            isMajor: cfg.isMajor,
          });
          if (!parsed || parsed.isFinished) continue;
          if (parsed.matchTimestamp > now) {
            collected.set(parsed.id, parsed);
          }
        }
      }

      // If we found upcoming matches (preferring matches from tomorrow onwards if today is empty, or full next round)
      const list = Array.from(collected.values());
      const hasFutureDayMatches = list.some((m) => getVnDateKey(m.matchTimestamp) >= todayVnKey);
      if (list.length >= 2 && hasFutureDayMatches) {
        break;
      }
    }

    // Fallback: also include upcoming events directly from default scoreboard
    if (collected.size === 0 && Array.isArray(baseData && baseData.events)) {
      for (const ev of baseData.events) {
        const parsed = parseEspnEvent(ev, cfg.label, {
          isScheduleOnly: true,
          roundLabel: "Vòng tiếp theo",
          isPlOrC1: cfg.isPlOrC1,
          isMajor: cfg.isMajor,
        });
        if (parsed && !parsed.isFinished && parsed.matchTimestamp > now) {
          collected.set(parsed.id, parsed);
        }
      }
    }

    const sorted = Array.from(collected.values()).sort((a, b) => a.matchTimestamp - b.matchTimestamp);
    return sorted.slice(0, 15);
  } catch (err) {
    console.error(`[ScheduleService] ${leagueKey} next round failed:`, err.message);
    return [];
  }
}

/**
 * Fetch next UEFA Champions League matchday (scans Tue/Wed/Thu upcoming dates & caches 6 hours).
 */
async function fetchUclNextRound(forceRefresh = false) {
  const now = Date.now();
  if (!forceRefresh && uclRoundCache.data.length > 0 && now - uclRoundCache.fetchedAt < 6 * 60 * 60 * 1000) {
    const stillUpcoming = uclRoundCache.data.filter((m) => m.matchTimestamp > now);
    if (stillUpcoming.length > 0) return stillUpcoming;
  }

  const cfg = ESPN_LEAGUES.c1;
  try {
    const collected = new Map();

    // 1. Check default scoreboard first
    const baseData = await fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard`, 8000);
    for (const ev of Array.isArray(baseData && baseData.events) ? baseData.events : []) {
      const parsed = parseEspnEvent(ev, cfg.label, {
        isScheduleOnly: true,
        roundLabel: "Lượt đấu tiếp theo",
        isPlOrC1: true,
        isMajor: true,
      });
      if (parsed && !parsed.isFinished && parsed.matchTimestamp > now) {
        collected.set(parsed.id, parsed);
      }
    }

    // 2. If default scoreboard only shows past matchday, scan upcoming Tue/Wed/Thu dates (next 35 days)
    if (collected.size === 0) {
      const candidateDays = [];
      for (let offset = 0; offset <= 35; offset++) {
        const ms = now + offset * 24 * 60 * 60 * 1000;
        const dow = new Date(ms).getUTCDay(); // 2=Tue, 3=Wed, 4=Thu, 6=Sat (Final)
        if (dow === 2 || dow === 3 || dow === 4 || dow === 6) {
          candidateDays.push({ ymd: formatUtcYyyymmdd(ms), ms });
        }
      }

      // Probe in small batches of 4
      for (let i = 0; i < candidateDays.length; i += 4) {
        const batch = candidateDays.slice(i, i + 4);
        const results = await Promise.all(
          batch.map((d) =>
            fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard?dates=${d.ymd}`, 7000)
              .then((data) => ({ d, data }))
              .catch(() => ({ d, data: null }))
          )
        );

        let foundFirstMs = 0;
        for (const { d, data } of results) {
          const events = Array.isArray(data && data.events) ? data.events : [];
          for (const ev of events) {
            const parsed = parseEspnEvent(ev, cfg.label, {
              isScheduleOnly: true,
              roundLabel: "Lượt đấu tiếp theo",
              isPlOrC1: true,
              isMajor: true,
            });
            if (parsed && !parsed.isFinished && parsed.matchTimestamp > now) {
              if (!foundFirstMs) foundFirstMs = d.ms;
              // Only group matches belonging to this matchweek (within 3 days of first found matchday)
              if (Math.abs(parsed.matchTimestamp - foundFirstMs) <= 3.5 * 24 * 60 * 60 * 1000) {
                collected.set(parsed.id, parsed);
              }
            }
          }
        }

        if (collected.size > 0) {
          // If first matchday landed on the last item of this batch, fetch +1 day to complete Tue+Wed pair
          const nextDay = candidateDays[i + 4];
          if (nextDay && foundFirstMs && nextDay.ms - foundFirstMs <= 2 * 24 * 60 * 60 * 1000) {
            const extra = await fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard?dates=${nextDay.ymd}`, 7000).catch(() => null);
            for (const ev of Array.isArray(extra && extra.events) ? extra.events : []) {
              const parsed = parseEspnEvent(ev, cfg.label, {
                isScheduleOnly: true,
                roundLabel: "Lượt đấu tiếp theo",
                isPlOrC1: true,
                isMajor: true,
              });
              if (parsed && !parsed.isFinished && parsed.matchTimestamp > now) {
                collected.set(parsed.id, parsed);
              }
            }
          }
          break;
        }
      }
    }

    const sorted = Array.from(collected.values())
      .sort((a, b) => a.matchTimestamp - b.matchTimestamp)
      .slice(0, 18);

    uclRoundCache = { data: sorted, fetchedAt: Date.now() };
    return sorted;
  } catch (err) {
    console.error("[ScheduleService] UCL next round failed:", err.message);
    return [];
  }
}

/**
 * Fetch upcoming Vietnam / V-League next round fixtures from Xoilac /lich-thi-dau (GMT+7 native).
 */
async function fetchVietnamNextRound() {
  try {
    const baseUrl = (config.getConfig().xoilacBaseUrl || "https://xoilaczhz.cc").replace(/\/+$/, "");
    const res = await axios.get(`${baseUrl}/lich-thi-dau`, {
      headers: { "User-Agent": USER_AGENT, "Accept-Language": "vi,en-US;q=0.9,en;q=0.8" },
      timeout: 8000,
      maxRedirects: 5,
    });
    const $ = cheerio.load(res.data || "");
    const now = Date.now();
    const matches = [];
    const seen = new Set();

    $('a[href*="/truc-tiep/"]').each((_, el) => {
      const $link = $(el);
      const href = $link.attr("href") || "";
      if (!href.startsWith("/truc-tiep/") || href.includes("/link/")) return;

      const $card = $link.closest('.grid-match-item, .grid-matches__item, .grid-match, div[class*="grid-match"]');
      const league = $card.find(".grid-match__league, .grid-match__league-name").first().text().trim() || "Bóng đá Việt Nam";
      const homeTeam = $card.find(".grid-match__team--home-name, .team--home .team-name, .home-team").first().text().trim();
      const awayTeam = $card.find(".grid-match__team--away-name, .team--away .team-name, .away-team").first().text().trim();
      if (!homeTeam || !awayTeam) return;

      const textAll = ` ${league} ${homeTeam} ${awayTeam} ${href} `.toLowerCase();
      if (!VIETNAM_KEYWORDS.some((k) => textAll.includes(k))) return;

      let timeStr =
        $card.find(".grid-match__date").text().trim() ||
        $card.find(".time, .t_time").attr("data-time") ||
        $card.find(".time, .t_time").text().trim();

      const m = (timeStr || "").match(/(\d{1,2}):(\d{2})\s*[-/ ]\s*(\d{1,2})[\./-](\d{1,2})/);
      if (!m) return;

      const hour = parseInt(m[1], 10);
      const min = parseInt(m[2], 10);
      const day = parseInt(m[3], 10);
      const month = parseInt(m[4], 10);
      const vnNow = toVnParts(now);
      let year = vnNow.year;
      if (vnNow.month === 12 && month === 1) year += 1;

      const isoStr = `${year}-${pad2(month)}-${pad2(day)}T${pad2(hour)}:${pad2(min)}:00+07:00`;
      const ts = Date.parse(isoStr);
      if (!ts || Number.isNaN(ts) || ts <= now) return;

      const slug = href.replace("/truc-tiep/", "").replace(/\/$/, "");
      if (seen.has(slug)) return;
      seen.add(slug);

      let homeLogo =
        $card.find(".team-logo-group-home-logo img, .team--home img, .home-logo img").first().attr("src") ||
        $card.find(".team-logo-group-home-logo img, .team--home img, .home-logo img").first().attr("data-src") ||
        "";
      let awayLogo =
        $card.find(".team-logo-group-away-logo img, .team--away img, .away-logo img").first().attr("src") ||
        $card.find(".team-logo-group-away-logo img, .team--away img, .away-logo img").first().attr("data-src") ||
        "";
      if (homeLogo.startsWith("//")) homeLogo = "https:" + homeLogo;
      else if (homeLogo.startsWith("/")) homeLogo = baseUrl + homeLogo;
      if (awayLogo.startsWith("//")) awayLogo = "https:" + awayLogo;
      else if (awayLogo.startsWith("/")) awayLogo = baseUrl + awayLogo;

      matches.push({
        id: `xoilac:${slug}`,
        slug,
        title: `${homeTeam} vs ${awayTeam}`,
        name: `${homeTeam} vs ${awayTeam}`,
        homeTeam,
        awayTeam,
        homeLogo,
        awayLogo,
        league,
        time: formatVnTime(ts),
        matchTimestamp: ts,
        score: "",
        isLive: false,
        isFinished: false,
        isVietnam: true,
        isFamous: true,
        isMajorLeague: true,
        isScheduleOnly: (ts - now) > 2 * 60 * 60 * 1000, // Far-future next-round fixtures show schedule toast; imminent matches open stream
        roundLabel: "Vòng tiếp theo",
        source: "xoilac",
      });
    });

    matches.sort((a, b) => a.matchTimestamp - b.matchTimestamp);
    return matches.slice(0, 12);
  } catch (err) {
    return [];
  }
}

/**
 * Normalize team pair key to deduplicate finished matches across Xoilac and ESPN.
 */
function buildMatchDedupKey(homeTeam, awayTeam, ts) {
  const norm = (s) =>
    String(s || "")
      .toLowerCase()
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .replace(/[^a-z0-9]/g, "")
      .slice(0, 8);
  const hourBucket = ts > 0 ? Math.round(ts / (3 * 60 * 60 * 1000)) : 0;
  return `${norm(homeTeam)}_${norm(awayTeam)}_${hourBucket}`;
}

/**
 * Fetch matches finished within the last `hours` (default 10 hours) from Xoilac + ESPN (Vietnam GMT+7).
 */
async function fetchRecentFinished(hours = 10, forceRefresh = false) {
  const now = Date.now();
  const windowMs = hours * 60 * 60 * 1000;

  if (!forceRefresh && finishedCache.data.length > 0 && now - finishedCache.fetchedAt < 5 * 60 * 1000) {
    return finishedCache.data.filter((m) => {
      const finishedAt = (m.matchTimestamp || 0) + MATCH_DURATION_MS;
      const sinceFinished = now - finishedAt;
      return finishedAt > 0 && sinceFinished >= -30 * 60 * 1000 && sinceFinished <= windowMs;
    });
  }

  if (inFlightFinishedPromise) return inFlightFinishedPromise;

  inFlightFinishedPromise = (async () => {
    try {
      const merged = new Map();

      // 1. ESPN completed matches from today & yesterday UTC across 5 major leagues
      const todayUtc = formatUtcYyyymmdd(now);
      const yesterdayUtc = formatUtcYyyymmdd(now - 24 * 60 * 60 * 1000);
      const espnTasks = [];
      for (const cfg of Object.values(ESPN_LEAGUES)) {
        espnTasks.push(
          fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard?dates=${todayUtc}`, 6500)
            .then((data) => ({ cfg, data }))
            .catch(() => ({ cfg, data: null })),
          fetchJson(`${ESPN_BASE}/${cfg.code}/scoreboard?dates=${yesterdayUtc}`, 6500)
            .then((data) => ({ cfg, data }))
            .catch(() => ({ cfg, data: null }))
        );
      }

      const espnRes = await Promise.all(espnTasks);
      for (const { cfg, data } of espnRes) {
        const events = Array.isArray(data && data.events) ? data.events : [];
        for (const ev of events) {
          const parsed = parseEspnEvent(ev, cfg.label, {
            isScheduleOnly: true,
            roundLabel: "Đã kết thúc",
            isPlOrC1: cfg.isPlOrC1,
            isMajor: cfg.isMajor,
          });
          if (!parsed || !parsed.isFinished) continue;
          const finishedAt = parsed.matchTimestamp + MATCH_DURATION_MS;
          const sinceFinished = now - finishedAt;
          if (sinceFinished >= -30 * 60 * 1000 && sinceFinished <= windowMs) {
            const key = buildMatchDedupKey(parsed.homeTeam, parsed.awayTeam, parsed.matchTimestamp);
            if (!merged.has(key)) {
              merged.set(key, parsed);
            }
          }
        }
      }

      // 2. Xoilac recently finished matches (within 10 hours)
      if (typeof xoilacFinishedProvider === "function") {
        try {
          const xoilacFinished = xoilacFinishedProvider(hours) || [];
          for (const m of xoilacFinished) {
            if (!m || !m.matchTimestamp) continue;
            const finishedAt = m.matchTimestamp + MATCH_DURATION_MS;
            const sinceFinished = now - finishedAt;
            if (sinceFinished >= 0 && sinceFinished <= windowMs) {
              const key = buildMatchDedupKey(m.homeTeam, m.awayTeam, m.matchTimestamp);
              const existing = merged.get(key);
              if (!existing) {
                merged.set(key, {
                  ...m,
                  time: formatVnTime(m.matchTimestamp),
                  isFinished: true,
                  isLive: false,
                  isScheduleOnly: true,
                  roundLabel: "Đã kết thúc",
                });
              } else if (!existing.score && m.score) {
                existing.score = m.score;
              }
            }
          }
        } catch (e) {}
      }

      const list = Array.from(merged.values())
        .sort((a, b) => (b.matchTimestamp || 0) - (a.matchTimestamp || 0))
        .slice(0, 20);

      finishedCache = { data: list, fetchedAt: Date.now() };
      return list;
    } finally {
      inFlightFinishedPromise = null;
    }
  })();

  return inFlightFinishedPromise;
}

/**
 * Aggregated Home schedules endpoint data (cached 30 min for upcoming, 5 min for recent 10h finished).
 */
async function getHomeSchedules({ forceRefresh = false } = {}) {
  const now = Date.now();
  const hasFreshSchedule = !forceRefresh && scheduleCache.data && now - scheduleCache.fetchedAt < 30 * 60 * 1000;

  let upcomingData = hasFreshSchedule ? scheduleCache.data : null;

  if (!upcomingData) {
    if (!inFlightSchedulePromise) {
      inFlightSchedulePromise = (async () => {
        try {
          const [muUpcoming, epl, c1, laliga, seriea, bundesliga, vietnam] = await Promise.all([
            fetchMuUpcoming(10),
            fetchEspnCalendarNextRound("epl", ESPN_LEAGUES.epl),
            fetchUclNextRound(forceRefresh),
            fetchEspnCalendarNextRound("laliga", ESPN_LEAGUES.laliga),
            fetchEspnCalendarNextRound("seriea", ESPN_LEAGUES.seriea),
            fetchEspnCalendarNextRound("bundesliga", ESPN_LEAGUES.bundesliga),
            fetchVietnamNextRound(),
          ]);

          const built = {
            muUpcoming,
            nextRounds: {
              vietnam,
              epl,
              c1,
              laliga,
              seriea,
              bundesliga,
            },
          };
          const hasAnySchedule =
            muUpcoming.length > 0 ||
            epl.length > 0 ||
            c1.length > 0 ||
            laliga.length > 0 ||
            seriea.length > 0 ||
            bundesliga.length > 0 ||
            vietnam.length > 0;
          // Don't poison 30m cache if upstream ESPN/Xoilac had a transient all-empty outage
          if (hasAnySchedule) {
            scheduleCache = { data: built, fetchedAt: Date.now() };
          }
          return built;
        } finally {
          inFlightSchedulePromise = null;
        }
      })();
    }
    upcomingData = await inFlightSchedulePromise;
  }

  const recentFinished = await fetchRecentFinished(10, forceRefresh);

  return {
    timezone: "Asia/Ho_Chi_Minh",
    utcOffsetHours: 7,
    generatedAt: Date.now(),
    muUpcoming: upcomingData.muUpcoming || [],
    nextRounds: upcomingData.nextRounds || {},
    recentFinished: recentFinished || [],
  };
}

function clearCache() {
  scheduleCache = { data: null, fetchedAt: 0 };
  finishedCache = { data: [], fetchedAt: 0 };
  uclRoundCache = { data: [], fetchedAt: 0 };
}

module.exports = {
  getHomeSchedules,
  fetchMuUpcoming,
  fetchRecentFinished,
  registerXoilacFinishedProvider,
  clearCache,
  formatVnTime,
  getVnDateKey,
  toVnParts,
};
