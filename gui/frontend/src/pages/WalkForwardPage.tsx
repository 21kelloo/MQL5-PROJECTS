import { Play } from "lucide-react";
import { useEffect, useState } from "react";
import { ErrorPanel } from "@/components/ErrorPanel";
import { ParamField } from "@/components/ParamField";
import { RecentTests } from "@/components/RecentTests";
import { RunningState } from "@/components/RunningState";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input, Label } from "@/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { api, pollJob } from "@/lib/api";
import type { DatasetInfo, JobStatus, StrategyInfo, WalkForwardResult } from "@/lib/types";
import { cn, fmtNum, fmtPct, pnlColor } from "@/lib/utils";

type Phase = "idle" | "running" | "done" | "error";

export function WalkForwardPage() {
  const [strategies, setStrategies] = useState<StrategyInfo[]>([]);
  const [datasets, setDatasets] = useState<DatasetInfo[]>([]);
  const [strategyKey, setStrategyKey] = useState("");
  const [datasetKey, setDatasetKey] = useState("");
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
  const [startingBalance, setStartingBalance] = useState(100_000);
  const [params, setParams] = useState<Record<string, unknown>>({});
  const [mode, setMode] = useState<"anchored" | "rolling">("anchored");
  const [initialTrainDays, setInitialTrainDays] = useState(180);
  const [oosDays, setOosDays] = useState(30);
  const [stepDays, setStepDays] = useState(30);
  const [optimizeKeys, setOptimizeKeys] = useState<string[]>([]);
  const [nTrials, setNTrials] = useState(20);

  const [phase, setPhase] = useState<Phase>("idle");
  const [job, setJob] = useState<JobStatus<WalkForwardResult> | null>(null);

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
      setOptimizeKeys([]);
    }
  }, [strategyKey]);

  function toggleOptimize(key: string) {
    setOptimizeKeys((cur) => (cur.includes(key) ? cur.filter((k) => k !== key) : [...cur, key]));
  }

  async function run() {
    setPhase("running");
    setJob(null);
    const { job_id } = await api.runWalkForward({
      strategy_key: strategyKey, symbol: dataset?.symbol ?? "", dataset_version: dataset?.dataset_version ?? "",
      date_from: dateFrom, date_to: dateTo, starting_balance: startingBalance, params,
      mode, initial_train_days: initialTrainDays, oos_days: oosDays, step_days: stepDays,
      optimize_keys: optimizeKeys, n_trials: nTrials,
    });
    pollJob<WalkForwardResult>(job_id, (status) => {
      setJob(status);
      if (status.status === "done") setPhase("done");
      if (status.status === "error") setPhase("error");
    });
  }

  async function loadResult(id: string) {
    const r = await api.result<WalkForwardResult>(id);
    setJob({ job_id: id, kind: "walkforward", status: "done", result: r.result, progress_pct: 100 });
    setPhase("done");
  }

  const result = job?.result;

  return (
    <div className="mx-auto max-w-6xl space-y-5 p-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-lg font-semibold">Walk-Forward</h1>
          <p className="text-xs text-muted-foreground">Test robustness across rolling in-sample / out-of-sample windows.</p>
        </div>
        <Button size="sm" onClick={run} disabled={phase === "running" || !strategy || !dataset}>
          <Play className="h-3.5 w-3.5" /> Run Walk-Forward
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
              <SelectContent>
                {datasets.map((d) => <SelectItem key={`${d.symbol}::${d.dataset_version}`} value={`${d.symbol}::${d.dataset_version}`}>{d.symbol}</SelectItem>)}
              </SelectContent>
            </Select>
          </div>
          <div><Label>Start Date</Label><Input type="date" value={dateFrom} onChange={(e) => setDateFrom(e.target.value)} /></div>
          <div><Label>End Date</Label><Input type="date" value={dateTo} onChange={(e) => setDateTo(e.target.value)} /></div>

          <div><Label>Mode</Label>
            <Select value={mode} onValueChange={(v) => setMode(v as any)}>
              <SelectTrigger><SelectValue /></SelectTrigger>
              <SelectContent><SelectItem value="anchored">Anchored (expanding)</SelectItem><SelectItem value="rolling">Rolling (fixed)</SelectItem></SelectContent>
            </Select>
          </div>
          <div><Label>Training / In-Sample (days)</Label><Input type="number" value={initialTrainDays} onChange={(e) => setInitialTrainDays(parseInt(e.target.value))} /></div>
          <div><Label>Testing / OOS (days)</Label><Input type="number" value={oosDays} onChange={(e) => setOosDays(parseInt(e.target.value))} /></div>
          <div><Label>Step (days)</Label><Input type="number" value={stepDays} onChange={(e) => setStepDays(parseInt(e.target.value))} /></div>
          <div><Label>Starting Balance</Label><Input type="number" value={startingBalance} onChange={(e) => setStartingBalance(parseFloat(e.target.value))} /></div>
        </CardContent>
      </Card>

      {strategy && (
        <Card>
          <CardHeader>
            <CardTitle>Strategy Parameters</CardTitle>
            <p className="text-[11px] text-muted-foreground">
              Check a parameter to let Optuna search it per fold instead of using the fixed value below (leave all unchecked to just replay these exact values across every window).
            </p>
          </CardHeader>
          <CardContent className="grid grid-cols-2 gap-x-8 sm:grid-cols-3">
            {strategy.params.map((p) => (
              <div key={p.key} className="flex items-center gap-2">
                <input type="checkbox" className="h-3.5 w-3.5 accent-primary" checked={optimizeKeys.includes(p.key)} onChange={() => toggleOptimize(p.key)}
                  disabled={p.low === null && p.choices === null} title="Optimize this parameter" />
                <div className="flex-1">
                  <ParamField spec={p} value={params[p.key]} onChange={(v) => setParams((cur) => ({ ...cur, [p.key]: v }))} />
                </div>
              </div>
            ))}
          </CardContent>
          {optimizeKeys.length > 0 && (
            <CardContent className="flex items-center gap-3 border-t border-border pt-3">
              <Badge>{optimizeKeys.length} optimized</Badge>
              <Label className="!text-foreground">Trials per fold</Label>
              <Input type="number" className="w-24" value={nTrials} onChange={(e) => setNTrials(parseInt(e.target.value))} />
            </CardContent>
          )}
        </Card>
      )}

      {phase === "idle" && (
        <div className="space-y-3">
          <h2 className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Recent Tests</h2>
          <RecentTests kind="walkforward" onSelect={loadResult} />
        </div>
      )}

      {phase === "running" && <RunningState title="Running Walk-Forward..." stage={job?.stage} progressPct={job?.progress_pct} detail={job?.detail} />}
      {phase === "error" && job && <ErrorPanel title="Walk-Forward Failed" error={job.error ?? "Unknown error"} traceback={job.traceback} />}

      {phase === "done" && result && (
        <div className="space-y-5">
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
            <SummaryCard label="Windows" value={String(result.summary.n_windows)} />
            <SummaryCard label="Avg OOS Return" value={fmtPct(result.summary.avg_oos_return_pct)} tone={pnlColor(result.summary.avg_oos_return_pct)} />
            <SummaryCard label="Median OOS Return" value={fmtPct(result.summary.median_oos_return_pct)} tone={pnlColor(result.summary.median_oos_return_pct)} />
            <SummaryCard label="Avg OOS PF" value={fmtNum(result.summary.avg_oos_profit_factor, 2)} />
            <SummaryCard label="Worst OOS DD" value={fmtPct(result.summary.worst_oos_drawdown_pct)} tone="text-destructive" />
            <SummaryCard label="% Profitable Windows" value={`${result.summary.pct_profitable_windows.toFixed(0)}%`} />
          </div>

          <Card>
            <CardHeader><CardTitle>Fold-by-Fold Results</CardTitle></CardHeader>
            <CardContent className="overflow-auto">
              <table className="w-full text-xs">
                <thead>
                  <tr className="text-left text-muted-foreground">
                    {["Window", "IS Period", "OOS Period", "IS Return", "OOS Return", "IS PF", "OOS PF", "IS Max DD", "OOS Max DD", "OOS Trades", "OOS Win%"].map((h) => (
                      <th key={h} className="whitespace-nowrap border-b border-border px-2 py-2 font-medium">{h}</th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {result.folds.map((f) => (
                    <tr key={f.window} className="border-b border-border/60 last:border-0">
                      <td className="px-2 py-1.5 font-tabular">{f.window}</td>
                      <td className="whitespace-nowrap px-2 py-1.5 font-tabular text-muted-foreground">{f.is_start} → {f.is_end}</td>
                      <td className="whitespace-nowrap px-2 py-1.5 font-tabular text-muted-foreground">{f.oos_start} → {f.oos_end}</td>
                      <td className="px-2 py-1.5 text-right font-tabular">{fmtPct(f.is_return_pct)}</td>
                      <td className={cn("px-2 py-1.5 text-right font-tabular font-medium", pnlColor(f.oos_return_pct))}>{fmtPct(f.oos_return_pct)}</td>
                      <td className="px-2 py-1.5 text-right font-tabular">{fmtNum(f.is_profit_factor, 2)}</td>
                      <td className="px-2 py-1.5 text-right font-tabular">{fmtNum(f.oos_profit_factor, 2)}</td>
                      <td className="px-2 py-1.5 text-right font-tabular text-destructive">{fmtPct(f.is_max_dd_pct)}</td>
                      <td className="px-2 py-1.5 text-right font-tabular text-destructive">{fmtPct(f.oos_max_dd_pct)}</td>
                      <td className="px-2 py-1.5 text-right font-tabular">{f.oos_trades}</td>
                      <td className="px-2 py-1.5 text-right font-tabular">{fmtNum(f.oos_win_rate, 1)}%</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </CardContent>
          </Card>
        </div>
      )}
    </div>
  );
}

function SummaryCard({ label, value, tone }: { label: string; value: string; tone?: string }) {
  return (
    <div className="rounded-lg border border-border bg-card px-3 py-2.5">
      <div className="text-[10px] uppercase tracking-wide text-muted-foreground">{label}</div>
      <div className={cn("mt-0.5 font-tabular text-base font-semibold", tone ?? "text-foreground")}>{value}</div>
    </div>
  );
}
