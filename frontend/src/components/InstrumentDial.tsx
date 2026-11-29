"use client";

import { useEffect, useRef, useState } from "react";

const TICKS = 41; // one every 4.5° across a 180° arc
const R_OUT = 92;
const R_IN_MINOR = 84;
const R_IN_MAJOR = 78;
// Rounded so server and browser render identical numbers (avoids a hydration mismatch).
const r2 = (n: number) => Math.round(n * 100) / 100;

// A hairline gauge: thin ticks around a half circle, a needle that sweeps from 0 to `percent`
// with a slight mechanical overshoot when it scrolls into view, and the stat printed underneath.
export default function InstrumentDial({ percent, value }: { percent: number; value: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const [on, setOn] = useState(false);
  const p = Math.max(0, Math.min(100, percent));

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const io = new IntersectionObserver(
      ([e]) => {
        if (e.isIntersecting) {
          setOn(true);
          io.disconnect();
        }
      },
      { threshold: 0.5 },
    );
    io.observe(el);
    return () => io.disconnect();
  }, []);

  const angle = -90 + (on ? p : 0) * 1.8; // -90° = left end, +90° = right end
  const lit = Math.round((p / 100) * (TICKS - 1));

  return (
    <div ref={ref} className="relative w-full max-w-[15rem]">
      <svg viewBox="0 0 200 112" className="w-full" aria-hidden>
        {Array.from({ length: TICKS }, (_, i) => {
          const a = Math.PI - (i / (TICKS - 1)) * Math.PI;
          const major = i % 5 === 0;
          const rIn = major ? R_IN_MAJOR : R_IN_MINOR;
          const active = on && i <= lit;
          return (
            <line
              key={i}
              x1={r2(100 + Math.cos(a) * rIn)}
              y1={r2(100 - Math.sin(a) * rIn)}
              x2={r2(100 + Math.cos(a) * R_OUT)}
              y2={r2(100 - Math.sin(a) * R_OUT)}
              stroke={active ? "var(--accent)" : "var(--border)"}
              strokeWidth={major ? 1.4 : 0.8}
              style={{ transition: `stroke 0.2s ${active ? (i / TICKS) * 1.1 : 0}s` }}
            />
          );
        })}
        <g
          style={{
            transform: `rotate(${angle}deg)`,
            transformOrigin: "100px 100px",
            transition: "transform 1.4s cubic-bezier(0.34, 1.45, 0.5, 1)",
          }}
        >
          <line x1="100" y1="104" x2="100" y2="24" stroke="var(--foreground)" strokeWidth="1.2" strokeLinecap="round" />
        </g>
        <circle cx="100" cy="100" r="4" fill="var(--background)" stroke="var(--accent)" strokeWidth="1.4" />
      </svg>
      <p className="-mt-1 text-center text-gradient text-3xl font-bold tracking-tight sm:text-4xl">{value}</p>
    </div>
  );
}
