const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');
const axios = require('axios');
const { LruTtlCache } = require('../lib/lruCache');

const CONFIG_PATH = path.join(__dirname, '..', 'gdrive_config.json');
const AUDIO_CACHE_DIR = path.join(__dirname, '..', 'cache', 'audio');
const MAX_AUDIO_CACHE_BYTES = 500 * 1024 * 1024; // 500 MB disk cap
if (!fs.existsSync(AUDIO_CACHE_DIR)) {
  try {
    fs.mkdirSync(AUDIO_CACHE_DIR, { recursive: true });
  } catch (_) {}
}

const activeTranscodes = new Map(); // fileId -> Promise
const activeRevalidations = new Map(); // folderId -> Promise

const INDEX_CACHE_DIR = path.join(__dirname, '..', 'cache', 'gdrive_index');
if (!fs.existsSync(INDEX_CACHE_DIR)) {
  try {
    fs.mkdirSync(INDEX_CACHE_DIR, { recursive: true });
  } catch (_) {}
}

// Bounded LRU Memory Cache with 10-minute TTL
const folderCache = new LruTtlCache({ maxEntries: 120 });
const m4aCodecCache = new LruTtlCache({ maxEntries: 500 });
const CACHE_TTL_MS = 10 * 60 * 1000;

function isValidDriveId(id) {
  return typeof id === 'string' && /^[a-zA-Z0-9_-]{10,80}$/.test(id);
}

function safeCachePath(baseDir, filename) {
  const resolvedBase = path.resolve(baseDir);
  const resolvedTarget = path.resolve(baseDir, filename);
  if (!resolvedTarget.startsWith(resolvedBase + path.sep)) {
    throw new Error('Invalid cache path');
  }
  return resolvedTarget;
}

function pruneAudioCacheDir() {
  try {
    const entries = fs.readdirSync(AUDIO_CACHE_DIR)
      .filter((f) => f.endsWith('.mp3') && !f.endsWith('.tmp.mp3'))
      .map((f) => {
        const full = path.join(AUDIO_CACHE_DIR, f);
        try {
          const st = fs.statSync(full);
          return { full, size: st.size, mtimeMs: st.mtimeMs };
        } catch (_) {
          return null;
        }
      })
      .filter(Boolean);

    let total = entries.reduce((sum, e) => sum + e.size, 0);
    if (total <= MAX_AUDIO_CACHE_BYTES) return;

    entries.sort((a, b) => a.mtimeMs - b.mtimeMs); // oldest first
    for (const e of entries) {
      if (total <= MAX_AUDIO_CACHE_BYTES * 0.8) break;
      try {
        fs.unlinkSync(e.full);
        total -= e.size;
      } catch (_) {}
    }
  } catch (_) {}
}

// Dynamic allowlist populated from enabled configured root sources and their reachable subfolder indexes
const dynamicAllowedFolders = new Set();
const dynamicAllowedFiles = new Map(); // fileId -> { name, size }
let allowlistHydratedAt = 0;

function resetAllowlistCache() {
  dynamicAllowedFolders.clear();
  dynamicAllowedFiles.clear();
  allowlistHydratedAt = 0;
}

function registerIndexInAllowlist(data) {
  if (!data || typeof data !== 'object') return;
  if (isValidDriveId(data.folderId)) {
    dynamicAllowedFolders.add(data.folderId);
  }
  const addFolderList = (arr) => {
    if (!Array.isArray(arr)) return;
    for (const f of arr) {
      if (f && isValidDriveId(f.id)) dynamicAllowedFolders.add(f.id);
    }
  };
  const addFileList = (arr) => {
    if (!Array.isArray(arr)) return;
    for (const item of arr) {
      if (!item || !isValidDriveId(item.id)) continue;
      dynamicAllowedFiles.set(item.id, {
        name: item.name || '',
        size: parseInt(item.size || 0, 10) || 0,
      });
      if (isValidDriveId(item.subtitleFileId)) {
        dynamicAllowedFiles.set(item.subtitleFileId, {
          name: item.subtitleName || '',
          size: 0,
        });
      }
      if (Array.isArray(item.subtitles)) {
        for (const s of item.subtitles) {
          if (s && isValidDriveId(s.id)) {
            dynamicAllowedFiles.set(s.id, { name: s.name || '', size: 0 });
          }
        }
      }
    }
  };

  if (data.subfolderMeta && typeof data.subfolderMeta === 'object') {
    for (const fid of Object.keys(data.subfolderMeta)) {
      if (isValidDriveId(fid)) dynamicAllowedFolders.add(fid);
    }
  }
  addFolderList(data.folders);
  addFolderList(data.allFolders);
  addFileList(data.videos);
  addFileList(data.allVideos);
  addFileList(data.audios);
  addFileList(data.allAudios);
  addFileList(data.subtitles);

  if (data.subfolderItems && typeof data.subfolderItems === 'object') {
    for (const sub of Object.values(data.subfolderItems)) {
      if (!sub) continue;
      addFolderList(sub.folders);
      addFileList(sub.videos);
      addFileList(sub.audios);
      addFileList(sub.subtitles);
    }
  }
}

function hydrateAllowlistFromDisk() {
  const cfg = loadConfig();
  const enabledSources = (cfg.sources || []).filter((s) => s && s.enabled !== false && s.folderId);
  const visited = new Set();
  const queue = [];

  for (const src of enabledSources) {
    const srcId = extractFolderId(src.folderId) || src.folderId;
    if (isValidDriveId(srcId)) {
      dynamicAllowedFolders.add(srcId);
      queue.push(srcId);
    }
  }

  // BFS through disk/memory indexes reachable from enabled configured root sources
  while (queue.length > 0 && visited.size < 1500) {
    const fid = queue.shift();
    if (visited.has(fid)) continue;
    visited.add(fid);

    const cacheKey = `folder_rec_${fid}`;
    let data = folderCache.get(cacheKey)?.data;
    if (!data) {
      data = loadDiskIndex(fid);
      if (data) {
        folderCache.set(cacheKey, { time: data.timestamp || Date.now(), data });
      }
    }
    if (!data) continue;

    registerIndexInAllowlist(data);

    // Enqueue any child folders that might have their own disk index file
    const enqueueList = (arr) => {
      if (!Array.isArray(arr)) return;
      for (const f of arr) {
        if (f && isValidDriveId(f.id) && !visited.has(f.id)) {
          const diskPath = path.join(INDEX_CACHE_DIR, `folder_${f.id}.json`);
          if (folderCache.has(`folder_rec_${f.id}`) || fs.existsSync(diskPath)) {
            queue.push(f.id);
          }
        }
      }
    };
    enqueueList(data.folders);
    enqueueList(data.allFolders);
  }

  allowlistHydratedAt = Date.now();
}

function isAllowedFolderId(folderId) {
  if (!isValidDriveId(folderId)) return false;
  if (dynamicAllowedFolders.has(folderId)) return true;
  // Re-hydrate from configured sources & reachable disk indexes (e.g. after restart or newly added source)
  hydrateAllowlistFromDisk();
  return dynamicAllowedFolders.has(folderId);
}

function isAllowedFileId(fileId) {
  if (!isValidDriveId(fileId)) return false;
  if (dynamicAllowedFiles.has(fileId)) return true;
  hydrateAllowlistFromDisk();
  return dynamicAllowedFiles.has(fileId);
}

function getKnownFileMeta(fileId) {
  if (dynamicAllowedFiles.has(fileId)) return dynamicAllowedFiles.get(fileId);
  hydrateAllowlistFromDisk();
  return dynamicAllowedFiles.get(fileId) || null;
}

function loadConfig() {
  try {
    if (fs.existsSync(CONFIG_PATH)) {
      const raw = fs.readFileSync(CONFIG_PATH, 'utf-8');
      const parsed = JSON.parse(raw);
      if (!parsed.sources) parsed.sources = [];
      if (!parsed.oauth) {
        parsed.oauth = {
          connected: false,
          email: null,
          clientId: '',
          clientSecret: '',
          refreshToken: '',
          accessToken: '',
          tokenExpiry: 0,
        };
      }
      return parsed;
    }
  } catch (e) {
    console.error('[GDriveService] Error loading config:', e.message);
  }
  return {
    oauth: {
      connected: false,
      email: null,
      clientId: '',
      clientSecret: '',
      refreshToken: '',
      accessToken: '',
      tokenExpiry: 0,
    },
    sources: [],
  };
}

function saveConfig(cfg) {
  try {
    fs.writeFileSync(CONFIG_PATH, JSON.stringify(cfg, null, 2), 'utf-8');
    return true;
  } catch (e) {
    console.error('[GDriveService] Error saving config:', e.message);
    return false;
  }
}

/**
 * Extracts Google Drive Folder ID from standard links or raw ID
 */
function extractFolderId(input) {
  if (!input) return null;
  const str = input.trim();

  // Pattern: /folders/([a-zA-Z0-9_-]+)
  const folderMatch = str.match(/\/folders\/([a-zA-Z0-9_-]+)/);
  if (folderMatch && folderMatch[1]) return folderMatch[1];

  // Pattern: id=([a-zA-Z0-9_-]+)
  const idMatch = str.match(/[?&]id=([a-zA-Z0-9_-]+)/);
  if (idMatch && idMatch[1]) return idMatch[1];

  // Pattern: /d/([a-zA-Z0-9_-]+)
  const dMatch = str.match(/\/d\/([a-zA-Z0-9_-]+)/);
  if (dMatch && dMatch[1]) return dMatch[1];

  // Raw alphanumeric ID (typically 25-45 chars)
  if (/^[a-zA-Z0-9_-]{15,60}$/.test(str)) {
    return str;
  }

  return null;
}

/**
 * Format bytes to readable size
 */
function formatBytes(bytes) {
  if (!bytes || isNaN(bytes) || bytes <= 0) return '';
  const num = parseInt(bytes, 10);
  if (num < 1024) return `${num} B`;
  if (num < 1024 * 1024) return `${(num / 1024).toFixed(1)} KB`;
  if (num < 1024 * 1024 * 1024) return `${(num / (1024 * 1024)).toFixed(1)} MB`;
  return `${(num / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

/**
 * Check if file is a video by extension or mimeType
 */
const VIDEO_EXTENSIONS = ['.mp4', '.mkv', '.webm', '.avi', '.mov', '.ts', '.m4v', '.flv'];
const AUDIO_EXTENSIONS = ['.flac', '.mp3', '.m4a', '.wav', '.aac', '.ogg', '.dsf', '.dff', '.wma', '.alac', '.ape', '.opus', '.wv', '.aif', '.aiff'];
const NON_AUDIO_EXTENSIONS = [
  '.m3u', '.m3u8', '.pls', '.cue', '.lrc', '.txt', '.log', '.nfo', '.sfv', '.md5',
  '.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.pdf', '.rar', '.zip', '.7z',
  '.iso', '.srt', '.vtt', '.ass', '.db', '.ini', '.accurip',
];
const SUBTITLE_EXTENSIONS = ['.srt', '.vtt', '.ass'];

function isEmptyFile(f) {
  return (
    f &&
    f.size !== undefined &&
    f.size !== null &&
    String(f.size).trim() !== '' &&
    parseInt(f.size, 10) === 0
  );
}

function isVideoFile(name, mimeType = '') {
  const lower = (name || '').toLowerCase().trim();
  if (lower && NON_AUDIO_EXTENSIONS.some((ext) => lower.endsWith(ext))) return false;
  if (mimeType && mimeType.startsWith('video/')) return true;
  if (!lower) return false;
  return VIDEO_EXTENSIONS.some((ext) => lower.endsWith(ext));
}

function isAudioFile(name, mimeType = '') {
  const lower = (name || '').toLowerCase().trim();
  if (lower && NON_AUDIO_EXTENSIONS.some((ext) => lower.endsWith(ext))) return false;
  const mime = (mimeType || '').toLowerCase();
  if (mime.includes('mpegurl') || mime.includes('x-scpls') || mime.includes('x-cue')) return false;
  if (lower && AUDIO_EXTENSIONS.some((ext) => lower.endsWith(ext))) return true;
  if (mime.startsWith('audio/')) return true;
  return false;
}

function isSubtitleFile(name, mimeType = '') {
  if (mimeType && (mimeType.includes('subrip') || mimeType.includes('vtt') || mimeType.includes('subtitle'))) return true;
  if (!name) return false;
  const lower = name.toLowerCase();
  return SUBTITLE_EXTENSIONS.some((ext) => lower.endsWith(ext));
}

// =========================================================================
// OAUTH2 TOKEN MANAGEMENT
// =========================================================================

function getOAuthStatus() {
  const cfg = loadConfig();
  const oauth = cfg.oauth || {};
  const hasDriveScope = (oauth.scope || '').includes('drive');
  const isFullyConnected = !!oauth.connected && !!oauth.refreshToken && hasDriveScope;
  const needsDriveScope = !!oauth.connected && !hasDriveScope;

  return {
    connected: isFullyConnected,
    needsDriveScope,
    email: oauth.email || null,
    hasCredentials: !!(oauth.clientId && oauth.clientSecret),
    clientId: oauth.clientId ? `${oauth.clientId.substring(0, 15)}...` : '',
  };
}

function setOAuthCredentials(clientId, clientSecret) {
  const cfg = loadConfig();
  cfg.oauth.clientId = (clientId || '').trim();
  cfg.oauth.clientSecret = (clientSecret || '').trim();
  saveConfig(cfg);
  return { success: true };
}

function getOAuthUrl(redirectUri) {
  const cfg = loadConfig();
  const clientId = cfg.oauth.clientId;
  if (!clientId) {
    throw new Error('Vui lòng cấu hình Google OAuth Client ID trước');
  }

  const scopes = [
    'https://www.googleapis.com/auth/drive.readonly',
    'https://www.googleapis.com/auth/userinfo.email',
  ].join(' ');

  const params = new URLSearchParams({
    client_id: clientId,
    redirect_uri: redirectUri,
    response_type: 'code',
    scope: scopes,
    access_type: 'offline',
    prompt: 'consent',
  });

  return `https://accounts.google.com/o/oauth2/v2/auth?${params.toString()}`;
}

async function handleOAuthCallback(code, redirectUri) {
  const cfg = loadConfig();
  const { clientId, clientSecret } = cfg.oauth;

  if (!clientId || !clientSecret) {
    throw new Error('Thiếu Google OAuth Client ID hoặc Client Secret');
  }

  const tokenRes = await axios.post(
    'https://oauth2.googleapis.com/token',
    new URLSearchParams({
      code,
      client_id: clientId,
      client_secret: clientSecret,
      redirect_uri: redirectUri,
      grant_type: 'authorization_code',
    }).toString(),
    {
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      timeout: 10000,
    }
  );

  const { access_token, refresh_token, expires_in, scope } = tokenRes.data;
  let userEmail = null;

  try {
    const userRes = await axios.get('https://www.googleapis.com/oauth2/v3/userinfo', {
      headers: { Authorization: `Bearer ${access_token}` },
      timeout: 8000,
    });
    userEmail = userRes.data.email;
  } catch (e) {
    console.warn('[GDriveService] Could not fetch user email:', e.message);
  }

  cfg.oauth.connected = true;
  cfg.oauth.email = userEmail || 'Connected Account';
  cfg.oauth.scope = scope || '';
  if (refresh_token) {
    cfg.oauth.refreshToken = refresh_token;
  }
  cfg.oauth.accessToken = access_token;
  cfg.oauth.tokenExpiry = Date.now() + (expires_in ? (expires_in - 120) * 1000 : 3500 * 1000);

  saveConfig(cfg);
  const hasDriveScope = (scope || '').includes('drive');
  return { success: true, email: cfg.oauth.email, needsDriveScope: !hasDriveScope };
}

function disconnectOAuth() {
  const cfg = loadConfig();
  cfg.oauth.connected = false;
  cfg.oauth.email = null;
  cfg.oauth.scope = '';
  cfg.oauth.refreshToken = '';
  cfg.oauth.accessToken = '';
  cfg.oauth.tokenExpiry = 0;
  saveConfig(cfg);
  return { success: true };
}

async function getValidAccessToken() {
  const cfg = loadConfig();
  const oauth = cfg.oauth || {};

  const hasDriveScope = (oauth.scope || '').includes('drive');
  if (!oauth.connected || !oauth.refreshToken || !hasDriveScope) {
    return null;
  }

  // If token is still valid (with 60s buffer)
  if (oauth.accessToken && oauth.tokenExpiry && Date.now() < oauth.tokenExpiry) {
    return oauth.accessToken;
  }

  // Refresh token
  try {
    const res = await axios.post(
      'https://oauth2.googleapis.com/token',
      new URLSearchParams({
        client_id: oauth.clientId,
        client_secret: oauth.clientSecret,
        refresh_token: oauth.refreshToken,
        grant_type: 'refresh_token',
      }).toString(),
      {
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        timeout: 10000,
      }
    );

    const { access_token, expires_in, scope: newScope } = res.data;
    cfg.oauth.accessToken = access_token;
    if (newScope) cfg.oauth.scope = newScope;
    cfg.oauth.tokenExpiry = Date.now() + (expires_in ? (expires_in - 120) * 1000 : 3500 * 1000);
    saveConfig(cfg);
    return access_token;
  } catch (err) {
    console.error('[GDriveService] Error refreshing access token:', err.response?.data || err.message);
    return null;
  }
}

// =========================================================================
// SOURCES MANAGEMENT
// =========================================================================

async function getSources(filter = {}) {
  const cfg = loadConfig();
  let sources = cfg.sources || [];

  if (filter.isPrivate === true || filter.isPrivate === 'true') {
    sources = sources.filter((s) => s.isPrivate === true);
  } else if (filter.isPrivate === false || filter.isPrivate === 'false') {
    sources = sources.filter((s) => s.isPrivate === false);
  }

  return sources.map((s) => ({
    id: s.id,
    name: s.name,
    folderId: s.folderId,
    url: s.url,
    enabled: s.enabled !== false,
    isPrivate: s.isPrivate !== false,
    count: s.lastCount || 0,
    createdAt: s.createdAt || null,
  }));
}

async function addSource({ name, url, isPrivate = true }) {
  const cleanName = (name || '').trim();
  const cleanUrl = (url || '').trim();

  if (!cleanUrl) {
    return { success: false, error: 'Vui lòng nhập đường link hoặc ID thư mục Google Drive' };
  }

  const folderId = extractFolderId(cleanUrl);
  if (!folderId) {
    return { success: false, error: 'Đường dẫn hoặc ID thư mục Google Drive không hợp lệ' };
  }

  const cfg = loadConfig();
  if (!Array.isArray(cfg.sources)) cfg.sources = [];

  // Check duplicate folderId
  const existing = cfg.sources.find((s) => s.folderId === folderId);
  if (existing) {
    return { success: false, error: `Thư mục này đã tồn tại trong danh sách: "${existing.name}"` };
  }

  // Pre-test folder contents to verify
  let count = 0;
  try {
    const contents = await getFolderContents(folderId, { forceRefresh: true, bypassAllowlist: true });
    count = (contents.totalVideos || 0) + (contents.totalAudios || 0);
    if (count === 0) {
      count = (contents.videos ? contents.videos.length : 0) +
              (contents.audios ? contents.audios.length : 0) +
              (contents.folders ? contents.folders.length : 0);
    }
  } catch (err) {
    console.warn(`[GDriveService] Warning during test scan of ${folderId}:`, err.message);
  }

  const newSource = {
    id: `gdrive_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`,
    name: cleanName || 'Thư mục Google Drive',
    folderId,
    url: cleanUrl,
    isPrivate: isPrivate !== false,
    enabled: true,
    lastCount: count,
    createdAt: new Date().toISOString(),
  };

  cfg.sources.push(newSource);
  saveConfig(cfg);

  return { success: true, source: newSource, count };
}

function deleteSource(id) {
  const cfg = loadConfig();
  if (!Array.isArray(cfg.sources)) return { success: true };

  const initialLen = cfg.sources.length;
  cfg.sources = cfg.sources.filter((s) => s.id !== id && s.folderId !== id);

  if (cfg.sources.length !== initialLen) {
    saveConfig(cfg);
    resetAllowlistCache();
  }
  return { success: true };
}

function toggleSource(id, enabled) {
  const cfg = loadConfig();
  if (!Array.isArray(cfg.sources)) return { success: false, error: 'Chưa có cấu hình' };

  const source = cfg.sources.find((s) => s.id === id || s.folderId === id);
  if (!source) return { success: false, error: 'Không tìm thấy nguồn' };

  source.enabled = enabled !== false;
  saveConfig(cfg);
  resetAllowlistCache();
  return { success: true, source };
}

// =========================================================================
// FOLDER CONTENTS EXPLORER & PUBLIC SCRAPING
// =========================================================================

/**
 * Fetch folder contents via Google Drive API v3 (using OAuth Bearer token)
 */
async function fetchViaApi(folderId, accessToken) {
  const url = 'https://www.googleapis.com/drive/v3/files';
  const query = `'${folderId}' in parents and trashed = false`;

  const res = await axios.get(url, {
    params: {
      q: query,
      fields: 'files(id, name, mimeType, size, thumbnailLink, modifiedTime, iconLink)',
      pageSize: 1000,
      orderBy: 'folder,name',
      supportsAllDrives: true,
      includeItemsFromAllDrives: true,
    },
    headers: {
      Authorization: `Bearer ${accessToken}`,
      Accept: 'application/json',
    },
    timeout: 12000,
  });

  return res.data.files || [];
}

/**
 * Fetch public folder contents by parsing Google Drive web HTML initial data
 */
async function fetchViaPublicWeb(folderId) {
  const url = `https://drive.google.com/drive/folders/${folderId}`;
  try {
    const res = await axios.get(url, {
      headers: {
        'User-Agent':
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
        Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'vi,en-US;q=0.9,en;q=0.8',
      },
      timeout: 10000,
    });

    const html = res.data;
    const files = [];

    // Match _DRIVE_ivd data or embedded JSON arrays in script tags
    // Pattern: window['_DRIVE_ivd'] = '...';
    const match = html.match(/window\['_DRIVE_ivd'\]\s*=\s*'([^']+)'/);
    if (match && match[1]) {
      try {
        const jsonCompat = match[1].replace(/\\x([0-9a-fA-F]{2})/g, '\\u00$1');
        const decoded = JSON.parse(`"${jsonCompat}"`);
        const parsed = JSON.parse(decoded);
        if (Array.isArray(parsed) && Array.isArray(parsed[0])) {
          for (const item of parsed[0]) {
            if (Array.isArray(item) && item[0]) {
              const id = item[0];
              const name = item[2] || 'Tập tin';
              const mimeType = item[3] || '';
              const size = item[13] || item[27] || item[10] || 0;
              files.push({
                id,
                name,
                mimeType,
                size: typeof size === 'number' ? size : 0,
                thumbnailLink: `https://drive.google.com/thumbnail?id=${id}&sz=w400`,
              });
            }
          }
        }
      } catch (err) {
        console.error('[GDriveService] Error decoding _DRIVE_ivd:', err.message);
      }
    }

    // Fallback: match AF_initDataCallback for newer Google Drive web layouts
    if (files.length === 0) {
      const regex = /AF_initDataCallback\s*\(\s*\{[^}]*?data\s*:\s*([\s\S]*?)\s*,\s*sideChannel:/g;
      let m;
      while ((m = regex.exec(html)) !== null) {
        try {
          const parsed = JSON.parse(m[1].trim());
          const walk = (node) => {
            if (!Array.isArray(node)) return;
            if (node.length >= 5 && Array.isArray(node[0]) && typeof node[0][1] === 'string' && node[0][1].length > 20) {
              const id = node[0][1];
              const mimeType = typeof node[4] === 'string' ? node[4] : '';
              let name = 'Tập tin';
              const nodeStr = JSON.stringify(node);
              const nameMatch = nodeStr.match(/\[\[\["([^"]+)",null,1\]\]\]/);
              if (nameMatch) {
                name = nameMatch[1];
              }
              if (id && (mimeType.includes('folder') || mimeType.startsWith('video/') || mimeType.startsWith('audio/'))) {
                files.push({
                  id,
                  name,
                  mimeType,
                  size: 0,
                  thumbnailLink: `https://drive.google.com/thumbnail?id=${id}&sz=w400`,
                });
              }
            }
            for (const child of node) {
              walk(child);
            }
          };
          walk(parsed);
        } catch (_) {}
      }
    }

    // Alternative fallback pattern: search for standard file entries in HTML
    if (files.length === 0) {
      const fileIdRegex = /data-id="([a-zA-Z0-9_-]{20,})"[^>]*data-target="file"/g;
      let m;
      while ((m = fileIdRegex.exec(html)) !== null) {
        files.push({
          id: m[1],
          name: 'Video',
          mimeType: 'video/mp4',
          size: 0,
          thumbnailLink: `https://drive.google.com/thumbnail?id=${m[1]}&sz=w400`,
        });
      }
    }

    return files;
  } catch (err) {
    console.error(`[GDriveService] Public web fetch error for ${folderId}:`, err.message);
    return [];
  }
}

/**
 * Helper to fetch a single folder's raw files
 */
async function fetchFolderItems(folderId, accessToken) {
  let rawFiles = [];
  if (accessToken) {
    try {
      rawFiles = await fetchViaApi(folderId, accessToken);
    } catch (e) {
      console.warn(`[GDriveService] API fetch error for ${folderId}: ${e.message}`);
    }
  }
  if (rawFiles.length === 0) {
    try {
      rawFiles = await fetchViaPublicWeb(folderId);
    } catch (e) {
      console.warn(`[GDriveService] Web fetch error for ${folderId}: ${e.message}`);
    }
  }
  return rawFiles;
}

// =========================================================================
// DISK-BACKED INCREMENTAL INDEXING & STALE-WHILE-REVALIDATE
// =========================================================================

function loadDiskIndex(cleanId) {
  if (!isValidDriveId(cleanId)) return null;
  try {
    const filePath = safeCachePath(INDEX_CACHE_DIR, `folder_${cleanId}.json`);
    if (fs.existsSync(filePath)) {
      const raw = fs.readFileSync(filePath, 'utf-8');
      return JSON.parse(raw);
    }
  } catch (e) {
    console.warn(`[GDriveService] Error loading disk index for ${cleanId}:`, e.message);
  }
  return null;
}

function saveDiskIndex(cleanId, data) {
  if (!isValidDriveId(cleanId)) return;
  try {
    const filePath = safeCachePath(INDEX_CACHE_DIR, `folder_${cleanId}.json`);
    const tmpPath = `${filePath}.tmp.${process.pid}`;
    fs.writeFileSync(tmpPath, JSON.stringify(data), 'utf-8');
    fs.renameSync(tmpPath, filePath);
  } catch (e) {
    console.warn(`[GDriveService] Error saving disk index for ${cleanId}:`, e.message);
  }
}

/**
 * Perform incremental crawl on Google Drive:
 * Compares subfolder modifiedTime with stored subfolderMeta.
 * Only fetches newly modified or added subfolders, avoiding full crawls.
 */
async function scanFolderIncremental(cleanId, previousIndex = null, accessToken = null) {
  if (!accessToken) {
    accessToken = await getValidAccessToken();
  }

  // 1. Fetch direct root items
  const rawRootFiles = await fetchFolderItems(cleanId, accessToken);

  const directFolders = [];
  const directVideos = [];
  const directAudios = [];
  const directSubtitles = [];

  for (const f of rawRootFiles) {
    const isFolder = f.mimeType === 'application/vnd.google-apps.folder';
    if (isFolder) {
      directFolders.push({
        id: f.id,
        name: f.name || 'Thư mục con',
        isFolder: true,
        mimeType: f.mimeType,
        modifiedTime: f.modifiedTime || '',
        parentId: cleanId,
        parentName: 'Thư mục gốc',
        folderPath: f.name || '',
      });
    } else if (isVideoFile(f.name, f.mimeType)) {
      if (isEmptyFile(f)) continue;
      directVideos.push({
        id: f.id,
        name: f.name || 'Video',
        isFolder: false,
        size: parseInt(f.size || 0, 10),
        formattedSize: formatBytes(f.size),
        mimeType: f.mimeType || 'video/mp4',
        thumbnailUrl: f.thumbnailLink || null,
        folderId: cleanId,
        folderName: 'Thư mục gốc',
        folderPath: '',
        subtitleFileId: null,
        subtitleName: null,
      });
    } else if (isAudioFile(f.name, f.mimeType)) {
      if (isEmptyFile(f)) continue;
      directAudios.push({
        id: f.id,
        name: f.name || 'Audio',
        isFolder: false,
        isAudio: true,
        size: parseInt(f.size || 0, 10),
        formattedSize: formatBytes(f.size),
        mimeType: f.mimeType || 'audio/mpeg',
        thumbnailUrl: f.thumbnailLink || null,
        folderId: cleanId,
        folderName: 'Thư mục gốc',
        folderPath: '',
      });
    } else if (isSubtitleFile(f.name, f.mimeType)) {
      directSubtitles.push({
        id: f.id,
        name: f.name,
        folderId: cleanId,
      });
    }
  }

  // 2. Identify subfolders needing crawl
  const subfolderMeta = (previousIndex && previousIndex.subfolderMeta) ? { ...previousIndex.subfolderMeta } : {};
  const subfolderItems = (previousIndex && previousIndex.subfolderItems) ? { ...previousIndex.subfolderItems } : {};

  const currentSubfolderIds = new Set(directFolders.map((df) => df.id));

  // Prune deleted subfolders
  for (const fId of Object.keys(subfolderMeta)) {
    if (!currentSubfolderIds.has(fId)) {
      delete subfolderMeta[fId];
      delete subfolderItems[fId];
    }
  }

  const subfoldersToCrawl = [];
  for (const df of directFolders) {
    const existingMeta = subfolderMeta[df.id];
    if (!existingMeta || !subfolderItems[df.id] || (df.modifiedTime && df.modifiedTime !== existingMeta.modifiedTime)) {
      subfoldersToCrawl.push(df);
    }
  }

  console.log(`[GDriveService] Incremental scan for ${cleanId}: ${directFolders.length} folders, ${subfoldersToCrawl.length} changed (${directFolders.length - subfoldersToCrawl.length} unchanged - skipped).`);

  // 3. Crawl only changed/new subfolders
  if (subfoldersToCrawl.length > 0) {
    const crawlQueue = subfoldersToCrawl.map((df) => ({
      id: df.id,
      name: df.name,
      path: df.folderPath,
      rootFolderId: df.id,
      depth: 1,
    }));

    const newlyScanned = new Map();
    for (const df of subfoldersToCrawl) {
      newlyScanned.set(df.id, {
        videos: [],
        audios: [],
        subtitles: [],
        folders: [],
      });
    }

    const visited = new Set();
    while (crawlQueue.length > 0) {
      const batch = crawlQueue.splice(0, 10);
      const batchResults = await Promise.all(
        batch.map(async (curr) => {
          if (visited.has(curr.id)) return null;
          visited.add(curr.id);
          const rawFiles = await fetchFolderItems(curr.id, accessToken);
          return { curr, rawFiles };
        })
      );

      for (const res of batchResults) {
        if (!res) continue;
        const { curr, rawFiles } = res;
        const target = newlyScanned.get(curr.rootFolderId);
        if (!target) continue;

        for (const f of rawFiles) {
          const isFolder = f.mimeType === 'application/vnd.google-apps.folder';
          const folderPath = curr.path ? `${curr.path} / ${f.name}` : (f.name || '');

          if (isFolder) {
            target.folders.push({
              id: f.id,
              name: f.name || 'Thư mục con',
              isFolder: true,
              mimeType: f.mimeType,
              parentId: curr.id,
              parentName: curr.name,
              folderPath,
            });

            if (curr.depth < 6 && visited.size < 600) {
              crawlQueue.push({
                id: f.id,
                name: f.name || 'Thư mục con',
                path: folderPath,
                rootFolderId: curr.rootFolderId,
                depth: curr.depth + 1,
              });
            }
          } else if (isVideoFile(f.name, f.mimeType)) {
            if (isEmptyFile(f)) continue;
            target.videos.push({
              id: f.id,
              name: f.name || 'Video',
              isFolder: false,
              size: parseInt(f.size || 0, 10),
              formattedSize: formatBytes(f.size),
              mimeType: f.mimeType || 'video/mp4',
              thumbnailUrl: f.thumbnailLink || null,
              folderId: curr.id,
              folderName: curr.name,
              folderPath: curr.path || '',
              subtitleFileId: null,
              subtitleName: null,
            });
          } else if (isAudioFile(f.name, f.mimeType)) {
            if (isEmptyFile(f)) continue;
            target.audios.push({
              id: f.id,
              name: f.name || 'Audio',
              isFolder: false,
              isAudio: true,
              size: parseInt(f.size || 0, 10),
              formattedSize: formatBytes(f.size),
              mimeType: f.mimeType || 'audio/mpeg',
              thumbnailUrl: f.thumbnailLink || null,
              folderId: curr.id,
              folderName: curr.name,
              folderPath: curr.path || '',
            });
          } else if (isSubtitleFile(f.name, f.mimeType)) {
            target.subtitles.push({
              id: f.id,
              name: f.name,
              folderId: curr.id,
            });
          }
        }
      }
    }

    for (const df of subfoldersToCrawl) {
      const items = newlyScanned.get(df.id) || { videos: [], audios: [], subtitles: [], folders: [] };
      subfolderItems[df.id] = items;
      subfolderMeta[df.id] = {
        name: df.name,
        modifiedTime: df.modifiedTime || '',
      };
    }
  }

  // 4. Assemble final aggregated lists
  const allFolders = [...directFolders];
  const allVideos = [...directVideos];
  const allAudios = [...directAudios];
  const allSubtitles = [...directSubtitles];

  for (const df of directFolders) {
    const items = subfolderItems[df.id];
    if (items) {
      if (items.folders) allFolders.push(...items.folders);
      if (items.videos) allVideos.push(...items.videos);
      if (items.audios) allAudios.push(...items.audios);
      if (items.subtitles) allSubtitles.push(...items.subtitles);
    }
  }

  // Match subtitles with videos
  for (const video of allVideos) {
    const vBase = video.name.substring(0, video.name.lastIndexOf('.')).toLowerCase();
    let matchingSub = allSubtitles.find((s) => {
      if (s.folderId !== video.folderId) return false;
      const sBase = s.name.substring(0, s.name.lastIndexOf('.')).toLowerCase();
      return sBase === vBase || sBase.startsWith(vBase) || vBase.startsWith(sBase);
    });

    if (!matchingSub) {
      matchingSub = allSubtitles.find((s) => {
        const sBase = s.name.substring(0, s.name.lastIndexOf('.')).toLowerCase();
        return sBase === vBase || sBase.startsWith(vBase) || vBase.startsWith(sBase);
      });
    }

    if (matchingSub) {
      video.subtitleFileId = matchingSub.id;
      video.subtitleName = matchingSub.name;
    }
  }

  directFolders.sort((a, b) => a.name.localeCompare(b.name, 'vi', { numeric: true }));
  directVideos.sort((a, b) => a.name.localeCompare(b.name, 'vi', { numeric: true }));
  directAudios.sort((a, b) => a.name.localeCompare(b.name, 'vi', { numeric: true }));
  allVideos.sort((a, b) => (a.folderPath || a.name).localeCompare(b.folderPath || b.name, 'vi', { numeric: true }));
  allAudios.sort((a, b) => (a.folderPath || a.name).localeCompare(b.folderPath || b.name, 'vi', { numeric: true }));

  return {
    folderId: cleanId,
    folders: directFolders,
    allFolders,
    videos: directVideos,
    allVideos,
    audios: directAudios,
    allAudios,
    totalVideos: allVideos.length,
    totalAudios: allAudios.length,
    totalFolders: allFolders.length,
    totalItems: allVideos.length + allAudios.length + directFolders.length,
    timestamp: Date.now(),
    subfolderMeta,
    subfolderItems,
  };
}

/**
 * Get folder contents (Optimistic Stale-While-Revalidate + Incremental Indexing)
 */
async function getFolderContents(folderId, { forceRefresh = false, maxDepth = 3, bypassAllowlist = false } = {}) {
  const cleanId = extractFolderId(folderId) || folderId;
  if (!isValidDriveId(cleanId)) {
    const err = new Error('ID thư mục Google Drive không hợp lệ');
    err.statusCode = 400;
    throw err;
  }
  if (!bypassAllowlist && !isAllowedFolderId(cleanId)) {
    const err = new Error('Thư mục không nằm trong danh sách nguồn được phép truy cập');
    err.statusCode = 403;
    throw err;
  }
  const cacheKey = `folder_rec_${cleanId}`;

  // 1. Check in-memory cache (< 3 minutes is completely fresh)
  if (!forceRefresh && folderCache.has(cacheKey)) {
    const entry = folderCache.get(cacheKey);
    if (Date.now() - entry.time < 3 * 60 * 1000) {
      registerIndexInAllowlist(entry.data);
      return entry.data;
    }
  }

  // 2. Check disk index
  const diskIndex = loadDiskIndex(cleanId);
  if (diskIndex) {
    folderCache.set(cacheKey, { time: diskIndex.timestamp || Date.now(), data: diskIndex });
    registerIndexInAllowlist(diskIndex);

    if (!forceRefresh) {
      // Revalidate in background if older than 3 minutes
      const isStale = Date.now() - (diskIndex.timestamp || 0) > 3 * 60 * 1000;
      if (isStale && !activeRevalidations.has(cleanId)) {
        const revalPromise = (async () => {
          try {
            const updated = await scanFolderIncremental(cleanId, diskIndex);
            saveDiskIndex(cleanId, updated);
            folderCache.set(cacheKey, { time: Date.now(), data: updated });
            registerIndexInAllowlist(updated);
          } catch (err) {
            console.warn(`[GDriveService] Background revalidation error for ${cleanId}:`, err.message);
          } finally {
            activeRevalidations.delete(cleanId);
          }
        })();
        activeRevalidations.set(cleanId, revalPromise);
      }
      return diskIndex;
    }
  }

  // 3. Force refresh or first-time load: execute incremental scan
  const existing = diskIndex || (folderCache.has(cacheKey) ? folderCache.get(cacheKey).data : null);
  const updated = await scanFolderIncremental(cleanId, existing);
  saveDiskIndex(cleanId, updated);
  folderCache.set(cacheKey, { time: Date.now(), data: updated });
  registerIndexInAllowlist(updated);
  return updated;
}

// =========================================================================
// STREAMING PROXY (HTTP 206 Partial Content Range Support)
// =========================================================================

const MIME_BY_EXT = {
  '.flac': 'audio/flac',
  '.mp3': 'audio/mpeg',
  '.m4a': 'audio/mp4',
  '.wav': 'audio/wav',
  '.aac': 'audio/aac',
  '.ogg': 'audio/ogg',
  '.opus': 'audio/opus',
  '.wma': 'audio/x-ms-wma',
  '.alac': 'audio/mp4',
  '.dsf': 'audio/dsf',
  '.dff': 'audio/dff',
  '.ape': 'audio/ape',
  '.wv': 'audio/wavpack',
  '.aif': 'audio/aiff',
  '.aiff': 'audio/aiff',
  '.mp4': 'video/mp4',
  '.mkv': 'video/x-matroska',
  '.webm': 'video/webm',
  '.avi': 'video/x-msvideo',
  '.mov': 'video/quicktime',
  '.ts': 'video/mp2t',
  '.m4v': 'video/mp4',
};

const ALWAYS_TRANSCODE_AUDIO_EXTS = [
  '.flac', '.dsf', '.dff', '.ape', '.wma', '.wv', '.aif', '.aiff', '.alac',
];
const MAX_CACHEABLE_SOURCE_BYTES = 250 * 1024 * 1024; // Don't cache single 300MB–1.1GB files to avoid wiping 500MB cache

function inferMimeType(filename, rawContentType = '') {
  if (filename) {
    const lower = filename.toLowerCase();
    for (const [ext, mime] of Object.entries(MIME_BY_EXT)) {
      if (lower.endsWith(ext)) {
        return mime;
      }
    }
  }
  if (rawContentType && !rawContentType.includes('octet-stream') && !rawContentType.includes('text/html')) {
    return rawContentType;
  }
  return 'video/mp4';
}

function buildDriveDownloadRequest(fileId, accessToken, extraHeaders = {}) {
  const headers = {
    'User-Agent': 'Mozilla/5.0 (SmartTV; VolPiMedia/2.2.62)',
    ...extraHeaders,
  };
  let targetUrl = '';
  if (accessToken) {
    targetUrl = `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media&supportsAllDrives=true`;
    headers['Authorization'] = `Bearer ${accessToken}`;
  } else {
    targetUrl = `https://drive.usercontent.google.com/download?id=${fileId}&export=download&authuser=0&confirm=t`;
  }
  return { targetUrl, headers };
}

/**
 * Inspect first 16KB of an .m4a file to detect Apple Lossless (ALAC) vs AAC (mp4a).
 * Android ExoPlayer / Media3 does NOT natively decode ALAC, whereas Apple AVPlayer does.
 */
async function detectM4aCodec(fileId, accessToken, knownSize = 0) {
  const cached = m4aCodecCache.get(fileId);
  if (cached) return cached;

  try {
    const { targetUrl, headers } = buildDriveDownloadRequest(fileId, accessToken, {
      Range: 'bytes=0-16383',
    });
    const probeRes = await axios.get(targetUrl, {
      headers,
      responseType: 'arraybuffer',
      timeout: 10000,
      maxRedirects: 5,
      validateStatus: (status) => status >= 200 && status < 400,
    });
    const buf = Buffer.from(probeRes.data);
    const latin = buf.toString('latin1');
    const hasAlac = latin.includes('alac');
    const hasMp4a = latin.includes('mp4a');
    const hasMoov = latin.includes('moov');

    let result;
    if (hasAlac && !hasMp4a) {
      result = { isAlac: true, fastStart: hasMoov };
    } else if (hasMp4a) {
      result = { isAlac: false, fastStart: hasMoov };
    } else if (!hasMoov && knownSize > 15 * 1024 * 1024) {
      // moov atom is at end of a large M4A (>15MB) -> likely ALAC; needs seekable HTTP input for FFmpeg
      result = { isAlac: true, fastStart: false };
    } else {
      result = { isAlac: false, fastStart: hasMoov };
    }

    m4aCodecCache.set(fileId, result);
    return result;
  } catch (err) {
    console.warn(`[GDriveStream] M4A codec probe failed for ${fileId}:`, err.message);
    return { isAlac: false, fastStart: true };
  }
}

function buildFfmpegArgs({ inputSource, accessToken, outputTarget }) {
  const args = ['-y', '-hide_banner', '-loglevel', 'error'];
  if (inputSource !== 'pipe:0') {
    if (accessToken) {
      args.push('-headers', `Authorization: Bearer ${accessToken}\r\nUser-Agent: Mozilla/5.0 (SmartTV; VolPiMedia/2.2.62)\r\n`);
    }
    args.push('-i', inputSource);
  } else {
    args.push('-i', 'pipe:0');
  }
  args.push(
    '-vn',
    '-map', '0:a:0',
    '-map_metadata', '-1',
    '-id3v2_version', '0',
    '-write_xing', '0',
    '-c:a', 'libmp3lame',
    '-b:a', '320k',
    '-ar', '44100',
    '-ac', '2',
    '-f', 'mp3',
    outputTarget
  );
  return args;
}

/**
 * Full-file transcode to disk cache (used for AppleCoreMedia Range: bytes=0-1 probes
 * which strictly require HTTP 206 Partial Content + exact Content-Length).
 */
async function ensureTranscodedCacheFile(fileId, cachedMp3Path, { useSeekableUrl = false } = {}) {
  if (fs.existsSync(cachedMp3Path) && fs.statSync(cachedMp3Path).size > 1000) {
    return true;
  }

  if (!activeTranscodes.has(fileId)) {
    const transcodePromise = (async () => {
      const accessToken = await getValidAccessToken();
      const { targetUrl, headers } = buildDriveDownloadRequest(fileId, accessToken);
      const tmpPath = safeCachePath(AUDIO_CACHE_DIR, `${fileId}.${Date.now()}.tmp.mp3`);

      let driveRes = null;
      if (!useSeekableUrl) {
        driveRes = await axios.get(targetUrl, {
          headers,
          responseType: 'stream',
          timeout: 30000,
          maxRedirects: 5,
          validateStatus: (status) => status >= 200 && status < 400,
        });
        const rawCt = (driveRes.headers['content-type'] || '').toLowerCase();
        if (rawCt.includes('text/html')) {
          try { driveRes.data.destroy(); } catch (_) {}
          throw new Error('QUOTA_OR_HTML_RESPONSE');
        }
        if (driveRes.headers['content-length'] === '0') {
          try { driveRes.data.destroy(); } catch (_) {}
          throw new Error('EMPTY_FILE');
        }
      }

      const ffArgs = buildFfmpegArgs({
        inputSource: useSeekableUrl ? targetUrl : 'pipe:0',
        accessToken,
        outputTarget: tmpPath,
      });
      const ff = spawn('ffmpeg', ffArgs, { stdio: ['pipe', 'ignore', 'pipe'] });
      let stderrTail = '';
      ff.stderr.on('data', (d) => {
        stderrTail = (stderrTail + d.toString()).slice(-400);
      });

      const killTimer = setTimeout(() => {
        try { ff.kill('SIGKILL'); } catch (_) {}
      }, 5 * 60 * 1000);

      if (driveRes) {
        driveRes.data.pipe(ff.stdin);
      }

      return new Promise((resolve, reject) => {
        const cleanupTmp = () => {
          clearTimeout(killTimer);
          try {
            if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
          } catch (_) {}
        };
        let settled = false;
        const fail = (err) => {
          if (settled) return;
          settled = true;
          try { driveRes?.data?.destroy(); } catch (_) {}
          try { ff.kill('SIGKILL'); } catch (_) {}
          cleanupTmp();
          reject(err);
        };
        ff.stdin.on('error', () => {});
        ff.on('error', fail);
        if (driveRes) driveRes.data.on('error', fail);
        ff.on('close', (code) => {
          clearTimeout(killTimer);
          if (settled) return;
          settled = true;
          if (code === 0 && fs.existsSync(tmpPath) && fs.statSync(tmpPath).size > 1000) {
            try {
              fs.renameSync(tmpPath, cachedMp3Path);
              pruneAudioCacheDir();
              resolve(true);
            } catch (renameErr) {
              cleanupTmp();
              reject(renameErr);
            }
          } else {
            cleanupTmp();
            reject(new Error(`FFmpeg exited with code ${code}: ${stderrTail.trim()}`));
          }
        });
      });
    })();

    activeTranscodes.set(fileId, transcodePromise);
    transcodePromise
      .finally(() => {
        activeTranscodes.delete(fileId);
      })
      .catch(() => {});
  }

  await activeTranscodes.get(fileId);
  return fs.existsSync(cachedMp3Path) && fs.statSync(cachedMp3Path).size > 1000;
}

/**
 * Real-time progressive transcode streaming (TTFB ~1.2–2.3s even for 1.14GB DSF / 500MB FLAC).
 * Streams pure FF FB 320kbps MP3 directly to client while teeing to disk cache for future instant HTTP 206 seeks.
 */
async function streamTranscodedLive(fileId, req, res, cachedMp3Path, { useSeekableUrl = false, knownSize = 0 } = {}) {
  const accessToken = await getValidAccessToken();
  const { targetUrl, headers } = buildDriveDownloadRequest(fileId, accessToken);

  let driveRes = null;
  let sourceSize = knownSize;

  if (!useSeekableUrl) {
    driveRes = await axios.get(targetUrl, {
      headers,
      responseType: 'stream',
      timeout: 25000,
      maxRedirects: 5,
      validateStatus: (status) => status >= 200 && status < 400,
    });

    const rawCt = (driveRes.headers['content-type'] || '').toLowerCase();
    if (rawCt.includes('text/html')) {
      let htmlBody = '';
      for await (const chunk of driveRes.data) {
        htmlBody += chunk.toString();
        if (htmlBody.length > 5000) break;
      }
      const isQuota =
        htmlBody.includes('Quota exceeded') ||
        htmlBody.includes('Too many users') ||
        htmlBody.includes("can't view or download") ||
        htmlBody.includes('không thể xem hoặc tải xuống');
      if (!res.headersSent) {
        res.status(isQuota ? 429 : 403).json({
          error: isQuota
            ? 'File này đã bị Google Drive giới hạn lượt tải trong 24h (Quota Exceeded).'
            : 'Google Drive không cho phép phát file này.',
          code: isQuota ? 'QUOTA_EXCEEDED' : 'STREAM_ERROR',
        });
      }
      return;
    }

    const cl = parseInt(driveRes.headers['content-length'] || '0', 10);
    if (driveRes.headers['content-length'] === '0') {
      try { driveRes.data.destroy(); } catch (_) {}
      if (!res.headersSent) {
        res.status(422).json({
          error: 'File nhạc trên Google Drive bị rỗng (0 byte), không thể phát.',
          code: 'EMPTY_FILE',
        });
      }
      return;
    }
    if (cl > 0) sourceSize = cl;
  }

  const shouldCache = !activeTranscodes.has(fileId) && (sourceSize === 0 || sourceSize <= MAX_CACHEABLE_SOURCE_BYTES);
  const tmpPath = shouldCache ? safeCachePath(AUDIO_CACHE_DIR, `${fileId}.${Date.now()}.tmp.mp3`) : null;
  let cacheStream = tmpPath ? fs.createWriteStream(tmpPath) : null;
  let cacheBytesWritten = 0;

  let resolveCacheLock = null;
  if (shouldCache) {
    const lockPromise = new Promise((r) => { resolveCacheLock = r; });
    activeTranscodes.set(fileId, lockPromise);
  }

  const ffArgs = buildFfmpegArgs({
    inputSource: useSeekableUrl ? targetUrl : 'pipe:0',
    accessToken,
    outputTarget: 'pipe:1',
  });
  const ff = spawn('ffmpeg', ffArgs, { stdio: ['pipe', 'pipe', 'pipe'] });

  let stderrTail = '';
  ff.stderr.on('data', (d) => {
    stderrTail = (stderrTail + d.toString()).slice(-400);
  });

  let clientAborted = false;
  let headersSent = false;
  let cleanedUp = false;
  let ffClosed = false;
  let ffExitCode = null;
  let cacheFinished = !cacheStream;

  const killTimer = setTimeout(() => {
    try { ff.kill('SIGKILL'); } catch (_) {}
  }, 10 * 60 * 1000);

  const releaseLock = () => {
    if (resolveCacheLock) {
      const fn = resolveCacheLock;
      resolveCacheLock = null;
      activeTranscodes.delete(fileId);
      fn();
    }
  };

  const cleanupTmpFile = () => {
    if (tmpPath) {
      try {
        if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
      } catch (_) {}
    }
  };

  const tryCommitCache = () => {
    if (!ffClosed || !cacheFinished) return;
    clearTimeout(killTimer);
    if (!clientAborted && ffExitCode === 0 && tmpPath && cacheBytesWritten > 1000 && fs.existsSync(tmpPath)) {
      try {
        if (!fs.existsSync(cachedMp3Path)) {
          fs.renameSync(tmpPath, cachedMp3Path);
          pruneAudioCacheDir();
        } else {
          cleanupTmpFile();
        }
      } catch (_) {
        cleanupTmpFile();
      }
    } else {
      cleanupTmpFile();
    }
    releaseLock();
  };

  const abortAll = (reason) => {
    if (cleanedUp) return;
    cleanedUp = true;
    clearTimeout(killTimer);
    try { driveRes?.data?.destroy(); } catch (_) {}
    try { ff.kill('SIGKILL'); } catch (_) {}
    if (cacheStream) {
      try { cacheStream.destroy(); } catch (_) {}
      cacheStream = null;
      cacheFinished = true;
    }
    cleanupTmpFile();
    releaseLock();
    if (!res.headersSent && !clientAborted) {
      res.status(500).json({
        error: 'Không thể chuyển mã luồng âm thanh',
        details: reason || stderrTail.trim(),
      });
    } else if (!res.writableEnded) {
      try { res.end(); } catch (_) {}
    }
  };

  // Detect true client disconnect in Node 16+ (never use req.on('close') on GET!)
  res.on('close', () => {
    if (!res.writableEnded) {
      clientAborted = true;
      abortAll('client disconnected');
    }
  });

  if (cacheStream) {
    cacheStream.on('error', () => {
      try { cacheStream?.destroy(); } catch (_) {}
      cacheStream = null;
      cacheFinished = true;
      cleanupTmpFile();
      releaseLock();
    });
    cacheStream.on('finish', () => {
      cacheFinished = true;
      tryCommitCache();
    });
  }

  ff.stdin.on('error', () => {});
  ff.on('error', (err) => abortAll(err.message));

  if (driveRes) {
    driveRes.data.on('error', (err) => {
      if (!clientAborted) {
        console.warn(`[GDriveStream] Drive source stream error during transcode ${fileId}:`, err.message);
        abortAll(err.message);
      }
    });
    driveRes.data.pipe(ff.stdin);
  }

  ff.stdout.on('data', (chunk) => {
    if (clientAborted || cleanedUp) return;
    if (!headersSent) {
      headersSent = true;
      res.writeHead(200, {
        'Content-Type': 'audio/mpeg',
        'Accept-Ranges': 'none',
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'X-Accel-Buffering': 'no',
      });
    }
    if (cacheStream && cacheBytesWritten <= MAX_CACHEABLE_SOURCE_BYTES) {
      cacheBytesWritten += chunk.length;
      cacheStream.write(chunk);
    } else if (cacheStream && cacheBytesWritten > MAX_CACHEABLE_SOURCE_BYTES) {
      // Output exceeded cacheable cap: abandon cache file but keep streaming live!
      try { cacheStream.destroy(); } catch (_) {}
      cacheStream = null;
      cacheFinished = true;
      cleanupTmpFile();
      releaseLock();
    }

    const ok = res.write(chunk);
    if (!ok) {
      ff.stdout.pause();
      res.once('drain', () => {
        if (!clientAborted && !cleanedUp) ff.stdout.resume();
      });
    }
  });

  ff.stdout.on('end', () => {
    if (cacheStream) {
      cacheStream.end();
    }
    if (headersSent && !res.writableEnded) {
      res.end();
    }
  });

  ff.on('close', (code) => {
    ffClosed = true;
    ffExitCode = code;
    if (!headersSent && !clientAborted) {
      console.warn(`[GDriveStream] Live transcode failed before first byte for ${fileId} (code ${code}): ${stderrTail.trim()}`);
      abortAll(`FFmpeg exited with code ${code}: ${stderrTail.trim()}`);
      return;
    }
    if (headersSent && !res.writableEnded) {
      res.end();
    }
    tryCommitCache();
  });
}

function serveLocalFileRange(filePath, contentType, req, res) {
  const stat = fs.statSync(filePath);
  const totalSize = stat.size;
  const range = req.headers.range;

  if (range) {
    const match = String(range).match(/^bytes=(\d*)-(\d*)$/);
    if (!match) {
      res.writeHead(416, { 'Content-Range': `bytes */${totalSize}` });
      return res.end();
    }
    let start = match[1] ? parseInt(match[1], 10) : 0;
    let end = match[2] ? parseInt(match[2], 10) : totalSize - 1;
    if (!match[1] && match[2]) {
      // Suffix byte range: bytes=-500
      const suffix = parseInt(match[2], 10);
      start = Math.max(0, totalSize - suffix);
      end = totalSize - 1;
    }
    if (isNaN(start) || isNaN(end) || start < 0 || start >= totalSize || end < start) {
      res.writeHead(416, { 'Content-Range': `bytes */${totalSize}` });
      return res.end();
    }
    end = Math.min(end, totalSize - 1);
    const chunksize = end - start + 1;

    res.writeHead(206, {
      'Content-Range': `bytes ${start}-${end}/${totalSize}`,
      'Accept-Ranges': 'bytes',
      'Content-Length': chunksize,
      'Content-Type': contentType,
      'Cache-Control': 'no-cache',
    });
    const fileStream = fs.createReadStream(filePath, { start, end });
    fileStream.on('error', () => {
      if (!res.headersSent) res.status(500).end();
      else res.end();
    });
    res.on('close', () => {
      if (!res.writableEnded) fileStream.destroy();
    });
    fileStream.pipe(res);
  } else {
    res.writeHead(200, {
      'Content-Length': totalSize,
      'Content-Type': contentType,
      'Accept-Ranges': 'bytes',
      'Cache-Control': 'no-cache',
    });
    if (req.method === 'HEAD') return res.end();
    const fileStream = fs.createReadStream(filePath);
    fileStream.on('error', () => {
      if (!res.headersSent) res.status(500).end();
      else res.end();
    });
    res.on('close', () => {
      if (!res.writableEnded) fileStream.destroy();
    });
    fileStream.pipe(res);
  }
}

async function streamVideo(fileId, req, res) {
  if (!isValidDriveId(fileId)) {
    return res.status(400).json({ error: 'Invalid file ID' });
  }
  if (!isAllowedFileId(fileId)) {
    return res.status(403).json({ error: 'File không thuộc danh sách nguồn được phép truy cập' });
  }

  const knownMeta = getKnownFileMeta(fileId);
  let filename = req.query?.orig || knownMeta?.name || req.params?.filename || req.query?.name || '';
  if (!filename) {
    for (const entry of folderCache.values()) {
      if (entry?.data?.allAudios) {
        const found = entry.data.allAudios.find((a) => a.id === fileId);
        if (found?.name) {
          filename = found.name;
          break;
        }
      }
      if (entry?.data?.allVideos) {
        const found = entry.data.allVideos.find((v) => v.id === fileId);
        if (found?.name) {
          filename = found.name;
          break;
        }
      }
    }
  }

  const lowerName = (filename || '').toLowerCase();
  const ua = String(req.headers['user-agent'] || '');
  const range = req.headers.range;
  const isAppleClient = /AppleCoreMedia|Darwin|CFNetwork|CoreMedia/i.test(ua);
  const isAlwaysTranscode = ALWAYS_TRANSCODE_AUDIO_EXTS.some((ext) => lowerName.endsWith(ext));
  const isM4a = lowerName.endsWith('.m4a');
  const cachedMp3Path = safeCachePath(AUDIO_CACHE_DIR, `${fileId}.mp3`);

  // Determine whether this audio request should be transcoded to universal 320kbps MP3
  let shouldTranscode = isAlwaysTranscode;
  let useSeekableUrl = false;

  if (!shouldTranscode && isM4a && !isAppleClient) {
    // On Android / ExoPlayer / generic players: check if .m4a uses ALAC (unsupported natively on Android)
    if (fs.existsSync(cachedMp3Path) && fs.statSync(cachedMp3Path).size > 1000) {
      return serveLocalFileRange(cachedMp3Path, 'audio/mpeg', req, res);
    }
    const accessToken = await getValidAccessToken();
    const probe = await detectM4aCodec(fileId, accessToken, knownMeta?.size || 0);
    if (probe.isAlac) {
      shouldTranscode = true;
      useSeekableUrl = !probe.fastStart;
    }
  }

  // 1. Cached MP3 fast path (instant HTTP 206 seeking on all devices)
  if (shouldTranscode && fs.existsSync(cachedMp3Path) && fs.statSync(cachedMp3Path).size > 1000) {
    return serveLocalFileRange(cachedMp3Path, 'audio/mpeg', req, res);
  }

  // 2. Uncached transcode path
  if (shouldTranscode) {
    if (req.method === 'HEAD') {
      res.writeHead(200, {
        'Content-Type': 'audio/mpeg',
        'Accept-Ranges': 'none',
        'Cache-Control': 'no-cache, no-store',
      });
      return res.end();
    }
    try {
      // Apple AVPlayer (iOS / macOS) strictly probes Range: bytes=0-1 and requires HTTP 206 with exact length
      if (isAppleClient) {
        const ok = await ensureTranscodedCacheFile(fileId, cachedMp3Path, { useSeekableUrl });
        if (ok) {
          return serveLocalFileRange(cachedMp3Path, 'audio/mpeg', req, res);
        }
      } else {
        // Android / Android TV (ExoPlayer) & progressive clients:
        // Stream FFmpeg output live (~1.2–2.3s TTFB, never hits ExoPlayer's 8s read timeout!)
        return await streamTranscodedLive(fileId, req, res, cachedMp3Path, {
          useSeekableUrl,
          knownSize: knownMeta?.size || 0,
        });
      }
    } catch (transcodeErr) {
      console.warn(`[GDriveStream] Transcode failed for ${fileId}:`, transcodeErr.message);
      if (transcodeErr.message === 'EMPTY_FILE') {
        if (!res.headersSent) {
          return res.status(422).json({
            error: 'File nhạc trên Google Drive bị rỗng (0 byte), không thể phát.',
            code: 'EMPTY_FILE',
          });
        }
        return;
      }
      if (res.headersSent) return;
      // For formats that players can NEVER play natively (DSF/APE/WMA/ALAC on Android), return explicit error instead of broken raw bytes
      if (!lowerName.endsWith('.flac') || isAppleClient) {
        return res.status(500).json({
          error: 'Không thể chuyển mã định dạng âm thanh này',
          details: transcodeErr.message,
        });
      }
    }
  }

  const accessToken = await getValidAccessToken();
  const extraHeaders = range ? { Range: range } : {};
  const { targetUrl, headers: requestHeaders } = buildDriveDownloadRequest(fileId, accessToken, extraHeaders);

  try {
    const driveRes = await axios.get(targetUrl, {
      headers: requestHeaders,
      responseType: 'stream',
      timeout: 25000,
      maxRedirects: 5,
      validateStatus: (status) => status >= 200 && status < 400,
    });

    // Check if Google Drive returned an HTML page (e.g. Quota exceeded or Auth required)
    const rawContentType = (driveRes.headers['content-type'] || '').toLowerCase();
    if (rawContentType.includes('text/html')) {
      let htmlBody = '';
      for await (const chunk of driveRes.data) {
        htmlBody += chunk.toString();
        if (htmlBody.length > 5000) break;
      }

      const isQuota =
        htmlBody.includes('Quota exceeded') ||
        htmlBody.includes('Too many users') ||
        htmlBody.includes("can't view or download") ||
        htmlBody.includes('không thể xem hoặc tải xuống');

      console.warn(`[GDriveStream] File ${fileId} failed: Google Drive returned HTML (Quota exceeded: ${isQuota})`);

      if (!res.headersSent) {
        res.status(isQuota ? 429 : 403).json({
          error: isQuota
            ? 'File này đã bị Google Drive giới hạn lượt tải trong 24h (Quota Exceeded). Vui lòng đăng nhập tài khoản Google tại https://stremio.laboon.vn/gdrive để phát không giới hạn.'
            : 'Google Drive không cho phép phát file này hoặc yêu cầu đăng nhập tài khoản Google.',
          code: isQuota ? 'QUOTA_EXCEEDED' : 'STREAM_ERROR',
        });
      }
      return;
    }

    if (driveRes.headers['content-length'] === '0') {
      try { driveRes.data.destroy(); } catch (_) {}
      if (!res.headersSent) {
        return res.status(422).json({
          error: 'File trên Google Drive bị rỗng (0 byte), không thể phát.',
          code: 'EMPTY_FILE',
        });
      }
      return;
    }

    const status = driveRes.status === 206 || (range && driveRes.headers['content-range']) ? 206 : 200;
    const contentType = inferMimeType(filename, driveRes.headers['content-type']);

    const responseHeaders = {
      'Accept-Ranges': 'bytes',
      'Content-Type': contentType,
      'X-Accel-Buffering': 'no',
    };

    if (driveRes.headers['content-range']) {
      responseHeaders['Content-Range'] = driveRes.headers['content-range'];
    }
    if (driveRes.headers['content-length']) {
      responseHeaders['Content-Length'] = driveRes.headers['content-length'];
    }

    res.writeHead(status, responseHeaders);
    driveRes.data.pipe(res);

    driveRes.data.on('error', (err) => {
      console.error(`[GDriveStream] Stream error for file ${fileId}:`, err.message);
      if (!res.headersSent) {
        res.status(500).end();
      } else if (!res.writableEnded) {
        res.end();
      }
    });

    res.on('close', () => {
      if (!res.writableEnded && driveRes.data && typeof driveRes.data.destroy === 'function') {
        driveRes.data.destroy();
      }
    });
  } catch (err) {
    console.error(`[GDriveStream] Error streaming file ${fileId}:`, err.message);
    if (!res.headersSent) {
      const errStatus = err.response?.status === 416 ? 422 : (err.response?.status || 500);
      res.status(errStatus).json({
        error: err.response?.status === 416
          ? 'File trên Google Drive bị rỗng (0 byte) hoặc không hợp lệ'
          : 'Không thể phát media từ Google Drive',
        details: err.message,
      });
    }
  }
}

/**
 * Serve subtitle file
 */
async function streamSubtitle(fileId, res) {
  if (!isValidDriveId(fileId)) {
    return res.status(400).send('Invalid file ID');
  }
  if (!isAllowedFileId(fileId)) {
    return res.status(403).send('Forbidden');
  }
  const accessToken = await getValidAccessToken();
  let targetUrl = '';
  const requestHeaders = {};

  if (accessToken) {
    targetUrl = `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media&supportsAllDrives=true`;
    requestHeaders['Authorization'] = `Bearer ${accessToken}`;
  } else {
    targetUrl = `https://drive.usercontent.google.com/download?id=${fileId}&export=download&authuser=0&confirm=t`;
  }

  try {
    const subRes = await axios.get(targetUrl, {
      headers: requestHeaders,
      responseType: 'text',
      timeout: 10000,
    });

    res.setHeader('Content-Type', 'text/plain; charset=utf-8');
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.send(subRes.data);
  } catch (e) {
    res.status(404).send('Subtitle not found');
  }
}

module.exports = {
  loadConfig,
  saveConfig,
  extractFolderId,
  getOAuthStatus,
  setOAuthCredentials,
  getOAuthUrl,
  handleOAuthCallback,
  disconnectOAuth,
  getSources,
  addSource,
  deleteSource,
  toggleSource,
  getFolderContents,
  streamVideo,
  streamSubtitle,
};
