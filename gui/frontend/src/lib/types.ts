export type ParamKind = "bool" | "int" | "float" | "categorical";
export type ParamControl = "switch" | "number" | "select" | "text";

export interface ParamFieldSpec {
  key: string;
  label: string;
  mql_name: string;
  kind: ParamKind;
  control: ParamControl;
  default: unknown;
  low: number | null;
  high: number | null;
  step: number | null;
  choices: string[] | null;
}

export interface StrategyInfo {
  key: string;
  name: string;
  class_name: string;
  description: string;
  required_timeframes: string[];
  params: ParamFieldSpec[];
}

export interface DatasetInfo {
  symbol: string;
  dataset_version: string;
  timeframes: string[];
  date_from: string | null;
  date_to: string | null;
}

export interface PerformanceStats {
  total_trades: number;
  wins: number;
  losses: number;
  win_rate: number;
  net_profit: number;
  gross_profit: number;
  gross_loss: number;
  profit_factor: number;
  expectancy: number;
  avg_win: number;
  avg_loss: number;
  largest_win: number;
  largest_loss: number;
  max_drawdown: number;
  max_drawdown_pct: number;
  sharpe: number;
  sortino: number;
  calmar: number;
  recovery_factor: number;
  cagr: number;
  total_return_pct: number;
  same_bar_sl_tp_conflicts: number;
}

export interface EquityPoint {
  t: string;
  equity: number;
  balance: number;
}

export interface TradeRow {
  open_time: string;
  close_time: string;
  direction: string;
  volume: number;
  open_price: number;
  close_price: number;
  profit: number;
  swap: number;
  commission: number;
  net_profit: number;
  reason: string;
  r_multiple: number | null;
  duration_minutes: number;
}

export interface PriceBar {
  time: string;
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
}

export interface TimeAnalysis {
  monthly: { period: string; net_profit: number }[];
  yearly: { period: string; net_profit: number }[];
  best_month: { period: string; net_profit: number } | null;
  worst_month: { period: string; net_profit: number } | null;
}

export interface BacktestResult {
  request: Record<string, unknown>;
  stats: PerformanceStats;
  equity_curve: EquityPoint[];
  trades: TradeRow[];
  time_analysis: TimeAnalysis;
  same_bar_conflicts: number;
  bars_processed: number;
}

export interface WalkForwardFoldRow {
  window: number;
  is_start: string;
  is_end: string;
  oos_start: string;
  oos_end: string;
  is_return_pct: number;
  oos_return_pct: number;
  is_profit_factor: number;
  oos_profit_factor: number;
  is_max_dd_pct: number;
  oos_max_dd_pct: number;
  oos_trades: number;
  oos_win_rate: number;
  champion_params: Record<string, unknown>;
  robustness_score: number;
}

export interface WalkForwardResult {
  request: Record<string, unknown>;
  folds: WalkForwardFoldRow[];
  summary: {
    n_windows: number;
    avg_oos_return_pct: number;
    median_oos_return_pct: number;
    avg_oos_profit_factor: number;
    worst_oos_drawdown_pct: number;
    pct_profitable_windows: number;
  };
  aggregate_oos_stats: PerformanceStats | null;
  aggregate_robustness: number;
  total_trials: number;
  wall_clock_seconds: number;
}

export interface IsOosResult {
  request: Record<string, unknown>;
  is_period: { from: string; to: string };
  oos_period: { from: string; to: string };
  in_sample: { stats: PerformanceStats; equity_curve: EquityPoint[] };
  out_of_sample: { stats: PerformanceStats; equity_curve: EquityPoint[] };
  comparison: { return_ratio: number | null; profit_factor_ratio: number | null; oos_degradation_pct: number | null };
}

export interface JobStatus<T = unknown> {
  job_id: string;
  kind: string;
  status: "queued" | "running" | "done" | "error" | "not_found";
  stage?: string;
  progress_pct?: number;
  detail?: string;
  result?: T;
  result_id?: string;
  error?: string;
  traceback?: string;
}

export interface RecentResult {
  id: string;
  kind: "backtest" | "walkforward" | "isoos";
  created_at: string;
  strategy_key: string;
  symbol: string;
  date_from: string;
  date_to: string;
  net_profit?: number;
  total_return_pct?: number;
  profit_factor?: number;
  max_drawdown_pct?: number;
  total_trades?: number;
  n_windows?: number;
  avg_oos_return_pct?: number;
  oos_return_pct?: number;
  oos_profit_factor?: number;
}

export interface SavedConfig {
  id: string;
  name: string;
  kind: string;
  request: Record<string, unknown>;
  created_at: string;
}
