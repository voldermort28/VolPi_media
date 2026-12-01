const fs = require("fs");
const path = require("path");

const CONFIG_FILE = path.join(__dirname, "config.json");

const DEFAULT_CONFIG = {
  xoilacBaseUrl: "https://xoilaczhz.cc",
  socoliveBaseUrl: "https://socolive377.co",
  gavangBaseUrl: "https://gavang.info",
  veboBaseUrl: "https://vebozcb.cc",
  vlxxBaseUrl: "https://vlxx.net",
  viet69BaseUrl: "https://viet69.be",
  xnhauBaseUrl: "https://xnhau.ski",
  qmhBaseUrl: "https://qmhsexzq.com",
  heoavBaseUrl: "https://heoav.com",
  phe69BaseUrl: "https://phe69.shop",
  yumeiBaseUrl: "https://yumei-anime.com",
  autoCleanCache: true,
  autoHealDomains: true,
  remoteDomainFeedUrl: "",
};

const URL_KEYS = [
  "xoilacBaseUrl",
  "socoliveBaseUrl",
  "gavangBaseUrl",
  "veboBaseUrl",
  "vlxxBaseUrl",
  "viet69BaseUrl",
  "xnhauBaseUrl",
  "qmhBaseUrl",
  "heoavBaseUrl",
  "phe69BaseUrl",
  "yumeiBaseUrl",
];

function normalizeUrl(val, fallback) {
  if (typeof val !== "string" || !val.trim()) {
    return fallback;
  }
  let clean = val.trim().replace(/\/+$/, "");
  if (!clean.startsWith("http://") && !clean.startsWith("https://")) {
    clean = "https://" + clean;
  }
  return clean;
}

let currentConfig = { ...DEFAULT_CONFIG };

function atomicWriteJson(filePath, data) {
  const tmpPath = `${filePath}.tmp.${process.pid}.${Date.now()}`;
  fs.writeFileSync(tmpPath, JSON.stringify(data, null, 2), "utf8");
  fs.renameSync(tmpPath, filePath);
}

function loadConfig() {
  try {
    if (fs.existsSync(CONFIG_FILE)) {
      const data = JSON.parse(fs.readFileSync(CONFIG_FILE, "utf8"));
      const merged = { ...DEFAULT_CONFIG, ...data };
      for (const key of URL_KEYS) {
        merged[key] = normalizeUrl(data[key], DEFAULT_CONFIG[key]);
      }
      merged.autoCleanCache = typeof data.autoCleanCache === "boolean" ? data.autoCleanCache : DEFAULT_CONFIG.autoCleanCache;
      merged.autoHealDomains = typeof data.autoHealDomains === "boolean" ? data.autoHealDomains : DEFAULT_CONFIG.autoHealDomains;
      merged.remoteDomainFeedUrl = typeof data.remoteDomainFeedUrl === "string" ? data.remoteDomainFeedUrl.trim() : "";
      currentConfig = merged;
    } else {
      saveConfig(DEFAULT_CONFIG);
    }
  } catch (err) {
    console.error("Error loading config:", err.message);
    currentConfig = { ...DEFAULT_CONFIG };
  }
  return currentConfig;
}

function saveConfig(newConfig = {}) {
  try {
    const updated = { ...currentConfig };
    for (const key of URL_KEYS) {
      if (newConfig[key] !== undefined && String(newConfig[key]).trim() !== "") {
        updated[key] = normalizeUrl(newConfig[key], currentConfig[key] || DEFAULT_CONFIG[key]);
      } else {
        updated[key] = normalizeUrl(currentConfig[key], DEFAULT_CONFIG[key]);
      }
    }
    if (typeof newConfig.autoCleanCache === "boolean") {
      updated.autoCleanCache = newConfig.autoCleanCache;
    }
    if (typeof newConfig.autoHealDomains === "boolean") {
      updated.autoHealDomains = newConfig.autoHealDomains;
    }
    if (typeof newConfig.remoteDomainFeedUrl === "string") {
      updated.remoteDomainFeedUrl = newConfig.remoteDomainFeedUrl.trim();
    }
    currentConfig = updated;
    atomicWriteJson(CONFIG_FILE, currentConfig);
    return true;
  } catch (err) {
    console.error("Error saving config:", err.message);
    return false;
  }
}

function getConfig() {
  return currentConfig;
}

// Initial load
loadConfig();

module.exports = {
  getConfig,
  saveConfig,
  loadConfig,
  URL_KEYS,
  DEFAULT_CONFIG,
};
