import { AlertTriangle, ChevronDown, ChevronUp } from "lucide-react";
import { useState } from "react";
import { Button } from "@/components/ui/button";

export function ErrorPanel({ title, error, traceback }: { title: string; error: string; traceback?: string }) {
  const [expanded, setExpanded] = useState(false);
  return (
    <div className="rounded-lg border border-destructive/30 bg-destructive/5 p-5">
      <div className="flex items-start gap-3">
        <AlertTriangle className="mt-0.5 h-5 w-5 shrink-0 text-destructive" />
        <div className="flex-1">
          <div className="text-sm font-semibold text-destructive">{title}</div>
          <div className="mt-1 text-xs text-foreground/80">{error}</div>
          {traceback && (
            <>
              <Button variant="ghost" size="sm" className="mt-2 h-6 px-2 text-[11px]" onClick={() => setExpanded((v) => !v)}>
                {expanded ? <ChevronUp className="h-3 w-3" /> : <ChevronDown className="h-3 w-3" />}
                {expanded ? "Hide details" : "View details"}
              </Button>
              {expanded && (
                <pre className="mt-2 max-h-64 overflow-auto rounded-md bg-black/40 p-3 text-[10px] leading-relaxed text-muted-foreground">
                  {traceback}
                </pre>
              )}
            </>
          )}
        </div>
      </div>
    </div>
  );
}
