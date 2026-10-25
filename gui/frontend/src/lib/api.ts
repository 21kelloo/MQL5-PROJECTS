import type {
  DatasetInfo, JobStatus, PriceBar, RecentResult, SavedConfig, StrategyInfo,
} from "./types";

const BASE = "/api";

async function req<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${BASE}${path}`, {
    headers: { "Content-Type": "application/json" },
    ...init,
  });
  if (!res.ok) {
    const body = await res.text();
    throw new Error(`${res.status} ${res.statusText}: ${body}`);
  }
  return res.json() as Promise<T>;
}

export const api = {
  strategies: () => req<StrategyInfo[]>("/strategies"),
  datasets: () => req<DatasetInfo[]>("/datasets"),

  runBacktest: (body: Record<string, unknown>) =>
    req<{ job_id: string }>("/backtest", { method: "POST", body: JSON.stringify(body) }),
  runWalkForward: (body: Record<string, unknown>) =>
    req<{ job_id: string }>("/walkforward", { method: "POST", body: JSON.stringify(body) }),
  runIsOos: (body: Record<string, unknown>) =>
    req<{ job_id: string }>("/isoos", { method: "POST", body: JSON.stringify(body) }),

  jobStatus: <T>(jobId: string) => req<JobStatus<T>>(`/jobs/${jobId}`),

  priceBars: (params: { symbol: string; dataset_version: string; timeframe: string; date_from: string; date_to: string }) =>
    req<PriceBar[]>(`/price-bars?${new URLSearchParams(params).toString()}`),

  results: (limit = 50) => req<RecentResult[]>(`/results?limit=${limit}`),
  result: <T>(id: string) => req<{ id: string; kind: string; created_at: string; result: T }>(`/results/${id}`),

  saveConfig: (name: string, kind: string, request: Record<string, unknown>) =>
    req<{ id: string }>("/configs", { method: "POST", body: JSON.stringify({ name, kind, request }) }),
  configs: (kind?: string) => req<SavedConfig[]>(`/configs${kind ? `?kind=${kind}` : ""}`),
  deleteConfig: (id: string) => req<{ deleted: boolean }>(`/configs/${id}`, { method: "DELETE" }),
};

/** Polls a job until it reaches "done" or "error", calling onUpdate on
 * every poll (including intermediate progress) so the caller can drive
 * a live progress UI without any fake/simulated percentages. */
export function pollJob<T>(
  jobId: string,
  onUpdate: (status: JobStatus<T>) => void,
  intervalMs = 700,
): () => void {
  let cancelled = false;
  const tick = async () => {
    if (cancelled) return;
    try {
      const status = await api.jobStatus<T>(jobId);
      onUpdate(status);
      if (status.status === "done" || status.status === "error") return;
    } catch (e) {
      onUpdate({ job_id: jobId, kind: "unknown", status: "error", error: String(e) });
      return;
    }
    if (!cancelled) setTimeout(tick, intervalMs);
  };
  tick();
  return () => {
    cancelled = true;
  };
}
