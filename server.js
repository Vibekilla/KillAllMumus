/**
 * Bobina: Kill All Mumus — production server
 * Express static game + Postgres leaderboard + Bobina.moe OIDC
 */
const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '.env') });
const express = require('express');
const cookieParser = require('cookie-parser');
const { createPool, migrate, claimScoresForPlayer } = require('./lib/db');
const { mountBobinaAuth, sessionPlayer, configured: bobinaConfigured } = require('./lib/bobina-auth');
const { resolveLinkedDisplay, fetchMini } = require('./lib/bobina-profile');
const { getProgress, putProgress, ensureProgressColumn } = require('./lib/progress');
const { assessScore } = require('./lib/score-guard');

let sharp = null;
try {
  sharp = require('sharp');
} catch (e) {
  console.error('sharp unavailable:', e.message);
}

const app = express();
const PORT = Number(process.env.PORT) || 3000;
const HOST = process.env.HOSTNAME || '127.0.0.1';
const GROUP = process.env.ARTIFACT_GROUP || 'web_development';
const PUBLIC_ORIGIN = process.env.PUBLIC_ORIGIN || 'https://killallmumus.com';
const BASE = process.env.PUBLIC_BASE || '';

if (!process.env.DATABASE_URL && !process.env.PGPASSWORD) {
  console.error('FATAL: DATABASE_URL (or PG* vars) required');
  process.exit(1);
}

const pool = createPool();

app.use(express.json({ limit: '256kb' }));
app.use(cookieParser());
app.set('trust proxy', 1);

function clean(s, max) {
  return String(s == null ? '' : s)
    .replace(/[<>\n\r\t"']/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, max);
}
const esc = (s) =>
  String(s).replace(
    /[&<>"']/g,
    (c) =>
      ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])
  );

async function dbQuery(sql, params) {
  const r = await pool.query(sql, params || []);
  return r.rows || [];
}
async function dbExec(sql, params) {
  await pool.query(sql, params || []);
}

// Keep in sync with the client OUTFITS list (public/index.html).
const OUTFIT_KEYS = [
  'og', 'maid', 'nanosuit', 'badger', 'viking', 'ourbit', 'bullbina', 'monke',
  'pickle', 'emblem', 'labrat', 'neko', 'kigurumi', 'cheese', 'business',
  'jester', 'samurai', 'bride', 'angel', 'golden', 'succubus', 'voidling',
  'honeybee', 'banana', 'squirrely', 'honeypot', 'empress', 'cabal',
];

/**
 * Leaderboard rows:
 *  - linked (bc_id): display Bobina username via mini helper; profile → bobina.moe
 *  - anonymous: display X handle; profile → x.com
 */
async function topScores(limit) {
  const n = Math.max(1, Math.min(200, Number(limit) || 100));
  const rows = await dbQuery(
    `SELECT name, handle, score, kills, rank, mode, won, outfit,
            bc_id, bobina_username, x_id, avatar
     FROM bobina_scores
     ORDER BY score DESC
     LIMIT $1`,
    [n]
  );

  const out = [];
  for (const r of rows) {
    const base = {
      score: Number(r.score),
      kills: Number(r.kills),
      rank: r.rank,
      mode: r.mode,
      won: Number(r.won),
      outfit: r.outfit,
      xId: r.x_id || null,
    };

    if (r.bc_id) {
      const linked = await resolveLinkedDisplay(r.bc_id, {
        bobinaUsername: r.bobina_username,
        avatar: r.avatar,
        name: r.name,
      });
      // Persist refreshed username occasionally (non-blocking best-effort)
      if (
        linked.bobinaUsername &&
        linked.bobinaUsername !== r.bobina_username &&
        !linked.deleted
      ) {
        dbExec(
          `UPDATE bobina_scores SET bobina_username = $2, name = $3, avatar = COALESCE($4, avatar)
           WHERE bc_id = $1`,
          [
            r.bc_id,
            linked.bobinaUsername,
            linked.displayName,
            linked.avatar,
          ]
        ).catch(() => {});
      }
      const xHandle = (r.handle || '').replace(/^@+/, '');
      out.push({
        ...base,
        linked: true,
        bcId: r.bc_id,
        name: linked.deleted
          ? 'Anonymous Mumu Slayer'
          : linked.displayName,
        handle: xHandle || null,
        bobinaUsername: linked.deleted ? null : linked.bobinaUsername,
        avatar: linked.avatar,
        profileUrl: linked.deleted ? null : linked.profileUrl,
        xUrl: xHandle ? `https://x.com/${xHandle}` : r.x_id ? `https://x.com/i/user/${r.x_id}` : null,
      });
    } else {
      const xHandle = (r.handle || '').replace(/^@+/, '');
      const name = xHandle
        ? `@${xHandle}`
        : r.name && r.name !== 'Anon'
          ? r.name
          : 'Anon';
      out.push({
        ...base,
        linked: false,
        bcId: null,
        name,
        handle: xHandle || null,
        bobinaUsername: null,
        avatar: null,
        profileUrl: xHandle ? `https://x.com/${xHandle}` : null,
        xUrl: xHandle ? `https://x.com/${xHandle}` : null,
      });
    }
  }
  return out;
}

// Bobina.moe OIDC routes (/auth/bobina, /api/me, …)
mountBobinaAuth(app, pool);

// ---- Full game progress (emblems, arsenal, stats, shop, …) for linked accounts ----
app.get('/api/progress', async (req, res) => {
  try {
    const player = await sessionPlayer(pool, req);
    if (!player) {
      return res.status(401).json({ ok: false, authenticated: false });
    }
    const data = await getProgress(pool, player.bc_id);
    res.json({
      ok: true,
      authenticated: true,
      bcId: player.bc_id,
      progress: data.progress,
      updatedAt: data.updatedAt,
    });
  } catch (e) {
    console.error('GET /api/progress', e);
    res.status(500).json({ ok: false, error: 'server error' });
  }
});

app.put('/api/progress', async (req, res) => {
  try {
    const player = await sessionPlayer(pool, req);
    if (!player) {
      return res.status(401).json({ ok: false, authenticated: false });
    }
    const body = req.body?.progress ?? req.body;
    if (!body || typeof body !== 'object') {
      return res.status(400).json({ ok: false, error: 'missing progress' });
    }
    const data = await putProgress(pool, player.bc_id, body);
    res.json({
      ok: true,
      authenticated: true,
      bcId: player.bc_id,
      progress: data.progress,
      updatedAt: data.updatedAt,
    });
  } catch (e) {
    console.error('PUT /api/progress', e);
    res.status(500).json({ ok: false, error: 'server error' });
  }
});

app.get('/api/scores', async (req, res) => {
  try {
    res.json(await topScores(100));
  } catch (e) {
    console.error('GET /api/scores', e.message);
    res.json([]);
  }
});

// simple per-IP throttle. nginx overwrites X-Real-IP with $remote_addr.
// The raw X-Forwarded-For header keeps whatever the client sent in front,
// so keying the throttle on it let a probe rotate a fake prefix.
function clientIp(req) {
  const raw = req.headers['x-real-ip'];
  const ip = (Array.isArray(raw) ? raw[0] : raw || '').trim();
  if (ip && /^[0-9a-fA-F:.]+$/.test(ip) && ip.length < 64) return ip;
  return req.socket.remoteAddress || 'x';
}

const lastPost = new Map();
app.post('/api/scores', async (req, res) => {
  try {
    const ip = clientIp(req);
    const now = Date.now();
    if (lastPost.has(ip) && now - lastPost.get(ip) < 2500) {
      return res.status(429).json({ ok: false, error: 'slow down' });
    }
    lastPost.set(ip, now);
    if (lastPost.size > 5000) {
      for (const [k, t] of lastPost) {
        if (now - t > 60_000) lastPost.delete(k);
      }
    }

    const player = await sessionPlayer(pool, req);

    let { handle, score, kills, rank, mode, won, outfit } = req.body || {};
    // Anonymous players: X handle is the attribution key we persist
    handle = clean(handle, 16).replace(/^@+/, '').replace(/[^A-Za-z0-9_]/g, '');
    const verdict = assessScore({
      score,
      kills,
      rank: clean(rank, 3),
      mode,
    });
    if (!verdict.ok) {
      console.warn(
        'POST /api/scores rejected',
        verdict.reason,
        'score', verdict.score,
        'kills', verdict.kills,
        'rank', clean(rank, 3),
        'mode', clean(mode, 16)
      );
      return res.status(400).json({ ok: false, error: 'score rejected' });
    }
    score = verdict.score;
    kills = verdict.kills;
    rank = verdict.rank;
    mode = verdict.mode;
    won = won ? 1 : 0;
    outfit = OUTFIT_KEYS.includes(outfit) ? outfit : 'og';

    const BLOCKED = [
      'test', 'testuser', 'tester', 'testing', 'admin', 'anon', 'anonymous',
      'null', 'undefined',
    ];
    if (handle && BLOCKED.includes(handle.toLowerCase())) {
      return res.json({ ok: true, updated: false, scores: await topScores(100) });
    }

    let bcId = null;
    let bobinaUsername = null;
    let xId = null;
    let avatar = null;
    let name = handle ? '@' + handle : 'Anon';

    if (player) {
      // Linked Bobina account — canonical key is bc_id; display via mini helper
      bcId = player.bc_id;
      const mini = await fetchMini(bcId);
      bobinaUsername = mini?.username || player.cached_username || null;
      avatar = mini?.image || player.cached_avatar || null;
      xId = player.cached_x_id || null;
      name = bobinaUsername ? '@' + bobinaUsername : 'Bobina player';
      // Keep X handle as secondary credit (from account or this run)
      if (player.cached_x_username) {
        handle = clean(player.cached_x_username, 16).replace(/^@+/, '');
      }
      // Claim any prior anonymous runs under this X / bobina name
      await claimScoresForPlayer(pool, {
        bcId,
        bobinaUsername,
        avatar,
        xId,
        xUsername: handle || player.cached_x_username,
        claimHandle: handle || bobinaUsername,
      });
    } else {
      // Anonymous: must save X handle for credit (empty handle → Anon, no dedup identity)
      name = handle ? '@' + handle : 'Anon';
      bobinaUsername = null;
      bcId = null;
    }

    // Dedup identity
    if (bcId) {
      const rows = await dbQuery(
        'SELECT MAX(score) AS best FROM bobina_scores WHERE bc_id = $1',
        [bcId]
      );
      const best = rows[0] && rows[0].best != null ? Number(rows[0].best) : -1;
      if (score <= best) {
        return res.json({ ok: true, updated: false, scores: await topScores(100) });
      }
      await dbExec('DELETE FROM bobina_scores WHERE bc_id = $1', [bcId]);
      // Also drop unlinked rows with same X handle so they don't double-list
      if (handle) {
        await dbExec(
          `DELETE FROM bobina_scores WHERE bc_id IS NULL AND LOWER(handle) = LOWER($1)`,
          [handle]
        );
      }
    } else if (handle) {
      const taken = await dbQuery(
        `SELECT 1 FROM bobina_scores
          WHERE bc_id IS NOT NULL AND (
            LOWER(handle) = LOWER($1)
            OR LOWER(bobina_username) = LOWER($1)
            OR LOWER(REGEXP_REPLACE(COALESCE(name, ''), '^@+', '')) = LOWER($1)
          )
         UNION ALL
         SELECT 1 FROM players
          WHERE LOWER(cached_x_username) = LOWER($1)
             OR LOWER(cached_username) = LOWER($1)
         LIMIT 1`,
        [handle]
      );
      if (taken.length) {
        return res.status(400).json({ ok: false, error: 'handle taken' });
      }
      const rows = await dbQuery(
        `SELECT MAX(score) AS best FROM bobina_scores
         WHERE bc_id IS NULL AND LOWER(handle) = LOWER($1)`,
        [handle]
      );
      const best = rows[0] && rows[0].best != null ? Number(rows[0].best) : -1;
      if (score <= best) {
        return res.json({ ok: true, updated: false, scores: await topScores(100) });
      }
      await dbExec(
        `DELETE FROM bobina_scores WHERE bc_id IS NULL AND LOWER(handle) = LOWER($1)`,
        [handle]
      );
    }

    await dbExec(
      `INSERT INTO bobina_scores
         (name, handle, score, kills, rank, mode, won, outfit, bc_id, bobina_username, x_id, avatar)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`,
      [name, handle || '', score, kills, rank, mode, won, outfit, bcId, bobinaUsername, xId, avatar]
    );

    if (bcId) {
      await dbExec(
        `UPDATE players SET
           high_score = GREATEST(high_score, $2),
           kills = GREATEST(kills, $3),
           games_played = games_played + 1,
           cached_username = COALESCE($4, cached_username),
           cached_avatar = COALESCE($5, cached_avatar),
           updated_at = NOW()
         WHERE bc_id = $1`,
        [bcId, score, kills, bobinaUsername, avatar]
      );
    }

    res.json({ ok: true, updated: true, linked: !!bcId, scores: await topScores(100) });
  } catch (e) {
    console.error('POST /api/scores', e.message);
    res.status(500).json({ ok: false, error: 'server error' });
  }
});

// Resolve a leaderboard bc_id → fresh bobina.moe profile (proxy / helper)
app.get('/api/bobina/mini/:bcId', async (req, res) => {
  try {
    const bcId = clean(req.params.bcId, 80);
    if (!bcId.startsWith('bc_') && !/^[a-zA-Z0-9_.-]+$/.test(bcId)) {
      return res.status(400).json({ error: 'invalid id' });
    }
    const data = await fetchMini(bcId);
    if (!data) return res.status(404).json({ error: 'not found' });
    res.set('Cache-Control', 'public, max-age=120');
    res.json(data);
  } catch (e) {
    res.status(502).json({ error: 'profile lookup failed' });
  }
});

// Themed share page
app.get('/share/:type', (req, res) => {
  const won = req.params.type === 'win';
  const score = clean(req.query.s, 12) || '0';
  const kills = clean(req.query.k, 8) || '0';
  const rank = clean(req.query.r, 3) || 'D';
  const handle = clean(req.query.h, 16).replace(/^@+/, '');
  const q = `s=${encodeURIComponent(score)}&k=${encodeURIComponent(kills)}&r=${encodeURIComponent(rank)}${handle ? '&h=' + encodeURIComponent(handle) : ''}`;
  const img = `${PUBLIC_ORIGIN}${BASE}/share-img/${won ? 'win' : 'over'}.png?${q}`;
  const who = handle ? `@${esc(handle)}` : 'A challenger';
  const title = won
    ? 'BOBO IS SAVED! — Bobina: Kill All Mumus!!'
    : 'Down but not out — Bobina: Kill All Mumus!!';
  const desc = won
    ? `${who} exterminated ${esc(kills)} Mumus (Rank ${esc(rank)}, ${esc(score)} pts) and saved Bobo! Can you beat it?`
    : `${who} took down ${esc(kills)} Mumus (Rank ${esc(rank)}, ${esc(score)} pts) before the horde won. Think you can do better?`;
  res.type('html').send(`<!DOCTYPE html><html><head><meta charset="utf-8">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${desc}">
<meta property="og:image" content="${img}">
<meta property="og:url" content="${PUBLIC_ORIGIN}${BASE}/">
<meta property="og:type" content="website">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${esc(title)}">
<meta name="twitter:description" content="${desc}">
<meta name="twitter:image" content="${img}">
<meta http-equiv="refresh" content="0; url=${BASE || '/'}">
<title>${esc(title)}</title></head>
<body style="background:#12060c;color:#fff;font-family:sans-serif;text-align:center;padding-top:80px">
Loading Bobina: Kill All Mumus!! … <a style="color:#ff7ab5" href="${BASE || '/'}">Play now</a></body></html>`);
});

function shareSvg({ won, score, kills, rank, handle }) {
  const who = handle ? '@' + esc(handle) : 'A CHALLENGER';
  const g1 = won ? '#2a1030' : '#1a0810',
    g2 = won ? '#4a1828' : '#3a1020';
  const accent = won ? '#ffe08a' : '#ff6b8a';
  const status = won ? 'BOBO IS SAVED!' : 'DOWN BUT NOT OUT';
  const stat = (cx, label, val, fs) => `
    <rect x="${cx - 150}" y="300" width="300" height="152" rx="16" fill="#ffffff" fill-opacity="0.06" stroke="${accent}" stroke-opacity="0.4" stroke-width="2"/>
    <text x="${cx}" y="350" text-anchor="middle" font-family="Arial, sans-serif" font-weight="700" font-size="26" fill="#c8b0d0" letter-spacing="4">${label}</text>
    <text x="${cx}" y="424" text-anchor="middle" font-family="Arial, sans-serif" font-weight="900" font-size="${fs}" fill="#ffffff">${esc(val)}</text>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630">
    <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${g1}"/><stop offset="1" stop-color="${g2}"/></linearGradient></defs>
    <rect width="1200" height="630" fill="url(#bg)"/>
    <rect x="16" y="16" width="1168" height="598" rx="26" fill="none" stroke="${accent}" stroke-opacity="0.35" stroke-width="4"/>
    <text x="600" y="98" text-anchor="middle" font-family="Arial, sans-serif" font-weight="900" font-size="50" fill="#ff5b8d">BOBINA: KILL ALL MUMUS!!</text>
    <text x="600" y="176" text-anchor="middle" font-family="Arial, sans-serif" font-weight="900" font-size="64" fill="${accent}">${status}</text>
    <text x="600" y="228" text-anchor="middle" font-family="Arial, sans-serif" font-size="30" fill="#e8cfe0">${who} vs the Mumu horde</text>
    ${stat(255, 'MUMUS', kills, 56)}
    ${stat(600, 'RANK', rank, 62)}
    ${stat(945, 'SCORE', score, String(score).length > 6 ? 44 : 56)}
    <text x="600" y="560" text-anchor="middle" font-family="Arial, sans-serif" font-weight="700" font-size="26" fill="#9a8ba8">#KillAllMumus   ·   $EMBLEM   ·   bobina.moe</text>
  </svg>`;
}

app.get('/share-img/:type.png', async (req, res) => {
  try {
    const won = req.params.type === 'win';
    const score = clean(req.query.s, 12) || '0';
    const kills = clean(req.query.k, 8) || '0';
    const rank = clean(req.query.r, 3) || 'D';
    const handle = clean(req.query.h, 16).replace(/^@+/, '');
    res.set('Cache-Control', 'public, max-age=86400');
    if (!sharp) {
      return res.redirect(`${BASE}/${won ? 'share-win.png' : 'share-over.png'}`);
    }
    const svg = shareSvg({ won, score, kills, rank, handle });
    const png = await sharp(Buffer.from(svg))
      .png({ compressionLevel: 9, palette: true, quality: 72, effort: 7 })
      .toBuffer();
    res.type('png').send(png);
  } catch (e) {
    res.status(500).send('err');
  }
});

const GODOT_DIR = path.join(__dirname, 'public_godot');
const LEGACY_DIR = path.join(__dirname, 'public');
const fs = require('fs');

// HTML client (public/) is the production source of truth.
// Godot web export lives at public_godot/ and is testable without flipping production.
const godotExportReady =
  fs.existsSync(path.join(GODOT_DIR, 'index.html')) &&
  (fs.existsSync(path.join(GODOT_DIR, 'index.wasm')) ||
    fs.existsSync(path.join(GODOT_DIR, 'index.pck')));
// Full cutover only when USE_GODOT=1 AND export is present
const useGodotDefault = process.env.USE_GODOT === '1' && godotExportReady;

/** Query/path flags that select the Godot test client (does not change production default). */
function wantsGodotTest(req) {
  const q = req.query || {};
  const flag = (v) => {
    if (v == null) return false;
    const s = String(v).toLowerCase();
    return s === '' || s === '1' || s === 'true' || s === 'yes' || s === 'godot' || s === 'on';
  };
  if (flag(q.test) || flag(q.godot)) return true;
  // ?client=godot
  if (String(q.client || '').toLowerCase() === 'godot') return true;
  return false;
}

/** True when this export was built with threads (SharedArrayBuffer). */
function godotThreadsEnabled() {
  try {
    const html = fs.readFileSync(path.join(GODOT_DIR, 'index.html'), 'utf8');
    // Godot 4 web shell only: const GODOT_THREADS_ENABLED = true|false;
    // Do not match comments that mention the flag name.
    const m = html.match(/const\s+GODOT_THREADS_ENABLED\s*=\s*(true|false)\s*;/);
    if (m) return m[1] === 'true';
  } catch (_) {}
  return false;
}

function setGodotHeaders(res, filePath) {
  // Threaded WASM needs COOP/COEP for SharedArrayBuffer.
  // Non-threaded builds MUST NOT set COEP require-corp — it blocks the HTML
  // lofi YouTube iframe (no CORP headers from youtube.com) so music never plays.
  if (godotThreadsEnabled()) {
    res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
    res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
  }
  if (filePath && filePath.endsWith('.wasm')) {
    res.setHeader('Content-Type', 'application/wasm');
  }
  // Avoid sticky stale Godot builds (dev ships often; 1h cache hid new .pck on /godot/)
  if (filePath && filePath.endsWith('index.html')) {
    res.setHeader('Cache-Control', 'no-cache, must-revalidate');
  } else if (
    filePath &&
    (filePath.endsWith('.js') || filePath.endsWith('.wasm') || filePath.endsWith('.pck'))
  ) {
    res.setHeader('Cache-Control', 'public, max-age=60, must-revalidate');
  }
}

// Godot HTML5 needs correct WASM MIME
express.static.mime.define({ 'application/wasm': ['wasm'] });

// ── Test entry: /?test  /?godot  /?client=godot  →  /godot/ ──────────────
app.get(['/', '/index.html'], (req, res, next) => {
  if (!godotExportReady) return next();
  if (wantsGodotTest(req) && !useGodotDefault) {
    // Preserve any other query params when redirecting
    const qs = new URLSearchParams(req.query);
    qs.delete('test');
    qs.delete('godot');
    if (String(qs.get('client') || '').toLowerCase() === 'godot') qs.delete('client');
    const rest = qs.toString();
    return res.redirect(302, '/godot/' + (rest ? '?' + rest : ''));
  }
  return next();
});

// ── Always mount Godot export under /godot/ when present (test / preview) ─
if (godotExportReady) {
  app.use(
    '/godot',
    express.static(GODOT_DIR, {
      setHeaders(res, filePath) {
        setGodotHeaders(res, filePath);
      },
      index: 'index.html',
    })
  );
  // SPA fallback under /godot/*
  app.get('/godot/*', (req, res, next) => {
    if (
      req.path.startsWith('/api') ||
      req.path.startsWith('/auth') ||
      req.path.startsWith('/share')
    ) {
      return next();
    }
    setGodotHeaders(res, 'index.html');
    res.sendFile(path.join(GODOT_DIR, 'index.html'));
  });
  console.log('Godot test client mounted at /godot/  (try /?test or /godot/)');
}

// ── Default client ───────────────────────────────────────────────────────
if (useGodotDefault) {
  app.use(
    express.static(GODOT_DIR, {
      setHeaders(res, filePath) {
        setGodotHeaders(res, filePath);
      },
    })
  );
  app.get('*', (req, res, next) => {
    if (
      req.path.startsWith('/api') ||
      req.path.startsWith('/auth') ||
      req.path.startsWith('/share') ||
      req.path.startsWith('/godot')
    ) {
      return next();
    }
    setGodotHeaders(res, 'index.html');
    res.sendFile(path.join(GODOT_DIR, 'index.html'));
  });
  // HTML legacy still available during cutover
  app.use('/legacy', express.static(LEGACY_DIR));
  console.log('Serving Godot as DEFAULT (USE_GODOT=1); HTML at /legacy/');
} else {
  app.use(express.static(LEGACY_DIR));
  console.log('Serving legacy HTML client from public/ (default)');
}

app.get('/api/health', async (req, res) => {
  try {
    const r = await pool.query('SELECT COUNT(*)::int AS n FROM bobina_scores');
    res.json({
      ok: true,
      group: GROUP,
      sharp: !!sharp,
      db: 'postgres',
      scores: r.rows[0].n,
      bobinaAuth: bobinaConfigured(),
      client: useGodotDefault ? 'godot' : 'html-legacy',
      godotExport: godotExportReady,
      godotTestUrl: godotExportReady ? '/godot/' : null,
      godotTestFlags: ['?test', '?godot', '?client=godot', '/godot/'],
      useGodotEnv: process.env.USE_GODOT === '1',
    });
  } catch (e) {
    res.status(500).json({ ok: false, error: e.message });
  }
});

async function main() {
  await migrate(pool);
  await ensureProgressColumn(pool);
  const server = app.listen(PORT, HOST, () => {
    console.log(`bobina-blaster listening on http://${HOST}:${PORT}`);
    console.log(`bobina OAuth configured: ${bobinaConfigured()}`);
    console.log(`client default: ${useGodotDefault ? 'godot' : 'html-legacy'}`);
    if (godotExportReady && !useGodotDefault) {
      console.log(`godot test: http://${HOST}:${PORT}/?test  or  /godot/`);
    }
  });

  async function shutdown(signal) {
    console.log(`${signal} received, shutting down…`);
    server.close();
    try {
      await pool.end();
    } catch (_) {
      /* ignore */
    }
    process.exit(0);
  }
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
}

main().catch((e) => {
  console.error('startup failed', e);
  process.exit(1);
});
