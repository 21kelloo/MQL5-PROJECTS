import { Play } from "lucide-react";
import { useEffect, useState } from "react";
import { EquityChart } from "@/components/EquityChart";
import { ErrorPanel } from "@/components/ErrorPanel";
import { ParamField } from "@/components/ParamField";
import { RecentTests } from "@/components/RecentTests";
import { RunningState } from "@/components/RunningState";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input, Label } from "@/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { api, pollJob } from "@/lib/api";
import type { DatasetInfo, IsOosResult, JobStatus, PerformanceStats, StrategyInfo } from "@/lib/types";
import { cn, fmtNum, fmtPct, pnlColor } from "@/lib/utils";

type Phase = "idle" | "running" | "done" | "error";

export function IsOosPage() {
  const [strategies, setStrategies] = useState<StrategyInfo[]>([]);
  const [datasets, setDatasets] = useState<DatasetInfo[]>([]);
  const [strategyKey, setStrategyKey] = useState("");
  const [datasetKey, setDatasetKey] = useState("");
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
  const [splitPct, setSplitPct] = useState(70);
  const [startingBalance, setStartingBalance] = useState(100_000);
  const [params, setParams] = useState<Record<string, unknown>>({});

  const [phase, setPhase] = useState<Phase>("idle");
  const [job, setJob] = useState<JobStatus<IsOosResult> | null>(null);

  useEffect(() => {
    api.strategies().then((s) => { setStrategies(s); if (s.length) setStrategyKey(s[0].key); });
    api.datasets().then((d) => {
      setDatasets(d);
      if (d.length) { setDatasetKey(`${d[0].symbol}::${d[0].dataset_version}`); setDateFrom(d[0].date_from ?? ""); setDateTo(d[0].date_to ?? ""); }
    });
  }, []);

  const strategy = strategies.find((s) => s.key === strategyKey);
  const dataset = datasets.find((d) => `${d.symbol}::${d.dataset_version}` === datasetKey);

  useEffect(() => {
    if (strategy) {
      const defaults: Record<string, unknown> = {};
      for (const p of strategy.params) defaults[p.key] = p.default;
      setParams(defaults);
    }
  }, [strategyKey]);

  async function run() {
    setPhase("running");
    setJob(null);
    const { job_id } = await api.runIsOos({
      strategy_key: strategyKey, symbol: dataset?.symbol ?? "", dataset_version: dataset?.dataset_version ?? "",
      date_from: dateFrom, date_to: dateTo, split_pct: splitPct, starting_balance: startingBalance, params,
    });
    pollJob<IsOosResult>(job_id, (status) => {
      setJob(status);
      if (status.status === "done") setPhase("done");
      if (status.status === "error") setPhase("error");
    });
  }

  async function loadResult(id: string) {
    const r = await api.result<IsOosResult>(id);
    setJob({ job_id: id, kind: "isoos", status: "done", result: r.result, progress_pct: 100 });
    setPhase("done");
  }

  const result = job?.result;

  return (
    <div className="mx-auto max-w-6xl space-y-5 p-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-lg font-semibold">In-Sample / Out-of-Sample</h1>
          <p className="text-xs text-muted-foreground">Split one date range and compare the same fixed parameters on each half.</p>
        </div>
        <Button size="sm" onClick={run} disabled={phase === "running" || !strategy || !dataset}>
          <Play className="h-3.5 w-3.5" /> Run IS / OOS
        </Button>
      </div>

      <Card>
        <CardContent className="grid grid-cols-2 gap-x-8 gap-y-3 p-4 sm:grid-cols-4">
          <div>
            <Label>Strategy</Label>
            <Select value={strategyKey} onValueChange={setStrategyKey}>
              <SelectTrigger><SelectValue /></SelectTrigger>
              <SelectContent>{strategies.map((s) => <SelectItem key={s.key} value={s.key}>{s.name}</SelectItem>)}</SelectContent>
            </Select>
          </div>
          <div>
            <Label>Dataset</Label>
            <Select value={datasetKey} onValueChange={(v) => {
              setDatasetKey(v);
              const d = datasets.find((x) => `${x.symbol}::${x.dataset_version}` === v);
              if (d) { setDateFrom(d.date_from ?? ""); setDateTo(d.date_to ?? ""); }
            }}>
              <SelectTrigger><SelectValue /></SelectTrigger>
              <SelectContent>{datasets.map((d) => <SelectItem key={`${d.symbol}::${d.dataset_version}`} value={`${d.symbol}::${d.dataset_version}`}>{d.symbol}</SelectItem>)}</SelectContent>
            </Select>
          </div>
          <div><Label>Start Date</Label><Input type="date" value={dateFrom} onChange={(e) => setDateFrom(e.target.value)} /></div>
          <div><Label>End Date</Label><Input type="date" value={dateTo} onChange={(e) => setDateTo(e.target.value)} /></div>
          <div>
            <Label>In-Sample %</Label>
            <Input type="number" min={5} max={95} value={splitPct} onChange={(e) => setSplitPct(parseFloat(e.target.value))} />
          </div>
          <div><Label>Out-of-Sample %</Label><Input type="number" value={100 - splitPct} disabled /></div>
          <div><Label>Starting Balance</Label><Input type="number" value={startingBalance} onChange={(e) => setStartingBalance(parseFloat(e.target.value))} /></div>
        </CardContent>
      </Card>

      {strategy && (
        <Card>
          <CardHeader><CardTitle>Strategy Parameters</CardTitle></CardHeader>
          <CardContent className="grid grid-cols-2 gap-x-8 sm:grid-cols-3">
            {strategy.params.map((p) => (
              <ParamField key={p.key} spec={p} value={params[p.key]} onChange={(v) => setParams((cur) => ({ ...cur, [p.key]: v }))} />
            ))}
          </CardContent>
        </Card>
      )}

      {phase === "idle" && (
        <div className="space-y-3">
          <h2 className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Recent Tests</h2>
          <RecentTests kind="isoos" onSelect={loadResult} />
        </div>
      )}

      {phase === "running" && <RunningState title="Running IS / OOS..." stage={job?.stage} progressPct={job?.progress_pct} detail={job?.detail} />}
      {phase === "error" && job && <ErrorPanel title="IS / OOS Failed" error={job.error ?? "Unknown error"} traceback={job.traceback} />}

      {phase === "done" && result && (
        <div className="space-y-5">
          <div className="grid grid-cols-3 gap-3">
            <CompareCard label="Return Ratio (OOS/IS)" value={result.comparison.return_ratio === null ? "—" : fmtNum(result.comparison.return_ratio, 2)} />
            <CompareCard label="Profit Factor Ratio (OOS/IS)" value={result.comparison.profit_factor_ratio === null ? "—" : fmtNum(result.comparison.profit_factor_ratio, 2)} />
            <CompareCard
              label="OOS Performance Degradation"
              value={result.comparison.oos_degradation_pct === null ? "—" : `${result.comparison.oos_degradation_pct.toFixed(1)}%`}
              tone={result.comparison.oos_degradation_pct !== null && result.comparison.oos_degradation_pct > 0 ? "text-destructive" : "text-success"}
            />
          </div>

          <div className="grid grid-cols-1 gap-5 lg:grid-cols-2">
            <PeriodPanel title="In-Sample" period={result.is_period} stats={result.in_sample.stats} equity={result.in_sample.equity_curve} />
            <PeriodPanel title="Out-of-Sample" period={result.oos_period} stats={result.out_of_sample.stats} equity={result.out_of_sample.equity_curve} />
          </div>
        </div>
      )}
    </div>
  );
}

function CompareCard({ label, value, tone }: { label: string; value: string; tone?: string }) {
  return (
    <div className="rounded-lg border border-border bg-card px-4 py-3 text-center">
      <div className="text-[11px] uppercase tracking-wide text-muted-foreground">{label}</div>
      <div className={cn("mt-1 font-tabular text-xl font-semibold", tone ?? "text-foreground")}>{value}</div>
    </div>
  );
}

function PeriodPanel({ title, period, stats, equity }: { title: string; period: { from: string; to: string }; stats: PerformanceStats; equity: IsOosResult["in_sample"]["equity_curve"] }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle>{title}</CardTitle>
        <p className="text-[11px] text-muted-foreground">{period.from} → {period.to}</p>
      </CardHeader>
      <CardContent className="space-y-4">
        <EquityChart data={equity} />
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          <Metric label="Return" value={fmtPct(stats.total_return_pct)} tone={pnlColor(stats.total_return_pct)} />
          <Metric label="Profit Factor" value={fmtNum(stats.profit_factor, 2)} />
          <Metric label="Win Rate" value={`${fmtNum(stats.win_rate, 1)}%`} />
          <Metric label="Max Drawdown" value={fmtPct(stats.max_drawdown_pct)} tone="text-destructive" />
          <Metric label="Trades" value={String(stats.total_trades)} />
          <Metric label="Sharpe" value={fmtNum(stats.sharpe, 2)} />
        </div>
      </CardContent>
    </Card>
  );
}

function Metric({ label, value, tone }: { label: string; value: string; tone?: string }) {
  return (
    <div>
      <div className="text-[11px] text-muted-foreground">{label}</div>
      <div className={cn("font-tabular text-sm font-medium", tone ?? "text-foreground")}>{value}</div>
    </div>
  );
}
