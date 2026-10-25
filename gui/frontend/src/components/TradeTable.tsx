import { ArrowDown, ArrowUp, ArrowUpDown, CandlestickChart as CandlestickIcon, Search } from "lucide-react";
import { useMemo, useState } from "react";
import { Input } from "@/components/ui/input";
import { TradeReplayDialog } from "@/components/TradeReplayDialog";
import type { TradeRow } from "@/lib/types";
import { cn, fmtMoney, fmtNum, pnlColor } from "@/lib/utils";

type SortKey = keyof TradeRow;

const COLUMNS: { key: SortKey; label: string; align?: "right" }[] = [
  { key: "open_time", label: "Open" },
  { key: "close_time", label: "Close" },
  { key: "direction", label: "Dir" },
  { key: "volume", label: "Vol", align: "right" },
  { key: "open_price", label: "Entry", align: "right" },
  { key: "close_price", label: "Exit", align: "right" },
  { key: "net_profit", label: "Profit", align: "right" },
  { key: "reason", label: "Reason" },
  { key: "duration_minutes", label: "Duration (m)", align: "right" },
];

export function TradeTable({
  trades, symbol, datasetVersion, availableTimeframes,
}: {
  trades: TradeRow[];
  symbol: string;
  datasetVersion: string;
  availableTimeframes: string[];
}) {
  const [query, setQuery] = useState("");
  const [sortKey, setSortKey] = useState<SortKey>("open_time");
  const [sortDir, setSortDir] = useState<1 | -1>(1);
  const [directionFilter, setDirectionFilter] = useState<string | null>(null);
  const [replayTrade, setReplayTrade] = useState<TradeRow | null>(null);

  const filtered = useMemo(() => {
    let rows = trades;
    if (directionFilter) rows = rows.filter((t) => t.direction === directionFilter);
    if (query.trim()) {
      const q = query.toLowerCase();
      rows = rows.filter((t) => `${t.direction} ${t.reason} ${t.open_time}`.toLowerCase().includes(q));
    }
    return [...rows].sort((a, b) => {
      const av = a[sortKey];
      const bv = b[sortKey];
      if (av === bv) return 0;
      const cmp = (av as any) > (bv as any) ? 1 : -1;
      return cmp * sortDir;
    });
  }, [trades, query, sortKey, sortDir, directionFilter]);

  function toggleSort(key: SortKey) {
    if (key === sortKey) setSortDir((d) => (d === 1 ? -1 : 1));
    else {
      setSortKey(key);
      setSortDir(1);
    }
  }

  return (
    <div>
      <div className="flex items-center gap-2 pb-2">
        <div className="relative flex-1 max-w-xs">
          <Search className="pointer-events-none absolute left-2.5 top-2.5 h-3.5 w-3.5 text-muted-foreground" />
          <Input placeholder="Search trades..." className="pl-8" value={query} onChange={(e) => setQuery(e.target.value)} />
        </div>
        <div className="flex gap-1">
          {["LONG", "SHORT"].map((d) => (
            <button
              key={d}
              onClick={() => setDirectionFilter((cur) => (cur === d ? null : d))}
              className={cn(
                "rounded-md border px-2.5 py-1 text-[11px] font-medium transition-colors",
                directionFilter === d ? "border-primary/40 bg-primary/15 text-primary" : "border-border text-muted-foreground hover:bg-surface-hover",
              )}
            >
              {d}
            </button>
          ))}
        </div>
        <div className="ml-auto text-[11px] text-muted-foreground">{filtered.length} of {trades.length} trades</div>
      </div>

      <div className="max-h-96 overflow-auto rounded-md border border-border">
        <table className="w-full text-xs">
          <thead className="sticky top-0 bg-surface">
            <tr>
              {COLUMNS.map((c) => (
                <th
                  key={c.key}
                  onClick={() => toggleSort(c.key)}
                  className={cn(
                    "cursor-pointer select-none whitespace-nowrap border-b border-border px-3 py-2 font-medium text-muted-foreground hover:text-foreground",
                    c.align === "right" ? "text-right" : "text-left",
                  )}
                >
                  <span className="inline-flex items-center gap-1">
                    {c.label}
                    {sortKey === c.key ? (sortDir === 1 ? <ArrowUp className="h-3 w-3" /> : <ArrowDown className="h-3 w-3" />) : <ArrowUpDown className="h-3 w-3 opacity-30" />}
                  </span>
                </th>
              ))}
              <th className="border-b border-border px-3 py-2" />
            </tr>
          </thead>
          <tbody>
            {filtered.map((t, i) => (
              <tr key={i} className="group border-b border-border/60 last:border-0 hover:bg-surface-hover">
                <td className="whitespace-nowrap px-3 py-1.5 font-tabular">{t.open_time}</td>
                <td className="whitespace-nowrap px-3 py-1.5 font-tabular">{t.close_time}</td>
                <td className="px-3 py-1.5">{t.direction}</td>
                <td className="px-3 py-1.5 text-right font-tabular">{fmtNum(t.volume, 2)}</td>
                <td className="px-3 py-1.5 text-right font-tabular">{fmtNum(t.open_price, 2)}</td>
                <td className="px-3 py-1.5 text-right font-tabular">{fmtNum(t.close_price, 2)}</td>
                <td className={cn("px-3 py-1.5 text-right font-tabular font-medium", pnlColor(t.net_profit))}>{fmtMoney(t.net_profit)}</td>
                <td className="px-3 py-1.5 text-muted-foreground">{t.reason}</td>
                <td className="px-3 py-1.5 text-right font-tabular">{fmtNum(t.duration_minutes, 0)}</td>
                <td className="px-2 py-1.5">
                  <button
                    onClick={() => setReplayTrade(t)}
                    title="View candlestick chart for this trade"
                    className="rounded p-1 text-muted-foreground opacity-0 transition-opacity hover:bg-surface hover:text-primary group-hover:opacity-100"
                  >
                    <CandlestickIcon className="h-3.5 w-3.5" />
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <TradeReplayDialog
        trade={replayTrade}
        onClose={() => setReplayTrade(null)}
        symbol={symbol}
        datasetVersion={datasetVersion}
        availableTimeframes={availableTimeframes}
      />
    </div>
  );
}
