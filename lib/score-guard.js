/**
 * Reject leaderboard posts the real client cannot produce.
 *
 * The HTML and Godot clients both send rank from the kill thresholds below,
 * and score from graze (12), point pickups (500), bullet pops (5 or 80),
 * kills (100 or 500), wave clears (50), and a flat +50000 when an extend is
 * wasted at max lives. Multiplier is (1 + rankIndex * 0.5) * (1 + ngPlus) * difficulty.
 *
 * POST /api/scores used to store the client numbers after a 999999999999 clamp.
 * A probe on 2026-10-27 stored that clamp with 1 kill and rank C (rank C
 * starts at 25 kills). Queries stay parameterized; this only bounds the row.
 */

const RANKS = [
  { k: 0, r: 'D' },
  { k: 25, r: 'C' },
  { k: 60, r: 'B' },
  { k: 120, r: 'A' },
  { k: 200, r: 'S' },
  { k: 320, r: 'SS' },
];

const DIFF = { NORMAL: 1, HARD: 1.5, HELL: 2.2 };
const SCORE_ABS_MAX = 999999999999;

function rankIndex(kills) {
  let idx = 0;
  for (let i = 0; i < RANKS.length; i++) if (kills >= RANKS[i].k) idx = i;
  return idx;
}

function rankFromKills(kills) {
  return RANKS[rankIndex(kills)].r;
}

function normalizeMode(raw) {
  const s = String(raw == null ? '' : raw).trim();
  const m = /^(NORMAL|HARD|HELL)(?:\+(\d{1,3}))?$/.exec(s);
  if (!m) return { ok: true, mode: 'NORMAL', diff: 1, ng: 0 };
  const ng = m[2] ? parseInt(m[2], 10) : 0;
  if (ng > 100) return { ok: false, reason: 'mode' };
  return {
    ok: true,
    mode: ng > 0 ? `${m[1]}+${ng}` : m[1],
    diff: DIFF[m[1]],
    ng,
  };
}

/**
 * Ceiling for one run. The flat term covers a long graze-and-pickup session
 * at ×1 (about 40k grazes). The per-kill term scales with the same multiplier
 * the client uses. Tuned so every stored legitimate row sits under it, and a
 * 1-kill post cannot reach the real top of the board on any legal mode.
 */
function maxPlausibleScore(kills, modeInfo) {
  const mult = (1 + rankIndex(kills) * 0.5) * (1 + modeInfo.ng) * modeInfo.diff;
  return Math.floor(500000 + kills * 15000 * mult);
}

function assessScore(input) {
  const kills = Math.max(0, Math.min(100000, parseInt(input && input.kills, 10) || 0));
  let score = parseInt(input && input.score, 10);
  if (!Number.isFinite(score)) score = 0;
  score = Math.max(0, Math.min(SCORE_ABS_MAX, score));
  const modeInfo = normalizeMode(input && input.mode);
  if (!modeInfo.ok) {
    return { ok: false, reason: modeInfo.reason, kills, score };
  }
  const expect = rankFromKills(kills);
  const rank = String(input && input.rank != null ? input.rank : '').trim();
  if (rank !== expect) {
    return { ok: false, reason: 'rank', expect, rank, kills, score, mode: modeInfo.mode };
  }
  const cap = maxPlausibleScore(kills, modeInfo);
  if (score > cap) {
    return { ok: false, reason: 'score', cap, kills, score, mode: modeInfo.mode, rank: expect };
  }
  return { ok: true, kills, score, rank: expect, mode: modeInfo.mode, cap };
}

module.exports = {
  RANKS,
  assessScore,
  maxPlausibleScore,
  normalizeMode,
  rankFromKills,
};
