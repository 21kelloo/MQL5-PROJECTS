// Strategy name from the EA's order comment (SAPSAN writes e.g. "RB_v4 r=812.40", "LH_S7 ...", "LHE2 r=...").
const NAMES: Record<string, string> = {
  VB: 'VaultBreak', NO: 'NightORB', GS: 'GoldSpring', IB: 'IBS', RJ: 'Range6J USDJPY', RG: 'Range6J Gold',
  NM: 'NasMom', RB: 'RangeDE40', RN: 'RangeNAS', DC: 'Donchian', AC: 'ATR Candle', SD: 'SmashDay', CE50: 'CE50',
  LH: 'Liquidity Hunter', LHE: 'LHD EMA', RBD: 'RangeBreakout Duo', MANUAL: 'Manual trades',
};

export const MANUAL_REASONS = new Set([0, 1, 2]);           // DEAL_REASON_CLIENT, _MOBILE, _WEB

export function tagOf(comment: string | null | undefined, magic: number, reason?: number): string {
  const c = (comment || '').trim();
  const first = c.split(/\s+/)[0] || '';
  if (/^LH_S\d/i.test(first)) return 'LH';
  if (/^LHE\d/i.test(first)) return 'LHE';
  const m = first.match(/^([A-Z]{2,4}\d{0,2})_v\d+$/i);     // "RB_v4" -> RB
  if (m) return m[1].toUpperCase();
  if (/^CE50/i.test(first)) return 'CE50';
  if (first && !/^\[|^(sl|tp|so)\b/i.test(first)) return first.slice(0, 20);
  if (reason !== undefined && MANUAL_REASONS.has(reason) && !magic) return 'MANUAL';
  return magic ? `magic ${magic}` : 'MANUAL';
}

export function strategyName(tag: string): string {
  return NAMES[tag] || tag;
}

// r=<risk money> written by SAPSAN / the duo EAs in the entry comment
export function riskOf(comment: string | null | undefined): number {
  const m = (comment || '').match(/r=([\d.]+)/);
  return m ? parseFloat(m[1]) : 0;
}
