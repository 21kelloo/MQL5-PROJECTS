import { type CandlestickData, type SeriesMarker, type Time, ColorType, createChart } from "lightweight-charts";
import { useEffect, useRef } from "react";
import type { PriceBar } from "@/lib/types";

export interface TradeMarkerSpec {
  time: string;
  position: "aboveBar" | "belowBar";
  color: string;
  shape: "arrowUp" | "arrowDown" | "circle";
  text: string;
}

const toUnixSeconds = (iso: string): Time => Math.floor(new Date(iso.replace(" ", "T") + "Z").getTime() / 1000) as Time;

export function CandlestickChart({
  bars,
  markers = [],
  height = 380,
}: {
  bars: PriceBar[];
  markers?: TradeMarkerSpec[];
  height?: number;
}) {
  const containerRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const el = containerRef.current;
    if (!el) return;

    const chart = createChart(el, {
      height,
      layout: {
        background: { type: ColorType.Solid, color: "transparent" },
        textColor: "#94A3B8",
        fontFamily: "'Fira Sans', sans-serif",
      },
      grid: {
        vertLines: { color: "rgba(51, 65, 85, 0.35)" },
        horzLines: { color: "rgba(51, 65, 85, 0.35)" },
      },
      rightPriceScale: { borderColor: "#334155" },
      timeScale: { borderColor: "#334155", timeVisible: true, secondsVisible: false },
      crosshair: { mode: 0 },
    });

    const series = chart.addCandlestickSeries({
      upColor: "#26A69A",
      downColor: "#EF5350",
      borderVisible: false,
      wickUpColor: "#26A69A",
      wickDownColor: "#EF5350",
    });

    const candleData: CandlestickData[] = bars.map((b) => ({
      time: toUnixSeconds(b.time),
      open: b.open, high: b.high, low: b.low, close: b.close,
    }));
    series.setData(candleData);

    if (markers.length) {
      const seriesMarkers: SeriesMarker<Time>[] = markers
        .map((m) => ({ time: toUnixSeconds(m.time), position: m.position, color: m.color, shape: m.shape, text: m.text }))
        .sort((a, b) => (a.time as number) - (b.time as number));
      series.setMarkers(seriesMarkers);
    }

    chart.timeScale().fitContent();

    const resizeObserver = new ResizeObserver((entries) => {
      const { width } = entries[0].contentRect;
      chart.applyOptions({ width });
    });
    resizeObserver.observe(el);

    return () => {
      resizeObserver.disconnect();
      chart.remove();
    };
  }, [bars, markers, height]);

  if (!bars.length) {
    return <div className="flex h-64 items-center justify-center text-sm text-muted-foreground">No price data for this window.</div>;
  }

  return <div ref={containerRef} className="w-full" />;
}
