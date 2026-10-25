import { Play, Save } from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { EquityChart } from "@/components/EquityChart";
import { ErrorPanel } from "@/components/ErrorPanel";
import { KpiCard } from "@/components/KpiCard";
import { ParamField } from "@/components/ParamField";
import { RecentTests } from "@/components/RecentTests";
import { RunningState } from "@/components/RunningState";
import { TradeTable } from "@/components/TradeTable";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Dialog, DialogContent, DialogTitle } from "@/components/ui/dialog";
import { Input, Label } from "@/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { api, pollJob } from "@/lib/api";
import type { BacktestResult, DatasetInfo, JobStatus, StrategyInfo } from "@/lib/types";
import { cn, fmtMoney, fmtNum, fmtPct, pnlColor } from "@/lib/utils";

type Phase = "idle" | "running" | "done" | "error";

export function BacktestPage() {
  const [strategies, setStrategies] = useState<StrategyInfo[]>([]);
  const [datasets, setDatasets] = useState<DatasetInfo[]>([]);
  const [strategyKey, setStrategyKey] = useState<string>("");
  const [datasetKey, setDatasetKey] = useState<string>("");
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
  const [startingBalance, setStartingBalance] = useState(100_000);
  const [params, setParams] = useState<Record<string, unknown>>({});

  const [phase, setPhase] = useState<Phase>("idle");
  const [job, setJob] = useState<JobStatus<BacktestResult> | null>(null);
  const [saveOpen, setSaveOpen] = useState(false);
  const [configName, setConfigName] = useState("");

  useEffect(() => {
    api.strategies().then((s) => {
      setStrategies(s);
      if (s.length) setStrategyKey(s[0].key);
    });
    api.datasets().then((d) => {
      setDatasets(d);
      if (d.length) {
        setDatasetKey(`${d[0].symbol}::${d[0].dataset_version}`);
        setDateFrom(d[0].date_from ?? "");
        setDateTo(d[0].date_to ?? "");
      }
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

  function updateParam(key: string, value: unknown) {
    setParams((p) => ({ ...p, [key]: value }));
  }

  function buildRequest() {
    return {
      strategy_key: strategyKey,
      symbol: dataset?.symbol ?? "",
      dataset_version: dataset?.dataset_version ?? "",
      date_from: dateFrom,
      date_to: dateTo,
      starting_balance: startingBalance,
      params,
    };
  }

  async function run() {
    setPhase("running");
    setJob(null);
    const { job_id } = await api.runBacktest(buildRequest());
    pollJob<BacktestResult>(job_id, (status) => {
      setJob(status);
      if (status.status === "done") setPhase("done");
      if (status.status === "error") setPhase("error");
    });
  }

  async function loadResult(id: string) {
    const r = await api.result<BacktestResult>(id);
    setJob({ job_id: id, kind: "backtest", status: "done", result: r.result, progress_pct: 100 });
    setPhase("done");
  }

  async function saveConfig() {
    if (!configName.trim()) return;
    await api.saveConfig(configName.trim(), "backtest", buildRequest());
    setConfigName("");
    setSaveOpen(false);
  }

  const stats = job?.result?.stats;

  return (
    <div className="mx-auto max-w-6xl space-y-5 p-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-lg font-semibold">Backtest</h1>
          <p className="text-xs text-muted-foreground">Run a single fixed-parameter backtest against cached historical data.</p>
        </div>
        <div className="flex gap-2">
          <Button variant="secondary" size="sm" onClick={() => setSaveOpen(true)}>
            <Save className="h-3.5 w-3.5" /> Save Config
          </Button>
          <Button size="sm" onClick={run} disabled={phase === "running" || !strategy || !dataset}>
            <Play className="h-3.5 w-3.5" /> Run Backtest
          </Button>
        </div>
      </div>

      <Card>
        <CardContent className="grid grid-cols-2 gap-x-8 gap-y-3 p-4 sm:grid-cols-4">
          <div>
            <Label>Strategy</Label>
            <Select value={strategyKey} onValueChange={setStrategyKey}>
              <SelectTrigger><SelectValue /></SelectTrigger>
              <SelectContent>
                {strategies.map((s) => <SelectItem key={s.key} value={s.key}>{s.name}</SelectItem>)}
              </SelectContent>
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
                {datasets.map((d) => (
                  <SelectItem key={`${d.symbol}::${d.dataset_version}`} value={`${d.symbol}::${d.dataset_version}`}>
                    {d.symbol} ({d.timeframes.join("/")})
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div>
            <Label>Start Date</Label>
            <Input type="date" value={dateFrom} min={dataset?.date_from ?? undefined} max={dataset?.date_to ?? undefined} onChange={(e) => setDateFrom(e.target.value)} />
          </div>
          <div>
            <Label>End Date</Label>
            <Input type="date" value={dateTo} min={dataset?.date_from ?? undefined} max={dataset?.date_to ?? undefined} onChange={(e) => setDateTo(e.target.value)} />
          </div>
          <div>
            <Label>Starting Balance</Label>
            <Input type="number" value={startingBalance} onChange={(e) => setStartingBalance(parseFloat(e.target.value))} />
          </div>
          {dataset && (
            <div className="col-span-2 flex items-end text-[11px] text-muted-foreground sm:col-span-3">
              Cached range: {dataset.date_from} → {dataset.date_to} · required timeframes: {strategy?.required_timeframes.join(", ")}
            </div>
          )}
        </CardContent>
      </Card>

      {strategy && (
        <Card>
          <CardHeader>
            <CardTitle>Strategy Parameters</CardTitle>
          </CardHeader>
          <CardContent className="grid grid-cols-2 gap-x-8 divide-y divide-border/0 sm:grid-cols-3">
            {strategy.params.map((p) => (
              <ParamField key={p.key} spec={p} value={params[p.key]} onChange={(v) => updateParam(p.key, v)} />
            ))}
          </CardContent>
        </Card>
      )}

      {phase === "idle" && (
        <div className="space-y-3">
          <h2 className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">Recent Tests</h2>
          <RecentTests kind="backtest" onSelect={loadResult} />
        </div>
      )}

      {phase === "running" && (
        <RunningState
          title="Running Backtest..."
          stage={job?.stage}
          progressPct={job?.progress_pct}
          detail={job?.detail}
        />
      )}

      {phase === "error" && job && (
        <ErrorPanel title="Backtest Failed" error={job.error ?? "Unknown error"} traceback={job.traceback} />
      )}

      {phase === "done" && stats && job?.result && (
        <div className="space-y-5">
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <KpiCard index={0} label="Initial Balance" value={fmtMoney(startingBalance)} />
            <KpiCard index={1} label="Final Balance" value={fmtMoney(startingBalance + stats.net_profit)} />
            <KpiCard index={2} label="Net Profit" value={fmtMoney(stats.net_profit)} tone={stats.net_profit >= 0 ? "positive" : "negative"} />
            <KpiCard index={3} label="Return" value={fmtPct(stats.total_return_pct)} tone={stats.total_return_pct >= 0 ? "positive" : "negative"} />
            <KpiCard index={4} label="Win Rate" value={`${fmtNum(stats.win_rate, 1)}%`} />
            <KpiCard index={5} label="Profit Factor" value={fmtNum(stats.profit_factor, 2)} />
            <KpiCard index={6} label="Max Drawdown" value={fmtPct(stats.max_drawdown_pct)} tone="negative" />
            <KpiCard index={7} label="Total Trades" value={String(stats.total_trades)} />
          </div>

          <Card>
            <CardHeader><CardTitle>Equity Curve</CardTitle></CardHeader>
            <CardContent>
              <EquityChart data={job.result.equity_curve} />
            </CardContent>
          </Card>

          <Tabs defaultValue="performance">
            <TabsList>
              <TabsTrigger value="performance">Performance</TabsTrigger>
              <TabsTrigger value="risk">Risk</TabsTrigger>
              <TabsTrigger value="trades">Trades</TabsTrigger>
              <TabsTrigger value="time">Time</TabsTrigger>
            </TabsList>

            <TabsContent value="performance">
              <Card><CardContent className="grid grid-cols-2 gap-4 p-5 sm:grid-cols-4">
                <Metric label="Average Trade" value={fmtMoney(stats.expectancy)} tone={pnlColor(stats.expectancy)} />
                <Metric label="Average Win" value={fmtMoney(stats.avg_win)} tone="text-success" />
                <Metric label="Average Loss" value={fmtMoney(stats.avg_loss)} tone="text-destructive" />
                <Metric label="Expectancy" value={fmtMoney(stats.expectancy)} tone={pnlColor(stats.expectancy)} />
                <Metric label="Sharpe Ratio" value={fmtNum(stats.sharpe, 2)} />
                <Metric label="Sortino Ratio" value={fmtNum(stats.sortino, 2)} />
                <Metric label="CAGR" value={fmtPct(stats.cagr)} tone={pnlColor(stats.cagr)} />
                <Metric label="Recovery Factor" value={fmtNum(stats.recovery_factor, 2)} />
              </CardContent></Card>
            </TabsContent>

            <TabsContent value="risk">
              <Card><CardContent className="grid grid-cols-2 gap-4 p-5 sm:grid-cols-4">
                <Metric label="Max Drawdown ($)" value={fmtMoney(stats.max_drawdown)} tone="text-destructive" />
                <Metric label="Max Drawdown (%)" value={fmtPct(stats.max_drawdown_pct)} tone="text-destructive" />
                <Metric label="Calmar / MAR" value={fmtNum(stats.calmar, 2)} />
                <Metric label="Same-Bar SL/TP Conflicts" value={String(stats.same_bar_sl_tp_conflicts)} />
              </CardContent></Card>
            </TabsContent>

            <TabsContent value="trades">
              <Card><CardContent className="grid grid-cols-2 gap-4 p-5 sm:grid-cols-4">
                <Metric label="Total Trades" value={String(stats.total_trades)} />
                <Metric label="Win Rate" value={`${fmtNum(stats.win_rate, 1)}%`} />
                <Metric label="Wins" value={String(stats.wins)} tone="text-success" />
                <Metric label="Losses" value={String(stats.losses)} tone="text-destructive" />
                <Metric label="Avg Win" value={fmtMoney(stats.avg_win)} tone="text-success" />
                <Metric label="Avg Loss" value={fmtMoney(stats.avg_loss)} tone="text-destructive" />
                <Metric label="Largest Win" value={fmtMoney(stats.largest_win)} tone="text-success" />
                <Metric label="Largest Loss" value={fmtMoney(stats.largest_loss)} tone="text-destructive" />
              </CardContent></Card>
              <Card className="mt-3"><CardHeader><CardTitle>Trade History</CardTitle></CardHeader>
                <CardContent>
                  <TradeTable
                    trades={job.result.trades}
                    symbol={String(job.result.request.symbol ?? "")}
                    datasetVersion={String(job.result.request.dataset_version ?? "")}
                    availableTimeframes={
                      datasets.find((d) => d.symbol === job.result!.request.symbol
                        && d.dataset_version === job.result!.request.dataset_version)?.timeframes ?? ["M1", "M5", "M15"]
                    }
                  />
                </CardContent>
              </Card>
            </TabsContent>

            <TabsContent value="time">
              <TimeAnalysisPanel data={job.result.time_analysis} />
            </TabsContent>
          </Tabs>
        </div>
      )}

      <Dialog open={saveOpen} onOpenChange={setSaveOpen}>
        <DialogContent>
          <DialogTitle className="text-sm font-semibold">Save Configuration</DialogTitle>
          <div className="mt-3 space-y-3">
            <div>
              <Label>Name</Label>
              <Input value={configName} onChange={(e) => setConfigName(e.target.value)} placeholder="e.g. NAS100 Conservative" />
            </div>
            <Button className="w-full" onClick={saveConfig}>Save</Button>
          </div>
        </DialogContent>
      </Dialog>
    </div>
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

function TimeAnalysisPanel({ data }: { data: BacktestResult["time_analysis"] }) {
  const yearRows = useMemo(() => data.yearly, [data]);
  return (
    <Card>
      <CardContent className="space-y-4 p-5">
        <div className="grid grid-cols-2 gap-4">
          <Metric label="Best Month" value={data.best_month ? `${data.best_month.period} (${fmtMoney(data.best_month.net_profit)})` : "—"} tone="text-success" />
          <Metric label="Worst Month" value={data.worst_month ? `${data.worst_month.period} (${fmtMoney(data.worst_month.net_profit)})` : "—"} tone="text-destructive" />
        </div>
        <div>
          <div className="mb-2 text-[11px] font-semibold uppercase tracking-wide text-muted-foreground">Yearly Performance</div>
          <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
            {yearRows.map((y) => (
              <div key={y.period} className="rounded-md border border-border px-2.5 py-2 text-center">
                <div className="text-[10px] text-muted-foreground">{y.period}</div>
                <div className={cn("font-tabular text-xs font-medium", pnlColor(y.net_profit))}>{fmtMoney(y.net_profit)}</div>
              </div>
            ))}
          </div>
        </div>
        <div>
          <div className="mb-2 text-[11px] font-semibold uppercase tracking-wide text-muted-foreground">Monthly Performance</div>
          <div className="grid grid-cols-4 gap-2 sm:grid-cols-8">
            {data.monthly.map((m) => (
              <div key={m.period} className="rounded-md border border-border px-2 py-1.5 text-center">
                <div className="text-[9px] text-muted-foreground">{m.period}</div>
                <div className={cn("font-tabular text-[11px] font-medium", pnlColor(m.net_profit))}>{fmtMoney(m.net_profit)}</div>
              </div>
            ))}
          </div>
        </div>
      </CardContent>
    </Card>
  );
}
