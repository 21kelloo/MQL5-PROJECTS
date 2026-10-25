import { Activity, CandlestickChart, LineChart, Settings, SplitSquareHorizontal } from "lucide-react";
import { NavLink } from "react-router-dom";
import { cn } from "@/lib/utils";

const NAV = [
  { to: "/backtest", label: "Backtest", icon: Activity },
  { to: "/walkforward", label: "Walk-Forward", icon: LineChart },
  { to: "/isoos", label: "IS / OOS", icon: SplitSquareHorizontal },
];

function NavItem({ to, label, icon: Icon }: { to: string; label: string; icon: typeof Activity }) {
  return (
    <NavLink
      to={to}
      className={({ isActive }) =>
        cn(
          "group relative flex items-center gap-2.5 rounded-md px-3 py-2 text-sm font-medium transition-colors duration-150",
          isActive ? "bg-primary/12 text-primary" : "text-muted-foreground hover:bg-surface-hover hover:text-foreground",
        )
      }
    >
      {({ isActive }) => (
        <>
          <span
            className={cn(
              "absolute left-0 top-1/2 h-4 w-0.5 -translate-y-1/2 rounded-full bg-primary transition-opacity duration-150",
              isActive ? "opacity-100" : "opacity-0",
            )}
          />
          <Icon className="h-4 w-4" />
          {label}
        </>
      )}
    </NavLink>
  );
}

export function Sidebar() {
  return (
    <aside className="relative z-[1] flex h-screen w-56 shrink-0 flex-col border-r border-border bg-card/80 backdrop-blur-xl">
      <div className="flex items-center gap-2.5 px-4 py-4">
        <div className="relative flex h-8 w-8 items-center justify-center rounded-md bg-gradient-to-br from-primary to-accent text-primary-foreground shadow-[0_0_20px_-4px_hsl(var(--primary)/0.6)]">
          <CandlestickChart className="h-4.5 w-4.5" strokeWidth={2.25} />
        </div>
        <div>
          <div className="text-sm font-semibold leading-none tracking-tight">Quant Backtester</div>
          <div className="mt-0.5 text-[10px] text-muted-foreground">local research tool</div>
        </div>
      </div>

      <nav className="flex flex-1 flex-col gap-1 px-2 pt-2">
        {NAV.map((item) => <NavItem key={item.to} {...item} />)}
      </nav>

      <div className="border-t border-border p-2">
        <NavItem to="/settings" label="Settings" icon={Settings} />
      </div>
    </aside>
  );
}
