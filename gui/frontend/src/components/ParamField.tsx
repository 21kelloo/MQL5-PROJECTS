import { Input, Label } from "@/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import type { ParamFieldSpec } from "@/lib/types";

/** The dynamic-parameter-discovery requirement: renders whatever
 * control a strategy's own ParamSpec.kind implies (switch/number/
 * select/text), with default/min/max/step already applied -- adding a
 * new strategy needs zero new frontend code, only a new
 * param_space() entry on the Python side. */
export function ParamField({
  spec,
  value,
  onChange,
}: {
  spec: ParamFieldSpec;
  value: unknown;
  onChange: (v: unknown) => void;
}) {
  return (
    <div className="flex items-center justify-between gap-4 py-1.5">
      <Label className="flex-1 truncate" title={spec.mql_name}>
        {spec.label}
      </Label>
      <div className="w-40 shrink-0">
        {spec.control === "switch" && (
          <div className="flex justify-end">
            <Switch checked={Boolean(value)} onCheckedChange={(v) => onChange(v)} />
          </div>
        )}
        {spec.control === "number" && (
          <Input
            type="number"
            className="text-right"
            value={value as number}
            min={spec.low ?? undefined}
            max={spec.high ?? undefined}
            step={spec.step ?? (spec.kind === "int" ? 1 : "any")}
            onChange={(e) => onChange(spec.kind === "int" ? parseInt(e.target.value || "0", 10) : parseFloat(e.target.value))}
          />
        )}
        {spec.control === "select" && (
          <Select value={String(value)} onValueChange={onChange}>
            <SelectTrigger>
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {(spec.choices ?? []).map((c) => (
                <SelectItem key={c} value={c}>
                  {c}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        )}
        {spec.control === "text" && (
          <Input value={value as string} onChange={(e) => onChange(e.target.value)} />
        )}
      </div>
    </div>
  );
}
