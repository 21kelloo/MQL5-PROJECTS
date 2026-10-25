import { Clock } from "lucide-react";
import { useEffect, useState } from "react";
import { api } from "@/lib/api";
import type { RecentResult } from "@/lib/types";
import { cn, fmtPct, pnlColor } from "@/lib/utils";

export function RecentTests({ kind, onSelect }: { kind: "backtest" | "walkforward" | "isoos"; onSelect: (id: string) => void }) {
  const [items, setItems] = useState<RecentResult[] | null>(null);

  useEffect(() => {
    let mounted = true;
    api.results(50).then((all) => mounted && setItems(all.filter((r) => r.kind === kind)));
    return () => {
      mounted = false;
    };
  }, [kind]);

  if (items === null) return null;
  if (items.length === 0) {
    return (
      <div className="rounded-lg border border-dashed border-border p-6 text-center text-xs text-muted-foreground">
        No tests yet. Configure a run above and click Run.
      </div>
    );
  }

  return (
    <div className="space-y-1.5">
      {items.map((r) => {
        const returnPct = r.total_return_pct ?? r.avg_oos_return_pct ?? r.oos_return_pct;
        const dd = r.max_drawdown_pct;
        const pf = r.profit_factor ?? r.oos_profit_factor;
        return (
          <button
            key={r.id}
            onClick={() => onSelect(r.id)}
            className="flex w-full items-center justify-between rounded-md border border-border bg-card px-3 py-2 text-left text-xs transition-colors hover:bg-surface-hover"
          >
            <div className="flex items-center gap-2.5">
              <Clock className="h-3.5 w-3.5 text-muted-foreground" />
              <div>
                <div className="font-medium text-foreground">{r.strategy_key} · {r.symbol}</div>
                <div className="text-[10px] text-muted-foreground">{new Date(r.created_at).toLocaleString()}</div>
              </div>
            </div>
            <div className="flex items-center gap-3 font-tabular">
              {typeof returnPct === "number" && <span className={cn("font-medium", pnlColor(returnPct))}>{fmtPct(returnPct)}</span>}
              {typeof dd === "number" && <span className="text-muted-foreground">DD {dd.toFixed(1)}%</span>}
              {typeof pf === "number" && <span className="text-muted-foreground">PF {pf.toFixed(2)}</span>}
            </div>
          </button>
        );
      })}
    </div>
  );
}
