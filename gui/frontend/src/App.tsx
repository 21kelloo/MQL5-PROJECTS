import { Navigate, Route, Routes } from "react-router-dom";
import { Sidebar } from "@/components/Sidebar";
import { BacktestPage } from "@/pages/BacktestPage";
import { IsOosPage } from "@/pages/IsOosPage";
import { SettingsPage } from "@/pages/SettingsPage";
import { WalkForwardPage } from "@/pages/WalkForwardPage";

export default function App() {
  return (
    <div className="relative flex h-screen w-screen overflow-hidden bg-background text-foreground">
      <div className="app-ambient" />
      <Sidebar />
      <main className="relative z-[1] flex-1 overflow-y-auto">
        <Routes>
          <Route path="/" element={<Navigate to="/backtest" replace />} />
          <Route path="/backtest" element={<BacktestPage />} />
          <Route path="/walkforward" element={<WalkForwardPage />} />
          <Route path="/isoos" element={<IsOosPage />} />
          <Route path="/settings" element={<SettingsPage />} />
        </Routes>
      </main>
    </div>
  );
}
