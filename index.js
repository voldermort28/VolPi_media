const fs = require("fs");
const path = require("path");

// Lightweight zero-dependency .env loader (loads VPS .env secrets before requiring services)
(function loadEnvFile() {
  const envPath = path.join(__dirname, ".env");
  if (!fs.existsSync(envPath)) return;
  try {
    const lines = fs.readFileSync(envPath, "utf-8").split(/\r?\n/);
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) continue;
      const eqIdx = trimmed.indexOf("=");
      if (eqIdx <= 0) continue;
      const key = trimmed.slice(0, eqIdx).trim();
      let val = trimmed.slice(eqIdx + 1).trim();
      if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
        val = val.slice(1, -1);
      }
      if (key && process.env[key] === undefined) {
        process.env[key] = val;
      }
    }
  } catch (e) {
    console.warn("[Env] Could not read .env:", e.message);
  }
})();

const express = require("express");
const axios = require("axios");
const cheerio = require("cheerio");
const crypto = require("crypto");
const zlib = require("zlib");
const { getRouter } = require("stremio-addon-sdk");
const { assertSafeUrl } = require("./lib/ssrfGuard");

const config = require("./config");
const unifiedAddon = require("./addon");
const vlxxAddon = require("./addons/vlxxAddon");
const viet69Addon = require("./addons/viet69Addon");
const xnhauAddon = require("./addons/xnhauAddon");
const qmhAddon = require("./addons/qmhAddon");
const heoavAddon = require("./addons/heoavAddon");
const phe69Addon = require("./addons/phe69Addon");
const xoilacAddon = require("./addons/xoilacAddon");
const socoliveAddon = require("./addons/socoliveAddon");
const yumeiAddon = require("./addons/yumeiAddon");
const vlxxScraper = require("./scrapers/vlxx");
const viet69Scraper = require("./scrapers/viet69");
const xnhauScraper = require("./scrapers/xnhau");
const qmhScraper = require("./scrapers/qmh");
const heoavScraper = require("./scrapers/heoav");
const phe69Scraper = require("./scrapers/phe69");
const xoilacScraper = require("./scrapers/xoilac");
const socoliveScraper = require("./scrapers/socolive");
const gavangScraper = require("./scrapers/gavang");
const veboScraper = require("./scrapers/vebo");
const yumeiScraper = require("./scrapers/yumei");
const iptvService = require("./services/iptvService");
const authService = require("./services/authService");
const gdriveService = require("./services/gdriveService");
const telegramService = require("./services/telegramService");
const domainManager = require("./services/domainManagerService");
const footballScheduleService = require("./services/footballScheduleService");

// Register scraper cache-clear hooks with Smart Domain Auto-Healer (avoids circular requires)
domainManager.registerScraperCacheClear("xoilac", () => { xoilacScraper.clearCache(); footballScheduleService.clearCache(); });
domainManager.registerScraperCacheClear("socolive", () => socoliveScraper.clearCache());
domainManager.registerScraperCacheClear("gavang", () => gavangScraper.clearCache());
domainManager.registerScraperCacheClear("vebo", () => veboScraper.clearCache());
domainManager.registerScraperCacheClear("vlxx", () => vlxxScraper.clearCache());
domainManager.registerScraperCacheClear("viet69", () => viet69Scraper.clearCache());
domainManager.registerScraperCacheClear("xnhau", () => xnhauScraper.clearCache());
domainManager.registerScraperCacheClear("qmh", () => qmhScraper.clearCache());
domainManager.registerScraperCacheClear("heoav", () => heoavScraper.clearCache());
domainManager.registerScraperCacheClear("phe69", () => phe69Scraper.clearCache());
domainManager.registerScraperCacheClear("yumei", () => yumeiScraper.clearCache());
footballScheduleService.registerXoilacFinishedProvider(xoilacScraper.getRecentFinishedMatches);

const app = express();
const PORT = process.env.PORT || 7000;

app.set("trust proxy", 1);

app.use(express.json({ limit: "2mb" }));
app.use(express.urlencoded({ extended: true, limit: "2mb" }));

app.use((req, res, next) => {
  res.header("Access-Control-Allow-Origin", "*");
  res.header("Access-Control-Allow-Headers", "*");
  res.header("Access-Control-Allow-Methods", "*");
  res.header("Cache-Control", "no-cache, no-store, must-revalidate");
  if (req.method === "OPTIONS") {
    return res.sendStatus(204);
  }
  next();
});

// Lightweight zero-dependency gzip compression for JSON API responses (> 2KB)
app.use((req, res, next) => {
  const acceptEncoding = String(req.headers["accept-encoding"] || "").toLowerCase();
  if (!acceptEncoding.includes("gzip")) return next();
  if (req.path.includes("/stream") || req.path.includes("/hls") || req.path.includes("/seg")) {
    return next();
  }
  const origJson = res.json.bind(res);
  res.json = (body) => {
    if (res.headersSent) return origJson(body);
    let payload;
    try {
      payload = JSON.stringify(body);
    } catch (_) {
      return origJson(body);
    }
    if (!payload || payload.length < 2048) {
      return origJson(body);
    }
    zlib.gzip(Buffer.from(payload, "utf8"), { level: 4 }, (err, compressed) => {
      if (err || res.headersSent) {
        if (!res.headersSent) origJson(body);
        return;
      }
      res.setHeader("Content-Type", "application/json; charset=utf-8");
      res.setHeader("Content-Encoding", "gzip");
      res.setHeader("Vary", "Accept-Encoding");
      res.setHeader("Content-Length", String(compressed.length));
      res.end(compressed);
    });
    return res;
  };
  next();
});

// -------------------------------------------------------------
// AUTHENTICATION & PROTECTED PAGE ROUTING
// -------------------------------------------------------------

// Serve Login Page
app.get(["/login", "/login.html"], (req, res) => {
  const token = authService.extractToken(req);
  if (token && authService.validateSession(token)) {
    const redirect = authService.sanitizeRedirect(req.query.redirect);
    return res.redirect(redirect);
  }
  return res.sendFile(path.join(__dirname, "public", "login.html"));
});

// Serve Dedicated IPTV Portal Page (Protected)
app.get(["/iptv", "/iptv.html"], authService.requireAuth, (req, res) => {
  return res.sendFile(path.join(__dirname, "public", "iptv.html"));
});

// Serve Dedicated Google Drive Management Page (Protected)
app.get(["/gdrive", "/gdrive.html"], authService.requireAuth, (req, res) => {
  return res.sendFile(path.join(__dirname, "public", "gdrive.html"));
});

// Serve Dedicated Telegram Management Page (Protected)
app.get(["/telegram", "/telegram.html"], authService.requireAuth, (req, res) => {
  return res.sendFile(path.join(__dirname, "public", "telegram.html"));
});

// Serve Main Web Dashboard (Protected)
app.get(["/", "/index.html", "/admin", "/config"], authService.requireAuth, (req, res) => {
  return res.sendFile(path.join(__dirname, "public", "index.html"));
});

// Auth API Endpoints (with 2-tier progressive IP lockout: 5 fails -> 15m, 10 fails -> 24h)
app.post("/api/login", (req, res) => {
  const { username, password, rememberMe } = req.body || {};
  const clientIp = authService.getClientIp(req);
  const result = authService.login(username, password, rememberMe !== false, clientIp);
  if (result.success) {
    const isHttps = req.secure || req.headers["x-forwarded-proto"] === "https";
    res.cookie("volpi_session", result.token, {
      maxAge: (result.maxAgeSeconds || 86400) * 1000,
      httpOnly: true,
      sameSite: "strict",
      secure: isHttps,
      path: "/",
    });
    return res.json({
      success: true,
      username: result.username,
      expiresAt: result.expiresAt,
    });
  }
  if (result.locked) {
    if (result.retryAfterSeconds) {
      res.setHeader("Retry-After", String(result.retryAfterSeconds));
    }
    return res.status(429).json(result);
  }
  return res.status(401).json(result);
});

app.post("/api/logout", (req, res) => {
  const token = authService.extractToken(req);
  authService.logout(token);
  res.clearCookie("volpi_session", { path: "/" });
  return res.json({ success: true });
});

app.get("/api/auth-status", (req, res) => {
  const token = authService.extractToken(req);
  const session = authService.validateSession(token);
  if (session) {
    return res.json({ authenticated: true, username: session.username });
  }
  return res.json({ authenticated: false });
});

app.post("/api/change-password", authService.requireAuth, (req, res) => {
  const { username, currentPassword, newPassword } = req.body || {};
  const user = req.user ? req.user.username : (username || "admin");
  const result = authService.changePassword(user, currentPassword, newPassword);
  if (result.success) {
    res.clearCookie("volpi_session", { path: "/" });
    return res.json(result);
  }
  return res.status(400).json(result);
});

// Static assets for Web Frontend (index: false prevents bypassing auth guard)
app.use(
  express.static(path.join(__dirname, "public"), {
    index: false,
    setHeaders: (res, filePath) => {
      const lower = filePath.toLowerCase();
      if (lower.endsWith(".ipa") || lower.endsWith(".apk") || lower.endsWith(".zip")) {
        const fname = path.basename(filePath);
        if (lower.endsWith(".ipa")) {
          res.setHeader("Content-Type", "application/octet-stream");
        } else if (lower.endsWith(".apk")) {
          res.setHeader("Content-Type", "application/vnd.android.package-archive");
        } else {
          res.setHeader("Content-Type", "application/zip");
        }
        res.setHeader(
          "Content-Disposition",
          `attachment; filename="${fname}"; filename*=UTF-8''${encodeURIComponent(fname)}`
        );
        res.setHeader("X-Content-Type-Options", "nosniff");
      }
    },
  })
);

// OTA App Version & Update Endpoints (reads secret strictly from VPS .env / process.env)
const OTA_DEPLOY_TOKEN = (process.env.OTA_DEPLOY_TOKEN || "").trim();
const MAX_OTA_UPLOAD_BYTES = 250 * 1024 * 1024; // 250 MB cap

function isValidOtaToken(req) {
  if (!OTA_DEPLOY_TOKEN) return false;
  const provided = String(req.headers["x-deploy-token"] || req.headers["x-upload-token"] || "").trim();
  if (!provided) return false;
  try {
    const a = Buffer.from(provided, "utf8");
    const b = Buffer.from(OTA_DEPLOY_TOKEN, "utf8");
    return a.length === b.length && crypto.timingSafeEqual(a, b);
  } catch (_) {
    return false;
  }
}

app.get("/api/version", (req, res) => {
  const versionFile = path.join(__dirname, "version.json");
  if (fs.existsSync(versionFile)) {
    try {
      const data = JSON.parse(fs.readFileSync(versionFile, "utf-8"));
      return res.json(data);
    } catch (e) {
      console.error("Error reading version.json:", e);
    }
  }

  return res.json({
    version: "1.0.4",
    build: 5,
    tag_name: "v1.0.4",
    changelog: "• Cập nhật tính năng OTA Update tự động trong ứng dụng.\n• Hỗ trợ cập nhật 1 chạm cho Android TV / Điện thoại và iOS (TrollStore).\n• Tối ưu hóa hiệu năng và kết nối phát trực tiếp.",
    apkUrl: "https://stremio.laboon.vn/download/VolPi-Media-AndroidTV.apk",
    ipaUrl: "https://stremio.laboon.vn/download/VolPi-Media-iOS.ipa",
    macosUrl: "https://stremio.laboon.vn/download/VolPi-Media-macOS.zip",
    published_at: new Date().toISOString()
  });
});

// Serve Download Landing Page
app.get(["/download", "/download/"], (req, res) => {
  res.sendFile(path.join(__dirname, "public", "download", "index.html"));
});

// Endpoint to update version info via JSON
app.post("/api/update-version-info", (req, res) => {
  if (!isValidOtaToken(req)) {
    return res.status(403).json({ error: "Unauthorized" });
  }

  const versionFile = path.join(__dirname, "version.json");
  let data = {};
  if (fs.existsSync(versionFile)) {
    try {
      data = JSON.parse(fs.readFileSync(versionFile, "utf-8"));
    } catch (e) {}
  }

  if (req.body.version) data.version = req.body.version.replace(/^v/i, "");
  if (req.body.build) data.build = parseInt(req.body.build, 10);
  if (req.body.tag_name) data.tag_name = req.body.tag_name;
  if (req.body.changelog) data.changelog = req.body.changelog;
  if (req.body.apkUrl) data.apkUrl = req.body.apkUrl;
  if (req.body.ipaUrl) data.ipaUrl = req.body.ipaUrl;
  data.updated_at = new Date().toISOString();

  fs.writeFileSync(versionFile, JSON.stringify(data, null, 2), "utf-8");
  return res.json({ success: true, versionInfo: data });
});

// Endpoint to stream-upload release binary (.apk or .ipa) with auto-cleanup of old versions
app.post("/api/upload-release", (req, res) => {
  if (!isValidOtaToken(req)) {
    return res.status(403).json({ error: "Unauthorized" });
  }

  const filename = typeof req.query.filename === "string" ? req.query.filename : "";
  if (!filename || (!filename.endsWith(".apk") && !filename.endsWith(".ipa") && !filename.endsWith(".zip"))) {
    return res.status(400).json({ error: "Invalid filename. Must end with .apk, .ipa or .zip" });
  }

  const downloadDir = path.join(__dirname, "public", "download");
  if (!fs.existsSync(downloadDir)) {
    fs.mkdirSync(downloadDir, { recursive: true });
  }

  const isApk = filename.endsWith(".apk");
  const isIpa = filename.endsWith(".ipa");
  const isZip = filename.endsWith(".zip");
  const targetFilename = isApk
    ? "VolPi-Media-AndroidTV.apk"
    : (isIpa ? "VolPi-Media-iOS.ipa" : "VolPi-Media-macOS.zip");
  const tmpPath = path.join(downloadDir, `${targetFilename}.tmp`);
  const finalFilePath = path.join(downloadDir, targetFilename);

  let uploadedBytes = 0;
  let aborted = false;
  const writeStream = fs.createWriteStream(tmpPath);

  const cleanupTmp = () => {
    try {
      if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
    } catch (_) {}
  };

  req.on("data", (chunk) => {
    uploadedBytes += chunk.length;
    if (uploadedBytes > MAX_OTA_UPLOAD_BYTES && !aborted) {
      aborted = true;
      req.unpipe(writeStream);
      writeStream.destroy();
      cleanupTmp();
      if (!res.headersSent) res.status(413).json({ error: "Upload exceeds 250 MB limit" });
    }
  });

  req.on("aborted", () => {
    aborted = true;
    writeStream.destroy();
    cleanupTmp();
  });

  req.pipe(writeStream);

  writeStream.on("finish", () => {
    if (aborted) return;
    try {
      if (!fs.existsSync(tmpPath) || fs.statSync(tmpPath).size === 0) {
        if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
        return res.status(400).json({ error: "Uploaded file is empty" });
      }

      // Atomic rename tmp file to active release filename first (zero downtime / never 404)
      fs.renameSync(tmpPath, finalFilePath);

      // STORAGE CLEANUP: Delete other old versions and residual files of the same type
      const files = fs.readdirSync(downloadDir);
      for (const f of files) {
        if (f !== targetFilename && f !== `${targetFilename}.tmp`) {
          if (
            (isApk && f.toLowerCase().endsWith(".apk")) ||
            (isIpa && f.toLowerCase().endsWith(".ipa")) ||
            (isZip && f.toLowerCase().endsWith(".zip")) ||
            f.endsWith(".tmp") ||
            f.endsWith(".part")
          ) {
            try {
              fs.unlinkSync(path.join(downloadDir, f));
              console.log(`[Storage Cleanup] Deleted old release file: ${f}`);
            } catch (err) {
              console.error(`[Storage Cleanup Error] Failed to delete ${f}:`, err.message);
            }
          }
        }
      }

      // Update version metadata
      const version = req.query.version;
      if (version) {
        const versionFile = path.join(__dirname, "version.json");
        const publicVersionFile = path.join(downloadDir, "version.json");
        let data = {};
        if (fs.existsSync(versionFile)) {
          try {
            data = JSON.parse(fs.readFileSync(versionFile, "utf-8"));
          } catch (e) {}
        }
        data.version = version.replace(/^v/i, "");
        data.tag_name = version.startsWith("v") ? version : `v${version}`;
        data.apkUrl = "https://stremio.laboon.vn/download/VolPi-Media-AndroidTV.apk";
        data.ipaUrl = "https://stremio.laboon.vn/download/VolPi-Media-iOS.ipa";
        data.macosUrl = "https://stremio.laboon.vn/download/VolPi-Media-macOS.zip";
        data.updated_at = new Date().toISOString();
        fs.writeFileSync(versionFile, JSON.stringify(data, null, 2), "utf-8");
        try { fs.writeFileSync(publicVersionFile, JSON.stringify(data, null, 2), "utf-8"); } catch (_) {}
      }

      const size = fs.existsSync(finalFilePath) ? fs.statSync(finalFilePath).size : 0;
      console.log(`[OTA Deploy] Successfully updated ${targetFilename} (${(size / 1024 / 1024).toFixed(2)} MB), old versions purged.`);
      return res.json({ success: true, filename: targetFilename, size, purgedOldVersions: true });
    } catch (err) {
      console.error("[OTA Deploy Error]", err);
      if (fs.existsSync(tmpPath)) {
        try { fs.unlinkSync(tmpPath); } catch (_) {}
      }
      return res.status(500).json({ error: err.message });
    }
  });

  writeStream.on("error", (err) => {
    console.error("[OTA Deploy Stream Error]", err);
    if (fs.existsSync(tmpPath)) {
      try { fs.unlinkSync(tmpPath); } catch (_) {}
    }
    return res.status(500).json({ error: err.message });
  });
});

// Endpoint to manually prune any extraneous files in download folder
app.post("/api/cleanup-downloads", (req, res) => {
  if (!isValidOtaToken(req)) {
    return res.status(403).json({ error: "Unauthorized" });
  }

  const downloadDir = path.join(__dirname, "public", "download");
  if (!fs.existsSync(downloadDir)) {
    return res.json({ deleted: [] });
  }

  const keepFiles = ["VolPi-Media-AndroidTV.apk", "VolPi-Media-iOS.ipa", "VolPi-Media-macOS.zip"];
  const deleted = [];
  const files = fs.readdirSync(downloadDir);

  for (const f of files) {
    if (!keepFiles.includes(f) && (f.endsWith(".apk") || f.endsWith(".ipa") || f.endsWith(".zip") || f.endsWith(".tmp") || f.endsWith(".part"))) {
      try {
        fs.unlinkSync(path.join(downloadDir, f));
        deleted.push(f);
      } catch (e) {}
    }
  }

  return res.json({ success: true, deleted, remaining: keepFiles });
});


function escapeXml(unsafe) {
  if (!unsafe) return "";
  return String(unsafe)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&apos;");
}

function splitTextLines(text, maxChars = 34, maxLines = 3) {
  if (!text) return [];
  const words = text.split(/\s+/);
  const lines = [];
  let cur = "";

  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    if ((cur ? cur + " " + w : w).length <= maxChars) {
      cur = cur ? cur + " " + w : w;
    } else {
      if (lines.length === maxLines - 1) {
        let rest = cur ? cur + " " + words.slice(i).join(" ") : words.slice(i).join(" ");
        if (rest.length > maxChars) {
          rest = rest.slice(0, maxChars - 3) + "...";
        }
        lines.push(rest);
        cur = "";
        break;
      }
      if (cur) lines.push(cur);
      cur = w;
    }
  }
  if (cur && lines.length < maxLines) {
    if (cur.length > maxChars) cur = cur.slice(0, maxChars - 3) + "...";
    lines.push(cur);
  }
  return lines;
}

const logoCache = new Map();
const vlxxPosterCache = new Map();
const yumeiPosterCache = new Map();

function setBoundedCache(map, key, val, maxEntries = 500) {
  if (map.size >= maxEntries && !map.has(key)) {
    const oldestKey = map.keys().next().value;
    if (oldestKey !== undefined) map.delete(oldestKey);
  }
  map.set(key, val);
}

async function getLogoBase64(url) {
  if (!url) return null;
  if (logoCache.has(url)) return logoCache.get(url);
  try {
    const res = await axios.get(url, {
      responseType: "arraybuffer",
      headers: {
        "User-Agent": xoilacScraper.USER_AGENT,
        "Referer": xoilacScraper.getBaseUrl() + "/",
      },
      timeout: 3000,
    });
    const b64 = "data:image/png;base64," + Buffer.from(res.data).toString("base64");
    setBoundedCache(logoCache, url, b64, 500);
    return b64;
  } catch (e) {
    return null;
  }
}

async function getVlxxPosterBase64(rawId) {
  const url = vlxxScraper.getBaseUrl() + "/img/" + rawId + ".jpg";
  if (vlxxPosterCache.has(url)) return vlxxPosterCache.get(url);
  try {
    const res = await axios.get(url, {
      responseType: "arraybuffer",
      headers: {
        "User-Agent": vlxxScraper.USER_AGENT,
        "Referer": vlxxScraper.getBaseUrl() + "/",
      },
      timeout: 5000,
    });
    const b64 = "data:image/jpeg;base64," + Buffer.from(res.data).toString("base64");
    setBoundedCache(vlxxPosterCache, url, b64, 500);
    return b64;
  } catch (e) {
    return null;
  }
}

async function getYumeiPosterBase64(url) {
  if (!url) return null;
  if (yumeiPosterCache.has(url)) return yumeiPosterCache.get(url);
  try {
    const res = await axios.get(url, {
      responseType: "arraybuffer",
      headers: {
        "User-Agent": yumeiScraper.USER_AGENT,
        "Referer": yumeiScraper.getBaseUrl() + "/",
      },
      timeout: 6000,
    });
    const mime = url.endsWith(".png") ? "image/png" : (url.endsWith(".webp") ? "image/webp" : "image/jpeg");
    const b64 = `data:${mime};base64,` + Buffer.from(res.data).toString("base64");
    setBoundedCache(yumeiPosterCache, url, b64, 500);
    return b64;
  } catch (e) {
    return null;
  }
}

// -------------------------------------------------------------
// FRONTEND API ENDPOINTS
// -------------------------------------------------------------

app.get("/api/status", async (req, res) => {
  const cfg = config.getConfig();
  let matchesCount = 0;
  try {
    const matches = await Promise.race([
      xoilacScraper.getLiveMatches(),
      new Promise((resolve) => setTimeout(() => resolve([]), 1200)),
    ]);
    matchesCount = Array.isArray(matches) ? matches.length : 0;
  } catch (e) {}

  const uptimeSec = Math.floor(process.uptime());
  const hours = Math.floor(uptimeSec / 3600);
  const mins = Math.floor((uptimeSec % 3600) / 60);

  res.json({
    status: "ok",
    uptime: hours + "h " + mins + "m",
    config: cfg,
    matchesCount,
  });
});

app.get("/api/matches", async (req, res) => {
  try {
    const matches = await xoilacScraper.getLiveMatches();
    res.json(matches || []);
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.get("/api/socolive/matches", async (req, res) => {
  try {
    const matches = await socoliveScraper.getLiveMatches();
    res.json(matches || []);
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.get("/api/gavang/matches", async (req, res) => {
  try {
    const matches = await gavangScraper.getLiveMatches();
    res.json(matches || []);
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.get("/api/vebo/matches", async (req, res) => {
  try {
    const matches = await veboScraper.getLiveMatches();
    res.json(matches || []);
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.get("/api/gavang/streams/:id", async (req, res) => {
  try {
    const slug = req.params.id.replace(/^gavang:/, "");
    const streams = await gavangScraper.getMatchStreams(slug);
    res.json({ streams: streams || [] });
  } catch (e) {
    res.status(500).json({ error: e.message, streams: [] });
  }
});

app.get("/api/vebo/streams/:id", async (req, res) => {
  try {
    const slug = req.params.id.replace(/^vebo:/, "");
    const streams = await veboScraper.getMatchStreams(slug);
    res.json({ streams: streams || [] });
  } catch (e) {
    res.status(500).json({ error: e.message, streams: [] });
  }
});

// -------------------------------------------------------------
// IPTV API ENDPOINTS
// Stream Proxy to bypass CORS / Referer restrictions
app.all("/api/iptv/stream-proxy", (req, res, next) => {
  Promise.resolve(iptvService.handleStreamProxy(req, res)).catch(next);
});

app.get("/api/iptv/channels", async (req, res) => {
  try {
    const forAdmin = req.query.admin === "true";
    const forceRefresh = req.query.forceRefresh === "true";
    const sourceId = req.query.sourceId || req.query.source || "";
    const category = req.query.category || req.query.type || "";
    const data = await iptvService.getChannels({ forceRefresh, forAdmin, sourceId, category });
    res.json(data);
  } catch (err) {
    console.error("Error fetching IPTV channels:", err.message);
    res.status(500).json({ error: err.message });
  }
});

app.get("/api/iptv/sources", async (req, res) => {
  try {
    const sources = await iptvService.getSources();
    res.json(sources);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post("/api/iptv/sources/add", authService.requireAuth, async (req, res) => {
  try {
    const result = await iptvService.addPlaylist(req.body);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/iptv/sources/delete", authService.requireAuth, (req, res) => {
  try {
    const { id } = req.body;
    const result = iptvService.deletePlaylist(id);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/iptv/sources/toggle", authService.requireAuth, (req, res) => {
  try {
    const { id, enabled } = req.body;
    const result = iptvService.togglePlaylist(id, enabled);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.get("/api/iptv/config", authService.requireAuth, (req, res) => {
  res.json(iptvService.loadConfig());
});

app.post("/api/iptv/set-source", authService.requireAuth, (req, res) => {
  try {
    const { type, url } = req.body;
    const cfg = iptvService.setSource(type, url);
    res.json({ success: true, config: cfg });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/iptv/upload-content", authService.requireAuth, (req, res) => {
  try {
    const { content, filename } = req.body;
    if (!content) return res.status(400).json({ success: false, error: "Nội dung file trống" });
    const result = iptvService.uploadM3uFile(filename || "playlist.m3u", Buffer.from(content, "utf-8"));
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/iptv/settings", authService.requireAuth, (req, res) => {
  try {
    const { hiddenChannelIds, pinnedChannelIds } = req.body;
    const cfg = iptvService.updateChannelSettings({ hiddenChannelIds, pinnedChannelIds });
    res.json({ success: true, config: cfg });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/iptv/refresh", authService.requireAuth, async (req, res) => {
  try {
    iptvService.clearCache();
    const forAdmin = req.query.admin === "true";
    const data = await iptvService.getChannels({ forceRefresh: true, forAdmin });
    const count = Array.isArray(data) ? data.length : (data.totalCount || 0);
    res.json({ success: true, count, data });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

// =========================================================================
// GOOGLE DRIVE API ENDPOINTS
// =========================================================================

app.get("/api/gdrive/auth/status", authService.requireAuth, (req, res) => {
  res.json(gdriveService.getOAuthStatus());
});

app.post("/api/gdrive/auth/credentials", authService.requireAuth, (req, res) => {
  const { clientId, clientSecret } = req.body;
  res.json(gdriveService.setOAuthCredentials(clientId, clientSecret));
});

app.get("/api/gdrive/auth/url", authService.requireAuth, (req, res) => {
  try {
    const host = req.get("host") || "stremio.laboon.vn";
    const protocol = req.headers["x-forwarded-proto"] || (host.includes("localhost") ? "http" : "https");
    const redirectUri = `${protocol}://${host}/api/gdrive/auth/callback`;
    const url = gdriveService.getOAuthUrl(redirectUri);
    res.json({ url });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

app.get("/api/gdrive/auth/callback", async (req, res) => {
  const code = req.query.code;
  if (!code) return res.redirect("/gdrive?error=no_code");
  try {
    const host = req.get("host") || "stremio.laboon.vn";
    const protocol = req.headers["x-forwarded-proto"] || (host.includes("localhost") ? "http" : "https");
    const redirectUri = `${protocol}://${host}/api/gdrive/auth/callback`;
    const result = await gdriveService.handleOAuthCallback(code, redirectUri);
    if (result && result.needsDriveScope) {
      return res.redirect("/gdrive?warning=missing_drive_scope");
    }
    res.redirect("/gdrive?success=connected");
  } catch (err) {
    console.error("OAuth callback error:", err.message);
    res.redirect(`/gdrive?error=${encodeURIComponent(err.message)}`);
  }
});

app.post("/api/gdrive/auth/disconnect", authService.requireAuth, (req, res) => {
  res.json(gdriveService.disconnectOAuth());
});

app.get("/api/gdrive/sources", async (req, res) => {
  try {
    const isPrivate = req.query.isPrivate;
    const filter = {};
    if (isPrivate !== undefined) {
      filter.isPrivate = isPrivate === 'true' || isPrivate === true;
    }
    const sources = await gdriveService.getSources(filter);
    res.json(sources);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post("/api/gdrive/sources/add", authService.requireAuth, async (req, res) => {
  try {
    const result = await gdriveService.addSource(req.body);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/gdrive/sources/delete", authService.requireAuth, (req, res) => {
  try {
    const { id } = req.body;
    const result = gdriveService.deleteSource(id);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/gdrive/sources/toggle", authService.requireAuth, (req, res) => {
  try {
    const { id, enabled } = req.body;
    const result = gdriveService.toggleSource(id, enabled);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.get("/api/gdrive/folders/:folderId", async (req, res) => {
  try {
    const forceRefresh = req.query.forceRefresh === "true";
    const directOnly = req.query.directOnly === "true";
    const data = await gdriveService.getFolderContents(req.params.folderId, { forceRefresh });
    if (data && typeof data === "object") {
      // Strip internal recursive index fields to drastically shrink TV JSON payloads
      const { subfolderMeta, subfolderItems, allFolders, allVideos, allAudios, ...rest } = data;
      if (directOnly) {
        return res.json(rest);
      }
      return res.json({ ...rest, allFolders, allVideos, allAudios });
    }
    res.json(data);
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message });
  }
});

app.get(["/api/gdrive/stream/:fileId", "/api/gdrive/stream/:fileId/:filename"], (req, res, next) => {
  Promise.resolve(gdriveService.streamVideo(req.params.fileId, req, res)).catch(next);
});

app.post("/api/gdrive/prewarm/:fileId", async (req, res) => {
  try {
    const result = await gdriveService.prewarmAudio(req.params.fileId, req);
    res.status(result.status === "warming" ? 202 : 200).json(result);
  } catch (err) {
    res.status(500).json({ status: "error", error: err.message });
  }
});

app.get("/api/gdrive/subtitle/:fileId", (req, res, next) => {
  Promise.resolve(gdriveService.streamSubtitle(req.params.fileId, res)).catch(next);
});

// =========================================================================
// TELEGRAM CHANNELS & VIDEO STREAMING API
// =========================================================================

app.get("/api/telegram/auth/status", authService.requireAuth, async (req, res) => {
  try {
    const status = await telegramService.getAuthStatus();
    res.json(status);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get("/api/telegram/auth/credentials", authService.requireAuth, (req, res) => {
  try {
    const creds = telegramService.getCredentials();
    res.json({ success: true, ...creds });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/auth/credentials", authService.requireAuth, async (req, res) => {
  try {
    const { apiId, apiHash } = req.body;
    const result = await telegramService.saveCredentials({ apiId, apiHash });
    res.json(result);
  } catch (err) {
    res.status(400).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/auth/send-code", authService.requireAuth, async (req, res) => {
  try {
    const { phoneNumber, apiId, apiHash } = req.body;
    const result = await telegramService.sendPhoneCode(phoneNumber, apiId, apiHash);
    res.json(result);
  } catch (err) {
    res.status(400).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/auth/sign-in", authService.requireAuth, async (req, res) => {
  try {
    const result = await telegramService.signInWithPhoneCode(req.body);
    res.json(result);
  } catch (err) {
    res.status(400).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/auth/bot", authService.requireAuth, async (req, res) => {
  try {
    const { botToken, apiId, apiHash } = req.body;
    const result = await telegramService.signInWithBot(botToken, apiId, apiHash);
    res.json(result);
  } catch (err) {
    res.status(400).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/auth/disconnect", authService.requireAuth, async (req, res) => {
  try {
    const result = await telegramService.disconnect();
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.get("/api/telegram/sources", async (req, res) => {
  try {
    const sources = await telegramService.getSources();
    res.json(sources);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post("/api/telegram/sources/add", authService.requireAuth, async (req, res) => {
  try {
    const result = await telegramService.addSource(req.body);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/sources/delete", authService.requireAuth, (req, res) => {
  try {
    const { id } = req.body;
    const result = telegramService.deleteSource(id);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/telegram/sources/toggle", authService.requireAuth, (req, res) => {
  try {
    const { id, enabled } = req.body;
    const result = telegramService.toggleSource(id, enabled);
    res.json(result);
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

app.get("/api/telegram/channels/:channelId/videos", async (req, res) => {
  try {
    const forceRefresh = req.query.forceRefresh === "true" || !!req.query._t;
    const rawLimit = parseInt(req.query.limit, 10);
    const limit = Math.min(Math.max(isNaN(rawLimit) ? 2500 : rawLimit, 1), 2500);
    const page = req.query.page;
    const pageSize = req.query.pageSize;
    const search = typeof req.query.search === "string" ? req.query.search : (typeof req.query.q === "string" ? req.query.q : "");
    const data = await telegramService.getChannelVideos(req.params.channelId, {
      forceRefresh,
      limit,
      page,
      pageSize,
      search,
    });
    res.json(data);
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message });
  }
});

app.get("/api/telegram/stream/:channelId/:messageId", (req, res, next) => {
  Promise.resolve(telegramService.streamMedia(req.params.channelId, req.params.messageId, req, res)).catch(next);
});

app.get("/api/telegram/thumb/:channelId/:messageId", (req, res, next) => {
  Promise.resolve(telegramService.streamThumbnail(req.params.channelId, req.params.messageId, res)).catch(next);
});

app.get("/api/config", authService.requireAuth, (req, res) => {
  res.json(config.getConfig());
});

app.post("/api/config", authService.requireAuth, (req, res) => {
  try {
    const {
      xoilacBaseUrl, vlxxBaseUrl, viet69BaseUrl, xnhauBaseUrl, qmhBaseUrl,
      heoavBaseUrl, phe69BaseUrl, yumeiBaseUrl, socoliveBaseUrl, gavangBaseUrl, veboBaseUrl,
      autoHealDomains, remoteDomainFeedUrl,
    } = req.body;
    const saved = config.saveConfig({
      xoilacBaseUrl, vlxxBaseUrl, viet69BaseUrl, xnhauBaseUrl, qmhBaseUrl,
      heoavBaseUrl, phe69BaseUrl, yumeiBaseUrl, socoliveBaseUrl, gavangBaseUrl, veboBaseUrl,
      autoHealDomains, remoteDomainFeedUrl,
    });
    if (saved) {
      xoilacScraper.clearCache();
      socoliveScraper.clearCache();
      gavangScraper.clearCache();
      veboScraper.clearCache();
      vlxxScraper.clearCache();
      viet69Scraper.clearCache();
      xnhauScraper.clearCache();
      qmhScraper.clearCache();
      heoavScraper.clearCache();
      phe69Scraper.clearCache();
      yumeiScraper.clearCache();
      footballScheduleService.clearCache();
      logoCache.clear();
      vlxxPosterCache.clear();
      yumeiPosterCache.clear();
      return res.json({ success: true, message: "Đã cập nhật cấu hình và làm mới bộ nhớ đệm!" });
    }
    return res.status(500).json({ success: false, message: "Không thể lưu cấu hình" });
  } catch (err) {
    return res.status(500).json({ success: false, message: err.message });
  }
});

// ============================================================================
// FOOTBALL HOME SCHEDULES (Vietnam Time GMT+7: MU 10 upcoming, Next Rounds, 10h Finished)
// ============================================================================
app.get("/api/football/home-schedules", async (req, res) => {
  try {
    const force = req.query.force === "1" || req.query.refresh === "1";
    const data = await footballScheduleService.getHomeSchedules({ forceRefresh: force });
    return res.json({ success: true, ...data });
  } catch (err) {
    console.error("[API] /api/football/home-schedules error:", err.message);
    return res.status(500).json({ success: false, error: err.message });
  }
});

// ============================================================================
// SMART DOMAIN AUTO-HEALER ADMIN ENDPOINTS
// ============================================================================
app.get("/api/domains/health", authService.requireAuth, (req, res) => {
  return res.json({ success: true, ...domainManager.getHealthSnapshot() });
});

app.post("/api/domains/scan", authService.requireAuth, async (req, res) => {
  try {
    const forceHeal = !!(req.body && req.body.forceHeal);
    const snapshot = await domainManager.scanAll({ allowHeal: true, forceHeal });
    return res.json({ success: true, ...snapshot });
  } catch (err) {
    return res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/domains/heal/:siteKey", authService.requireAuth, async (req, res) => {
  try {
    const siteKey = String(req.params.siteKey || "").trim().toLowerCase();
    if (!domainManager.SITES[siteKey]) {
      return res.status(400).json({ success: false, error: "Nguồn không hợp lệ" });
    }
    const result = await domainManager.healSite(siteKey, { force: true });
    const snapshot = domainManager.getHealthSnapshot();
    return res.json({ success: true, result, ...snapshot });
  } catch (err) {
    return res.status(500).json({ success: false, error: err.message });
  }
});

app.post("/api/domains/candidates", authService.requireAuth, (req, res) => {
  try {
    const { siteKey, candidates, autoHealDomains, remoteDomainFeedUrl } = req.body || {};
    if (siteKey && Array.isArray(candidates)) {
      domainManager.updateCandidates(siteKey, candidates);
    }
    if (typeof autoHealDomains === "boolean" || typeof remoteDomainFeedUrl === "string") {
      config.saveConfig({ autoHealDomains, remoteDomainFeedUrl });
    }
    return res.json({ success: true, ...domainManager.getHealthSnapshot() });
  } catch (err) {
    return res.status(500).json({ success: false, error: err.message });
  }
});

// ============================================================================
// USER DATA SYNC (Cross-Device) - In-Memory Cache + Async Atomic Disk Flush
// ============================================================================
const USER_DATA_DIR = path.join(__dirname, "user_data");
if (!fs.existsSync(USER_DATA_DIR)) fs.mkdirSync(USER_DATA_DIR, { recursive: true });

const syncMemoryCache = new Map();
const syncWriteChains = new Map();

function getSyncFilePath(syncKey) {
  const hash = crypto.createHash("sha256").update(String(syncKey)).digest("hex").slice(0, 16);
  return path.join(USER_DATA_DIR, `sync_${hash}.json`);
}

function parseIsoEpochMs(str) {
  if (!str) return 0;
  const ms = Date.parse(String(str));
  return Number.isNaN(ms) ? 0 : ms;
}

function normalizeTombstoneMap(rawMap, rawIds, fallbackIso) {
  const map = {};
  if (rawMap && typeof rawMap === "object" && !Array.isArray(rawMap)) {
    for (const [k, v] of Object.entries(rawMap)) {
      if (k) map[k] = typeof v === "string" && v ? v : fallbackIso;
    }
  }
  if (Array.isArray(rawIds)) {
    for (const id of rawIds) {
      if (id && !map[id]) {
        map[id] = fallbackIso;
      }
    }
  }
  return map;
}

async function readSyncData(syncKey) {
  const key = String(syncKey);
  if (syncMemoryCache.has(key)) {
    return syncMemoryCache.get(key);
  }
  const filePath = getSyncFilePath(key);
  let loaded = {
    history: [],
    favorites: [],
    deletedHistoryIds: [],
    deletedFavoriteIds: [],
    deletedHistoryMap: {},
    deletedFavoriteMap: {},
    lastSyncAt: null,
  };
  try {
    const raw = await fs.promises.readFile(filePath, "utf8");
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object") {
      loaded = { ...loaded, ...parsed };
    }
  } catch (e) {
    if (e && e.code !== "ENOENT") {
      console.error("Error reading sync data:", e.message);
    }
  }
  if (syncMemoryCache.size > 200) {
    const firstKey = syncMemoryCache.keys().next().value;
    if (firstKey !== undefined) syncMemoryCache.delete(firstKey);
  }
  syncMemoryCache.set(key, loaded);
  return loaded;
}

function scheduleWriteSyncData(syncKey, data) {
  const key = String(syncKey);
  data.lastSyncAt = new Date().toISOString();
  syncMemoryCache.set(key, data);

  const filePath = getSyncFilePath(key);
  const serialized = JSON.stringify(data, null, 2);
  const prevChain = syncWriteChains.get(key) || Promise.resolve();
  const nextChain = prevChain
    .catch(() => {})
    .then(async () => {
      const tmpPath = `${filePath}.tmp.${process.pid}.${Date.now()}`;
      try {
        await fs.promises.writeFile(tmpPath, serialized, "utf8");
        await fs.promises.rename(tmpPath, filePath);
      } catch (e) {
        console.error("Error writing sync data:", e.message);
        try {
          await fs.promises.unlink(tmpPath);
        } catch (_) {}
      }
    });
  syncWriteChains.set(key, nextChain);
}

app.get("/api/user/sync", async (req, res) => {
  const syncKey = req.query.key || req.headers["x-sync-key"] || "3105";
  if (!syncKey || String(syncKey).length < 2) {
    return res.status(400).json({ success: false, error: "Missing or invalid sync key" });
  }
  const data = await readSyncData(syncKey);
  res.json({ success: true, data });
});

app.post("/api/user/sync", async (req, res) => {
  const syncKey = req.body.key || req.headers["x-sync-key"] || "3105";
  if (!syncKey || String(syncKey).length < 2) {
    return res.status(400).json({ success: false, error: "Missing or invalid sync key" });
  }

  const incoming = req.body || {};
  const existing = await readSyncData(syncKey);
  const nowIso = new Date().toISOString();
  const fallbackOldIso = existing.lastSyncAt || nowIso;

  const deletedHistoryMap = normalizeTombstoneMap(
    existing.deletedHistoryMap,
    existing.deletedHistoryIds,
    fallbackOldIso
  );
  const deletedFavMap = normalizeTombstoneMap(
    existing.deletedFavoriteMap,
    existing.deletedFavoriteIds,
    fallbackOldIso
  );

  for (const delId of (incoming.deletedHistoryIds || [])) {
    if (delId) {
      deletedHistoryMap[delId] = nowIso;
    }
  }
  for (const delId of (incoming.deletedFavoriteIds || [])) {
    if (delId) {
      deletedFavMap[delId] = nowIso;
    }
  }

  // Merge history: timestamped tombstones prevent stale devices from resurrecting deleted items
  const historyMap = new Map();
  for (const item of (existing.history || [])) {
    if (item && item.id && !deletedHistoryMap[item.id]) {
      historyMap.set(item.id, item);
    }
  }
  for (const item of (incoming.history || [])) {
    if (!item || !item.id) continue;
    const delAt = deletedHistoryMap[item.id];
    const itemMs = parseIsoEpochMs(item.updatedAt);
    if (delAt) {
      const delMs = parseIsoEpochMs(delAt);
      // Only revive if this item was genuinely watched AFTER the deletion timestamp
      if (itemMs > delMs) {
        delete deletedHistoryMap[item.id];
      } else {
        continue;
      }
    }
    const prev = historyMap.get(item.id);
    if (!prev || itemMs >= parseIsoEpochMs(prev.updatedAt)) {
      historyMap.set(item.id, item);
    }
  }
  for (const delId of Object.keys(deletedHistoryMap)) {
    historyMap.delete(delId);
  }

  // Merge favorites: timestamped tombstones prevent stale resurrection while allowing true re-favorite
  const favMap = new Map();
  for (const item of (existing.favorites || [])) {
    if (item && item.id && !deletedFavMap[item.id]) {
      favMap.set(item.id, item);
    }
  }
  for (const item of (incoming.favorites || [])) {
    if (!item || !item.id) continue;
    const delAt = deletedFavMap[item.id];
    const itemMs = parseIsoEpochMs(item.createdAt);
    if (delAt) {
      const delMs = parseIsoEpochMs(delAt);
      if (itemMs > delMs) {
        delete deletedFavMap[item.id];
      } else {
        continue;
      }
    }
    const prev = favMap.get(item.id);
    if (!prev || itemMs >= parseIsoEpochMs(prev.createdAt)) {
      favMap.set(item.id, item);
    }
  }
  for (const delId of Object.keys(deletedFavMap)) {
    favMap.delete(delId);
  }

  const sortedHistory = Array.from(historyMap.values())
    .sort((a, b) => parseIsoEpochMs(b.updatedAt) - parseIsoEpochMs(a.updatedAt))
    .slice(0, 500);
  const sortedFavorites = Array.from(favMap.values())
    .sort((a, b) => parseIsoEpochMs(b.createdAt) - parseIsoEpochMs(a.createdAt))
    .slice(0, 500);

  // Cap tombstone maps to most recent 500 entries
  const trimTombstones = (mapObj) => {
    const entries = Object.entries(mapObj)
      .sort((a, b) => parseIsoEpochMs(b[1]) - parseIsoEpochMs(a[1]))
      .slice(0, 500);
    const trimmed = {};
    for (const [k, v] of entries) trimmed[k] = v;
    return trimmed;
  };
  const trimmedHistoryTombstones = trimTombstones(deletedHistoryMap);
  const trimmedFavTombstones = trimTombstones(deletedFavMap);

  const merged = {
    history: sortedHistory,
    favorites: sortedFavorites,
    deletedHistoryIds: Object.keys(trimmedHistoryTombstones),
    deletedFavoriteIds: Object.keys(trimmedFavTombstones),
    deletedHistoryMap: trimmedHistoryTombstones,
    deletedFavoriteMap: trimmedFavTombstones,
  };

  scheduleWriteSyncData(syncKey, merged);
  res.json({ success: true, data: merged });
});

app.post("/api/test-domain", authService.requireAuth, async (req, res) => {
  try {
    const { type, url } = req.body;
    if (!url) return res.status(400).json({ success: false, error: "Vui lòng cung cấp URL" });

    let cleanUrl = url.trim().replace(/\/+$/, "");
    if (!cleanUrl.startsWith("http://") && !cleanUrl.startsWith("https://")) {
      cleanUrl = "https://" + cleanUrl;
    }

    try {
      await assertSafeUrl(cleanUrl);
    } catch (ssrfErr) {
      return res.status(ssrfErr.statusCode || 403).json({ success: false, error: "URL không được phép kiểm tra (IP/host nội bộ)" });
    }

    let finalOrigin = null;

    if (type === "xoilac") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": xoilacScraper.USER_AGENT,
          "Accept-Language": "vi,en-US;q=0.9,en;q=0.8",
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const links = $("a[href*=\"/truc-tiep/\"]");
      if (links.length > 0) {
        return res.json({ success: true, count: links.length, redirectedUrl: finalOrigin });
      } else {
        return res.json({ success: false, error: "Trang web phản hồi nhưng không tìm thấy link trận đấu (/truc-tiep/)" });
      }
    } else if (type === "vlxx") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": vlxxScraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $("#video-list .video-item, .video-item");
      return res.json({ success: true, count: items.length || 1, redirectedUrl: finalOrigin });
    } else if (type === "viet69") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": viet69Scraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $(".item-video, .clip-link");
      return res.json({ success: true, count: items.length || 1, redirectedUrl: finalOrigin });
    } else if (type === "xnhau") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": xnhauScraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $(".list-videos .item");
      return res.json({ success: true, count: items.length || 1, redirectedUrl: finalOrigin });
    } else if (type === "qmh") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": qmhScraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $(".item-video, .clip-link");
      return res.json({ success: true, count: items.length || 1, redirectedUrl: finalOrigin });
    } else if (type === "heoav") {
      const response = await axios.get(cleanUrl + "/phim-moi/", {
        headers: {
          "User-Agent": heoavScraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $("article.thumb-block, article.video-preview-item");
      return res.json({ success: true, count: items.length || 1, redirectedUrl: finalOrigin });
    } else if (type === "phe69") {
      const response = await axios.get(cleanUrl + "/", {
        headers: {
          "User-Agent": phe69Scraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $("article.thumb-block, article.loop-video, article.video-preview-item");
      return res.json({ success: true, count: items.length || 1, redirectedUrl: finalOrigin });
    } else if (type === "yumei") {
      const response = await axios.get(cleanUrl + "/thu-vien", {
        headers: {
          "RSC": "1",
          "User-Agent": yumeiScraper.USER_AGENT,
        },
        timeout: 8000,
      });
      const dataStr = String(response.data);
      const hasContent = dataStr.includes("Pokemon") || dataStr.includes("thu-vien");
      if (hasContent) {
        return res.json({ success: true, count: 4 });
      } else {
        return res.json({ success: false, error: "Không lấy được dữ liệu thư viện từ domain này" });
      }
    } else if (type === "socolive") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": socoliveScraper.USER_AGENT,
          "Accept-Language": "vi,en-US;q=0.9,en;q=0.8",
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $(".match-item, [data-match-id], a[href*=\"/truc-tiep/\"]");
      if (items.length > 0) {
        return res.json({ success: true, count: items.length, redirectedUrl: finalOrigin });
      } else {
        return res.json({ success: false, error: "Trang web phản hồi nhưng không tìm thấy danh sách trận đấu của Socolive" });
      }
    } else if (type === "gavang") {
      const response = await axios.get(cleanUrl + "/wp-json/gavang33live/v1/matches?gavang33live_v=2.0.13.24", {
        headers: {
          "User-Agent": gavangScraper.USER_AGENT,
          "Referer": cleanUrl,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      if (response.data && response.data.success && Array.isArray(response.data.data)) {
        return res.json({ success: true, count: response.data.data.length, redirectedUrl: finalOrigin });
      } else {
        return res.json({ success: false, error: "Không tìm thấy dữ liệu trận đấu Gà Vàng từ domain này" });
      }
    } else if (type === "vebo") {
      const response = await axios.get(cleanUrl, {
        headers: {
          "User-Agent": veboScraper.USER_AGENT,
        },
        timeout: 8000,
        maxRedirects: 5,
      });
      if (response.request && response.request.res && response.request.res.responseUrl) {
        try {
          const fo = new URL(response.request.res.responseUrl).origin;
          if (fo !== new URL(cleanUrl).origin) finalOrigin = fo;
        } catch (e) {}
      }
      const $ = cheerio.load(response.data);
      const items = $(".match-football-item, .grid-matches__item");
      if (items.length > 0) {
        return res.json({ success: true, count: items.length, redirectedUrl: finalOrigin });
      } else {
        return res.json({ success: false, error: "Không tìm thấy danh sách trận đấu Về Bờ từ domain này" });
      }
    }

    return res.status(400).json({ success: false, error: "Loại domain không hợp lệ" });
  } catch (err) {
    return res.json({ success: false, error: err.message });
  }
});

// -------------------------------------------------------------
// DYNAMIC SVG THUMBNAIL GENERATORS
// -------------------------------------------------------------

// 1. VLXX Card SVG
app.get("/thumb/vlxx/:id.svg", async (req, res) => {
  try {
    const rawId = req.params.id.replace(/\.svg$/, "");
    const [info, posterB64] = await Promise.all([
      vlxxScraper.getVideoInfo(rawId),
      getVlxxPosterBase64(rawId),
    ]);

    const title = info.title || "Video " + rawId;
    const ribbon = info.ribbon || "";

    const lines = splitTextLines(title, 34, 3);
    let lineTags = "";
    if (lines.length === 1) {
      lineTags = "<text x=\"24\" y=\"325\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"24\" font-weight=\"800\" filter=\"url(#drop-shadow)\">" + escapeXml(lines[0]) + "</text>";
    } else if (lines.length === 2) {
      lineTags = "<text x=\"24\" y=\"300\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"22\" font-weight=\"800\" filter=\"url(#drop-shadow)\">" + escapeXml(lines[0]) + "</text>" +
        "<text x=\"24\" y=\"332\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"22\" font-weight=\"800\" filter=\"url(#drop-shadow)\">" + escapeXml(lines[1]) + "</text>";
    } else {
      lineTags = "<text x=\"24\" y=\"278\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"20\" font-weight=\"800\" filter=\"url(#drop-shadow)\">" + escapeXml(lines[0]) + "</text>" +
        "<text x=\"24\" y=\"308\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"20\" font-weight=\"800\" filter=\"url(#drop-shadow)\">" + escapeXml(lines[1]) + "</text>" +
        "<text x=\"24\" y=\"338\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"20\" font-weight=\"800\" filter=\"url(#drop-shadow)\">" + escapeXml(lines[2]) + "</text>";
    }

    const imageTag = posterB64
      ? "<image href=\"" + posterB64 + "\" x=\"0\" y=\"0\" width=\"640\" height=\"360\" preserveAspectRatio=\"xMidYMid slice\" />"
      : "<rect width=\"640\" height=\"360\" fill=\"#0f172a\" />";

    let ribbonTag = "";
    if (ribbon) {
      const ribbonWidth = Math.min(Math.max(ribbon.length * 12 + 24, 64), 200);
      ribbonTag = "<rect x=\"18\" y=\"16\" width=\"" + ribbonWidth + "\" height=\"32\" rx=\"8\" fill=\"#e11d48\" fill-opacity=\"0.95\" stroke=\"#ffffff\" stroke-width=\"1.5\" />" +
        "<text x=\"" + (18 + ribbonWidth / 2) + "\" y=\"38\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"15\" font-weight=\"900\" text-anchor=\"middle\">" +
        escapeXml(ribbon.toUpperCase()) + "</text>";
    }

    const svg = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" +
"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"640\" height=\"360\" viewBox=\"0 0 640 360\">\n" +
"  <defs>\n" +
"    <linearGradient id=\"bottomGrad\" x1=\"0%\" y1=\"0%\" x2=\"0%\" y2=\"100%\">\n" +
"      <stop offset=\"0%\" stop-color=\"#000000\" stop-opacity=\"0\" />\n" +
"      <stop offset=\"35%\" stop-color=\"#050811\" stop-opacity=\"0.75\" />\n" +
"      <stop offset=\"100%\" stop-color=\"#050811\" stop-opacity=\"0.98\" />\n" +
"    </linearGradient>\n" +
"    <filter id=\"drop-shadow\" x=\"-10%\" y=\"-10%\" width=\"120%\" height=\"120%\">\n" +
"      <feDropShadow dx=\"0\" dy=\"2\" stdDeviation=\"3\" flood-color=\"#000000\" flood-opacity=\"0.9\"/>\n" +
"    </filter>\n" +
"    <clipPath id=\"card-round\">\n" +
"      <rect width=\"640\" height=\"360\" rx=\"16\" />\n" +
"    </clipPath>\n" +
"  </defs>\n\n" +
"  <g clip-path=\"url(#card-round)\">\n" +
"    " + imageTag + "\n" +
"    <rect x=\"0\" y=\"140\" width=\"640\" height=\"220\" fill=\"url(#bottomGrad)\" />\n" +
"    " + ribbonTag + "\n" +
"    " + lineTags + "\n" +
"  </g>\n\n" +
"  <rect width=\"640\" height=\"360\" rx=\"16\" fill=\"none\" stroke=\"#334155\" stroke-width=\"2\" />\n" +
"</svg>";

    res.setHeader("Content-Type", "image/svg+xml; charset=utf-8");
    res.setHeader("Cache-Control", "public, max-age=86400");
    return res.send(svg);
  } catch (err) {
    console.error("Error rendering VLXX SVG:", err.message);
    return res.status(500).send("Error");
  }
});

// VLXX Direct JPG Thumbnail Proxy (Zero disk write, lightweight stream pipe)
app.get("/thumb/vlxx/:id.jpg", async (req, res) => {
  try {
    const rawId = req.params.id.replace(/\.jpg$/, "");
    const currentBase = vlxxScraper.getBaseUrl();
    const url = `${currentBase}/img/${rawId}.jpg`;
    const imgRes = await axios.get(url, {
      responseType: "stream",
      headers: {
        "User-Agent": vlxxScraper.USER_AGENT,
      },
      timeout: 8000,
    });
    res.setHeader("Content-Type", "image/jpeg");
    res.setHeader("Cache-Control", "public, max-age=604800");
    res.setHeader("X-Accel-Buffering", "no");
    imgRes.data.on("error", () => {
      if (!res.headersSent) res.status(404).end();
      else res.end();
    });
    req.on("close", () => {
      try { imgRes.data.destroy(); } catch (_) {}
    });
    return imgRes.data.pipe(res);
  } catch (err) {
    return res.status(404).send("Image not found");
  }
});

// 2. Xôi Lạc Card SVG (Extra Large +50% & Team Highlights)
app.get("/thumb/xoilac/:slug.svg", async (req, res) => {
  try {
    const { slug } = req.params;
    const details = await xoilacScraper.getMatchDetails(slug);
    const home = details.homeTeam || "Đội nhà";
    const away = details.awayTeam || "Đội khách";
    const league = details.league || "Bóng đá";
    const time = details.time || "Trực tiếp";
    const priority = details.priority || xoilacScraper.getTeamPriority(details);

    const [homeLogoB64, awayLogoB64] = await Promise.all([
      getLogoBase64(details.homeLogo),
      getLogoBase64(details.awayLogo),
    ]);

    const homeLogoTag = homeLogoB64
      ? "<image href=\"" + homeLogoB64 + "\" x=\"92\" y=\"80\" width=\"125\" height=\"125\" preserveAspectRatio=\"xMidYMid meet\"/>"
      : "<text x=\"155\" y=\"150\" fill=\"#64748b\" font-family=\"sans-serif\" font-size=\"54\" text-anchor=\"middle\">🛡️</text>";

    const awayLogoTag = awayLogoB64
      ? "<image href=\"" + awayLogoB64 + "\" x=\"422\" y=\"80\" width=\"125\" height=\"125\" preserveAspectRatio=\"xMidYMid meet\"/>"
      : "<text x=\"485\" y=\"150\" fill=\"#64748b\" font-family=\"sans-serif\" font-size=\"54\" text-anchor=\"middle\">🛡️</text>";

    const borderColor = priority.color || "#334155";
    const borderWidth = priority.level === 1 ? "4.5" : (priority.level === 2 ? "3.5" : "2.5");
    const topBadgeBg = priority.badgeBg || "#1e293b";
    const topTextColor = priority.textColor || "#38bdf8";
    
    let topText = "🏆 " + league.toUpperCase() + "  •  ⏱️ " + time;
    if (priority.badgeText) {
      topText = priority.badgeText + " • ⏱️ " + time;
    }

    const svg = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" +
"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"640\" height=\"360\" viewBox=\"0 0 640 360\">\n" +
"  <defs>\n" +
"    <linearGradient id=\"bg\" x1=\"0%\" y1=\"0%\" x2=\"100%\" y2=\"100%\">\n" +
"      <stop offset=\"0%\" stop-color=\"#050811\"/>\n" +
"      <stop offset=\"50%\" stop-color=\"#0d1527\"/>\n" +
"      <stop offset=\"100%\" stop-color=\"#050811\"/>\n" +
"    </linearGradient>\n" +
"    <linearGradient id=\"vs\" x1=\"0%\" y1=\"0%\" x2=\"100%\" y2=\"100%\">\n" +
"      <stop offset=\"0%\" stop-color=\"#ef4444\"/>\n" +
"      <stop offset=\"100%\" stop-color=\"#f97316\"/>\n" +
"    </linearGradient>\n" +
"  </defs>\n\n" +
"  <rect width=\"640\" height=\"360\" rx=\"24\" fill=\"url(#bg)\" stroke=\"" + borderColor + "\" stroke-width=\"" + borderWidth + "\"/>\n" +
"  <rect x=\"12\" y=\"10\" width=\"616\" height=\"56\" rx=\"28\" fill=\"" + topBadgeBg + "\" fill-opacity=\"0.95\" stroke=\"#475569\" stroke-width=\"2\"/>\n" +
"  <text x=\"320\" y=\"46\" fill=\"" + topTextColor + "\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"23\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    " + escapeXml(topText) + "\n" +
"  </text>\n\n" +
"  <rect x=\"12\" y=\"72\" width=\"286\" height=\"224\" rx=\"20\" fill=\"#1e293b\" fill-opacity=\"0.8\" stroke=\"#334155\" stroke-width=\"2\"/>\n" +
"  " + homeLogoTag + "\n" +
"  <text x=\"155\" y=\"238\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"28\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    " + escapeXml(home) + "\n" +
"  </text>\n" +
"  <text x=\"155\" y=\"272\" fill=\"#94a3b8\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"15\" font-weight=\"800\" text-anchor=\"middle\">\n" +
"    CHỦ NHÀ\n" +
"  </text>\n\n" +
"  <circle cx=\"320\" cy=\"180\" r=\"42\" fill=\"url(#vs)\" stroke=\"#ffffff\" stroke-width=\"3\"/>\n" +
"  <text x=\"320\" y=\"190\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"28\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    VS\n" +
"  </text>\n\n" +
"  <rect x=\"342\" y=\"72\" width=\"286\" height=\"224\" rx=\"20\" fill=\"#1e293b\" fill-opacity=\"0.8\" stroke=\"#334155\" stroke-width=\"2\"/>\n" +
"  " + awayLogoTag + "\n" +
"  <text x=\"485\" y=\"238\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"28\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    " + escapeXml(away) + "\n" +
"  </text>\n" +
"  <text x=\"485\" y=\"272\" fill=\"#94a3b8\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"15\" font-weight=\"800\" text-anchor=\"middle\">\n" +
"    ĐỘI KHÁCH\n" +
"  </text>\n\n" +
"  <rect x=\"140\" y=\"304\" width=\"360\" height=\"48\" rx=\"24\" fill=\"#dc2626\"/>\n" +
"  <circle cx=\"175\" cy=\"328\" r=\"8\" fill=\"#ffffff\"/>\n" +
"  <text x=\"330\" y=\"335\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"20\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    TRỰC TIẾP • XÔI LẠC TV\n" +
"  </text>\n" +
"</svg>";

    res.setHeader("Content-Type", "image/svg+xml; charset=utf-8");
    res.setHeader("Cache-Control", "public, max-age=300");
    return res.send(svg);
  } catch (err) {
    console.error("Error rendering SVG:", err.message);
    return res.status(500).send("Error");
  }
});

// 2b. Socolive Card SVG (Team Highlights & Direct Match Banner)
app.get("/thumb/socolive/:slug.svg", async (req, res) => {
  try {
    const { slug } = req.params;
    const details = await socoliveScraper.getMatchDetails(slug);
    const home = details.homeTeam || "Đội nhà";
    const away = details.awayTeam || "Đội khách";
    const league = details.league || "Bóng đá";
    const time = details.time || "Trực tiếp";
    const priority = details.priority || socoliveScraper.getTeamPriority(details);

    const [homeLogoB64, awayLogoB64] = await Promise.all([
      getLogoBase64(details.homeLogo),
      getLogoBase64(details.awayLogo),
    ]);

    const homeLogoTag = homeLogoB64
      ? "<image href=\"" + homeLogoB64 + "\" x=\"92\" y=\"80\" width=\"125\" height=\"125\" preserveAspectRatio=\"xMidYMid meet\"/>"
      : "<text x=\"155\" y=\"150\" fill=\"#64748b\" font-family=\"sans-serif\" font-size=\"54\" text-anchor=\"middle\">🛡️</text>";

    const awayLogoTag = awayLogoB64
      ? "<image href=\"" + awayLogoB64 + "\" x=\"422\" y=\"80\" width=\"125\" height=\"125\" preserveAspectRatio=\"xMidYMid meet\"/>"
      : "<text x=\"485\" y=\"150\" fill=\"#64748b\" font-family=\"sans-serif\" font-size=\"54\" text-anchor=\"middle\">🛡️</text>";

    const borderColor = priority.color || "#06b6d4";
    const borderWidth = priority.level === 1 ? "4.5" : (priority.level === 2 ? "3.5" : "2.5");
    const topBadgeBg = priority.badgeBg || "#083344";
    const topTextColor = priority.textColor || "#22d3ee";
    
    let topText = "🏆 " + league.toUpperCase() + "  •  ⏱️ " + time;
    if (priority.badgeText) {
      topText = priority.badgeText + " • ⏱️ " + time;
    }

    const svg = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" +
"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"640\" height=\"360\" viewBox=\"0 0 640 360\">\n" +
"  <defs>\n" +
"    <linearGradient id=\"bg\" x1=\"0%\" y1=\"0%\" x2=\"100%\" y2=\"100%\">\n" +
"      <stop offset=\"0%\" stop-color=\"#050811\"/>\n" +
"      <stop offset=\"50%\" stop-color=\"#082f49\"/>\n" +
"      <stop offset=\"100%\" stop-color=\"#050811\"/>\n" +
"    </linearGradient>\n" +
"    <linearGradient id=\"vs\" x1=\"0%\" y1=\"0%\" x2=\"100%\" y2=\"100%\">\n" +
"      <stop offset=\"0%\" stop-color=\"#06b6d4\"/>\n" +
"      <stop offset=\"100%\" stop-color=\"#3b82f6\"/>\n" +
"    </linearGradient>\n" +
"  </defs>\n\n" +
"  <rect width=\"640\" height=\"360\" rx=\"24\" fill=\"url(#bg)\" stroke=\"" + borderColor + "\" stroke-width=\"" + borderWidth + "\"/>\n" +
"  <rect x=\"12\" y=\"10\" width=\"616\" height=\"56\" rx=\"28\" fill=\"" + topBadgeBg + "\" fill-opacity=\"0.95\" stroke=\"#475569\" stroke-width=\"2\"/>\n" +
"  <text x=\"320\" y=\"46\" fill=\"" + topTextColor + "\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"23\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    " + escapeXml(topText) + "\n" +
"  </text>\n\n" +
"  <rect x=\"12\" y=\"72\" width=\"286\" height=\"224\" rx=\"20\" fill=\"#1e293b\" fill-opacity=\"0.8\" stroke=\"#334155\" stroke-width=\"2\"/>\n" +
"  " + homeLogoTag + "\n" +
"  <text x=\"155\" y=\"238\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"28\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    " + escapeXml(home) + "\n" +
"  </text>\n" +
"  <text x=\"155\" y=\"272\" fill=\"#94a3b8\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"15\" font-weight=\"800\" text-anchor=\"middle\">\n" +
"    CHỦ NHÀ\n" +
"  </text>\n\n" +
"  <circle cx=\"320\" cy=\"180\" r=\"42\" fill=\"url(#vs)\" stroke=\"#ffffff\" stroke-width=\"3\"/>\n" +
"  <text x=\"320\" y=\"190\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"28\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    VS\n" +
"  </text>\n\n" +
"  <rect x=\"342\" y=\"72\" width=\"286\" height=\"224\" rx=\"20\" fill=\"#1e293b\" fill-opacity=\"0.8\" stroke=\"#334155\" stroke-width=\"2\"/>\n" +
"  " + awayLogoTag + "\n" +
"  <text x=\"485\" y=\"238\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"28\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    " + escapeXml(away) + "\n" +
"  </text>\n" +
"  <text x=\"485\" y=\"272\" fill=\"#94a3b8\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"15\" font-weight=\"800\" text-anchor=\"middle\">\n" +
"    ĐỘI KHÁCH\n" +
"  </text>\n\n" +
"  <rect x=\"140\" y=\"304\" width=\"360\" height=\"48\" rx=\"24\" fill=\"#0284c7\"/>\n" +
"  <circle cx=\"175\" cy=\"328\" r=\"8\" fill=\"#ffffff\"/>\n" +
"  <text x=\"330\" y=\"335\" fill=\"#ffffff\" font-family=\"-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif\" font-size=\"20\" font-weight=\"900\" text-anchor=\"middle\">\n" +
"    TRỰC TIẾP • SOCOLIVE TV\n" +
"  </text>\n" +
"</svg>";

    res.setHeader("Content-Type", "image/svg+xml; charset=utf-8");
    res.setHeader("Cache-Control", "public, max-age=300");
    return res.send(svg);
  } catch (err) {
    console.error("Error rendering Socolive SVG:", err.message);
    return res.status(500).send("Error");
  }
});

// 3. Yumei Anime / Tokusatsu Card SVG (Web UI Card Banner style)
app.get("/thumb/yumei/:id.svg", async (req, res) => {
  try {
    const rawId = req.params.id.replace(/\.svg$/, "");
    let meta = yumeiScraper.getCardRegistry().get(rawId);

    // If not in registry (e.g. freshly restarted server), initialize registry
    if (!meta) {
      await yumeiScraper.getCatalog("yumei-all");
      meta = yumeiScraper.getCardRegistry().get(rawId);
    }

    let title = meta?.title;
    let badge = meta?.badge || "Anime";
    let subtitle = meta?.subtitle || "";
    let bgUrl = meta?.bgUrl;

    // Fallback if still not found
    if (!title) {
      const decodedPath = yumeiScraper.decodePathId(rawId);
      const parts = decodedPath.split("/").filter(Boolean);
      const lastPart = parts[parts.length - 1] || "Yumei Anime";
      title = lastPart.replace(/^\d+-/, "").replace(/-/g, " ");
      title = title.charAt(0).toUpperCase() + title.slice(1);
    }

    // Fetch poster base64 for reliable rendering across all Stremio platforms
    const posterB64 = await getYumeiPosterBase64(bgUrl);

    // Badge width & styling
    const badgeText = badge.length > 15 ? badge.slice(0, 15) : badge;
    const badgeWidth = Math.max(badgeText.length * 11 + 32, 84);

    // Title & Subtitle typography
    const titleFontSize = title.length > 18 ? 28 : 34;
    const titleLineHeight = titleFontSize + 6;
    const titleLines = splitTextLines(title, titleFontSize > 30 ? 16 : 22, 2);

    const subLines = subtitle ? splitTextLines(subtitle, 28, 2) : [];
    
    // Calculate vertical layout
    let titleY = 345;
    if (subLines.length === 0) {
      titleY = titleLines.length === 1 ? 430 : 395;
    } else if (titleLines.length === 2) {
      titleY = 315;
    }

    const titleTags = titleLines
      .map((line, idx) => `<text x="24" y="${titleY + idx * titleLineHeight}" fill="#ffffff" font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif" font-size="${titleFontSize}" font-weight="900" filter="url(#drop-shadow)">${escapeXml(line)}</text>`)
      .join("\n    ");

    const subY = titleY + (titleLines.length - 1) * titleLineHeight + 24;
    const subTags = subLines
      .map((line, idx) => `<text x="24" y="${subY + idx * 20}" fill="#cbd5e1" font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif" font-size="15" font-weight="500">${escapeXml(line)}</text>`)
      .join("\n    ");

    const linkY = subLines.length > 0 ? (subY + subLines.length * 20 + 16) : (titleY + (titleLines.length - 1) * titleLineHeight + 36);

    const imageTag = posterB64
      ? `<image href="${posterB64}" x="0" y="0" width="380" height="520" preserveAspectRatio="xMidYMid slice" />`
      : (bgUrl
          ? `<image href="${escapeXml(bgUrl)}" x="0" y="0" width="380" height="520" preserveAspectRatio="xMidYMid slice" />`
          : `<rect width="380" height="520" fill="#0f172a" />`);

    const svg = `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="380" height="520" viewBox="0 0 380 520">
  <defs>
    <linearGradient id="cardGrad" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#000000" stop-opacity="0.1" />
      <stop offset="35%" stop-color="#000000" stop-opacity="0.25" />
      <stop offset="65%" stop-color="#050811" stop-opacity="0.85" />
      <stop offset="100%" stop-color="#000000" stop-opacity="0.98" />
    </linearGradient>
    <filter id="drop-shadow" x="-10%" y="-10%" width="120%" height="120%">
      <feDropShadow dx="0" dy="3" stdDeviation="4" flood-color="#000000" flood-opacity="1"/>
    </filter>
    <clipPath id="card-clip">
      <rect width="380" height="520" rx="24" />
    </clipPath>
  </defs>

  <g clip-path="url(#card-clip)">
    ${imageTag}
    <rect x="0" y="0" width="380" height="520" fill="url(#cardGrad)" />
    
    <!-- Top-left badge pill -->
    <rect x="22" y="22" width="${badgeWidth}" height="38" rx="19" fill="#000000" fill-opacity="0.65" stroke="#ffffff" stroke-opacity="0.3" stroke-width="1.5" />
    <text x="${22 + badgeWidth / 2}" y="47" fill="#ffffff" font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif" font-size="16" font-weight="800" text-anchor="middle">${escapeXml(badgeText)}</text>

    <!-- Title, Subtitle, and Action -->
    ${titleTags}
    ${subTags}
    <text x="24" y="${linkY}" fill="#ffffff" font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif" font-size="16" font-weight="800">Đi đến →</text>
  </g>

  <!-- Border outline -->
  <rect width="380" height="520" rx="24" fill="none" stroke="#475569" stroke-width="2" />
</svg>`;

    res.setHeader("Content-Type", "image/svg+xml; charset=utf-8");
    res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
    return res.send(svg);
  } catch (err) {
    console.error("Error rendering Yumei SVG:", err.message);
    return res.status(500).send("Error");
  }
});

// -------------------------------------------------------------
// STREMIO ADDON SDK ROUTERS
// -------------------------------------------------------------

app.use("/vlxx", getRouter(vlxxAddon));
app.use("/viet69", getRouter(viet69Addon));
app.use("/xnhau", getRouter(xnhauAddon));
app.use("/qmh", getRouter(qmhAddon));
app.use("/heoav", getRouter(heoavAddon));
app.use("/phe69", getRouter(phe69Addon));
app.use("/xoilac", getRouter(xoilacAddon));
app.use("/socolive", getRouter(socoliveAddon));
app.use("/yumei", getRouter(yumeiAddon));
app.use(getRouter(unifiedAddon));

// -------------------------------------------------------------
// STREAM PLAYBACK PROXIES
// -------------------------------------------------------------

app.get("/thumb/viet69/:id.jpg", async (req, res) => {
  try {
    const rawId = req.params.id;
    const info = await viet69Scraper.getVideoInfo(rawId);
    if (info && info.poster) {
      return res.redirect(info.poster);
    }
    return res.status(404).send("Not found");
  } catch (e) {
    return res.status(404).send("Not found");
  }
});

app.get("/thumb/xnhau/:id.jpg", async (req, res) => {
  try {
    const rawId = req.params.id;
    const info = await xnhauScraper.getVideoInfo(rawId);
    if (info && info.poster) {
      return res.redirect(info.poster);
    }
    return res.status(404).send("Not found");
  } catch (e) {
    return res.status(404).send("Not found");
  }
});

app.get("/thumb/qmh/:id.jpg", async (req, res) => {
  try {
    const rawId = req.params.id;
    const info = await qmhScraper.getVideoInfo(rawId);
    if (info && info.poster) {
      return res.redirect(info.poster);
    }
    return res.status(404).send("Not found");
  } catch (e) {
    return res.status(404).send("Not found");
  }
});

app.get("/thumb/heoav/:id.jpg", async (req, res) => {
  try {
    const rawId = req.params.id;
    const info = await heoavScraper.getVideoInfo(rawId);
    if (info && info.poster) {
      return res.redirect(info.poster);
    }
    return res.status(404).send("Not found");
  } catch (e) {
    return res.status(404).send("Not found");
  }
});

app.get("/thumb/phe69/:id.jpg", async (req, res) => {
  try {
    const rawId = req.params.id;
    const info = await phe69Scraper.getVideoInfo(rawId);
    if (info && info.poster) {
      return res.redirect(info.poster);
    }
    return res.status(404).send("Not found");
  } catch (e) {
    return res.status(404).send("Not found");
  }
});

app.get("/hls/:id/:server/master.m3u8", async (req, res) => {
  try {
    const { id, server } = req.params;
    const rawUrl = await vlxxScraper.getRawManifestUrl(id, server);
    if (!rawUrl) {
      return res.status(404).send("Stream manifest not found");
    }

    const manifestRes = await axios.get(rawUrl, {
      headers: {
        "Referer": "https://play.vlstream.net/",
        "User-Agent": vlxxScraper.USER_AGENT,
      },
      timeout: 10000,
    });

    const host = process.env.BASE_HOST || "https://" + req.get("host");
    const lines = manifestRes.data.split("\n");
    const rewritten = lines.map((line) => {
      const trimmed = line.trim();
      if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) {
        return host + "/seg?u=" + encodeURIComponent(trimmed);
      }
      return line;
    }).join("\n");

    res.setHeader("Content-Type", "application/vnd.apple.mpegurl");
    res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
    res.setHeader("X-Accel-Buffering", "no");
    return res.send(rewritten);
  } catch (err) {
    console.error("Error generating HLS manifest:", err.message);
    return res.status(500).send("Error loading playlist");
  }
});

app.get(["/viet69/hls/:id/:server/master.m3u8", "/viet69/hls/:id/master.m3u8"], async (req, res) => {
  try {
    const { id } = req.params;
    const server = req.params.server || 2;
    const rawUrl = await viet69Scraper.getRawManifestUrl(id, server);
    if (!rawUrl) {
      return res.status(404).send("Stream manifest not found");
    }

    if (!rawUrl.includes(".m3u8")) {
      return res.redirect(rawUrl);
    }

    const manifestRes = await axios.get(rawUrl, {
      headers: {
        "Referer": "https://emb.cd-vs.com/",
        "User-Agent": viet69Scraper.USER_AGENT,
      },
      timeout: 10000,
    });

    const host = process.env.BASE_HOST || "https://" + req.get("host");
    const m3u8Base = rawUrl.substring(0, rawUrl.lastIndexOf("/") + 1);
    const lines = manifestRes.data.split("\n");
    const rewritten = lines.map((line) => {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) return line;
      let segUrl = trimmed;
      if (!segUrl.startsWith("http://") && !segUrl.startsWith("https://")) {
        segUrl = m3u8Base + segUrl;
      }
      return host + "/seg?u=" + encodeURIComponent(segUrl);
    }).join("\n");

    res.setHeader("Content-Type", "application/vnd.apple.mpegurl");
    res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
    res.setHeader("X-Accel-Buffering", "no");
    return res.send(rewritten);
  } catch (err) {
    console.error("Error generating Viet69 HLS manifest:", err.message);
    return res.status(500).send("Error loading playlist");
  }
});

app.get("/seg", async (req, res) => {
  try {
    const targetUrl = req.query.u;
    if (typeof targetUrl !== "string" || !targetUrl.trim()) {
      return res.status(400).send("Missing segment URL");
    }

    try {
      await assertSafeUrl(targetUrl);
    } catch (ssrfErr) {
      return res.status(ssrfErr.statusCode || 403).send(ssrfErr.message || "Blocked segment URL");
    }

    const segHeaders = {
      "User-Agent": vlxxScraper.USER_AGENT,
    };
    if (typeof req.query.r === "string" && req.query.r) {
      segHeaders["Referer"] = req.query.r;
    }

    const segRes = await axios.get(targetUrl, {
      responseType: "arraybuffer",
      headers: segHeaders,
      timeout: 15000,
      maxContentLength: 25 * 1024 * 1024, // 25 MB cap prevents OOM
      maxBodyLength: 25 * 1024 * 1024,
    });

    const buf = Buffer.from(segRes.data);

    // Tìm vị trí bắt đầu thực sự của gói MPEG-TS (chuẩn 188 bytes/packet, sync byte 0x47).
    // Tránh lỗi khớp nhầm chữ 'G' (0x47) trong header '\x89PNG' của CDN ibyteimg/VLXX khiến ExoPlayer/AVPlayer báo lỗi.
    let startSearch = 0;
    const iendIdx = buf.indexOf("IEND");
    if (iendIdx !== -1 && iendIdx + 8 < buf.length) {
      startSearch = iendIdx + 8;
    }

    let offset = startSearch;
    const maxScan = Math.min(buf.length - 188 * 2, startSearch + 16384);
    for (let i = startSearch; i < maxScan; i++) {
      if (buf[i] === 0x47 && buf[i + 188] === 0x47 && buf[i + 376] === 0x47) {
        offset = i;
        break;
      }
    }

    const tsBuf = offset > 0 ? buf.slice(offset) : buf;

    res.setHeader("Content-Type", "video/mp2t");
    res.setHeader("Content-Length", tsBuf.length);
    res.setHeader("Cache-Control", "public, max-age=86400");
    res.setHeader("X-Accel-Buffering", "no");
    return res.send(tsBuf);
  } catch (err) {
    console.error("Error proxying TS segment:", err.message);
    return res.status(502).send("Error proxying segment");
  }
});

app.get(["/xnhau/stream/:id/:server.mp4", "/xnhau/stream/:id/master.mp4", "/xnhau/stream/:id"], async (req, res) => {
  try {
    const { id } = req.params;
    const server = req.params.server || "1";
    const rawUrl = await xnhauScraper.getVideoStreamUrl(id, server);
    if (!rawUrl) {
      return res.status(404).send("Stream not found");
    }

    const reqHeaders = {
      "User-Agent": xnhauScraper.USER_AGENT,
      "Referer": xnhauScraper.getBaseUrl() + "/",
    };
    if (req.headers.range) {
      reqHeaders["Range"] = req.headers.range;
    }

    const streamRes = await axios({
      method: req.method === "HEAD" ? "HEAD" : "GET",
      url: rawUrl,
      headers: reqHeaders,
      responseType: "stream",
      timeout: 15000,
      maxRedirects: 5,
      validateStatus: (status) => status >= 200 && status < 400,
    });

    res.status(streamRes.status);
    const forwardHeaders = ["content-type", "content-length", "content-range", "accept-ranges"];
    for (const h of forwardHeaders) {
      if (streamRes.headers[h]) {
        res.setHeader(h, streamRes.headers[h]);
      }
    }
    res.setHeader("Access-Control-Allow-Origin", "*");
    res.setHeader("X-Accel-Buffering", "no");

    if (req.method === "HEAD") {
      streamRes.data.destroy();
      return res.end();
    }

    req.on("close", () => {
      if (streamRes.data && !streamRes.data.destroyed) {
        streamRes.data.destroy();
      }
    });

    return streamRes.data.pipe(res);
  } catch (err) {
    console.error("Error loading xNhau stream:", err.message);
    return res.status(500).send("Error loading stream");
  }
});

app.get(["/qmh/hls/:id/:server/master.m3u8", "/qmh/hls/:id/master.m3u8"], async (req, res) => {
  try {
    const { id } = req.params;
    const manifestInfo = await qmhScraper.getRawManifestUrl(id);
    if (!manifestInfo || !manifestInfo.url) {
      return res.status(404).send("Stream manifest not found");
    }

    const rawUrl = manifestInfo.url;
    if (!rawUrl.includes(".m3u8")) {
      return res.redirect(rawUrl);
    }

    const manifestRes = await axios.get(rawUrl, {
      headers: {
        "Referer": manifestInfo.referer || "https://streamvl.online/",
        "User-Agent": qmhScraper.USER_AGENT,
      },
      timeout: 10000,
    });

    const host = process.env.BASE_HOST || "https://" + req.get("host");
    const m3u8Base = rawUrl.substring(0, rawUrl.lastIndexOf("/") + 1);
    const lines = manifestRes.data.split("\n");
    const rewritten = lines.map((line) => {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) return line;
      let segUrl = trimmed;
      if (!segUrl.startsWith("http://") && !segUrl.startsWith("https://")) {
        segUrl = m3u8Base + segUrl;
      }
      return host + "/seg?u=" + encodeURIComponent(segUrl);
    }).join("\n");

    res.setHeader("Content-Type", "application/vnd.apple.mpegurl");
    res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
    res.setHeader("X-Accel-Buffering", "no");
    return res.send(rewritten);
  } catch (err) {
    console.error("Error generating QMH HLS manifest:", err.message);
    return res.status(500).send("Error loading playlist");
  }
});

app.get(["/heoav/hls/:id/:server/master.m3u8", "/heoav/hls/:id/master.m3u8"], async (req, res) => {
  try {
    const { id } = req.params;
    const manifestInfo = await heoavScraper.getRawManifestUrl(id);
    if (!manifestInfo || !manifestInfo.url) {
      return res.status(404).send("Stream manifest not found");
    }

    const rawUrl = manifestInfo.url;
    const referer = manifestInfo.referer || (heoavScraper.getBaseUrl() + "/");

    const manifestRes = await axios.get(rawUrl, {
      headers: {
        "Referer": referer,
        "User-Agent": heoavScraper.USER_AGENT,
      },
      timeout: 12000,
    });

    const manifestText = typeof manifestRes.data === "string" ? manifestRes.data : String(manifestRes.data || "");
    if (!manifestText.includes("#EXTM3U")) {
      return res.status(404).send("Invalid HLS manifest");
    }

    const host = process.env.BASE_HOST || "https://" + req.get("host");
    const lines = manifestText.split(/\r?\n/);
    const rewritten = lines.map((line) => {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) return line;
      let segUrl = trimmed;
      try {
        segUrl = new URL(trimmed, rawUrl).toString();
      } catch (e) {}
      return host + "/seg?u=" + encodeURIComponent(segUrl) + "&r=" + encodeURIComponent(referer);
    }).join("\n");

    res.setHeader("Content-Type", "application/vnd.apple.mpegurl");
    res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
    res.setHeader("X-Accel-Buffering", "no");
    return res.send(rewritten);
  } catch (err) {
    console.error("Error generating HeoAV HLS manifest:", err.message);
    return res.status(500).send("Error loading playlist");
  }
});

app.get(["/phe69/hls/:id/:server/master.m3u8", "/phe69/hls/:id/master.m3u8"], async (req, res) => {
  try {
    const { id } = req.params;
    const manifestInfo = await phe69Scraper.getRawManifestUrl(id);
    if (!manifestInfo || !manifestInfo.url) {
      return res.status(404).send("Stream manifest not found");
    }

    let rawUrl = manifestInfo.url;
    if (!rawUrl.includes(".m3u8")) {
      return res.redirect(rawUrl);
    }

    const referer = manifestInfo.referer || (phe69Scraper.getBaseUrl() + "/");
    const fetchManifest = async (url) => {
      const r = await axios.get(url, {
        headers: {
          "Referer": referer,
          "User-Agent": phe69Scraper.USER_AGENT,
        },
        timeout: 12000,
      });
      return typeof r.data === "string" ? r.data : String(r.data || "");
    };

    let manifestText = await fetchManifest(rawUrl);
    if (!manifestText.includes("#EXTM3U")) {
      return res.status(404).send("Invalid HLS manifest");
    }

    // If master playlist contains variants, resolve the highest-bandwidth media playlist
    if (manifestText.includes("#EXT-X-STREAM-INF")) {
      const rawLines = manifestText.split(/\r?\n/);
      let bestUrl = null;
      let bestBw = -1;
      for (let i = 0; i < rawLines.length; i++) {
        const line = rawLines[i].trim();
        if (line.startsWith("#EXT-X-STREAM-INF")) {
          const bwMatch = line.match(/BANDWIDTH=(\d+)/i);
          const bw = bwMatch ? parseInt(bwMatch[1], 10) : 0;
          const nextLine = (rawLines[i + 1] || "").trim();
          if (nextLine && !nextLine.startsWith("#") && bw >= bestBw) {
            bestBw = bw;
            try {
              bestUrl = new URL(nextLine, rawUrl).toString();
            } catch (e) {
              bestUrl = nextLine;
            }
          }
        }
      }
      if (bestUrl) {
        rawUrl = bestUrl;
        manifestText = await fetchManifest(rawUrl);
      }
    }

    const host = process.env.BASE_HOST || "https://" + req.get("host");
    const lines = manifestText.split(/\r?\n/);
    const rewritten = lines.map((line) => {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) return line;
      let segUrl = trimmed;
      try {
        segUrl = new URL(trimmed, rawUrl).toString();
      } catch (e) {}
      return host + "/seg?u=" + encodeURIComponent(segUrl) + "&r=" + encodeURIComponent(referer);
    }).join("\n");

    res.setHeader("Content-Type", "application/vnd.apple.mpegurl");
    res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
    res.setHeader("X-Accel-Buffering", "no");
    return res.send(rewritten);
  } catch (err) {
    console.error("Error generating Phe69 HLS manifest:", err.message);
    return res.status(500).send("Error loading playlist");
  }
});

// Global Express error middleware (never leak stack traces or crash process)
app.use((err, req, res, next) => {
  console.error(`[Express Error] ${req.method} ${req.originalUrl}:`, err && err.message ? err.message : err);
  if (res.headersSent) return next(err);
  const status = err && err.statusCode ? err.statusCode : 500;
  return res.status(status).json({ success: false, error: status >= 500 ? "Internal Server Error" : (err.message || "Bad Request") });
});

process.on("unhandledRejection", (reason) => {
  console.error("[Process] Unhandled Rejection:", reason && reason.message ? reason.message : reason);
});

process.on("uncaughtException", (err) => {
  console.error("[Process] Uncaught Exception:", err && err.stack ? err.stack : err);
});

app.listen(PORT, "0.0.0.0", () => {
  domainManager.startMonitor(30 * 60 * 1000);
  console.log("\n======================================================");
  console.log("🚀 Stremio Addon Server running on port " + PORT);
  console.log("🌐 Web Dashboard:   http://localhost:" + PORT + "/");
  console.log("👉 Yumei Anime:     http://localhost:" + PORT + "/yumei/manifest.json");
  console.log("👉 Xôi Lạc Only:    http://localhost:" + PORT + "/xoilac/manifest.json");
  console.log("👉 VLXX Only:       http://localhost:" + PORT + "/vlxx/manifest.json");
  console.log("👉 Viet69 Only:     http://localhost:" + PORT + "/viet69/manifest.json");
  console.log("👉 xNhau Only:      http://localhost:" + PORT + "/xnhau/manifest.json");
  console.log("👉 QMH Only:        http://localhost:" + PORT + "/qmh/manifest.json");
  console.log("👉 HeoAV Only:      http://localhost:" + PORT + "/heoav/manifest.json");
  console.log("👉 Phe69 Only:      http://localhost:" + PORT + "/phe69/manifest.json");
  console.log("👉 Combo Tất Cả:    http://localhost:" + PORT + "/manifest.json");
  console.log("======================================================\n");
});
