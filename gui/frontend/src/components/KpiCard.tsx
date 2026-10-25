import { cn } from "@/lib/utils";

export function KpiCard({
  label,
  value,
  tone = "neutral",
  sub,
  index = 0,
}: {
  label: string;
  value: string;
  tone?: "neutral" | "positive" | "negative";
  sub?: string;
  index?: number;
}) {
  return (
    <div
      className="animate-fade-up group relative overflow-hidden rounded-lg border border-border bg-card px-4 py-3 transition-colors duration-150 hover:border-border/80 hover:bg-surface-hover"
      style={{ animationDelay: `${Math.min(index, 10) * 35}ms` }}
    >
      <div
        className={cn(
          "absolute inset-x-0 top-0 h-px opacity-0 transition-opacity duration-150 group-hover:opacity-100",
          tone === "positive" && "bg-success",
          tone === "negative" && "bg-destructive",
          tone === "neutral" && "bg-primary",
        )}
      />
      <div className="text-[11px] uppercase tracking-wide text-muted-foreground">{label}</div>
      <div
        className={cn(
          "mt-1 font-tabular text-xl font-semibold",
          tone === "positive" && "text-success",
          tone === "negative" && "text-destructive",
          tone === "neutral" && "text-foreground",
        )}
      >
        {value}
      </div>
      {sub && <div className="mt-0.5 text-[11px] text-muted-foreground">{sub}</div>}
    </div>
  );
}
