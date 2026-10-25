import { Loader2 } from "lucide-react";
import { Progress } from "@/components/ui/progress";

/** Real progress only -- pct/stage/detail come straight from the
 * engine's own on_checkpoint/on_fold_complete hooks via the job
 * status poll. If the backend hasn't reported a number yet, this
 * shows a stage label with an indeterminate spinner instead of ever
 * inventing a percentage. */
export function RunningState({
  title,
  stage,
  progressPct,
  detail,
}: {
  title: string;
  stage?: string;
  progressPct?: number;
  detail?: string;
}) {
  return (
    <div className="flex flex-col items-center justify-center gap-4 rounded-lg border border-border bg-card px-8 py-16 text-center">
      <Loader2 className="h-6 w-6 animate-spin text-primary" />
      <div className="text-sm font-medium text-foreground">{title}</div>
      <div className="w-full max-w-sm space-y-2">
        {typeof progressPct === "number" ? (
          <>
            <Progress value={progressPct} />
            <div className="text-[11px] text-muted-foreground font-tabular">{progressPct.toFixed(0)}%</div>
          </>
        ) : null}
        {stage && <div className="text-xs text-muted-foreground">{stage}</div>}
        {detail && <div className="text-[11px] text-muted-foreground">{detail}</div>}
      </div>
    </div>
  );
}
