import { useEffect, useMemo, useState } from "react";
import { CandlestickChart, type TradeMarkerSpec } from "@/components/CandlestickChart";
import { Dialog, DialogContent, DialogTitle } from "@/components/ui/dialog";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { api } from "@/lib/api";
import type { PriceBar, TradeRow } from "@/lib/types";
import { fmtMoney, fmtNum, pnlColor } from "@/lib/utils";

const TF_MINUTES: Record<string, number> = { M1: 1, M5: 5, M15: 15, M30: 30, H1: 60, H4: 240 };
const CONTEXT_BARS = 30;   // candles of context shown before entry / after exit

/** Picks a display timeframe proportionate to how long the trade was
 * open -- a 20-minute scalp shown on M1 needs zero padding logic, but a
 * multi-day swing trade would be tens of thousands of M1 candles, so it
 * steps up to a coarser cached timeframe instead. */
function pickTimeframe(durationMinutes: number, available: string[]): string {
  const candidates = ["M1", "M5", "M15", "M30", "H1", "H4"].filter((tf) => available.includes(tf));
  if (candidates.length === 0) return available[0] ?? "M5";
  const target = durationMinutes <= 240 ? "M1" : durationMinutes <= 1440 ? "M5" : durationMinutes <= 4320 ? "M15" : "M30";
  return candidates.includes(target) ? target : candidates[candidates.length - 1];
}

export function TradeReplayDialog({
  trade, onClose, symbol, datasetVersion, availableTimeframes,
}: {
  trade: TradeRow | null;
  onClose: () => void;
  symbol: string;
  datasetVersion: string;
  availableTimeframes: string[];
}) {
  const [timeframe, setTimeframe] = useState<string>("M5");
  const [bars, setBars] = useState<PriceBar[]>([]);
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (trade) setTimeframe(pickTimeframe(trade.duration_minutes, availableTimeframes));
  }, [trade, availableTimeframes]);

  useEffect(() => {
    if (!trade) return;
    const tfMin = TF_MINUTES[timeframe] ?? 5;
    const padMs = CONTEXT_BARS * tfMin * 60_000;
    const from = new Date(new Date(trade.open_time.replace(" ", "T") + "Z").getTime() - padMs).toISOString();
    const to = new Date(new Date(trade.close_time.replace(" ", "T") + "Z").getTime() + padMs).toISOString();

    setLoading(true);
    api.priceBars({ symbol, dataset_version: datasetVersion, timeframe, date_from: from, date_to: to })
      .then(setBars)
      .finally(() => setLoading(false));
  }, [trade, timeframe, symbol, datasetVersion]);

  const markers: TradeMarkerSpec[] = useMemo(() => {
    if (!trade) return [];
    const isWin = trade.net_profit > 0;
    return [
      {
        time: trade.open_time,
        position: trade.direction === "LONG" ? "belowBar" : "aboveBar",
        color: trade.direction === "LONG" ? "#F59E0B" : "#8B5CF6",
        shape: trade.direction === "LONG" ? "arrowUp" : "arrowDown",
        text: `${trade.direction} @ ${trade.open_price.toFixed(2)}`,
      },
      {
        time: trade.close_time,
        position: trade.direction === "LONG" ? "aboveBar" : "belowBar",
        color: isWin ? "#10B981" : "#EF4444",
        shape: "circle",
        text: `${trade.reason} @ ${trade.close_price.toFixed(2)}`,
      },
    ];
  }, [trade]);

  return (
    <Dialog open={!!trade} onOpenChange={(open) => !open && onClose()}>
      <DialogContent className="max-w-3xl">
        {trade && (
          <>
            <div className="flex items-start justify-between pr-6">
              <div>
                <DialogTitle className="text-sm font-semibold">
                  {trade.direction} · {trade.open_time} → {trade.close_time}
                </DialogTitle>
                <div className="mt-1 flex items-center gap-3 text-xs text-muted-foreground">
                  <span>Entry {fmtNum(trade.open_price, 2)}</span>
                  <span>Exit {fmtNum(trade.close_price, 2)}</span>
                  <span className={pnlColor(trade.net_profit)}>{fmtMoney(trade.net_profit)}</span>
                  <span>{trade.reason}</span>
                </div>
              </div>
              <Select value={timeframe} onValueChange={setTimeframe}>
                <SelectTrigger className="w-24"><SelectValue /></SelectTrigger>
                <SelectContent>
                  {["M1", "M5", "M15", "M30", "H1", "H4"].filter((tf) => availableTimeframes.includes(tf)).map((tf) => (
                    <SelectItem key={tf} value={tf}>{tf}</SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
            <div className="mt-4">
              {loading ? (
                <div className="flex h-64 items-center justify-center text-sm text-muted-foreground">Loading candles...</div>
              ) : (
                <CandlestickChart bars={bars} markers={markers} />
              )}
            </div>
          </>
        )}
      </DialogContent>
    </Dialog>
  );
}
