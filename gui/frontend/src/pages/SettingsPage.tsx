import { useEffect, useState } from "react";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { api } from "@/lib/api";
import type { SavedConfig, StrategyInfo } from "@/lib/types";
import { Trash2 } from "lucide-react";

export function SettingsPage() {
  const [strategies, setStrategies] = useState<StrategyInfo[]>([]);
  const [configs, setConfigs] = useState<SavedConfig[]>([]);

  useEffect(() => {
    api.strategies().then(setStrategies);
    api.configs().then(setConfigs);
  }, []);

  async function removeConfig(id: string) {
    await api.deleteConfig(id);
    setConfigs((c) => c.filter((x) => x.id !== id));
  }

  return (
    <div className="mx-auto max-w-4xl space-y-5 p-6">
      <div>
        <h1 className="text-lg font-semibold">Settings</h1>
        <p className="text-xs text-muted-foreground">About this tool, discovered strategies, and saved configurations.</p>
      </div>

      <Card>
        <CardHeader><CardTitle>About</CardTitle></CardHeader>
        <CardContent className="space-y-2 text-xs text-muted-foreground">
          <p>
            A local GUI layer over the existing quant_research Python backtesting engine. Every calculation --
            trade generation, P&amp;L, drawdown, performance metrics -- runs in the same, unmodified engine the
            project's command-line tools use. This app only adds strategy discovery, a run queue with real
            progress, and result visualization.
          </p>
          <p>Backend: FastAPI on http://127.0.0.1:8000 · Frontend: Vite + React, this page.</p>
        </CardContent>
      </Card>

      <Card>
        <CardHeader><CardTitle>Discovered Strategies</CardTitle></CardHeader>
        <CardContent className="space-y-3">
          {strategies.map((s) => (
            <div key={s.key} className="rounded-md border border-border p-3">
              <div className="text-sm font-medium">{s.name}</div>
              <div className="mt-0.5 text-[11px] text-muted-foreground">{s.description}</div>
              <div className="mt-1 text-[10px] text-muted-foreground">
                {s.params.length} parameters · timeframes: {s.required_timeframes.join(", ")}
              </div>
            </div>
          ))}
        </CardContent>
      </Card>

      <Card>
        <CardHeader><CardTitle>Saved Configurations</CardTitle></CardHeader>
        <CardContent className="space-y-2">
          {configs.length === 0 && <p className="text-xs text-muted-foreground">No saved configurations yet.</p>}
          {configs.map((c) => (
            <div key={c.id} className="flex items-center justify-between rounded-md border border-border px-3 py-2">
              <div>
                <div className="text-xs font-medium">{c.name}</div>
                <div className="text-[10px] text-muted-foreground">{c.kind} · {new Date(c.created_at).toLocaleString()}</div>
              </div>
              <Button variant="ghost" size="icon" onClick={() => removeConfig(c.id)}>
                <Trash2 className="h-3.5 w-3.5 text-destructive" />
              </Button>
            </div>
          ))}
        </CardContent>
      </Card>
    </div>
  );
}
