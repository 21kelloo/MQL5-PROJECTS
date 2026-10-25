import { useMemo } from "react";
import {
  Area, AreaChart, Brush, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis,
} from "recharts";
import type { EquityPoint } from "@/lib/types";
import { fmtMoney, fmtPct } from "@/lib/utils";

function TooltipCard({ active, payload, label }: any) {
  if (!active || !payload?.length) return null;
  const row = payload[0].payload;
  return (
    <div className="rounded-md border border-border bg-card px-3 py-2 text-xs shadow-panel">
      <div className="text-muted-foreground">{label}</div>
      <div className="mt-1 font-tabular font-medium text-foreground">{fmtMoney(row.equity)}</div>
      <div className="font-tabular text-[11px] text-muted-foreground">balance {fmtMoney(row.balance)}</div>
      <div className="font-tabular text-[11px] text-destructive">DD {fmtPct(row.ddPct)}</div>
    </div>
  );
}

export function EquityChart({ data }: { data: EquityPoint[] }) {
  const rows = useMemo(() => {
    let peak = -Infinity;
    return data.map((d) => {
      peak = Math.max(peak, d.equity);
      const ddPct = peak > 0 ? ((d.equity - peak) / peak) * 100 : 0;
      return { ...d, ddPct };
    });
  }, [data]);

  if (!rows.length) {
    return <div className="flex h-64 items-center justify-center text-sm text-muted-foreground">No equity data.</div>;
  }

  return (
    <div className="h-72 w-full">
      <ResponsiveContainer width="100%" height="100%">
        <AreaChart data={rows} margin={{ top: 8, right: 12, left: 0, bottom: 0 }}>
          <defs>
            <linearGradient id="equityFill" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stopColor="hsl(258 90% 66%)" stopOpacity={0.32} />
              <stop offset="100%" stopColor="hsl(258 90% 66%)" stopOpacity={0} />
            </linearGradient>
          </defs>
          <CartesianGrid stroke="hsl(217 25% 23%)" strokeDasharray="3 3" vertical={false} />
          <XAxis dataKey="t" tick={{ fontSize: 10, fill: "hsl(215 20% 65%)" }} minTickGap={40} axisLine={{ stroke: "hsl(217 25% 23%)" }} tickLine={false} />
          <YAxis
            tick={{ fontSize: 10, fill: "hsl(215 20% 65%)" }}
            width={64}
            axisLine={false}
            tickLine={false}
            tickFormatter={(v) => `$${(v / 1000).toFixed(0)}k`}
            domain={["auto", "auto"]}
          />
          <Tooltip content={<TooltipCard />} />
          <Area type="monotone" dataKey="equity" stroke="hsl(258 90% 66%)" strokeWidth={1.5} fill="url(#equityFill)" isAnimationActive={false} />
          <Brush dataKey="t" height={20} stroke="hsl(217 25% 23%)" fill="hsl(224 24% 13%)" travellerWidth={8} tickFormatter={() => ""} />
        </AreaChart>
      </ResponsiveContainer>
    </div>
  );
}
