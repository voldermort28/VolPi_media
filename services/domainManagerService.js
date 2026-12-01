const fs = require("fs");
const path = require("path");
const axios = require("axios");
const cheerio = require("cheerio");
const config = require("../config");
const { assertSafeUrl } = require("../lib/ssrfGuard");

const REGISTRY_FILE = path.join(__dirname, "..", "domain_registry.json");
const HEALTH_FILE = path.join(__dirname, "..", "domain_health.json");

const USER_AGENT =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

const PARKING_PATTERNS = [
  /domain\s+(is\s+)?for\s+sale/i,
  /buy\s+this\s+domain/i,
  /sedoparking/i,
  /afternic\.com/i,
  /hugedomains/i,
  /dan\.com\/buy-domain/i,
  /parked\s+free/i,
  /this\s+domain\s+has\s+expired/i,
  /namecheap\s+parking/i,
];

const CLOUDFLARE_PATTERNS = [
  /just a moment\.\.\./i,
  /cf-browser-verification/i,
  /challenges\.cloudflare\.com/i,
  /attention required!\s*\|\s*cloudflare/i,
  /_cf_chl_opt/i,
];

const SITES = {
  xoilac: {
    configKey: "xoilacBaseUrl",
    label: "Xôi Lạc TV",
    testPath: "/",
    brandRegex: /^xoilac[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://xoilaczhz.cc",
      "https://xoilaczcn.tv",
      "https://xoilaczzh.io",
      "https://xoilaczzw.cc",
    ],
    tldRoots: ["xoilactv"],
    tlds: ["cc", "tv", "io", "live", "co"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $('a[href*="/truc-tiep/"]').length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách trận đấu (/truc-tiep/)" };
    },
  },
  socolive: {
    configKey: "socoliveBaseUrl",
    label: "Socolive TV",
    testPath: "/",
    brandRegex: /^socolive[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://socolive377.co",
      "https://socoliveptt.top",
      "https://socolive.cfd",
    ],
    tldRoots: ["socolive"],
    tlds: ["co", "tv", "top", "cfd", "live", "cc"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $('.match-item, [data-match-id], a[href*="/truc-tiep/"]').length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy thẻ trận đấu Socolive" };
    },
  },
  gavang: {
    configKey: "gavangBaseUrl",
    label: "Gà Vàng TV",
    testPath: "/",
    brandRegex: /^gavang[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://gavang.info",
      "https://gavang3.tv",
      "https://gavangtv11.top",
      "https://gavang21.tv",
      "https://gavangtv.co",
    ],
    tldRoots: ["gavang", "gavangtv"],
    tlds: ["info", "tv", "co", "top", "cc", "live"],
    validate: (data) => {
      if (data && typeof data === "object" && Array.isArray(data.data)) {
        return { ok: true, count: data.data.length };
      }
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $('.match-item, a[href*="/truc-tiep/"], .grid-match, [data-match-id]').length;
      const hasBrand = /gavang|gà vàng/i.test(html);
      if (count > 0 || (hasBrand && html.length > 5000)) {
        return { ok: true, count: count || 1 };
      }
      return { ok: false, count: 0, reason: "Không thấy nội dung Gà Vàng TV" };
    },
  },
  vebo: {
    configKey: "veboBaseUrl",
    label: "Về Bờ TV",
    testPath: "/",
    brandRegex: /^vebo[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://vebozcb.cc",
      "https://vebozbn.cc",
      "https://vebotv.cc",
    ],
    tldRoots: ["vebo", "vebotv"],
    tlds: ["cc", "tv", "live", "co", "io"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $('[data-fid], .gmd-match-item, a[href*="/truc-tiep/"]').length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy thẻ trận đấu Về Bờ TV" };
    },
  },
  vlxx: {
    configKey: "vlxxBaseUrl",
    label: "VLXX",
    testPath: "/",
    brandRegex: /^vlxx[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://vlxx.net",
      "https://vlxx.phd",
      "https://vlxx.sex",
      "https://vlxx.moe",
      "https://vlxx.lol",
    ],
    tldRoots: ["vlxx"],
    tlds: ["net", "phd", "sex", "moe", "lol", "cc", "com"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $("#video-list .video-item, .video-item").length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách video (.video-item)" };
    },
  },
  viet69: {
    configKey: "viet69BaseUrl",
    label: "Viet69",
    testPath: "/",
    brandRegex: /^viet69[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://viet69.be",
      "https://viet69.pro",
      "https://viet69.cc",
      "https://viet69.net",
    ],
    tldRoots: ["viet69"],
    tlds: ["be", "pro", "cc", "net", "org", "in", "co"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $(".item-video, .clip-link").length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách video Viet69" };
    },
  },
  xnhau: {
    configKey: "xnhauBaseUrl",
    label: "xNhau",
    testPath: "/",
    brandRegex: /^xnhau[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://xnhau.ski",
      "https://xnhau.pink",
      "https://xnhau.top",
      "https://xnhau.net",
    ],
    tldRoots: ["xnhau"],
    tlds: ["ski", "pink", "top", "net", "co", "cc", "vip"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $(".list-videos .item, .video-item").length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách video xNhau" };
    },
  },
  qmh: {
    configKey: "qmhBaseUrl",
    label: "QMH Film",
    testPath: "/",
    brandRegex: /^qmh[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://qmhsexzq.com",
      "https://qmhphimsex.com",
    ],
    tldRoots: ["qmhsex", "qmhphimsex"],
    tlds: ["com", "net", "cc", "co"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $(".item-video, .clip-link").length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách video QMH" };
    },
  },
  heoav: {
    configKey: "heoavBaseUrl",
    label: "HeoAV",
    testPath: "/phim-moi/",
    brandRegex: /^heoav[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://heoav.com",
      "https://heoav.net",
      "https://heoav.cc",
    ],
    tldRoots: ["heoav"],
    tlds: ["com", "net", "cc", "co", "tv"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $("article.thumb-block, article.video-preview-item").length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách video HeoAV" };
    },
  },
  phe69: {
    configKey: "phe69BaseUrl",
    label: "Phe69",
    testPath: "/",
    brandRegex: /^phe69[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://phe69.shop",
      "https://phe69.net",
      "https://phe69.tv",
      "https://phe69.cc",
    ],
    tldRoots: ["phe69"],
    tlds: ["shop", "net", "tv", "cc", "pro", "com"],
    validate: (data) => {
      const html = String(data || "");
      const $ = cheerio.load(html);
      const count = $("article.thumb-block, article.loop-video, article.video-preview-item").length;
      return count > 0
        ? { ok: true, count }
        : { ok: false, count: 0, reason: "Không thấy danh sách video Phe69" };
    },
  },
  yumei: {
    configKey: "yumeiBaseUrl",
    label: "Yumei Anime",
    testPath: "/thu-vien",
    extraHeaders: { RSC: "1" },
    brandRegex: /^yumei[a-z0-9-]*\.[a-z]{2,}$/i,
    seedCandidates: [
      "https://yumei-anime.com",
    ],
    tldRoots: ["yumei-anime"],
    tlds: ["com", "net", "tv", "cc"],
    validate: (data) => {
      const str = String(data || "");
      const ok = str.includes("thu-vien") || str.includes("Pokemon") || str.includes("anime");
      return ok
        ? { ok: true, count: 1 }
        : { ok: false, count: 0, reason: "Không thấy dữ liệu thư viện Yumei Anime" };
    },
  },
};

const SITE_KEYS = Object.keys(SITES);

// Runtime state
const scraperClearHooks = new Map();
const activeHeals = new Map();
const lastHealAttemptAt = new Map();
const lastHarvestAt = new Map();
let remoteFeedCache = { data: null, fetchedAt: 0 };
let monitorTimer = null;
let initialScanTimer = null;
let isScanningAll = false;

let registry = { candidates: {}, history: {} };
let health = { sites: {}, auditLog: [], lastFullScanAt: null };

function atomicWriteJson(filePath, obj) {
  try {
    const tmpPath = `${filePath}.tmp.${process.pid}.${Date.now()}`;
    fs.writeFileSync(tmpPath, JSON.stringify(obj, null, 2), "utf8");
    fs.renameSync(tmpPath, filePath);
  } catch (err) {
    console.error(`[DomainManager] Write failed (${path.basename(filePath)}):`, err.message);
  }
}

function normalizeOrigin(rawUrl) {
  if (!rawUrl || typeof rawUrl !== "string") return null;
  let clean = rawUrl.trim().replace(/\/+$/, "");
  if (!clean) return null;
  if (!clean.startsWith("http://") && !clean.startsWith("https://")) {
    clean = "https://" + clean;
  }
  try {
    const u = new URL(clean);
    if (u.protocol !== "http:" && u.protocol !== "https:") return null;
    if (!u.hostname || !u.hostname.includes(".")) return null;
    return u.origin.toLowerCase();
  } catch (e) {
    return null;
  }
}

function loadState() {
  try {
    if (fs.existsSync(REGISTRY_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(REGISTRY_FILE, "utf8"));
      registry = {
        candidates: parsed.candidates && typeof parsed.candidates === "object" ? parsed.candidates : {},
        history: parsed.history && typeof parsed.history === "object" ? parsed.history : {},
      };
    }
  } catch (e) {
    registry = { candidates: {}, history: {} };
  }

  for (const key of SITE_KEYS) {
    if (!Array.isArray(registry.candidates[key])) registry.candidates[key] = [];
    if (!Array.isArray(registry.history[key])) registry.history[key] = [];
  }

  try {
    if (fs.existsSync(HEALTH_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(HEALTH_FILE, "utf8"));
      health = {
        sites: parsed.sites && typeof parsed.sites === "object" ? parsed.sites : {},
        auditLog: Array.isArray(parsed.auditLog) ? parsed.auditLog.slice(0, 60) : [],
        lastFullScanAt: parsed.lastFullScanAt || null,
      };
    }
  } catch (e) {
    health = { sites: {}, auditLog: [], lastFullScanAt: null };
  }
}

loadState();

function registerScraperCacheClear(siteKey, clearFn) {
  if (SITES[siteKey] && typeof clearFn === "function") {
    scraperClearHooks.set(siteKey, clearFn);
  }
}

function getConfiguredOrigin(siteKey) {
  const site = SITES[siteKey];
  if (!site) return null;
  return normalizeOrigin(config.getConfig()[site.configKey]);
}

function isCloudflareChallenge(statusCode, data) {
  const str = typeof data === "string" ? data : "";
  if (statusCode === 403 || statusCode === 503) {
    if (CLOUDFLARE_PATTERNS.some((re) => re.test(str))) return true;
    if (str.length < 15000 && /cloudflare/i.test(str)) return true;
  }
  return false;
}

function isParkingPage(data) {
  const str = typeof data === "string" ? data : "";
  if (!str) return false;
  return PARKING_PATTERNS.some((re) => re.test(str));
}

function validateSitePayload(siteKey, data, statusCode = 200) {
  const site = SITES[siteKey];
  if (!site) return { ok: false, status: "UNKNOWN", count: 0, reason: "Unknown site" };
  if (isCloudflareChallenge(statusCode, data)) {
    return { ok: false, status: "BLOCKED_CF", count: 0, reason: `Cloudflare Challenge (HTTP ${statusCode})` };
  }
  if (statusCode < 200 || statusCode >= 300) {
    return { ok: false, status: "DEAD", count: 0, reason: `HTTP ${statusCode}` };
  }
  if (isParkingPage(data)) {
    return { ok: false, status: "DEAD", count: 0, reason: "Domain parking / đã hết hạn" };
  }
  const result = site.validate(data);
  if (result.ok) {
    return { ok: true, status: "HEALTHY", count: result.count || 1 };
  }
  return { ok: false, status: "DEAD", count: 0, reason: result.reason || "Không khớp cấu trúc nội dung" };
}

function extractMetaRefreshOrigin(html, baseOrigin) {
  if (typeof html !== "string" || html.length > 50000) return null;
  const m = html.match(/<meta[^>]+http-equiv=["']?refresh["']?[^>]+content=["'][^"']*url=([^"';\s>]+)/i);
  if (!m || !m[1]) return null;
  try {
    const resolved = new URL(m[1].trim(), baseOrigin);
    if (resolved.origin.toLowerCase() !== baseOrigin.toLowerCase()) {
      return resolved.origin.toLowerCase();
    }
  } catch (e) {}
  return null;
}

async function probeUrl(siteKey, rawOrigin, timeoutMs = 6500) {
  const site = SITES[siteKey];
  const origin = normalizeOrigin(rawOrigin);
  if (!site || !origin) {
    return { ok: false, status: "DEAD", origin, finalOrigin: origin, count: 0, latencyMs: 0, reason: "URL không hợp lệ" };
  }

  try {
    await assertSafeUrl(origin);
  } catch (ssrfErr) {
    return { ok: false, status: "DEAD", origin, finalOrigin: origin, count: 0, latencyMs: 0, reason: "SSRF Blocked" };
  }

  const start = Date.now();
  const targetUrl = origin + site.testPath;

  try {
    const res = await axios.get(targetUrl, {
      headers: {
        "User-Agent": USER_AGENT,
        "Accept-Language": "vi,en-US;q=0.9,en;q=0.8",
        ...(site.extraHeaders || {}),
      },
      timeout: timeoutMs,
      maxRedirects: 5,
      validateStatus: () => true,
    });

    const latencyMs = Date.now() - start;
    let finalOrigin = origin;
    const responseUrl = res.request && res.request.res && res.request.res.responseUrl;
    if (responseUrl) {
      const fo = normalizeOrigin(responseUrl);
      if (fo) finalOrigin = fo;
    }

    // Check SSRF on redirected destination too
    if (finalOrigin !== origin) {
      try {
        await assertSafeUrl(finalOrigin);
      } catch (ssrfErr) {
        return { ok: false, status: "DEAD", origin, finalOrigin, count: 0, latencyMs, reason: "Redirect sang IP/host nội bộ bị chặn" };
      }
    }

    // Handle HTML <meta http-equiv="refresh"> redirect (1 hop)
    if (res.status >= 200 && res.status < 300 && typeof res.data === "string") {
      const metaOrigin = extractMetaRefreshOrigin(res.data, finalOrigin);
      if (metaOrigin && metaOrigin !== finalOrigin && metaOrigin !== origin) {
        return await probeUrl(siteKey, metaOrigin, timeoutMs);
      }
    }

    const check = validateSitePayload(siteKey, res.data, res.status);
    return {
      ok: check.ok,
      status: check.status,
      origin,
      finalOrigin,
      redirected: finalOrigin !== origin,
      count: check.count,
      latencyMs,
      httpStatus: res.status,
      reason: check.reason || null,
      rawData: check.ok ? res.data : null,
    };
  } catch (err) {
    const latencyMs = Date.now() - start;
    const code = err.code || "";
    const isDnsDead = code === "ENOTFOUND" || code === "EAI_AGAIN" || code === "ERR_TLS_CERT_ALTNAME_INVALID";
    return {
      ok: false,
      status: "DEAD",
      origin,
      finalOrigin: origin,
      count: 0,
      latencyMs,
      isDnsDead,
      reason: code || err.message || "Lỗi kết nối",
    };
  }
}

function recordAudit(siteKey, oldUrl, newUrl, method, detail) {
  health.auditLog.unshift({
    at: new Date().toISOString(),
    siteKey,
    label: SITES[siteKey] ? SITES[siteKey].label : siteKey,
    oldUrl,
    newUrl,
    method,
    detail: detail || "",
  });
  if (health.auditLog.length > 60) {
    health.auditLog = health.auditLog.slice(0, 60);
  }
}

function addHistoryUrl(siteKey, origin) {
  const norm = normalizeOrigin(origin);
  if (!norm || !SITES[siteKey]) return;
  const list = registry.history[siteKey] || [];
  if (!list.includes(norm)) {
    list.unshift(norm);
    registry.history[siteKey] = list.slice(0, 12);
    atomicWriteJson(REGISTRY_FILE, registry);
  }
}

async function applyDomainUpdate(siteKey, newOrigin, method, detail) {
  const site = SITES[siteKey];
  const normNew = normalizeOrigin(newOrigin);
  if (!site || !normNew) return false;

  try {
    await assertSafeUrl(normNew);
  } catch (e) {
    console.warn(`[DomainManager] Rejected unsafe domain update for ${siteKey}: ${normNew}`);
    return false;
  }

  const oldUrl = getConfiguredOrigin(siteKey);
  if (oldUrl === normNew) return false;

  const saved = config.saveConfig({ [site.configKey]: normNew });
  if (!saved) return false;

  if (oldUrl) addHistoryUrl(siteKey, oldUrl);

  const clearFn = scraperClearHooks.get(siteKey);
  if (typeof clearFn === "function") {
    try {
      clearFn();
    } catch (e) {}
  }

  recordAudit(siteKey, oldUrl || "", normNew, method, detail);
  console.log(`[DomainManager] ✅ Auto-updated ${siteKey}: ${oldUrl} -> ${normNew} (${method})`);
  return true;
}

/**
 * Passive Layer 1: Persist any valid HTTP 301/302 redirect discovered during live scraping.
 */
async function reportRedirect(siteKey, newOrigin, sampleData = null) {
  const site = SITES[siteKey];
  if (!site) return false;
  if (config.getConfig().autoHealDomains === false) return false;

  const normNew = normalizeOrigin(newOrigin);
  const current = getConfiguredOrigin(siteKey);
  if (!normNew || normNew === current) return false;

  // Validate content fingerprint before persisting
  if (sampleData) {
    const check = validateSitePayload(siteKey, sampleData, 200);
    if (!check.ok) {
      console.warn(`[DomainManager] Ignored redirect for ${siteKey} -> ${normNew}: ${check.reason}`);
      return false;
    }
    const updated = await applyDomainUpdate(siteKey, normNew, "PASSIVE_REDIRECT", `Phát hiện chuyển hướng thực tế (${check.count} mục)`);
    if (updated) {
      health.sites[siteKey] = {
        ...(health.sites[siteKey] || {}),
        status: "REDIRECTED",
        currentUrl: normNew,
        count: check.count,
        consecutiveFailures: 0,
        lastCheckedAt: new Date().toISOString(),
        error: null,
      };
      atomicWriteJson(HEALTH_FILE, health);
    }
    return updated;
  }

  // If caller didn't pass sample HTML, verify independently
  const probe = await probeUrl(siteKey, normNew, 6000);
  if (probe.ok) {
    const targetOrigin = probe.finalOrigin || normNew;
    const updated = await applyDomainUpdate(siteKey, targetOrigin, "PASSIVE_REDIRECT", `Xác thực chuyển hướng (${probe.count} mục, ${probe.latencyMs}ms)`);
    if (updated) {
      health.sites[siteKey] = {
        status: "REDIRECTED",
        currentUrl: targetOrigin,
        count: probe.count,
        latencyMs: probe.latencyMs,
        consecutiveFailures: 0,
        lastCheckedAt: new Date().toISOString(),
        error: null,
      };
      atomicWriteJson(HEALTH_FILE, health);
    }
    return updated;
  }
  return false;
}

/**
 * Passive Layer 1: Harvest canonical/backup brand mirrors from live HTML (throttled once per 6h per site).
 */
function harvestMirrors(siteKey, html, currentOrigin = null) {
  const site = SITES[siteKey];
  if (!site || typeof html !== "string" || html.length < 500) return;

  const now = Date.now();
  const last = lastHarvestAt.get(siteKey) || 0;
  if (now - last < 6 * 60 * 60 * 1000) return;
  lastHarvestAt.set(siteKey, now);

  const found = new Set();
  const normCurr = normalizeOrigin(currentOrigin || getConfiguredOrigin(siteKey));

  try {
    const $ = cheerio.load(html);

    const inspectUrl = (raw) => {
      const origin = normalizeOrigin(raw);
      if (!origin || origin === normCurr) return;
      try {
        const host = new URL(origin).hostname.replace(/^www\./, "");
        if (site.brandRegex && site.brandRegex.test(host)) {
          found.add(origin);
        }
      } catch (e) {}
    };

    inspectUrl($('link[rel="canonical"]').attr("href"));
    inspectUrl($('meta[property="og:url"]').attr("content"));
    $("a[href]").each((_, el) => {
      if (found.size >= 8) return false;
      const href = $(el).attr("href") || "";
      if (href.startsWith("http://") || href.startsWith("https://")) {
        inspectUrl(href);
      }
    });
  } catch (e) {
    return;
  }

  if (found.size > 0) {
    const existing = registry.candidates[siteKey] || [];
    let added = 0;
    for (const origin of found) {
      if (!existing.includes(origin) && !site.seedCandidates.includes(origin)) {
        existing.unshift(origin);
        added++;
      }
    }
    if (added > 0) {
      registry.candidates[siteKey] = existing.slice(0, 15);
      atomicWriteJson(REGISTRY_FILE, registry);
      console.log(`[DomainManager] 🌱 Harvested ${added} backup mirror(s) for ${siteKey}`);
    }
  }
}

async function fetchRemoteFeedCandidates(siteKey) {
  const feedUrl = (config.getConfig().remoteDomainFeedUrl || "").trim();
  if (!feedUrl) return [];

  const now = Date.now();
  if (!remoteFeedCache.data || now - remoteFeedCache.fetchedAt > 15 * 60 * 1000) {
    try {
      await assertSafeUrl(feedUrl);
      const res = await axios.get(feedUrl, {
        headers: { "User-Agent": USER_AGENT },
        timeout: 6000,
      });
      if (res.status === 200 && res.data && typeof res.data === "object") {
        remoteFeedCache = { data: res.data, fetchedAt: now };
      }
    } catch (err) {
      console.warn("[DomainManager] Remote feed fetch failed:", err.message);
      return [];
    }
  }

  const data = remoteFeedCache.data;
  if (!data) return [];
  const raw = data[siteKey] || data[SITES[siteKey].configKey];
  if (typeof raw === "string") {
    const n = normalizeOrigin(raw);
    return n ? [n] : [];
  }
  if (Array.isArray(raw)) {
    return raw.map(normalizeOrigin).filter(Boolean);
  }
  return [];
}

function buildProbePool(siteKey, excludeOrigin, remoteCandidates = []) {
  const site = SITES[siteKey];
  if (!site) return [];
  const seen = new Set();
  if (excludeOrigin) seen.add(excludeOrigin);

  const pool = [];
  const add = (u) => {
    const n = normalizeOrigin(u);
    if (n && !seen.has(n)) {
      seen.add(n);
      pool.push(n);
    }
  };

  // Priority 1: Remote feed (if user configured one)
  for (const u of remoteCandidates) add(u);
  // Priority 2: User-added & harvested mirrors
  for (const u of registry.candidates[siteKey] || []) add(u);
  // Priority 3: Built-in seed mirrors
  for (const u of site.seedCandidates || []) add(u);
  // Priority 4: Historical origins (often retain 301 redirects to newest domain)
  for (const u of registry.history[siteKey] || []) add(u);
  // Priority 5: Selective TLD variants
  const tlds = (site.tlds || []).slice(0, 6);
  for (const root of site.tldRoots || []) {
    for (const tld of tlds) {
      add(`https://${root}.${tld}`);
    }
  }

  return pool.slice(0, 20);
}

/**
 * Layer 3: Smart Self-Healing Recovery for a single site.
 */
async function healSite(siteKey, { force = false } = {}) {
  const site = SITES[siteKey];
  if (!site) return { healed: false, reason: "Site không tồn tại" };

  if (activeHeals.has(siteKey)) {
    return activeHeals.get(siteKey);
  }

  const now = Date.now();
  const lastAttempt = lastHealAttemptAt.get(siteKey) || 0;
  if (!force && now - lastAttempt < 10 * 60 * 1000) {
    return { healed: false, skipped: true, reason: "Đang trong thời gian chờ 10 phút giữa các lần quét" };
  }

  const promise = (async () => {
    lastHealAttemptAt.set(siteKey, Date.now());
    const currentOrigin = getConfiguredOrigin(siteKey);
    const remoteCandidates = await fetchRemoteFeedCandidates(siteKey);
    const pool = buildProbePool(siteKey, currentOrigin, remoteCandidates);

    if (pool.length === 0) {
      return { healed: false, reason: "Không có danh sách mirror dự phòng" };
    }

    // Probe in batches of 5 concurrently
    for (let i = 0; i < pool.length; i += 5) {
      const batch = pool.slice(i, i + 5);
      const results = await Promise.all(batch.map((candidate) => probeUrl(siteKey, candidate, 6000)));
      const winner = results.find((r) => r.ok);
      if (winner) {
        const targetOrigin = winner.finalOrigin || winner.origin;
        await applyDomainUpdate(
          siteKey,
          targetOrigin,
          "AUTO_HEAL",
          `Tự phục hồi từ mirror dự phòng (${winner.count} mục, ${winner.latencyMs}ms)`
        );
        if (winner.rawData) {
          harvestMirrors(siteKey, winner.rawData, targetOrigin);
        }
        health.sites[siteKey] = {
          status: "HEALED",
          currentUrl: targetOrigin,
          count: winner.count,
          latencyMs: winner.latencyMs,
          consecutiveFailures: 0,
          lastCheckedAt: new Date().toISOString(),
          error: null,
        };
        atomicWriteJson(HEALTH_FILE, health);
        return { healed: true, newUrl: targetOrigin, count: winner.count, latencyMs: winner.latencyMs };
      }
    }

    return { healed: false, tried: pool.length, reason: `Đã thử ${pool.length} mirror dự phòng nhưng chưa tìm thấy domain hoạt động` };
  })();

  activeHeals.set(siteKey, promise);
  try {
    return await promise;
  } finally {
    activeHeals.delete(siteKey);
  }
}

/**
 * Check a single site's configured domain; auto-persist redirects and trigger healing on failure.
 */
async function checkSite(siteKey, { allowHeal = true, forceHeal = false } = {}) {
  const site = SITES[siteKey];
  if (!site) return null;

  const currentOrigin = getConfiguredOrigin(siteKey);
  const prev = health.sites[siteKey] || { consecutiveFailures: 0 };
  const probe = await probeUrl(siteKey, currentOrigin, 7500);

  if (probe.ok) {
    let status = "HEALTHY";
    let finalOrigin = currentOrigin;

    if (probe.redirected && probe.finalOrigin && probe.finalOrigin !== currentOrigin) {
      const autoAllowed = config.getConfig().autoHealDomains !== false;
      if (autoAllowed) {
        const updated = await applyDomainUpdate(
          siteKey,
          probe.finalOrigin,
          "SCAN_REDIRECT",
          `Tự động cập nhật tên miền chuyển hướng (${probe.count} mục, ${probe.latencyMs}ms)`
        );
        if (updated) {
          status = "REDIRECTED";
          finalOrigin = probe.finalOrigin;
        }
      }
    }

    if (probe.rawData) {
      harvestMirrors(siteKey, probe.rawData, finalOrigin);
    }

    health.sites[siteKey] = {
      status,
      currentUrl: finalOrigin,
      count: probe.count,
      latencyMs: probe.latencyMs,
      consecutiveFailures: 0,
      lastCheckedAt: new Date().toISOString(),
      error: null,
    };
    atomicWriteJson(HEALTH_FILE, health);
    return health.sites[siteKey];
  }

  // Cloudflare Challenge -> mark clearly, NEVER try to bypass; only check clean mirrors if explicitly requested
  if (probe.status === "BLOCKED_CF") {
    health.sites[siteKey] = {
      status: "BLOCKED_CF",
      currentUrl: currentOrigin,
      count: 0,
      latencyMs: probe.latencyMs,
      consecutiveFailures: (prev.consecutiveFailures || 0) + 1,
      lastCheckedAt: new Date().toISOString(),
      error: probe.reason || "Cloudflare Challenge (403)",
    };
    atomicWriteJson(HEALTH_FILE, health);

    if (forceHeal) {
      const healRes = await healSite(siteKey, { force: true });
      if (healRes.healed) return health.sites[siteKey];
    }
    return health.sites[siteKey];
  }

  // Dead / network / invalid content
  const failures = (prev.consecutiveFailures || 0) + 1;
  health.sites[siteKey] = {
    status: "DEAD",
    currentUrl: currentOrigin,
    count: 0,
    latencyMs: probe.latencyMs,
    consecutiveFailures: failures,
    lastCheckedAt: new Date().toISOString(),
    error: probe.reason || "Không kết nối được",
  };
  atomicWriteJson(HEALTH_FILE, health);

  const autoEnabled = config.getConfig().autoHealDomains !== false;
  if (forceHeal || (allowHeal && autoEnabled && (probe.isDnsDead || failures >= 2))) {
    const healRes = await healSite(siteKey, { force: forceHeal });
    if (healRes.healed) {
      return health.sites[siteKey];
    }
  }

  return health.sites[siteKey];
}

/**
 * On-demand hook called by scrapers when primary domain throws network/timeout error.
 */
async function tryRecoverOnError(siteKey) {
  if (config.getConfig().autoHealDomains === false) return null;
  const res = await healSite(siteKey, { force: false });
  return res && res.healed ? res.newUrl : null;
}

/**
 * Layer 2: Gentle staggered scan of all 11 sites.
 */
async function scanAll({ allowHeal = true, forceHeal = false } = {}) {
  if (isScanningAll) {
    return getHealthSnapshot();
  }
  isScanningAll = true;
  try {
    for (const siteKey of SITE_KEYS) {
      try {
        await checkSite(siteKey, { allowHeal, forceHeal });
      } catch (err) {
        console.error(`[DomainManager] Error checking ${siteKey}:`, err.message);
      }
      await new Promise((r) => setTimeout(r, 800));
    }
    health.lastFullScanAt = new Date().toISOString();
    atomicWriteJson(HEALTH_FILE, health);
    return getHealthSnapshot();
  } finally {
    isScanningAll = false;
  }
}

function startMonitor(intervalMs = 30 * 60 * 1000) {
  stopMonitor();
  initialScanTimer = setTimeout(() => {
    if (config.getConfig().autoHealDomains !== false) {
      scanAll({ allowHeal: true }).catch((e) => console.error("[DomainManager] Initial scan error:", e.message));
    }
  }, 45 * 1000);
  if (initialScanTimer.unref) initialScanTimer.unref();

  monitorTimer = setInterval(() => {
    if (config.getConfig().autoHealDomains !== false) {
      scanAll({ allowHeal: true }).catch((e) => console.error("[DomainManager] Periodic scan error:", e.message));
    }
  }, intervalMs);
  if (monitorTimer.unref) monitorTimer.unref();

  console.log(`[DomainManager] 🛡️ Smart Domain Auto-Healer armed (interval: ${Math.round(intervalMs / 60000)}m)`);
}

function stopMonitor() {
  if (initialScanTimer) {
    clearTimeout(initialScanTimer);
    initialScanTimer = null;
  }
  if (monitorTimer) {
    clearInterval(monitorTimer);
    monitorTimer = null;
  }
}

function updateCandidates(siteKey, list) {
  if (!SITES[siteKey]) return false;
  const cleaned = [];
  for (const item of Array.isArray(list) ? list : []) {
    const n = normalizeOrigin(item);
    if (n && !cleaned.includes(n)) cleaned.push(n);
  }
  registry.candidates[siteKey] = cleaned.slice(0, 20);
  atomicWriteJson(REGISTRY_FILE, registry);
  return true;
}

function getHealthSnapshot() {
  const cfg = config.getConfig();
  const sites = {};
  for (const key of SITE_KEYS) {
    const currentUrl = getConfiguredOrigin(key);
    const saved = health.sites[key] || {};
    sites[key] = {
      key,
      label: SITES[key].label,
      configKey: SITES[key].configKey,
      currentUrl,
      status: saved.status || "UNKNOWN",
      count: saved.count || 0,
      latencyMs: saved.latencyMs || 0,
      consecutiveFailures: saved.consecutiveFailures || 0,
      lastCheckedAt: saved.lastCheckedAt || null,
      error: saved.error || null,
      candidates: registry.candidates[key] || [],
      seedCandidates: SITES[key].seedCandidates || [],
      history: registry.history[key] || [],
    };
  }
  return {
    autoHealDomains: cfg.autoHealDomains !== false,
    remoteDomainFeedUrl: cfg.remoteDomainFeedUrl || "",
    isScanning: isScanningAll,
    lastFullScanAt: health.lastFullScanAt,
    sites,
    auditLog: health.auditLog,
  };
}

module.exports = {
  SITES,
  SITE_KEYS,
  registerScraperCacheClear,
  validateSitePayload,
  reportRedirect,
  harvestMirrors,
  checkSite,
  healSite,
  tryRecoverOnError,
  scanAll,
  startMonitor,
  stopMonitor,
  updateCandidates,
  getHealthSnapshot,
  normalizeOrigin,
};
